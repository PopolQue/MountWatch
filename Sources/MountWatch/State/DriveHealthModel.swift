import Foundation
import IOKit.ps
import MountWatchCore
import Observation

struct RunningDriveJob: Equatable {
    enum Kind: Equatable {
        case fileCheck(isScheduled: Bool)
        case driveTest
    }

    let kind: Kind
    var detail = ""
    /// Unknown for file checks, which do not count files in advance.
    var fraction: Double?
}

/// Verdicts, file checks, drive tests, and remote alerts.
@MainActor
@Observable
final class DriveHealthModel {
    private static let refreshInterval: TimeInterval = 60
    private static let scheduleInterval: TimeInterval = 600
    private static let retryInterval: TimeInterval = 86_400
    private static let resumeWindow: TimeInterval = 7 * 86_400
    private static let trackerKey = "MountWatch.reportedFindings.v1"

    private(set) var assessments: [DriveAssessment] = []
    private(set) var drives: [MonitoredDrive] = []
    private(set) var jobs: [String: RunningDriveJob] = [:]
    /// Outcome of the last job per drive, until the next one starts.
    private(set) var jobMessages: [String: String] = [:]
    private(set) var remoteAlertStatus: String?
    private(set) var isSendingTestAlert = false

    /// New problems that no other notification covers.
    var onNewFindings: ((_ driveName: String, _ findings: [DriveFinding]) -> Void)?

    let monitor = DriveHealthMonitor()
    let jobRegistry = DriveJobRegistry()

    private let sender = RemoteAlertSender()
    private var context: DriveHealthMonitor.Context?
    private var refreshTask: Task<Void, Never>?
    private var needsRefresh = true
    private var lastRefreshAt = Date.distantPast
    private var lastScheduleAt = Date.distantPast
    private var lastAttemptAt: [String: Date] = [:]
    private var activities: [String: any NSObjectProtocol] = [:]
    private var alertAddress: String?
    private var tracker: FindingAlertTracker

    init() {
        tracker = UserDefaults.standard.data(forKey: Self.trackerKey)
            .flatMap { try? JSONDecoder().decode(FindingAlertTracker.self, from: $0) } ?? FindingAlertTracker()
    }

    func assessment(for volume: DiskVolumeInfo) -> DriveAssessment? {
        guard let drive = drive(for: volume) else { return nil }
        return assessments.first { $0.driveKey == drive.key }
    }

    func drive(for volume: DiskVolumeInfo) -> MonitoredDrive? {
        drives.first { drive in drive.volumes.contains { $0.bsdName == volume.bsdName } }
    }

    // MARK: - Updating

    func update(_ context: DriveHealthMonitor.Context) {
        self.context = context
        let current = MonitoredDrive.group(context.volumes, physicalDiskMap: context.physicalDiskMap)
        if current.map(\.key) != drives.map(\.key) {
            needsRefresh = true
        }
        if current != drives {
            drives = current
        }
        if needsRefresh || Date().timeIntervalSince(lastRefreshAt) >= Self.refreshInterval {
            refresh()
        }
        startScheduledCheckIfDue(context.settings)
    }

    func setNeedsRefresh() {
        needsRefresh = true
    }

    private func refresh() {
        guard refreshTask == nil, let monitor, let context else { return }
        needsRefresh = false
        lastRefreshAt = Date()
        refreshTask = Task { [weak self] in
            let result = await Task.detached(priority: .utility) { monitor.assess(context) }.value
            guard let self else { return }
            self.refreshTask = nil
            if result != self.assessments {
                self.assessments = result
            }
            self.reportNewFindings(context.settings)
        }
    }

    private func reportNewFindings(_ settings: MountWatchSettings) {
        let previous = tracker
        for assessment in assessments {
            let findings = tracker.newFindings(assessment.verdict.findings, drive: assessment.driveKey)
            guard let worst = findings.map(\.level).max() else { continue }
            onNewFindings?(assessment.name, findings)
            let body = findings.map(\.text) + [assessment.verdict.backupNote].compactMap { $0 }
            sendRemoteAlert(
                title: "\(assessment.name): \(assessment.verdict.level.label)",
                body: body.joined(separator: "\n"),
                isCritical: worst == .replaceSoon,
                settings: settings
            )
        }
        if tracker != previous, let data = try? JSONEncoder().encode(tracker) {
            UserDefaults.standard.set(data, forKey: Self.trackerKey)
        }
    }

