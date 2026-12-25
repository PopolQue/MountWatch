import AppKit
import Foundation
import MountWatchCore
import Observation
import UniformTypeIdentifiers

struct SafeToUnplugNotice: Equatable, Sendable {
    let id: UUID
    let title: String
    let subtitle: String?

    init(id: UUID = UUID(), title: String, subtitle: String? = nil) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
    }
}

private final class SleepGuardRuntimeState: @unchecked Sendable {
    private let lock = NSLock()
    var externalVolumes: [DiskVolumeInfo] = []
    var settings: MountWatchSettings = .defaultValue
    var physicalDiskMap: [String: String] = [:]
    var pendingWakeVolumeKeys: Set<String> = []
    var lastSleepFailedNames: [String] = []

    func updateSnapshot(externalVolumes: [DiskVolumeInfo], settings: MountWatchSettings, physicalDiskMap: [String: String]) {
        lock.withLock {
            self.externalVolumes = externalVolumes
            self.settings = settings
            self.physicalDiskMap = physicalDiskMap
        }
    }

    func updateSettings(_ settings: MountWatchSettings) {
        lock.withLock {
            self.settings = settings
        }
    }

    func snapshot() -> (externalVolumes: [DiskVolumeInfo], settings: MountWatchSettings, physicalDiskMap: [String: String]) {
        lock.withLock {
            (externalVolumes, settings, physicalDiskMap)
        }
    }

    func recordSleepResults(unmountedKeys: Set<String>, failedNames: [String]) {
        lock.withLock {
            pendingWakeVolumeKeys.formUnion(unmountedKeys)
            lastSleepFailedNames = failedNames
        }
    }

    func recordSleepCandidateOutcome(succeeded: Bool, volumeKeys: [String], displayNames: [String]) {
        lock.withLock {
            if succeeded {
                pendingWakeVolumeKeys.formUnion(volumeKeys)
            } else {
                lastSleepFailedNames.append(contentsOf: displayNames)
            }
        }
    }

    func consumeFailedNames() -> [String] {
        lock.withLock {
            let names = lastSleepFailedNames
            lastSleepFailedNames.removeAll()
            return names
        }
    }

    func pendingWakeKeys() -> Set<String> {
        lock.withLock {
            pendingWakeVolumeKeys
        }
    }

    func resolveWakeKeys(_ keys: Set<String>) {
        guard !keys.isEmpty else { return }
        lock.withLock {
            pendingWakeVolumeKeys.subtract(keys)
        }
    }

    func clearPendingWakeKeys() {
        lock.withLock {
            pendingWakeVolumeKeys.removeAll()
        }
    }
}

@MainActor
@Observable
final class MountWatchStore {
    static let shared = MountWatchStore()

    private enum DefaultsKey {
        static let settingsV1 = "MountWatch.settings.v1"
        static let preventSleep = "MountWatch.preventSleepWhileChecking"
        static let notifications = "MountWatch.notificationsEnabled"
        static let showSpeedInMenuBar = "MountWatch.showSpeedInMenuBar"
        static let onboardingV1 = "MountWatch.hasCompletedOnboardingV1"
        static let lastAutoUpdateCheckAt = "MountWatch.lastAutoUpdateCheckAt"
        static let dismissedUpdateVersion = "MountWatch.dismissedUpdateVersion"
    }

    var activeSessions: [ActiveCheckSession] = []
    var externalVolumes: [DiskVolumeInfo] = []
    var externalDiskStats: [String: IOBlockStorageStats] = [:]
    var externalDiskLinks: [String: DiskLinkInfo] = [:]
    var externalDiskActivity: [String: DiskLiveActivity] = [:]
    var externalDiskContexts: [String: DiskBackgroundContext] = [:]
    var volumeBaselines: [String: VolumeCheckBaseline] = [:]
    var driveLedgers: [String: DriveReliabilityLedger] = [:]
    var hubReports: [USBHubReport] = []
    var recentHistory: [CompletedCheckRecord] = []
    var physicalDiskBySynthesizedDisk: [String: String] = [:]
    var isSleepPrevented: Bool = false

    var logsByDisk: [String: [SystemLogEntry]] = [:]
    var loadingLogsForDisk: Set<String> = []
    var ejectingVolumeIDs: Set<String> = []
    var ejectingHubIDs: Set<String> = []
    var isEjectingAll: Bool = false
    var safeToUnplugBanner: SafeToUnplugNotice?
    var ejectBlockersByVolume: [String: (message: String, blockers: [EjectBlocker], isUnmountOnly: Bool)] = [:]
    var inspectingOpenFilesVolumeIDs: Set<String> = []
    var openFilesByVolume: [String: [EjectBlocker]] = [:]
    var mountingVolumeIDs: Set<String> = []
    var mountingReadOnlyIDs: Set<String> = []
    var unlockingVolumeIDs: Set<String> = []
    var readOnlyMountMessageByVolume: [String: String] = [:]
    var smartResultsByDisk: [String: SmartCtlResult] = [:]
    var backgroundSmartReportsByDisk: [String: SmartHealthReport] = [:]
    var loadingSmartForDisk: Set<String> = []
    var internalSystemSmartResult: SmartCtlResult?
    var isLoadingInternalSmart: Bool = false
    private var lastSmartPollByDisk: [String: Date] = [:]
    private var smartAlertCooldowns: [String: Date] = [:]
    private var backgroundSmartTask: Task<Void, Never>?
    var updateCheckResult: UpdateCheckResult?
    var isCheckingForUpdates: Bool = false
    var dismissedUpdateVersion: String?
    var hasCompletedOnboarding: Bool = true
    var toggleHotkeyError: String?
    var ejectAllHotkeyError: String?
    var cliInstallFeedback: String?
    var requestedSettingsPane: String?
    var requestedExpandedLogDisk: String?
    var onOpenPopoverRequested: (() -> Void)?
    var onOpenSettingsRequested: ((String?) -> Void)?
    private var lastAutoUpdateCheckAt: Date?
    private var autoUpdateTask: Task<Void, Never>?
    private var isConfirmingURLEject = false
    var isPopoverOpen: Bool = false {
        didSet {
            if isPopoverOpen && !oldValue {
                refreshNow()
            }
        }
    }

    var settings: MountWatchSettings {
        didSet {
            let clean = settings.sanitized()
            if clean != settings {
                settings = clean
                return
            }
            Self.saveSettings(clean)
            coordinator.applySettings(clean)
            historyStore.setMaxRecords(clean.historyRetentionLimit)
            if recentHistory.count > clean.historyRetentionLimit {
                recentHistory.removeLast(recentHistory.count - clean.historyRetentionLimit)
            }
            if !oldValue.notifications.enabled && clean.notifications.enabled {
                notificationService.requestAuthorizationInContext()
            }
            sleepGuardState.updateSettings(clean)
            sleepTask?.cancel()
            refreshNow()
        }
    }

    var preventSleepWhileChecking: Bool {
        get { settings.preventSleepWhileChecking }
        set { settings.preventSleepWhileChecking = newValue }
    }

    var notificationsEnabled: Bool {
        get { settings.notifications.enabled }
        set { settings.notifications.enabled = newValue }
    }

    var showSpeedInMenuBar: Bool {
        get { settings.menuBarReadoutMode != .iconOnly }
        set { settings.menuBarReadoutMode = newValue ? .speed : .iconOnly }
    }

    var launchAtLogin: Bool = false
    var loginItemNote: String?
    var copiedFeedbackID: String?
    var notificationPermissionStatus: NotificationPermissionStatus = .unknown
    var testNotificationSentFeedback: Bool = false
    var popoverScreenVisibleHeight: CGFloat?

    let health = DriveHealthModel()
    /// Outlives `internalSystemSmartResult`, which is cleared when its banner is dismissed.
    private var lastInternalSmartReport: SmartHealthReport?

    private let diskMonitor = DiskArbitrationMonitor()
    private let sleepPreventer = SystemSleepPreventer()
    private let historyStore = FileCheckHistoryStore()
    private let logReader = SystemLogReader()
    private let smartReader = SmartCtlReader()
    private let diskActions = DiskActionService()
    private let coordinator: CheckCoordinator
    private let coordinatorQueue = DispatchQueue(label: "io.github.popolque.MountWatch.coordinator", qos: .utility)
    private let notificationService = NotificationService()
    private let loginItemService = LoginItemService()
    private let sleepGuardMonitor = SystemSleepGuardMonitor()
    private let sleepGuardState = SleepGuardRuntimeState()

    private var loopTask: Task<Void, Never>?
    private var sleepTask: Task<Void, Never>?
    private var copiedClearTask: Task<Void, Never>?
    private var safeToUnplugClearTask: Task<Void, Never>?
    private var wakeRemountTask: Task<Void, Never>?
    private var unmountObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var testFeedbackClearTask: Task<Void, Never>?
    private var isTickInFlight = false
    private var pendingRefresh = false

