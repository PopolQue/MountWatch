import AppKit
import Foundation
import MountWatchCore
import Observation
import UniformTypeIdentifiers

@MainActor
@Observable
final class MountWatchStore {
    static let shared = MountWatchStore()

    private enum DefaultsKey {
        static let settingsV1 = "MountWatch.settings.v1"
        static let preventSleep = "MountWatch.preventSleepWhileChecking"
        static let notifications = "MountWatch.notificationsEnabled"
        static let showSpeedInMenuBar = "MountWatch.showSpeedInMenuBar"
    }

    var activeSessions: [ActiveCheckSession] = []
    var externalVolumes: [DiskVolumeInfo] = []
    var externalDiskStats: [String: IOBlockStorageStats] = [:]
    var externalDiskLinks: [String: DiskLinkInfo] = [:]
    var volumeBaselines: [String: VolumeCheckBaseline] = [:]
    var hubReports: [USBHubReport] = []
    var recentHistory: [CompletedCheckRecord] = []
    var isSleepPrevented: Bool = false
    var isSimulationActive: Bool = false
    var simulatedScenario: SimulationScenario = .healthyExFAT
    var revealDemoSectionInSettings: Bool = false

    var logsByDisk: [String: [SystemLogEntry]] = [:]
    var loadingLogsForDisk: Set<String> = []
    var ejectingVolumeIDs: Set<String> = []
    var ejectBlockersByVolume: [String: (message: String, blockers: [EjectBlocker], isUnmountOnly: Bool)] = [:]
    var mountingVolumeIDs: Set<String> = []
    var mountingReadOnlyIDs: Set<String> = []
    var readOnlyMountMessageByVolume: [String: String] = [:]
    var smartResultsByDisk: [String: SmartCtlResult] = [:]
    var loadingSmartForDisk: Set<String> = []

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

    private let diskMonitor = DiskArbitrationMonitor()
    private let sleepPreventer = SystemSleepPreventer()
    private let historyStore = FileCheckHistoryStore()
    private let logReader = SystemLogReader()
    private let smartReader = SmartCtlReader()
    private let diskActions = DiskActionService()
    private let coordinator: CheckCoordinator
    private let simulator = CheckSimulator()
    private let notificationService = NotificationService()
    private let loginItemService = LoginItemService()

    private var loopTask: Task<Void, Never>?
    private var sleepTask: Task<Void, Never>?
    private var copiedClearTask: Task<Void, Never>?
    private var unmountObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var testFeedbackClearTask: Task<Void, Never>?

    init() {
        let initialSettings = Self.loadSettings()
        self.settings = initialSettings

        self.coordinator = CheckCoordinator(
            processScanner: SystemProcessScanner(),
            diskCatalog: diskMonitor,
            statsReader: IOKitDiskStatsReader(),
            sleepPreventer: sleepPreventer,
            usbLinkReader: IOKitUSBLinkReader(),
            hubReader: IOKitUSBHubReader(),
            historyStore: historyStore
        )
        self.coordinator.applySettings(initialSettings)
        self.historyStore.setMaxRecords(initialSettings.historyRetentionLimit)
        self.recentHistory = historyStore.loadRecords()
        self.volumeBaselines = historyStore.loadBaselines()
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

    var menuBarSymbolName: String {
        if let primary = primarySession {
            switch primary.health.severity {
            case .critical:
                return "externaldrive.badge.exclamationmark"
            case .caution:
                return "externaldrive.badge.timemachine"
            case .ok:
                return "externaldrive.badge.timemachine"
            }
        }
        if !unmountedExternalVolumes.isEmpty {
            return "externaldrive.badge.questionmark"
        }
        return "externaldrive.badge.checkmark"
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
            var label = "MountWatch: checking \(primary.displayVolumeName), \(primary.health.headline)"
            if let text = menuBarText {
                label += ", \(text)"
            }
            return label
        }
        let unmountedCount = unmountedExternalVolumes.count
        if unmountedCount > 0 {
            return "MountWatch: \(unmountedCount) unmounted external \(unmountedCount == 1 ? "volume" : "volumes")"
        }
        let mountedCount = mountedExternalVolumes.count
        return "MountWatch: idle, \(mountedCount) external \(mountedCount == 1 ? "volume" : "volumes") mounted"
    }