    // MARK: - File checks

    func checkFiles(_ drive: MonitoredDrive) {
        startFileCheck(drive, isScheduled: false, window: Self.resumeWindow)
    }

    private func startScheduledCheckIfDue(_ settings: MountWatchSettings) {
        let now = Date()
        guard !settings.integrityCheckDriveKeys.isEmpty, jobs.isEmpty,
              now.timeIntervalSince(lastScheduleAt) >= Self.scheduleInterval, !Self.isOnBattery else { return }
        lastScheduleAt = now
        let interval = TimeInterval(settings.integrityCheckIntervalDays) * 86_400
        let due = drives.first { drive in
            guard settings.integrityCheckDriveKeys.contains(drive.key), !drive.mountedVolumes.isEmpty,
                  now.timeIntervalSince(lastAttemptAt[drive.key] ?? .distantPast) >= Self.retryInterval,
                  let assessment = assessments.first(where: { $0.driveKey == drive.key }) else { return false }
            return now.timeIntervalSince(assessment.integrity?.lastCompletedAt ?? .distantPast) >= interval
        }
        if let due {
            startFileCheck(due, isScheduled: true, window: interval)
        }
    }

    private func startFileCheck(_ drive: MonitoredDrive, isScheduled: Bool, window: TimeInterval) {
        guard let monitor else { return }
        lastAttemptAt[drive.key] = Date()
        run(drive, kind: .fileCheck(isScheduled: isScheduled)) { job, report in
            var found = 0
            var checked = 0
            var unreadable = 0
            for volume in drive.mountedVolumes {
                guard let root = volume.volumePath, let manifest = monitor.manifest(for: volume) else { continue }
                let result = IntegrityScanner(manifest: manifest).scan(
                    root: root,
                    reverifyBefore: manifest.resumePoint(window: window),
                    lowPriority: isScheduled,
                    isCancelled: { job.isCancelled },
                    progress: { state in
                        report(L10n.text("\(state.filesChecked.formatted()) files · \(MountWatchFormatters.formatBytes(state.bytesRead)) read"), nil)
                    }
                )
                switch result.status {
                case .completed:
                    found += result.issues.count
                    checked += result.added + result.updated + result.verified + result.recentlyVerified
                    unreadable += result.skipped
                case .cancelled:
                    return L10n.text("Stopped. The next check continues from here.")
                case .volumeUnavailable:
                    return L10n.text("The drive disappeared. The next check continues from here.")
                case .accessDenied:
                    return L10n.text("macOS denied access. Allow MountWatch in System Settings → Privacy & Security → Files & Folders.")
                }
            }
            let skipped = unreadable > 0 ? L10n.text(" \(unreadable.formatted()) could not be opened or changed during the check.") : ""
            return L10n.text("\(checked.formatted()) files checked, \(found == 0 ? L10n.text("no problems") : L10n.text("\(found.formatted()) with problems")).\(skipped)")
        }
    }

    func flaggedFiles(_ drive: MonitoredDrive) async -> [(file: URL, issue: IntegrityIssue)] {
        guard let monitor else { return [] }
        return await Task.detached { monitor.integrityIssues(drive) }.value
    }

    func acceptFlaggedFiles(_ drive: MonitoredDrive) {
        changeChecksums { $0.acceptIntegrityIssues(drive) }
    }

    func deleteChecksums(_ drive: MonitoredDrive) {
        guard jobs[drive.key] == nil else { return }
        changeChecksums { $0.deleteChecksums(drive) }
    }

    private func changeChecksums(_ change: @escaping @Sendable (DriveHealthMonitor) -> Void) {
        guard let monitor else { return }
        Task {
            await Task.detached { change(monitor) }.value
            needsRefresh = true
            refresh()
        }
    }

    // MARK: - Drive test

    func testDrive(_ drive: MonitoredDrive, isFullCapacity: Bool) {
        guard let monitor, let root = drive.mountedVolumes.first(where: \.isWritable)?.volumePath else {
            jobMessages[drive.key] = L10n.text("MountWatch can't write to this drive.")
            return
        }
        run(drive, kind: .driveTest) { job, report in
            let result = DriveTester().run(
                root: root,
                bytes: isFullCapacity ? nil : DriveTester.quickTestBytes,
                isCancelled: { job.isCancelled },
                progress: { state in
                    // Writing and reading each take about half the time.
                    let total = (state.phase == .writing ? 0 : 0.5) + state.fraction / 2
                    report(state.phase == .writing ? L10n.text("Writing test data") : L10n.text("Reading it back"), total)
                }
            )
            if result.status == .passed || result.foundProblem {
                monitor.metrics.saveTest(result, drive: drive.key)
            }
            return result.summary
        }
    }