    init() {
        let hadExistingSettings = UserDefaults.standard.data(forKey: DefaultsKey.settingsV1) != nil
        let initialSettings = Self.loadSettings()
        self.settings = initialSettings

        if UserDefaults.standard.object(forKey: DefaultsKey.onboardingV1) == nil {
            self.hasCompletedOnboarding = hadExistingSettings
            if hadExistingSettings {
                UserDefaults.standard.set(true, forKey: DefaultsKey.onboardingV1)
            }
        } else {
            self.hasCompletedOnboarding = UserDefaults.standard.bool(forKey: DefaultsKey.onboardingV1)
        }
        self.dismissedUpdateVersion = UserDefaults.standard.string(forKey: DefaultsKey.dismissedUpdateVersion)
        self.lastAutoUpdateCheckAt = UserDefaults.standard.object(forKey: DefaultsKey.lastAutoUpdateCheckAt) as? Date

        self.coordinator = CheckCoordinator(
            processScanner: SystemProcessScanner(),
            diskCatalog: diskMonitor,
            statsReader: IOKitDiskStatsReader(),
            sleepPreventer: sleepPreventer,
            usbLinkReader: IOKitUSBLinkReader(),
            hubReader: IOKitUSBHubReader(),
            historyStore: historyStore,
            capacityReader: SystemVolumeCapacityReader(),
            backgroundWorkReader: SystemBackgroundDiskWorkReader(),
            physicalStoreResolver: IOKitAPFSPhysicalStoreResolver()
        )
        self.coordinator.applySettings(initialSettings)
        self.historyStore.setMaxRecords(initialSettings.historyRetentionLimit)
        self.recentHistory = historyStore.loadRecords()
        self.volumeBaselines = historyStore.loadBaselines()
        self.driveLedgers = historyStore.loadDriveLedgers()
        self.sleepGuardState.updateSettings(initialSettings)
        self.launchAtLogin = loginItemService.isEnabled
        self.loginItemNote = loginItemService.statusMessage
    }

    var primarySession: ActiveCheckSession? {
        activeSessions.first
    }

    var unmountedExternalVolumes: [DiskVolumeInfo] {
        let activePartitions = Set(activeSessions.map(\.partitionBSDName))
        return externalVolumes.filter {
            $0.isExternalUnmountedPartition && !activePartitions.contains($0.bsdName)
        }
    }

    var mountedExternalVolumes: [DiskVolumeInfo] {
        externalVolumes.filter { !$0.isWholeDisk && $0.isMounted }
    }

    var appHealthState: AppMenuBarState {
        AppHealthSummary.evaluate(
            activeSessions: activeSessions,
            unmountedExternalVolumes: unmountedExternalVolumes,
            externalDiskStats: externalDiskStats,
            hubReports: hubReports,
            smartReports: backgroundSmartReportsByDisk,
            assessments: health.assessments,
            nvmeTempThresholdC: settings.smartTempWarningCelsiusNVMe,
            hddTempThresholdC: settings.smartTempWarningCelsiusHDD
        )
    }

    func smartTemperatureLimit(for report: SmartHealthReport) -> Int {
        AppHealthSummary.temperatureLimit(
            for: report,
            disk: MountWatchFormatters.extractWholeDiskBSDName(from: report.wholeDiskBSDName),
            hubReports: hubReports,
            nvme: settings.smartTempWarningCelsiusNVMe,
            hdd: settings.smartTempWarningCelsiusHDD
        )
    }

    var menuBarSymbolName: String {
        appHealthState.symbolName
    }

    var menuBarText: String? {
        guard let primary = primarySession else {
            return nil
        }
        switch settings.menuBarReadoutMode {
        case .iconOnly:
            return nil
        case .speed:
            if primary.readBytesPerSecond > 0 {
                return MountWatchFormatters.formatSpeed(primary.readBytesPerSecond)
            }
            if primary.writeBytesPerSecond > 0 {
                return MountWatchFormatters.formatSpeed(primary.writeBytesPerSecond)
            }
            return MountWatchFormatters.formatElapsed(primary.process.elapsedSeconds)
        case .eta:
            if let rem = primary.estimatedProgress?.estimatedRemainingSeconds {
                return "~\(MountWatchFormatters.formatElapsed(rem))"
            }
            return MountWatchFormatters.formatElapsed(primary.process.elapsedSeconds)
        case .elapsed:
            return MountWatchFormatters.formatElapsed(primary.process.elapsedSeconds)
        }
    }

    var menuBarAccessibilityLabel: String {
        if let primary = primarySession {
            var label = L10n.text("MountWatch: checking \(primary.displayVolumeName), \(primary.health.headline)")
            if let text = menuBarText {
                label += ", \(text)"
            }
            return label
        }
        let unmountedCount = unmountedExternalVolumes.count
        if unmountedCount > 0 {
            return L10n.text("MountWatch: \(unmountedCount) unmounted external \(unmountedCount == 1 ? L10n.text("volume") : L10n.text("volumes"))")
        }
        let mountedCount = mountedExternalVolumes.count
        if let headline = appHealthState.idleAlertHeadline {
            return "MountWatch: \(headline)"
        }
        return L10n.text("MountWatch: idle, \(mountedCount) external \(mountedCount == 1 ? L10n.text("volume") : L10n.text("volumes")) mounted")
    }

