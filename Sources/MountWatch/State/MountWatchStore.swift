import AppKit
import Foundation
import MountWatchCore
import Observation

@MainActor
@Observable
final class MountWatchStore {
    static let shared = MountWatchStore()

    private enum DefaultsKey {
        static let preventSleep = "MountWatch.preventSleepWhileChecking"
        static let notifications = "MountWatch.notificationsEnabled"
        static let showSpeedInMenuBar = "MountWatch.showSpeedInMenuBar"
    }

    var activeSessions: [ActiveCheckSession] = []
    var externalVolumes: [DiskVolumeInfo] = []
    var externalDiskStats: [String: IOBlockStorageStats] = [:]
    var externalDiskLinks: [String: DiskLinkInfo] = [:]
    var volumeBaselines: [String: VolumeCheckBaseline] = [:]
    var recentHistory: [CompletedCheckRecord] = []
    var isSleepPrevented: Bool = false
    var isSimulationActive: Bool = false
    var simulatedScenario: SimulationScenario = .healthyExFAT

    var logsByDisk: [String: [SystemLogEntry]] = [:]
    var loadingLogsForDisk: Set<String> = []
    var ejectingVolumeIDs: Set<String> = []
    var ejectBlockersByVolume: [String: (message: String, blockers: [EjectBlocker])] = [:]
    var mountingReadOnlyIDs: Set<String> = []
    var readOnlyMountMessageByVolume: [String: String] = [:]
    var smartResultsByDisk: [String: SmartCtlResult] = [:]
    var loadingSmartForDisk: Set<String> = []

    var preventSleepWhileChecking: Bool {
        didSet {
            UserDefaults.standard.set(preventSleepWhileChecking, forKey: DefaultsKey.preventSleep)
            coordinator.preventSleepEnabled = preventSleepWhileChecking
            refreshNow()
        }
    }

    var notificationsEnabled: Bool {
        didSet {
            UserDefaults.standard.set(notificationsEnabled, forKey: DefaultsKey.notifications)
        }
    }

    var showSpeedInMenuBar: Bool {
        didSet {
            UserDefaults.standard.set(showSpeedInMenuBar, forKey: DefaultsKey.showSpeedInMenuBar)
        }
    }

    var launchAtLogin: Bool = false
    var loginItemNote: String?
    var copiedFeedbackID: String?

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

    init() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: DefaultsKey.preventSleep) == nil {
            defaults.set(true, forKey: DefaultsKey.preventSleep)
        }
        if defaults.object(forKey: DefaultsKey.notifications) == nil {
            defaults.set(true, forKey: DefaultsKey.notifications)
        }
        if defaults.object(forKey: DefaultsKey.showSpeedInMenuBar) == nil {
            defaults.set(true, forKey: DefaultsKey.showSpeedInMenuBar)
        }

        self.preventSleepWhileChecking = defaults.bool(forKey: DefaultsKey.preventSleep)
        self.notificationsEnabled = defaults.bool(forKey: DefaultsKey.notifications)
        self.showSpeedInMenuBar = defaults.bool(forKey: DefaultsKey.showSpeedInMenuBar)

        self.coordinator = CheckCoordinator(
            processScanner: SystemProcessScanner(),
            diskCatalog: diskMonitor,
            statsReader: IOKitDiskStatsReader(),
            sleepPreventer: sleepPreventer,
            usbLinkReader: IOKitUSBLinkReader(),
            historyStore: historyStore
        )
        self.coordinator.preventSleepEnabled = self.preventSleepWhileChecking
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
        guard showSpeedInMenuBar, let primary = primarySession else {
            return nil
        }
        if primary.readBytesPerSecond > 0 {
            return MountWatchFormatters.formatSpeed(primary.readBytesPerSecond)
        }
        if primary.writeBytesPerSecond > 0 {
            return MountWatchFormatters.formatSpeed(primary.writeBytesPerSecond)
        }
        return MountWatchFormatters.formatElapsed(primary.process.elapsedSeconds)
    }

    func start() {
        guard loopTask == nil else { return }
        notificationService.configure()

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
        notificationService.handle(started.event, enabled: notificationsEnabled)
        _ = performTick()
    }

    func completeSimulation(with outcome: CheckOutcome) {
        guard isSimulationActive else { return }
        if let result = simulator.finish(with: outcome) {
            recentHistory.insert(result.record, at: 0)
            if recentHistory.count > 10 {
                recentHistory.removeLast(recentHistory.count - 10)
            }
            notificationService.handle(result.event, enabled: notificationsEnabled)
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
                wholeDiskBSDName: wholeDiskBSDName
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
        coordinator.markExpectedUnmount(bsdName: volume.bsdName, volumePath: volumePath)

        Task { [weak self] in
            guard let self else { return }
            let result = await self.diskActions.ejectVolume(at: volumePath)
            self.ejectingVolumeIDs.remove(volume.bsdName)
            switch result {
            case .ejected:
                self.refreshNow()
            case .blocked(let message, let blockers):
                self.ejectBlockersByVolume[volume.bsdName] = (message, blockers)
            }
        }
    }

    func dismissEjectBlockers(for bsdName: String) {
        ejectBlockersByVolume.removeValue(forKey: bsdName)
    }

    func revealBlockerApp(pid: Int32) {
        diskActions.revealProcess(pid: pid)
    }

    func mountReadOnly(_ volume: DiskVolumeInfo) {
        guard !mountingReadOnlyIDs.contains(volume.bsdName) else { return }
        mountingReadOnlyIDs.insert(volume.bsdName)
        readOnlyMountMessageByVolume.removeValue(forKey: volume.bsdName)

        Task { [weak self] in
            guard let self else { return }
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
            let result = await self.smartReader.readSmartHealth(forWholeDiskBSDName: wholeDiskBSDName)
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

        if !realTick.recentHistory.isEmpty {
            let realIDs = Set(recentHistory.map(\.id))
            let newReal = realTick.recentHistory.filter { !realIDs.contains($0.id) }
            if !newReal.isEmpty {
                recentHistory.insert(contentsOf: newReal, at: 0)
                if recentHistory.count > 10 {
                    recentHistory.removeLast(recentHistory.count - 10)
                }
            }
        }

        for event in realTick.events {
            notificationService.handle(event, enabled: notificationsEnabled)
        }

        if isSimulationActive, let simStep = simulator.step() {
            for event in simStep.events {
                notificationService.handle(event, enabled: notificationsEnabled)
            }
            activeSessions = [simStep.session] + realTick.activeSessions
            sleepPreventer.setActive(preventSleepWhileChecking, reason: "MountWatch: simulated check in progress")
            isSleepPrevented = sleepPreventer.isAssertionActive
            return 1.0
        }

        activeSessions = realTick.activeSessions
        isSleepPrevented = realTick.isSleepPrevented
        return realTick.recommendedPollInterval
    }
}