    func start() {
        guard loopTask == nil else { return }
        notificationService.configure()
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
            }
        }

        loopTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                let interval = self.performTick()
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
        loopTask?.cancel()
        loopTask = nil
        sleepTask?.cancel()
        sleepTask = nil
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
        _ = performTick()
    }

    func toggleLaunchAtLogin(_ enabled: Bool) {
        let message = loginItemService.setEnabled(enabled)
        launchAtLogin = loginItemService.isEnabled
        loginItemNote = message
    }

    func startSimulation(_ scenario: SimulationScenario) {
        simulatedScenario = scenario
        isSimulationActive = true
        let started = simulator.start(scenario: scenario)
        notificationService.handle(started.event, preferences: settings.notifications)
        _ = performTick()
    }

    func completeSimulation(with outcome: CheckOutcome) {
        guard isSimulationActive else { return }
        if let result = simulator.finish(with: outcome) {
            recentHistory.insert(result.record, at: 0)
            if recentHistory.count > 10 {
                recentHistory.removeLast(recentHistory.count - 10)
            }
            notificationService.handle(result.event, preferences: settings.notifications)
        }
        isSimulationActive = false
        _ = performTick()
    }

    func stopSimulation() {
        simulator.stop()
        isSimulationActive = false
        _ = performTick()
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

    func loadSystemLogs(partitionBSDName: String, wholeDiskBSDName: String, isSimulated: Bool) {
        if isSimulated {
            logsByDisk[partitionBSDName] = CheckSimulator.simulatedLogs(for: simulatedScenario)
            return
        }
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
        coordinator.markExpectedUnmount(bsdName: volume.bsdName, volumePath: volumePath)

        Task { [weak self] in
            guard let self else { return }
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
            let result = await self.diskActions.unmountVolume(bsdName: volume.bsdName, at: volume.volumePath)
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

    func revealBlockerApp(pid: Int32) {
        diskActions.revealProcess(pid: pid)
    }

    func activeFsckBlocking(_ volume: DiskVolumeInfo) -> FsckProcessInfo? {
        MountSafetyGuard.blockingFsckProcess(
            forPartitionBSDName: volume.bsdName,
            wholeDiskBSDName: volume.wholeDiskBSDName,
            activeProcesses: activeSessions.filter { !$0.isSimulated }.map(\.process)
        )
    }

    func mount(_ volume: DiskVolumeInfo) {
        guard !mountingVolumeIDs.contains(volume.bsdName),
              !mountingReadOnlyIDs.contains(volume.bsdName) else {
            return
        }
        if let blocking = activeFsckBlocking(volume) {
            readOnlyMountMessageByVolume[volume.bsdName] =
                "Blocked: \(blocking.executableName) (PID \(blocking.pid)) is active on /dev/\(volume.wholeDiskBSDName). Wait for it to finish before mounting."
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
                activeProcesses: liveProcesses
            ) {
                self.mountingVolumeIDs.remove(volume.bsdName)
                self.readOnlyMountMessageByVolume[volume.bsdName] =
                    "Blocked: \(blocking.executableName) (PID \(blocking.pid)) is active on /dev/\(volume.wholeDiskBSDName). Wait for it to finish before mounting."
                return
            }

            let result = await self.diskActions.mountVolume(bsdName: volume.bsdName, readOnly: false)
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
                "Blocked: \(blocking.executableName) (PID \(blocking.pid)) is active on /dev/\(volume.wholeDiskBSDName). Wait for it to finish before mounting."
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
                activeProcesses: liveProcesses
            ) {
                self.mountingReadOnlyIDs.remove(volume.bsdName)
                self.readOnlyMountMessageByVolume[volume.bsdName] =
                    "Blocked: \(blocking.executableName) (PID \(blocking.pid)) is active on /dev/\(volume.wholeDiskBSDName). Wait for it to finish before mounting."
                return
            }

            let result = await self.diskActions.mountReadOnly(bsdName: volume.bsdName)
            self.mountingReadOnlyIDs.remove(volume.bsdName)
            switch result {
            case .mounted(let message), .failed(let message):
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
        }
    }

    func dismissSmart(forWholeDisk wholeDiskBSDName: String) {
        smartResultsByDisk.removeValue(forKey: wholeDiskBSDName)
    }

    func baseline(for volume: DiskVolumeInfo) -> VolumeCheckBaseline? {
        let key = CheckHistoryKeys.volumeKey(for: volume, fallbackBSDName: volume.bsdName)
        return volumeBaselines[key]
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
        guard resolvedSmartCtlPath() != nil else { return false }
        if case .report = smartResultsByDisk[wholeDiskBSDName] {
            return true
        }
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
        panel.message = "Select the smartctl executable (from smartmontools)"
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
        notificationService.sendTestNotification(playSound: settings.notifications.playSound)
        Task { [weak self] in
            guard let self else { return }
            let status = await self.notificationService.requestAuthorization()
            self.notificationPermissionStatus = status
            if status == .authorized || status == .provisional {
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
        volumeBaselines = [:]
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
    private func performTick() -> TimeInterval {
        let realTick = coordinator.tick()
        externalVolumes = realTick.externalVolumes
        externalDiskStats = realTick.externalDiskStats
        externalDiskLinks = realTick.externalDiskLinks
        volumeBaselines = realTick.volumeBaselines
        hubReports = isSimulationActive
            ? simulator.simulatedHubReports() + realTick.hubReports
            : realTick.hubReports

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
            if settings.autoOpenFinderOnMount,
               case .completed(let record) = event,
               !record.isSimulated,
               case .mounted(let url) = record.outcome {
                openInFinder(url)
            }
        }

        if isSimulationActive, let simStep = simulator.step() {
            for event in simStep.events {
                notificationService.handle(event, preferences: settings.notifications)
            }
            activeSessions = [simStep.session] + realTick.activeSessions
            sleepPreventer.setActive(preventSleepWhileChecking, reason: "MountWatch: simulated check in progress")
            isSleepPrevented = sleepPreventer.isAssertionActive
            return settings.activePollIntervalSeconds
        }

        activeSessions = realTick.activeSessions
        isSleepPrevented = realTick.isSleepPrevented
        return realTick.recommendedPollInterval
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