    func start() {
        guard loopTask == nil else { return }
        notificationService.onAction = { [weak self] action in
            self?.handleNotificationAction(action)
        }
        notificationService.configure()
        health.onNewFindings = { [weak self] name, findings in
            guard let self else { return }
            self.notificationService.notifyFindings(findings, driveName: name, preferences: self.settings.notifications)
        }
        refreshNotificationPermissionStatus()

        diskMonitor.start {
            Task { @MainActor [weak self] in
                self?.sleepTask?.cancel()
            }
        }

        unmountObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willUnmountNotification,
            object: nil,
            queue: nil
        ) { [weak self] notification in
            let volumeURL = notification.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL
            Task { @MainActor [weak self] in
                self?.coordinator.markExpectedUnmount(bsdName: nil, volumePath: volumeURL)
                // Finder or another app wants the drive, so a running check must let go of its files.
                if let drive = self?.health.drives.first(where: { drive in
                    drive.volumes.contains { $0.volumePath?.standardizedFileURL == volumeURL?.standardizedFileURL }
                }) {
                    self?.health.cancelJob(drive)
                }
            }
        }

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                MountWatchLog.app.info("System woke from sleep; refreshing disk state")
                self?.sleepTask?.cancel()
                self?.refreshNow()
                self?.scheduleSleepGuardWakeRecovery(delaySeconds: 1.5)
            }
        }

        let sleepState = sleepGuardState
        let coordinatorRef = coordinator
        let jobRegistry = health.jobRegistry
        sleepGuardMonitor.start(
            onWillSleep: {
                let snapshot = sleepState.snapshot()
                guard snapshot.settings.sleepGuardMode != .off else { return }
                let sleepStartedAt = Date()
                let activeProcesses = SystemProcessScanner().scanFsckProcesses(psTimeoutSeconds: 1.5)
                let plan = SleepGuardPlanner.planSleepUnmounts(
                    externalVolumes: snapshot.externalVolumes,
                    activeProcesses: activeProcesses,
                    settings: snapshot.settings,
                    physicalDiskMap: snapshot.physicalDiskMap
                )
                guard !plan.candidates.isEmpty else { return }
                jobRegistry.cancelAndWait(wholeDisks: Set(plan.candidates.map(\.wholeDiskBSDName)), timeout: 1.5)

                for candidate in plan.candidates {
                    for bsd in candidate.volumeBSDNames {
                        coordinatorRef.markExpectedUnmount(bsdName: bsd, volumePath: nil)
                    }
                    for path in candidate.volumePaths {
                        coordinatorRef.markExpectedUnmount(bsdName: nil, volumePath: path)
                    }
                }

                let elapsed = Date().timeIntervalSince(sleepStartedAt)
                let unmountTimeout = max(2.0, min(5.5, 7.0 - elapsed))

                let group = DispatchGroup()
                let unmountQueue = DispatchQueue.global(qos: .userInitiated)

                for candidate in plan.candidates {
                    if candidate.unmountWholeDisk {
                        group.enter()
                        unmountQueue.async {
                            let ok = DiskActionService.unmountWholeDiskSync(
                                bsdName: candidate.wholeDiskBSDName,
                                timeoutSeconds: unmountTimeout
                            )
                            sleepState.recordSleepCandidateOutcome(
                                succeeded: ok,
                                volumeKeys: candidate.volumeKeys,
                                displayNames: candidate.displayNames
                            )
                            group.leave()
                        }
                    } else {
                        for idx in candidate.volumeBSDNames.indices {
                            let bsd = candidate.volumeBSDNames[idx]
                            let key = idx < candidate.volumeKeys.count ? candidate.volumeKeys[idx] : bsd
                            let name = idx < candidate.displayNames.count ? candidate.displayNames[idx] : bsd
                            group.enter()
                            unmountQueue.async {
                                let ok = DiskActionService.unmountPartitionSync(
                                    bsdName: bsd,
                                    timeoutSeconds: unmountTimeout
                                )
                                sleepState.recordSleepCandidateOutcome(
                                    succeeded: ok,
                                    volumeKeys: [key],
                                    displayNames: [name]
                                )
                                group.leave()
                            }
                        }
                    }
                }
                group.wait()
            },
            onWillNotSleep: { [weak self] in
                Task { @MainActor [weak self] in
                    self?.scheduleSleepGuardWakeRecovery(delaySeconds: 0.35)
                }
            }
        )

        loopTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                let baseInterval = await self.performTick()
                let interval = (self.isPopoverOpen && !self.externalVolumes.isEmpty)
                    ? min(baseInterval, 1.5)
                    : baseInterval
                let sleeper = Task<Void, Never> {
                    _ = try? await Task.sleep(for: .seconds(interval))
                }
                self.sleepTask = sleeper
                await sleeper.value
                self.sleepTask = nil
            }
        }
    }

    func stop() {
        // Lets a running drive test delete its test files.
        health.jobRegistry.cancelAndWait(wholeDisks: nil, timeout: 5)
        loopTask?.cancel()
        loopTask = nil
        sleepTask?.cancel()
        sleepTask = nil
        wakeRemountTask?.cancel()
        wakeRemountTask = nil
        safeToUnplugClearTask?.cancel()
        safeToUnplugClearTask = nil
        backgroundSmartTask?.cancel()
        backgroundSmartTask = nil
        autoUpdateTask?.cancel()
        autoUpdateTask = nil
        sleepGuardMonitor.stop()
        if let unmountObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(unmountObserver)
            self.unmountObserver = nil
        }
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        diskMonitor.stop()
        sleepPreventer.setActive(false, reason: "MountWatch stopped")
    }

    func refreshNow() {
        sleepTask?.cancel()
        Task { @MainActor [weak self] in
            _ = await self?.performTick()
        }
    }

    func refreshLoginItemStatus() {
        launchAtLogin = loginItemService.isEnabled
        loginItemNote = loginItemService.statusMessage
    }

    func toggleLaunchAtLogin(_ enabled: Bool) {
        let message = loginItemService.setEnabled(enabled)
        launchAtLogin = loginItemService.isEnabled
        loginItemNote = message
    }

    func openInFinder(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    func openDiskUtility() {
        let appURL = URL(fileURLWithPath: "/System/Applications/Utilities/Disk Utility.app")
        NSWorkspace.shared.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration())
    }

    func copyToClipboard(_ text: String, feedbackID: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copiedFeedbackID = feedbackID
        copiedClearTask?.cancel()
        copiedClearTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            if self?.copiedFeedbackID == feedbackID {
                self?.copiedFeedbackID = nil
            }
        }
    }

    func clearHistory() {
        recentHistory.removeAll()
        coordinator.clearHistory()
    }

    func loadSystemLogs(partitionBSDName: String, wholeDiskBSDName: String) {
        guard !loadingLogsForDisk.contains(partitionBSDName) else { return }
        loadingLogsForDisk.insert(partitionBSDName)

        Task { [weak self] in
            guard let self else { return }
            let entries = await self.logReader.fetchRecentLogs(
                partitionBSDName: partitionBSDName,
                wholeDiskBSDName: wholeDiskBSDName,
                lookbackMinutes: self.settings.systemLogLookbackMinutes
            )
            self.logsByDisk[partitionBSDName] = entries
            self.loadingLogsForDisk.remove(partitionBSDName)
        }
    }

    func eject(_ volume: DiskVolumeInfo) {
        guard let volumePath = volume.volumePath else { return }
        guard !ejectingVolumeIDs.contains(volume.bsdName) else { return }

        ejectingVolumeIDs.insert(volume.bsdName)
        ejectBlockersByVolume.removeValue(forKey: volume.bsdName)
        readOnlyMountMessageByVolume.removeValue(forKey: volume.bsdName)

        Task { [weak self] in
            guard let self else { return }
            let liveProcesses = await Task.detached(priority: .userInitiated) {
                SystemProcessScanner().scanFsckProcesses()
            }.value
            if let blocking = MountSafetyGuard.blockingFsckProcess(
                forPartitionBSDName: volume.bsdName,
                wholeDiskBSDName: volume.wholeDiskBSDName,
                activeProcesses: liveProcesses,
                physicalDiskMap: self.physicalDiskBySynthesizedDisk
            ) {
                self.ejectingVolumeIDs.remove(volume.bsdName)
                self.ejectBlockersByVolume[volume.bsdName] = (
                    L10n.text("Blocked: \(blocking.executableName) (PID \(blocking.pid)) is active on /dev/\(blocking.targetPartitionBSDName ?? volume.wholeDiskBSDName). Wait for it to finish before ejecting."),
                    [],
                    false
                )
                return
            }

            await self.stopHealthJobs(onWholeDisks: [volume.wholeDiskBSDName])
            self.coordinator.markExpectedUnmount(bsdName: volume.bsdName, volumePath: volumePath)
            let result = await self.diskActions.ejectVolume(at: volumePath)
            self.ejectingVolumeIDs.remove(volume.bsdName)
            switch result {
            case .ejected:
                self.refreshNow()
            case .blocked(let message, let blockers):
                self.ejectBlockersByVolume[volume.bsdName] = (message, blockers, false)
            }
        }
    }

    func unmount(_ volume: DiskVolumeInfo) {
        guard !ejectingVolumeIDs.contains(volume.bsdName) else { return }

        ejectingVolumeIDs.insert(volume.bsdName)
        ejectBlockersByVolume.removeValue(forKey: volume.bsdName)
        readOnlyMountMessageByVolume.removeValue(forKey: volume.bsdName)
        coordinator.markExpectedUnmount(bsdName: volume.bsdName, volumePath: volume.volumePath)

        Task { [weak self] in
            guard let self else { return }
            await self.stopHealthJobs(onWholeDisks: [volume.wholeDiskBSDName])
            let result = await self.diskActions.unmountVolume(
                bsdName: volume.bsdName,
                at: volume.volumePath,
                physicalDiskMap: self.physicalDiskBySynthesizedDisk
            )
            self.ejectingVolumeIDs.remove(volume.bsdName)
            switch result {
            case .ejected:
                self.refreshNow()
            case .blocked(let message, let blockers):
                self.ejectBlockersByVolume[volume.bsdName] = (message, blockers, true)
            }
        }
    }

    func dismissEjectBlockers(for bsdName: String) {
        ejectBlockersByVolume.removeValue(forKey: bsdName)
    }

    func dismissSafeToUnplugBanner() {
        safeToUnplugClearTask?.cancel()
        safeToUnplugBanner = nil
    }

    func ejectHub(_ report: USBHubReport) {
        guard !ejectingHubIDs.contains(report.id), !isEjectingAll else { return }
        let wholeDisks = Set(report.attachedWholeDiskBSDNames.map { MountWatchFormatters.extractWholeDiskBSDName(from: $0) })
        let targetVolumes = mountedExternalVolumes.filter {
            wholeDisks.contains(MountWatchFormatters.extractWholeDiskBSDName(from: $0.wholeDiskBSDName))
        }
        guard !targetVolumes.isEmpty else { return }
        let label = displayName(for: report)
        ejectBatch(volumes: targetVolumes, hubID: report.id, label: label)
    }

    func ejectAllExternalDrives() {
        guard !isEjectingAll else { return }
        let targetVolumes = mountedExternalVolumes
        guard !targetVolumes.isEmpty else { return }
        ejectBatch(volumes: targetVolumes, hubID: nil, label: L10n.text("All External Drives"))
    }

    private func ejectBatch(volumes: [DiskVolumeInfo], hubID: String?, label: String) {
        if let hubID {
            ejectingHubIDs.insert(hubID)
        } else {
            isEjectingAll = true
        }
        safeToUnplugBanner = nil

        let groupedByDisk = Dictionary(grouping: volumes) {
            MountWatchFormatters.extractWholeDiskBSDName(from: $0.wholeDiskBSDName)
        }
        for vol in volumes {
            ejectingVolumeIDs.insert(vol.bsdName)
            ejectBlockersByVolume.removeValue(forKey: vol.bsdName)
            readOnlyMountMessageByVolume.removeValue(forKey: vol.bsdName)
        }

        Task { [weak self] in
            guard let self else { return }
            let liveProcesses = await Task.detached(priority: .userInitiated) {
                SystemProcessScanner().scanFsckProcesses()
            }.value

            var skippedForFsck = false
            var eligibleDisks: [(wholeDisk: String, volumes: [DiskVolumeInfo])] = []

            for wholeDisk in groupedByDisk.keys.sorted() {
                let diskVolumes = groupedByDisk[wholeDisk] ?? []
                let blockedByFsck = diskVolumes.contains { vol in
                    MountSafetyGuard.blockingFsckProcess(
                        forPartitionBSDName: vol.bsdName,
                        wholeDiskBSDName: wholeDisk,
                        activeProcesses: liveProcesses,
                        physicalDiskMap: self.physicalDiskBySynthesizedDisk
                    ) != nil
                }
                if blockedByFsck {
                    skippedForFsck = true
                    for vol in diskVolumes {
                        self.ejectingVolumeIDs.remove(vol.bsdName)
                        self.ejectBlockersByVolume[vol.bsdName] = (
                            L10n.text("Skipped: active fsck repair in progress on /dev/\(wholeDisk)."),
                            [],
                            false
                        )
                    }
                    continue
                }
                for vol in diskVolumes {
                    self.coordinator.markExpectedUnmount(bsdName: vol.bsdName, volumePath: vol.volumePath)
                }
                eligibleDisks.append((wholeDisk, diskVolumes))
            }

            await self.stopHealthJobs(onWholeDisks: Set(eligibleDisks.map(\.wholeDisk)))
            let results: [(wholeDisk: String, volumes: [DiskVolumeInfo], result: EjectResult)] = await withTaskGroup(
                of: (String, [DiskVolumeInfo], EjectResult).self
            ) { group in
                for item in eligibleDisks {
                    group.addTask { [diskActions = self.diskActions] in
                        if item.volumes.count == 1, let url = item.volumes[0].volumePath {
                            let res = await diskActions.ejectVolume(at: url)
                            return (item.wholeDisk, item.volumes, res)
                        } else {
                            let urls = item.volumes.compactMap(\.volumePath)
                            let res = await diskActions.ejectWholeDisk(
                                bsdName: item.wholeDisk,
                                mountedVolumeURLs: urls,
                                physicalDiskMap: self.physicalDiskBySynthesizedDisk
                            )
                            return (item.wholeDisk, item.volumes, res)
                        }
                    }
                }
                var collected: [(String, [DiskVolumeInfo], EjectResult)] = []
                for await entry in group {
                    collected.append(entry)
                }
                return collected
            }

            var anyFailed = false
            var ejectedDiskCount = 0

            for (_, diskVolumes, result) in results {
                for vol in diskVolumes {
                    self.ejectingVolumeIDs.remove(vol.bsdName)
                }
                switch result {
                case .ejected:
                    ejectedDiskCount += 1
                    for vol in diskVolumes {
                        self.openFilesByVolume.removeValue(forKey: vol.bsdName)
                    }
                case .blocked(let message, let blockers):
                    anyFailed = true
                    var matchedVolume = false
                    for vol in diskVolumes {
                        guard let volPath = vol.volumePath?.standardizedFileURL.path else { continue }
                        let matchingBlockers = blockers.filter { blocker in
                            blocker.openPaths.contains { path in
                                path == volPath || path.hasPrefix(volPath + "/")
                            }
                        }
                        if !matchingBlockers.isEmpty {
                            matchedVolume = true
                            self.ejectBlockersByVolume[vol.bsdName] = (message, matchingBlockers, false)
                        }
                    }
                    if !matchedVolume, let firstVol = diskVolumes.first {
                        self.ejectBlockersByVolume[firstVol.bsdName] = (message, blockers, false)
                    }
                }
            }

            if let hubID {
                self.ejectingHubIDs.remove(hubID)
            } else {
                self.isEjectingAll = false
            }

            if !anyFailed && !skippedForFsck && ejectedDiskCount > 0 {
                let title = hubID != nil
                    ? L10n.text("Safe to unplug \(label)")
                    : L10n.text("All external drives safely ejected")
                let subtitle = L10n.text("\(ejectedDiskCount) \(ejectedDiskCount == 1 ? L10n.text("drive") : L10n.text("drives")) ejected cleanly")
                self.showSafeToUnplugBanner(SafeToUnplugNotice(title: title, subtitle: subtitle))
            }

            self.refreshNow()
        }
    }

    private func showSafeToUnplugBanner(_ notice: SafeToUnplugNotice) {
        safeToUnplugBanner = notice
        safeToUnplugClearTask?.cancel()
        safeToUnplugClearTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled else { return }
            if self?.safeToUnplugBanner?.id == notice.id {
                self?.safeToUnplugBanner = nil
            }
        }
    }

    func inspectOpenFiles(for volume: DiskVolumeInfo) {
        guard let url = volume.volumePath else { return }
        guard !inspectingOpenFilesVolumeIDs.contains(volume.bsdName) else { return }
        inspectingOpenFilesVolumeIDs.insert(volume.bsdName)

        Task { [weak self] in
            guard let self else { return }
            let blockers = await self.diskActions.inspectOpenFiles(at: url)
            self.inspectingOpenFilesVolumeIDs.remove(volume.bsdName)
            self.openFilesByVolume[volume.bsdName] = blockers
        }
    }

    func dismissOpenFiles(for bsdName: String) {
        openFilesByVolume.removeValue(forKey: bsdName)
    }

    func revealBlockerApp(pid: Int32) {
        diskActions.revealProcess(pid: pid)
    }

    func activeFsckBlocking(_ volume: DiskVolumeInfo) -> FsckProcessInfo? {
        MountSafetyGuard.blockingFsckProcess(
            forPartitionBSDName: volume.bsdName,
            wholeDiskBSDName: volume.wholeDiskBSDName,
            activeProcesses: activeSessions.map(\.process),
            physicalDiskMap: physicalDiskBySynthesizedDisk
        )
    }

    func mount(_ volume: DiskVolumeInfo) {
        guard !mountingVolumeIDs.contains(volume.bsdName),
              !mountingReadOnlyIDs.contains(volume.bsdName) else {
            return
        }
        if let blocking = activeFsckBlocking(volume) {
            readOnlyMountMessageByVolume[volume.bsdName] =
                L10n.text("Blocked: \(blocking.executableName) (PID \(blocking.pid)) is active on /dev/\(volume.wholeDiskBSDName). Wait for it to finish before mounting.")
            return
        }

        mountingVolumeIDs.insert(volume.bsdName)
        readOnlyMountMessageByVolume.removeValue(forKey: volume.bsdName)

        Task { [weak self] in
            guard let self else { return }
            let liveProcesses = await Task.detached(priority: .userInitiated) {
                SystemProcessScanner().scanFsckProcesses()
            }.value
            if let blocking = MountSafetyGuard.blockingFsckProcess(
                forPartitionBSDName: volume.bsdName,
                wholeDiskBSDName: volume.wholeDiskBSDName,
                activeProcesses: liveProcesses,
                physicalDiskMap: self.physicalDiskBySynthesizedDisk
            ) {
                self.mountingVolumeIDs.remove(volume.bsdName)
                self.readOnlyMountMessageByVolume[volume.bsdName] =
                    L10n.text("Blocked: \(blocking.executableName) (PID \(blocking.pid)) is active on /dev/\(volume.wholeDiskBSDName). Wait for it to finish before mounting.")
                return
            }

            let result = await self.diskActions.mountVolume(
                bsdName: volume.bsdName,
                readOnly: false,
                physicalDiskMap: self.physicalDiskBySynthesizedDisk
            )
            self.mountingVolumeIDs.remove(volume.bsdName)
            switch result {
            case .mounted:
                self.readOnlyMountMessageByVolume.removeValue(forKey: volume.bsdName)
            case .failed(let message):
                self.readOnlyMountMessageByVolume[volume.bsdName] = message
            }
            self.refreshNow()
        }
    }

    func mountReadOnly(_ volume: DiskVolumeInfo) {
        guard !mountingReadOnlyIDs.contains(volume.bsdName),
              !mountingVolumeIDs.contains(volume.bsdName) else {
            return
        }
        if let blocking = activeFsckBlocking(volume) {
            readOnlyMountMessageByVolume[volume.bsdName] =
                L10n.text("Blocked: \(blocking.executableName) (PID \(blocking.pid)) is active on /dev/\(volume.wholeDiskBSDName). Wait for it to finish before mounting.")
            return
        }

        mountingReadOnlyIDs.insert(volume.bsdName)
        readOnlyMountMessageByVolume.removeValue(forKey: volume.bsdName)

        Task { [weak self] in
            guard let self else { return }
            let liveProcesses = await Task.detached(priority: .userInitiated) {
                SystemProcessScanner().scanFsckProcesses()
            }.value
            if let blocking = MountSafetyGuard.blockingFsckProcess(
                forPartitionBSDName: volume.bsdName,
                wholeDiskBSDName: volume.wholeDiskBSDName,
                activeProcesses: liveProcesses,
                physicalDiskMap: self.physicalDiskBySynthesizedDisk
            ) {
                self.mountingReadOnlyIDs.remove(volume.bsdName)
                self.readOnlyMountMessageByVolume[volume.bsdName] =
                    L10n.text("Blocked: \(blocking.executableName) (PID \(blocking.pid)) is active on /dev/\(volume.wholeDiskBSDName). Wait for it to finish before mounting.")
                return
            }

            let result = await self.diskActions.mountReadOnly(
                bsdName: volume.bsdName,
                physicalDiskMap: self.physicalDiskBySynthesizedDisk
            )
            self.mountingReadOnlyIDs.remove(volume.bsdName)
            switch result {
            case .mounted(let message), .failed(let message):
                self.readOnlyMountMessageByVolume[volume.bsdName] = message
            }
            self.refreshNow()
        }
    }

    func unlockEncryptedVolume(_ volume: DiskVolumeInfo, passphrase: String) {
        guard !passphrase.isEmpty,
              !unlockingVolumeIDs.contains(volume.bsdName) else {
            return
        }
        if let blocking = activeFsckBlocking(volume) {
            readOnlyMountMessageByVolume[volume.bsdName] =
                L10n.text("Blocked: \(blocking.executableName) (PID \(blocking.pid)) is active on /dev/\(volume.wholeDiskBSDName). Wait for it to finish before unlocking.")
            return
        }

        unlockingVolumeIDs.insert(volume.bsdName)
        readOnlyMountMessageByVolume.removeValue(forKey: volume.bsdName)

        Task { [weak self] in
            guard let self else { return }
            let result = await self.diskActions.unlockEncryptedVolume(
                bsdName: volume.bsdName,
                passphrase: passphrase,
                physicalDiskMap: self.physicalDiskBySynthesizedDisk
            )
            self.unlockingVolumeIDs.remove(volume.bsdName)
            switch result {
            case .mounted(let message):
                self.readOnlyMountMessageByVolume[volume.bsdName] = message
            case .failed(let message):
                self.readOnlyMountMessageByVolume[volume.bsdName] = message
            }
            self.refreshNow()
        }
    }

    func inspectSmart(forWholeDisk wholeDiskBSDName: String) {
        guard !loadingSmartForDisk.contains(wholeDiskBSDName) else { return }
        loadingSmartForDisk.insert(wholeDiskBSDName)

        Task { [weak self] in
            guard let self else { return }
            let result = await self.smartReader.readSmartHealth(
                forWholeDiskBSDName: wholeDiskBSDName,
                customPath: self.settings.customSmartCtlPath
            )
            self.loadingSmartForDisk.remove(wholeDiskBSDName)
            self.smartResultsByDisk[wholeDiskBSDName] = result
            if case .report(let report) = result {
                self.recordSmartReportAndEvaluateAlerts(report, forWholeDisk: wholeDiskBSDName)
            }
        }
    }

    func inspectInternalSystemSSD() {
        guard !isLoadingInternalSmart else { return }
        isLoadingInternalSmart = true
        let targetBSD = IOKitSmartReader.detectInternalSystemDiskBSDName() ?? "disk0"

        Task { [weak self] in
            guard let self else { return }
            let result = await self.smartReader.readSmartHealth(
                forWholeDiskBSDName: targetBSD,
                customPath: self.settings.customSmartCtlPath
            )
            self.isLoadingInternalSmart = false
            self.internalSystemSmartResult = result
        }
    }

    func cachedSmartReport(forWholeDisk wholeDiskBSDName: String) -> SmartHealthReport? {
        if case .report(let report) = smartResultsByDisk[wholeDiskBSDName] {
            return report
        }
        return backgroundSmartReportsByDisk[wholeDiskBSDName]
    }

    func toggleSmartBanner(forWholeDisk wholeDiskBSDName: String) {
        if smartResultsByDisk[wholeDiskBSDName] != nil {
            smartResultsByDisk.removeValue(forKey: wholeDiskBSDName)
        } else if let cached = backgroundSmartReportsByDisk[wholeDiskBSDName] {
            smartResultsByDisk[wholeDiskBSDName] = .report(cached)
        } else {
            inspectSmart(forWholeDisk: wholeDiskBSDName)
        }
    }

    private func recordSmartReportAndEvaluateAlerts(
        _ report: SmartHealthReport,
        forWholeDisk wholeDiskBSDName: String
    ) {
        let normalized = MountWatchFormatters.extractWholeDiskBSDName(from: wholeDiskBSDName)
        backgroundSmartReportsByDisk[normalized] = report
        let now = Date()
        lastSmartPollByDisk[normalized] = now

        let matchingVolumes = externalVolumes.filter {
            MountWatchFormatters.extractWholeDiskBSDName(from: $0.wholeDiskBSDName) == normalized && !$0.isWholeDisk
        }
        let targetVolume = matchingVolumes.first ?? externalVolumes.first {
            MountWatchFormatters.extractWholeDiskBSDName(from: $0.wholeDiskBSDName) == normalized
        }
        let key = CheckHistoryKeys.volumeKey(for: targetVolume, fallbackBSDName: normalized)
        let name = targetVolume?.displayName ?? report.modelName ?? normalized
        let previousLedger = driveLedgers[key]

        historyStore.recordSmartReport(
            volumeKey: key,
            volumeName: name,
            report: report,
            at: now
        )
        driveLedgers = historyStore.loadDriveLedgers()
        health.monitor?.recordSmart(report, wholeDisk: normalized, at: now)
        health.setNeedsRefresh()

        let isRotational = hubReports.contains { $0.containsRotationalDisk(normalized) }
            || IOKitSmartReader.isRotational(forWholeDiskBSDName: normalized)
        let alerts = SmartAlertEvaluator.evaluate(
            report: report,
            previousLedger: previousLedger,
            isRotational: isRotational,
            nvmeTempThresholdC: settings.smartTempWarningCelsiusNVMe,
            hddTempThresholdC: settings.smartTempWarningCelsiusHDD
        )
        for alert in alerts {
            let cooldownKey = "\(key)-\(alert.kind.rawValue)"
            if let lastAlert = smartAlertCooldowns[cooldownKey],
               now.timeIntervalSince(lastAlert) < 6 * 3600 {
                continue
            }
            smartAlertCooldowns[cooldownKey] = now
            notificationService.notifySmartAlert(
                volumeName: name,
                wholeDiskBSDName: normalized,
                alert: alert,
                preferences: settings.notifications
            )
        }
    }

    func dismissSmart(forWholeDisk wholeDiskBSDName: String) {
        smartResultsByDisk.removeValue(forKey: wholeDiskBSDName)
    }

    func baseline(for volume: DiskVolumeInfo) -> VolumeCheckBaseline? {
        let key = CheckHistoryKeys.volumeKey(for: volume, fallbackBSDName: volume.bsdName)
        return volumeBaselines[key]
    }

    func ledger(for volume: DiskVolumeInfo) -> DriveReliabilityLedger? {
        let key = CheckHistoryKeys.volumeKey(for: volume, fallbackBSDName: volume.bsdName)
        return driveLedgers[key]
    }

    func backgroundContext(for volume: DiskVolumeInfo) -> DiskBackgroundContext? {
        externalDiskContexts[volume.bsdName]
    }

    func checkForUpdates() {
        guard !isCheckingForUpdates else { return }
        isCheckingForUpdates = true
        let currentVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? MountWatchVersion.fallback

        Task { [weak self] in
            guard let self else { return }
            let result = await ReleaseUpdateChecker.checkLatestRelease(currentVersion: currentVersion)
            self.isCheckingForUpdates = false
            self.updateCheckResult = result
            self.lastAutoUpdateCheckAt = Date()
            UserDefaults.standard.set(self.lastAutoUpdateCheckAt, forKey: DefaultsKey.lastAutoUpdateCheckAt)
        }
    }

    var visibleUpdateBanner: (version: String, releaseURL: URL, downloadURL: URL?)? {
        guard case .updateAvailable(let latest, let releaseURL, _, let assetURL) = updateCheckResult else {
            return nil
        }
        if dismissedUpdateVersion == latest {
            return nil
        }
        return (latest, releaseURL, assetURL)
    }

    func dismissUpdateBanner(version: String) {
        dismissedUpdateVersion = version
        UserDefaults.standard.set(version, forKey: DefaultsKey.dismissedUpdateVersion)
    }

    func completeOnboarding() {
        hasCompletedOnboarding = true
        UserDefaults.standard.set(true, forKey: DefaultsKey.onboardingV1)
    }

    var installedCLIPath: String? {
        let candidates = ["/opt/homebrew/bin/mountwatch", "/usr/local/bin/mountwatch"]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    func installCLIToPath() {
        let bundledCLI = Bundle.main.bundleURL
            .appendingPathComponent("Contents/MacOS/mountwatch-cli")
        guard FileManager.default.isExecutableFile(atPath: bundledCLI.path) else {
            cliInstallFeedback = L10n.text("Requires running from MountWatch.app bundle.")
            return
        }

        let targetDir = URL(fileURLWithPath: "/usr/local/bin", isDirectory: true)
        let targetLink = targetDir.appendingPathComponent("mountwatch")
        let fm = FileManager.default
        if !fm.fileExists(atPath: targetDir.path) {
            try? fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
        }

        if fm.isWritableFile(atPath: targetDir.path) {
            do {
                if fm.fileExists(atPath: targetLink.path) {
                    try fm.removeItem(at: targetLink)
                }
                try fm.createSymbolicLink(at: targetLink, withDestinationURL: bundledCLI)
                cliInstallFeedback = L10n.text("Installed symlink at /usr/local/bin/mountwatch.")
                return
            } catch {
                // Fall back to copying sudo command below.
            }
        }

        let cmd = "sudo mkdir -p /usr/local/bin && sudo ln -sf \"\(bundledCLI.path)\" /usr/local/bin/mountwatch"
        copyToClipboard(cmd, feedbackID: "cli-install-cmd")
        cliInstallFeedback = L10n.text("Administrator permission required — copied install command to clipboard.")
    }

    func handleNotificationAction(_ action: NotificationAction) {
        switch action {
        case .openInFinder:
            break
        case .openPopover:
            onOpenPopoverRequested?()
        case .openSettings(let pane):
            requestedSettingsPane = pane
            onOpenSettingsRequested?(pane)
        case .openLogs(let partitionBSDName, let wholeDiskBSDName):
            requestedExpandedLogDisk = partitionBSDName
            loadSystemLogs(partitionBSDName: partitionBSDName, wholeDiskBSDName: wholeDiskBSDName)
            onOpenPopoverRequested?()
        case .copyDiagnostics:
            copyFullDiagnosticReport()
        }
    }

    /// Any web page or app can open a `mountwatch://` link, so ejecting everything needs the user's OK.
    private func confirmEjectAllFromURL() {
        guard !isConfirmingURLEject, !isEjectingAll, !mountedExternalVolumes.isEmpty else { return }
        isConfirmingURLEject = true

        // Deferred so the modal does not block delivery of the URL event.
        Task { [weak self] in
            guard let self else { return }
            defer { self.isConfirmingURLEject = false }

            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = L10n.tr("url.eject_all.title", default: "Eject all external drives?")
            alert.informativeText = L10n.tr(
                "url.eject_all.message",
                default: "A link or another app asked MountWatch to eject every external drive."
            )
            // Cancel is the default button, so a stray Return key cannot eject anything.
            alert.addButton(withTitle: L10n.tr("action.cancel", default: "Cancel"))
            alert.addButton(withTitle: L10n.tr("popover.eject_all", default: "Eject All"))
            NSApp.activate()
            if alert.runModal() == .alertSecondButtonReturn {
                self.ejectAllExternalDrives()
            }
        }
    }

    private func confirmEjectFromURL(_ volume: DiskVolumeInfo) {
        guard !isConfirmingURLEject else { return }
        isConfirmingURLEject = true

        Task { [weak self] in
            guard let self else { return }
            defer { self.isConfirmingURLEject = false }

            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = L10n.tr("url.eject_single.title", default: "Eject \"%@\"?", self.displayName(for: volume))
            alert.informativeText = L10n.tr(
                "url.eject_single.message",
                default: "A link or another app asked MountWatch to eject this volume."
            )
            alert.addButton(withTitle: L10n.tr("action.cancel", default: "Cancel"))
            alert.addButton(withTitle: L10n.tr("action.eject", default: "Eject"))
            NSApp.activate()
            if alert.runModal() == .alertSecondButtonReturn {
                self.eject(volume)
            }
        }
    }

    func handleURLCommand(_ command: MountWatchURLCommand) {
        switch command {
        case .open:
            onOpenPopoverRequested?()
        case .settings(let pane):
            requestedSettingsPane = pane
            onOpenSettingsRequested?(pane)
        case .refresh:
            refreshNow()
        case .ejectAll:
            confirmEjectAllFromURL()
        case .eject(let disk):
            let clean = disk
                .replacingOccurrences(of: "/dev/r", with: "")
                .replacingOccurrences(of: "/dev/", with: "")
            if let match = mountedExternalVolumes.first(where: {
                $0.bsdName.localizedCaseInsensitiveCompare(clean) == .orderedSame
                    || $0.wholeDiskBSDName.localizedCaseInsensitiveCompare(clean) == .orderedSame
                    || $0.displayName.localizedCaseInsensitiveCompare(clean) == .orderedSame
            }) {
                confirmEjectFromURL(match)
            }
        case .smart(let disk):
            if let disk, !disk.isEmpty {
                inspectSmart(forWholeDisk: MountWatchFormatters.extractWholeDiskBSDName(from: disk))
            } else {
                var seen = Set<String>()
                for vol in externalVolumes where !vol.isVirtualDiskImage {
                    if seen.insert(vol.wholeDiskBSDName).inserted {
                        inspectSmart(forWholeDisk: vol.wholeDiskBSDName)
                    }
                }
            }
            onOpenPopoverRequested?()
        case .report:
            copyFullDiagnosticReport()
        }
    }

    func copyFullDiagnosticReport() {
        let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? MountWatchVersion.fallback
        let appBuild = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        let macOSVersion = ProcessInfo.processInfo.operatingSystemVersionString
        let allLogs = logsByDisk.values.flatMap { $0 }

        let report = DiagnosticReportBuilder.buildMarkdownReport(
            appVersion: appVersion,
            appBuild: appBuild,
            macOSVersion: macOSVersion,
            activeSessions: activeSessions,
            externalVolumes: externalVolumes,
            diskStats: externalDiskStats,
            diskLinks: externalDiskLinks,
            diskContexts: externalDiskContexts,
            hubReports: hubReports,
            driveLedgers: driveLedgers,
            smartReports: backgroundSmartReportsByDisk,
            assessments: health.assessments,
            customHubAliases: settings.customHubNames,
            customDriveAliases: settings.customDriveNames,
            recentHistory: recentHistory,
            systemLogs: allLogs
        )
        copyToClipboard(report, feedbackID: "full-diagnostic-report")
    }

    func removeDriveLedger(forVolumeKey key: String) {
        historyStore.removeDriveLedger(forVolumeKey: key)
        health.monitor?.metrics.removeDrive(key)
        health.setNeedsRefresh()
        driveLedgers = historyStore.loadDriveLedgers()
    }

    func clearAllDriveLedgers() {
        historyStore.clearDriveLedgers()
        health.monitor?.metrics.removeAll()
        health.setNeedsRefresh()
        driveLedgers = [:]
    }

    func isSleepGuardEnabled(forVolumeKey key: String) -> Bool {
        settings.shouldUnmountOnSleep(volumeKey: key)
    }

    func toggleSleepGuard(forVolumeKey key: String) {
        switch settings.sleepGuardMode {
        case .off:
            settings.sleepGuardMode = .selectedDrives
            if !settings.sleepGuardVolumeKeys.contains(key) {
                settings.sleepGuardVolumeKeys.append(key)
            }
        case .selectedDrives:
            if settings.sleepGuardVolumeKeys.contains(key) {
                settings.sleepGuardVolumeKeys.removeAll { $0 == key }
            } else {
                settings.sleepGuardVolumeKeys.append(key)
            }
        case .allExternal:
            if settings.sleepGuardExcludedVolumeKeys.contains(key) {
                settings.sleepGuardExcludedVolumeKeys.removeAll { $0 == key }
            } else {
                settings.sleepGuardExcludedVolumeKeys.append(key)
            }
        }
    }

    var isNotificationsAvailable: Bool {
        notificationService.isAvailable
    }

    func resolvedSmartCtlPath() -> String? {
        SmartCtlReader.detectExecutablePath(customPath: settings.customSmartCtlPath)
    }

    func shouldShowInlineSmartButton(
        forWholeDisk wholeDiskBSDName: String,
        protocolName: String?,
        link: DiskLinkInfo?
    ) -> Bool {
        if case .report = smartResultsByDisk[wholeDiskBSDName] {
            return true
        }
        if IOKitSmartReader.capability(forWholeDiskBSDName: wholeDiskBSDName) != .none {
            return true
        }
        guard resolvedSmartCtlPath() != nil else { return false }
        return SmartCtlReader.supportsNativeSmart(
            protocolName: link?.protocolName ?? protocolName,
            isUSB4Tunnel: link?.isUSB4Tunnel ?? false
        )
    }

    func copyLogs(for partitionBSDName: String) {
        let entries = logsByDisk[partitionBSDName] ?? []
        guard !entries.isEmpty else { return }
        let formatted = entries
            .map { "\($0.timestamp) [\($0.level)] \($0.process): \($0.message)" }
            .joined(separator: "\n")
        copyToClipboard(formatted, feedbackID: "log-\(partitionBSDName)")
    }

    func browseForSmartCtlPath() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = L10n.text("Select the smartctl executable (from smartmontools)")
        let homebrewBin = URL(fileURLWithPath: "/opt/homebrew/bin", isDirectory: true)
        if FileManager.default.fileExists(atPath: homebrewBin.path) {
            panel.directoryURL = homebrewBin
        }
        if panel.runModal() == .OK, let url = panel.url {
            settings.customSmartCtlPath = url.path
        }
    }

    func refreshNotificationPermissionStatus() {
        Task { [weak self] in
            guard let self else { return }
            self.notificationPermissionStatus = await self.notificationService.currentAuthorizationStatus()
        }
    }

    func requestNotificationPermission() {
        Task { [weak self] in
            guard let self else { return }
            self.notificationPermissionStatus = await self.notificationService.requestAuthorization()
        }
    }

    func openSystemNotificationSettings() {
        notificationService.openSystemNotificationSettings()
    }

    func sendTestNotification() {
        Task { [weak self] in
            guard let self else { return }
            let result = await self.notificationService.sendTestNotification(playSound: self.settings.notifications.playSound)
            self.notificationPermissionStatus = result.status
            if result.delivered {
                self.testNotificationSentFeedback = true
                self.testFeedbackClearTask?.cancel()
                self.testFeedbackClearTask = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(2.0))
                    guard !Task.isCancelled else { return }
                    self?.testNotificationSentFeedback = false
                }
            }
        }
    }

    func addIgnoredVolume(_ identifier: String) {
        let trimmed = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        settings.ignoredVolumeIdentifiers.append(trimmed)
    }

    func removeIgnoredVolume(_ identifier: String) {
        settings.ignoredVolumeIdentifiers.removeAll { $0.caseInsensitiveCompare(identifier) == .orderedSame }
    }

    func removeBaseline(forVolumeKey key: String) {
        historyStore.removeBaseline(forVolumeKey: key)
        volumeBaselines = historyStore.loadBaselines()
        refreshNow()
    }

    func clearAllBaselines() {
        historyStore.clearBaselines()
        historyStore.clearDriveLedgers()
        health.monitor?.metrics.removeAll()
        health.setNeedsRefresh()
        volumeBaselines = [:]
        driveLedgers = [:]
        refreshNow()
    }

    func resetSettingsToDefaults() {
        settings = .defaultValue
    }

    func revealHistoryFile() {
        guard let url = historyStore.storageFileURL else { return }
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            let dir = url.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            NSWorkspace.shared.open(dir)
        }
    }

    func exportHistoryJSON() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "MountWatch-history.json"
        panel.canCreateDirectories = true

        guard panel.runModal() == .OK, let destination = panel.url else { return }

        if let sourceURL = historyStore.storageFileURL,
           let rawData = try? Data(contentsOf: sourceURL) {
            try? rawData.write(to: destination, options: .atomic)
            return
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(recentHistory) {
            try? data.write(to: destination, options: .atomic)
        }
    }

    func hubReport(forWholeDisk wholeDiskBSDName: String) -> USBHubReport? {
        let normalized = MountWatchFormatters.extractWholeDiskBSDName(from: wholeDiskBSDName)
        return hubReports.first { $0.attachedWholeDiskBSDNames.contains(normalized) }
    }

    func copyHubReport(_ report: USBHubReport) {
        copyToClipboard(
            report.diagnosticText(alias: customAlias(for: report)),
            feedbackID: "hub-\(report.id)"
        )
    }

    func customAlias(for hub: USBHubReport) -> String? {
        settings.customHubNames[hub.effectiveHardwareKey]
    }

    func displayName(for hub: USBHubReport) -> String {
        settings.resolvedHubName(hardwareKey: hub.effectiveHardwareKey, fallback: hub.displayName)
    }

    func setCustomHubName(_ name: String, forHardwareKey key: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            settings.customHubNames.removeValue(forKey: key)
        } else {
            settings.customHubNames[key] = trimmed
        }
    }

    func removeCustomHubName(forHardwareKey key: String) {
        settings.customHubNames.removeValue(forKey: key)
    }

    func driveAliasKey(for volume: DiskVolumeInfo) -> String {
        CheckHistoryKeys.volumeKey(for: volume, fallbackBSDName: volume.bsdName)
    }

    func customAlias(for volume: DiskVolumeInfo) -> String? {
        settings.customDriveNames[driveAliasKey(for: volume)]
    }

    func displayName(for volume: DiskVolumeInfo) -> String {
        settings.resolvedDriveName(volumeKey: driveAliasKey(for: volume), fallback: volume.displayName)
    }

    func setCustomDriveName(_ name: String, forVolumeKey key: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            settings.customDriveNames.removeValue(forKey: key)
        } else {
            settings.customDriveNames[key] = trimmed
        }
    }

    func removeCustomDriveName(forVolumeKey key: String) {
        settings.customDriveNames.removeValue(forKey: key)
    }

    func clearAllCustomNames() {
        settings.customHubNames.removeAll()
        settings.customDriveNames.removeAll()
    }

    func quit() {
        stop()
        NSApplication.shared.terminate(nil)
    }

    @discardableResult
    private func performTick() async -> TimeInterval {
        if isTickInFlight {
            pendingRefresh = true
            return settings.idlePollIntervalSeconds
        }

        isTickInFlight = true
        defer { isTickInFlight = false }

        var lastInterval: TimeInterval = settings.idlePollIntervalSeconds
        repeat {
            pendingRefresh = false
            let coordinator = self.coordinator
            let queue = self.coordinatorQueue
            let healthMonitor = health.monitor
            let jobRegistry = health.jobRegistry
            let realTick = await withCheckedContinuation { continuation in
                queue.async {
                    let tick = coordinator.tick()
                    healthMonitor?.record(tick, busyDrives: jobRegistry.busyDrives)
                    continuation.resume(returning: tick)
                }
            }

            externalVolumes = realTick.externalVolumes
            externalDiskStats = realTick.externalDiskStats
            externalDiskLinks = realTick.externalDiskLinks
            externalDiskActivity = realTick.externalDiskActivity
            externalDiskContexts = realTick.externalDiskContexts
            volumeBaselines = realTick.volumeBaselines
            driveLedgers = realTick.driveLedgers
            hubReports = realTick.hubReports
            physicalDiskBySynthesizedDisk = realTick.physicalDiskBySynthesizedDisk
            sleepGuardState.updateSnapshot(
                externalVolumes: realTick.externalVolumes,
                settings: settings,
                physicalDiskMap: realTick.physicalDiskBySynthesizedDisk
            )

            if !realTick.discoveredUSB3DriveKeys.isEmpty {
                let existing = Set(settings.knownUSB3DriveKeys)
                let newKeys = realTick.discoveredUSB3DriveKeys.subtracting(existing)
                if !newKeys.isEmpty {
                    settings.knownUSB3DriveKeys.append(contentsOf: newKeys.sorted())
                }
            }

            if !realTick.recentHistory.isEmpty {
                let realIDs = Set(recentHistory.map(\.id))
                let newReal = realTick.recentHistory.filter { !realIDs.contains($0.id) }
                if !newReal.isEmpty {
                    recentHistory.insert(contentsOf: newReal, at: 0)
                    if recentHistory.count > settings.historyRetentionLimit {
                        recentHistory.removeLast(recentHistory.count - settings.historyRetentionLimit)
                    }
                }
            }

            for event in realTick.events {
                notificationService.handle(event, preferences: settings.notifications)
                sendRemoteAlert(for: event)
                if settings.autoOpenFinderOnMount,
                   case .completed(let record) = event,
                   case .mounted(let url) = record.outcome {
                    openInFinder(url)
                }
            }

            activeSessions = realTick.activeSessions
            isSleepPrevented = realTick.isSleepPrevented
            lastInterval = realTick.recommendedPollInterval
        } while pendingRefresh && !Task.isCancelled

        maybeScheduleBackgroundSmartPolls()
        maybeScheduleAutoUpdateCheck()
        updateHealth()
        return lastInterval
    }

    func showDriveHealth() {
        requestedSettingsPane = "driveHealth"
        onOpenSettingsRequested?("driveHealth")
    }

    private func updateHealth() {
        if case .report(let report) = internalSystemSmartResult {
            lastInternalSmartReport = report
        }
        health.update(.init(
            volumes: externalVolumes,
            physicalDiskMap: physicalDiskBySynthesizedDisk,
            ledgers: driveLedgers,
            smartReports: backgroundSmartReportsByDisk,
            internalSmartReport: lastInternalSmartReport,
            hubReports: hubReports,
            settings: settings
        ))
    }

    /// Problems found over time are sent by `health`; these need attention right away.
    private func sendRemoteAlert(for event: CheckEvent) {
        guard case .completed(let record) = event else { return }
        switch record.outcome {
        case .failedToMount:
            health.sendRemoteAlert(
                title: L10n.text("\(record.volumeName) did not mount"),
                body: L10n.text("The \(record.filesystem) check finished, but the volume has not mounted."),
                isCritical: true,
                settings: settings
            )
        case .unexpectedDisconnect, .interrupted:
            health.sendRemoteAlert(
                title: L10n.text("\(record.volumeName) disconnected"),
                body: L10n.text("The drive disappeared without being ejected."),
                isCritical: false,
                settings: settings
            )
        case .mounted:
            break
        }
    }

    /// Our own file checks keep files open, which would block unmounting.
    private func stopHealthJobs(onWholeDisks disks: Set<String>) async {
        let registry = health.jobRegistry
        await Task.detached(priority: .userInitiated) {
            registry.cancelAndWait(wholeDisks: disks, timeout: 10)
        }.value
    }

    private func maybeScheduleAutoUpdateCheck() {
        guard settings.checkForUpdatesAutomatically,
              !isCheckingForUpdates,
              autoUpdateTask == nil else {
            return
        }
        let now = Date()
        if let last = lastAutoUpdateCheckAt, now.timeIntervalSince(last) < 86_400 {
            return
        }
        let currentVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? MountWatchVersion.fallback
        autoUpdateTask = Task { [weak self] in
            defer { self?.autoUpdateTask = nil }
            let result = await ReleaseUpdateChecker.checkLatestRelease(currentVersion: currentVersion)
            guard !Task.isCancelled, let self else { return }
            self.lastAutoUpdateCheckAt = Date()
            UserDefaults.standard.set(self.lastAutoUpdateCheckAt, forKey: DefaultsKey.lastAutoUpdateCheckAt)
            if case .updateAvailable = result {
                self.updateCheckResult = result
            }
        }
    }

    private func maybeScheduleBackgroundSmartPolls() {
        let activeWholeDisks = Set(externalVolumes.filter { !$0.isVirtualDiskImage }.map(\.wholeDiskBSDName))
        lastSmartPollByDisk = lastSmartPollByDisk.filter { activeWholeDisks.contains($0.key) || $0.key.hasPrefix("internal-") }
        backgroundSmartReportsByDisk = backgroundSmartReportsByDisk.filter { activeWholeDisks.contains($0.key) }

        guard settings.enableBackgroundSmartMonitoring,
              backgroundSmartTask == nil
        else {
            return
        }

        let checkingWholeDisks = Set(activeSessions.map {
            MountWatchFormatters.extractWholeDiskBSDName(from: $0.partitionBSDName)
        })
        let pollInterval = TimeInterval(settings.smartPollIntervalMinutes * 60)
        let now = Date()

        var seenDisks = Set<String>()
        var dueDisks: [String] = []
        for vol in externalVolumes where !vol.isVirtualDiskImage {
            let whole = vol.wholeDiskBSDName
            guard seenDisks.insert(whole).inserted else { continue }
            guard !checkingWholeDisks.contains(whole) else { continue }
            if let lastPoll = lastSmartPollByDisk[whole], now.timeIntervalSince(lastPoll) < pollInterval {
                continue
            }

            let link = externalDiskLinks[whole]
            let iokitCapable = IOKitSmartReader.capability(forWholeDiskBSDName: whole) != .none
            let smartctlCapable = vol.isMounted && resolvedSmartCtlPath() != nil && SmartCtlReader.supportsNativeSmart(
                protocolName: link?.protocolName ?? vol.protocolName,
                isUSB4Tunnel: link?.isUSB4Tunnel ?? false
            )
            if iokitCapable || smartctlCapable {
                dueDisks.append(whole)
            }
        }

        let internalDiskToPoll: String?
        if settings.monitorInternalSystemSSDInBackground,
           let internalDisk = IOKitSmartReader.detectInternalSystemDiskBSDName() {
            let internalKey = "internal-\(internalDisk)"
            if let lastInternal = lastSmartPollByDisk[internalKey], now.timeIntervalSince(lastInternal) < pollInterval {
                internalDiskToPoll = nil
            } else {
                internalDiskToPoll = internalDisk
            }
        } else {
            internalDiskToPoll = nil
        }

        guard !dueDisks.isEmpty || internalDiskToPoll != nil else { return }
        let customPath = settings.customSmartCtlPath
        let reader = smartReader

        backgroundSmartTask = Task { [weak self] in
            defer {
                self?.backgroundSmartTask = nil
            }
            for disk in dueDisks {
                if Task.isCancelled { return }
                let result = await reader.readSmartHealth(forWholeDiskBSDName: disk, customPath: customPath)
                guard !Task.isCancelled, let self else { return }
                if case .report(let report) = result {
                    self.recordSmartReportAndEvaluateAlerts(report, forWholeDisk: disk)
                } else {
                    self.lastSmartPollByDisk[disk] = Date()
                }
            }
            if let internalDisk = internalDiskToPoll, !Task.isCancelled {
                let result = await reader.readSmartHealth(forWholeDiskBSDName: internalDisk, customPath: customPath)
                guard !Task.isCancelled, let self else { return }
                self.lastSmartPollByDisk["internal-\(internalDisk)"] = Date()
                self.internalSystemSmartResult = result
                if case .report(let report) = result {
                    let key = "internal-\(internalDisk)"
                    let prevLedger = self.driveLedgers[key]
                    self.historyStore.recordSmartReport(
                        volumeKey: key,
                        volumeName: report.modelName ?? L10n.text("Internal Mac SSD"),
                        report: report,
                        at: Date()
                    )
                    self.driveLedgers = self.historyStore.loadDriveLedgers()
                    self.health.monitor?.metrics.recordSmart(report, drive: key)
                    self.health.setNeedsRefresh()
                    let alerts = SmartAlertEvaluator.evaluate(
                        report: report,
                        previousLedger: prevLedger,
                        isRotational: false,
                        nvmeTempThresholdC: self.settings.smartTempWarningCelsiusNVMe,
                        hddTempThresholdC: self.settings.smartTempWarningCelsiusHDD
                    )
                    for alert in alerts {
                        let cooldownKey = "\(key)-\(alert.kind.rawValue)"
                        if let lastAlert = self.smartAlertCooldowns[cooldownKey],
                           Date().timeIntervalSince(lastAlert) < 6 * 3600 {
                            continue
                        }
                        self.smartAlertCooldowns[cooldownKey] = Date()
                        self.notificationService.notifySmartAlert(
                            volumeName: report.modelName ?? L10n.text("Internal Mac SSD"),
                            wholeDiskBSDName: internalDisk,
                            alert: alert,
                            preferences: self.settings.notifications
                        )
                    }
                }
            }
        }
    }

    private func scheduleSleepGuardWakeRecovery(delaySeconds: TimeInterval) {
        wakeRemountTask?.cancel()
        let attemptDelays: [TimeInterval] = delaySeconds < 1.0
            ? [delaySeconds, 1.5, 3.0]
            : [delaySeconds, 2.0, 3.5, 5.0]

        wakeRemountTask = Task { [weak self] in
            for wait in attemptDelays {
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled, let self else { return }

                let failedNames = self.sleepGuardState.consumeFailedNames()
                if !failedNames.isEmpty {
                    self.notificationService.notifySleepGuardFailure(
                        failedNames: failedNames,
                        preferences: self.settings.notifications
                    )
                }

                let pending = self.sleepGuardState.pendingWakeKeys()
                guard !pending.isEmpty else {
                    return
                }
                guard self.settings.sleepGuardAutoRemountOnWake else {
                    self.sleepGuardState.clearPendingWakeKeys()
                    return
                }

                _ = await self.performTick()
                guard !Task.isCancelled else { return }

                let alreadyMounted = SleepGuardPlanner.alreadyMountedKeys(
                    from: pending,
                    in: self.externalVolumes
                )
                if !alreadyMounted.isEmpty {
                    self.sleepGuardState.resolveWakeKeys(alreadyMounted)
                }

                let remaining = self.sleepGuardState.pendingWakeKeys()
                if remaining.isEmpty {
                    return
                }

                let liveProcesses = await Task.detached(priority: .userInitiated) {
                    SystemProcessScanner().scanFsckProcesses(psTimeoutSeconds: 2.0)
                }.value
                guard !Task.isCancelled else { return }

                let toRemount = SleepGuardPlanner.planWakeRemounts(
                    previouslyUnmountedKeys: remaining,
                    currentExternalVolumes: self.externalVolumes,
                    activeProcesses: liveProcesses,
                    physicalDiskMap: self.physicalDiskBySynthesizedDisk
                )
                for volume in toRemount {
                    MountWatchLog.actions.info("Sleep-Guard auto-remounting \(volume.displayName, privacy: .public) (/dev/\(volume.bsdName, privacy: .public))")
                    self.mount(volume)
                    let key = CheckHistoryKeys.volumeKey(for: volume, fallbackBSDName: volume.bsdName)
                    self.sleepGuardState.resolveWakeKeys([key])
                }

                if self.sleepGuardState.pendingWakeKeys().isEmpty {
                    return
                }
            }

            if !Task.isCancelled {
                self?.sleepGuardState.clearPendingWakeKeys()
            }
        }
    }

    private static func loadSettings() -> MountWatchSettings {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: DefaultsKey.settingsV1) {
            do {
                let decoded = try JSONDecoder().decode(MountWatchSettings.self, from: data)
                return decoded.sanitized()
            } catch {
                MountWatchLog.persistence.error("Failed decoding saved settings; falling back to defaults: \(error.localizedDescription, privacy: .public)")
            }
        }

        // Migrate legacy v0.1/v0.2 toggles if present.
        var migrated = MountWatchSettings.defaultValue
        if defaults.object(forKey: DefaultsKey.preventSleep) != nil {
            migrated.preventSleepWhileChecking = defaults.bool(forKey: DefaultsKey.preventSleep)
        }
        if defaults.object(forKey: DefaultsKey.notifications) != nil {
            migrated.notifications.enabled = defaults.bool(forKey: DefaultsKey.notifications)
        }
        if defaults.object(forKey: DefaultsKey.showSpeedInMenuBar) != nil {
            migrated.menuBarReadoutMode = defaults.bool(forKey: DefaultsKey.showSpeedInMenuBar) ? .speed : .iconOnly
        }
        saveSettings(migrated)
        return migrated
    }

    private static func saveSettings(_ settings: MountWatchSettings) {
        do {
            let data = try JSONEncoder().encode(settings)
            UserDefaults.standard.set(data, forKey: DefaultsKey.settingsV1)
        } catch {
            MountWatchLog.persistence.error("Failed encoding settings: \(error.localizedDescription, privacy: .public)")
        }
    }
}