    // MARK: - Jobs

    func cancelJob(_ drive: MonitoredDrive) {
        jobRegistry.cancel(driveKey: drive.key)
    }

    private func run(
        _ drive: MonitoredDrive,
        kind: RunningDriveJob.Kind,
        work: @escaping @Sendable (_ job: DriveJob, _ report: @escaping (String, Double?) -> Void) -> String
    ) {
        guard let job = jobRegistry.begin(drive) else { return }
        jobs[drive.key] = RunningDriveJob(kind: kind)
        jobMessages[drive.key] = nil

        let isBackground = kind == .fileCheck(isScheduled: true)
        // Without this, macOS slows the app down or lets the Mac sleep in the middle of a long test.
        activities[drive.key] = ProcessInfo.processInfo.beginActivity(
            options: isBackground ? .background : .userInitiated,
            reason: "Checking \(drive.main.displayName)"
        )
        let key = drive.key
        let registry = jobRegistry
        DispatchQueue(label: "io.github.popolque.MountWatch.drive-job", qos: isBackground ? .utility : .userInitiated).async {
            var lastReport = Date.distantPast
            let message = work(job) { detail, fraction in
                let now = Date()
                guard now.timeIntervalSince(lastReport) >= 0.25 else { return }
                lastReport = now
                Task { @MainActor [weak self] in
                    self?.jobs[key]?.detail = detail
                    self?.jobs[key]?.fraction = fraction
                }
            }
            registry.finish(job)
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let activity = self.activities.removeValue(forKey: key) {
                    ProcessInfo.processInfo.endActivity(activity)
                }
                self.jobs[key] = nil
                self.jobMessages[key] = message
                self.needsRefresh = true
                self.refresh()
            }
        }
    }

    private static var isOnBattery: Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let source = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else { return false }
        return source as String == kIOPMBatteryPowerKey
    }

    // MARK: - Remote alerts

    var savedAlertAddress: String {
        if let alertAddress { return alertAddress }
        let stored = KeychainStore.readAlertAddress() ?? ""
        alertAddress = stored
        return stored
    }

    /// Returns false if the address is not usable.
    func saveAlertAddress(_ text: String) -> Bool {
        let address = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard address.isEmpty || RemoteAlertRequest.validatedURL(address) != nil else {
            remoteAlertStatus = RemoteAlertError.invalidURL.localizedDescription
            return false
        }
        guard KeychainStore.saveAlertAddress(address) else {
            remoteAlertStatus = L10n.text("The address could not be saved in your keychain.")
            return false
        }
        alertAddress = address
        remoteAlertStatus = address.isEmpty ? L10n.text("Address removed.") : L10n.text("Address saved in your keychain.")
        return true
    }

    func sendRemoteAlert(title: String, body: String, isCritical: Bool, settings: MountWatchSettings) {
        guard settings.remoteAlertsEnabled, !savedAlertAddress.isEmpty else { return }
        deliver(title: title, body: body, isCritical: isCritical, service: settings.remoteAlertService)
    }

    func sendTestAlert(service: RemoteAlertService) {
        guard !isSendingTestAlert else { return }
        isSendingTestAlert = true
        remoteAlertStatus = nil
        deliver(title: L10n.text("MountWatch test"), body: L10n.text("Remote alerts work."), isCritical: false, service: service)
    }

    private func deliver(title: String, body: String, isCritical: Bool, service: RemoteAlertService) {
        let host = Host.current().localizedName ?? "Mac"
        let alert = RemoteAlert(title: title, body: body, isCritical: isCritical, host: host)
        let address = savedAlertAddress
        Task { [weak self, sender] in
            let status: String
            do {
                try await sender.send(alert, service: service, address: address)
                status = L10n.text("Last alert sent \(Date().formatted(date: .abbreviated, time: .shortened)).")
            } catch {
                // The address is a secret, so it is kept out of the log.
                MountWatchLog.notifications.error("Remote alert failed: \(error.localizedDescription, privacy: .private)")
                status = L10n.text("Sending failed: \(error.localizedDescription)")
            }
            self?.remoteAlertStatus = status
            self?.isSendingTestAlert = false
        }
    }
}
