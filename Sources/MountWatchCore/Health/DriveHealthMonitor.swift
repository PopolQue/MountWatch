import Foundation

/// One physical drive and the volumes on it.
public struct MonitoredDrive: Sendable, Equatable, Identifiable {
    /// Key of the main volume. Stable across reconnects, unlike BSD names.
    public let key: String
    public let main: DiskVolumeInfo
    public let volumes: [DiskVolumeInfo]
    public let wholeDiskBSDNames: Set<String>

    public var id: String { key }
    public var mountedVolumes: [DiskVolumeInfo] { volumes.filter { $0.volumePath != nil } }

    /// - Parameter physicalDiskMap: Links APFS container disks to the hardware they live on.
    public static func group(_ volumes: [DiskVolumeInfo], physicalDiskMap: [String: String] = [:]) -> [MonitoredDrive] {
        let relevant = volumes.filter { !$0.isWholeDisk && !$0.isVirtualDiskImage && !$0.isNonMountableContainerOrScheme }
        let grouped = Dictionary(grouping: relevant) { volume in
            let disk = MountWatchFormatters.extractWholeDiskBSDName(from: volume.wholeDiskBSDName)
            return physicalDiskMap[disk] ?? disk
        }
        return grouped.compactMap { physicalDisk, members in
            // Fixed order rather than "whichever is mounted", so the drive keeps its key and history.
            let sorted = members.sorted { $0.bsdName.localizedStandardCompare($1.bsdName) == .orderedAscending }
            guard let main = sorted.first else { return nil }
            let disks = sorted.map { MountWatchFormatters.extractWholeDiskBSDName(from: $0.wholeDiskBSDName) }
            return MonitoredDrive(
                key: volumeKey(main), main: main, volumes: sorted,
                wholeDiskBSDNames: Set(disks).union([physicalDisk])
            )
        }
        .sorted { $0.main.bsdName.localizedStandardCompare($1.main.bsdName) == .orderedAscending }
    }

    public static func volumeKey(_ volume: DiskVolumeInfo) -> String {
        CheckHistoryKeys.volumeKey(for: volume, fallbackBSDName: volume.bsdName)
    }
}

/// Feeds the long-term history and turns it into one assessment per drive. Used by the app and the CLI.
public final class DriveHealthMonitor: @unchecked Sendable {
    public struct Context: Sendable {
        public var volumes: [DiskVolumeInfo]
        public var physicalDiskMap: [String: String]
        public var ledgers: [String: DriveReliabilityLedger]
        /// Keyed by whole-disk BSD name.
        public var smartReports: [String: SmartHealthReport]
        public var internalSmartReport: SmartHealthReport?
        public var hubReports: [USBHubReport]
        public var settings: MountWatchSettings

        public init(
            volumes: [DiskVolumeInfo],
            physicalDiskMap: [String: String],
            ledgers: [String: DriveReliabilityLedger],
            smartReports: [String: SmartHealthReport],
            internalSmartReport: SmartHealthReport? = nil,
            hubReports: [USBHubReport],
            settings: MountWatchSettings
        ) {
            self.volumes = volumes
            self.physicalDiskMap = physicalDiskMap
            self.ledgers = ledgers
            self.smartReports = smartReports
            self.internalSmartReport = internalSmartReport
            self.hubReports = hubReports
            self.settings = settings
        }
    }

    private static let usedSpaceInterval: TimeInterval = 3_600
    private static let pruneInterval: TimeInterval = 86_400

    public let metrics: DriveMetricsStore
    private let directory: URL
    private let backupReader = TimeMachineBackupReader()
    private let lock = NSLock()
    private var sampler = LatencySampler()
    private var driveKeyByVolumeKey: [String: String] = [:]
    private var driveKeyByWholeDisk: [String: String] = [:]
    private var lastUsedSpaceAt: [String: Date] = [:]
    private var lastPruneAt = Date.distantPast

    public init?(directory: URL = MountWatchStorage.defaultDirectory) {
        guard let metrics = DriveMetricsStore(fileURL: directory.appendingPathComponent("metrics.sqlite")) else { return nil }
        self.metrics = metrics
        self.directory = directory
    }

    public static func internalDriveKey(_ wholeDisk: String) -> String {
        "internal-\(wholeDisk)"
    }

    /// - Parameter busyDrives: Drives MountWatch itself is loading, whose response times mean nothing right now.
    public func record(_ tick: TickResult, busyDrives: Set<String> = [], now: Date = Date()) {
        lock.withLock {
            let drives = MonitoredDrive.group(tick.externalVolumes, physicalDiskMap: tick.physicalDiskBySynthesizedDisk)
            driveKeyByWholeDisk.removeAll(keepingCapacity: true)
            for drive in drives {
                for disk in drive.wholeDiskBSDNames { driveKeyByWholeDisk[disk] = drive.key }
                for volume in drive.volumes { driveKeyByVolumeKey[MonitoredDrive.volumeKey(volume)] = drive.key }
            }
            sampler.forget(drivesExcept: Set(drives.map(\.key)).subtracting(busyDrives))

            for drive in drives {
                let disk = drive.main.wholeDiskBSDName
                if !busyDrives.contains(drive.key), let stats = tick.externalDiskStats[disk] {
                    for sample in sampler.ingest(stats, drive: drive.key) {
                        metrics.record(sample.metric, sample.milliseconds, weight: sample.operations, drive: drive.key, at: now)
                    }
                }
                if let activity = tick.externalDiskActivity[disk] {
                    let errors = activity.deltaReadErrors + activity.deltaWriteErrors
                    if errors > 0 {
                        metrics.record(.ioErrors, Double(errors), drive: drive.key, at: now)
                    }
                }
                if let used = drive.main.volumeUsedBytes, !busyDrives.contains(drive.key),
                   now.timeIntervalSince(lastUsedSpaceAt[drive.key] ?? .distantPast) >= Self.usedSpaceInterval {
                    lastUsedSpaceAt[drive.key] = now
                    metrics.record(.usedBytes, Double(used), drive: drive.key, at: now)
                }
            }

            // Pulling one drive disconnects all its volumes; that is still one disconnect.
            var disconnected = Set<String>()
            for case .completed(let record) in tick.events {
                guard record.outcome == .unexpectedDisconnect || record.outcome == .interrupted,
                      let volumeKey = record.volumeKey else { continue }
                disconnected.insert(driveKeyByVolumeKey[volumeKey] ?? volumeKey)
            }
            for key in disconnected {
                metrics.record(.disconnects, 1, drive: key, at: now)
            }

            if now.timeIntervalSince(lastPruneAt) >= Self.pruneInterval {
                lastPruneAt = now
                metrics.prune(now: now)
            }
        }
    }

    /// For an external drive; ignored until the drive has been seen by `record(_:)`.
    public func recordSmart(_ report: SmartHealthReport, wholeDisk: String, at date: Date = Date()) {
        guard let key = lock.withLock({ driveKeyByWholeDisk[wholeDisk] }) else { return }
        metrics.recordSmart(report, drive: key, at: date)
    }

    /// Reads databases and may run `tmutil`, so call it off the main thread.
    public func assess(_ context: Context, now: Date = Date()) -> [DriveAssessment] {
        let settings = context.settings
        func limit(_ report: SmartHealthReport?, _ disk: String) -> Int {
            guard let report else { return settings.smartTempWarningCelsiusNVMe }
            return AppHealthSummary.temperatureLimit(
                for: report, disk: disk, hubReports: context.hubReports,
                nvme: settings.smartTempWarningCelsiusNVMe, hdd: settings.smartTempWarningCelsiusHDD
            )
        }

        var result = MonitoredDrive.group(context.volumes, physicalDiskMap: context.physicalDiskMap).map { drive in
            let smart = drive.wholeDiskBSDNames.sorted().lazy.compactMap { context.smartReports[$0] }.first
            // Older entries may be filed under any volume of the drive.
            let ledger = drive.volumes.lazy.compactMap { context.ledgers[MonitoredDrive.volumeKey($0)] }.first
            var input = DriveHealthAssessor.Input(
                driveKey: drive.key,
                name: settings.resolvedDriveName(volumeKey: drive.key, fallback: drive.main.displayName),
                ledger: ledger,
                smart: smart,
                temperatureLimitCelsius: limit(smart, drive.main.wholeDiskBSDName),
                capacityBytes: drive.main.volumeTotalBytes,
                integrity: integritySummary(drive)
            )
            let assessment = DriveHealthAssessor.assess(input, metrics: metrics, now: now)
            guard !assessment.verdict.findings.isEmpty, let path = drive.mountedVolumes.first?.volumePath else { return assessment }
            input.backup = backupReader.status(forVolumeAt: path, now: now)
            return DriveHealthAssessor.assess(input, metrics: metrics, now: now)
        }

        if let report = context.internalSmartReport {
            let key = Self.internalDriveKey(report.wholeDiskBSDName)
            result.append(DriveHealthAssessor.assess(
                .init(
                    driveKey: key, name: report.modelName ?? L10n.text("Internal Mac SSD"), ledger: context.ledgers[key], smart: report,
                    temperatureLimitCelsius: settings.smartTempWarningCelsiusNVMe, capacityBytes: nil, integrity: nil
                ),
                metrics: metrics, now: now
            ))
        }
        return result
    }

    // MARK: - File integrity

    public func manifest(for volume: DiskVolumeInfo) -> IntegrityManifest? {
        IntegrityManifest(volumeKey: MonitoredDrive.volumeKey(volume), directory: directory)
    }

    private func existingManifests(_ drive: MonitoredDrive) -> [(volume: DiskVolumeInfo, manifest: IntegrityManifest)] {
        drive.volumes.compactMap { volume in
            guard IntegrityManifest.exists(volumeKey: MonitoredDrive.volumeKey(volume), directory: directory) else { return nil }
            return manifest(for: volume).map { (volume, $0) }
        }
    }

    /// Combined over all volumes; the date is that of the least recently checked one.
    public func integritySummary(_ drive: MonitoredDrive) -> IntegritySummary? {
        let summaries = existingManifests(drive).map { $0.manifest.summary() }
        guard !summaries.isEmpty else { return nil }
        let dates = summaries.compactMap(\.lastCompletedAt)
        return IntegritySummary(
            trackedFiles: summaries.reduce(0) { $0 + $1.trackedFiles },
            lastCompletedAt: dates.count == summaries.count ? dates.min() : nil,
            issueCounts: summaries.reduce(into: [:]) { $0.merge($1.issueCounts, uniquingKeysWith: +) }
        )
    }

    public func integrityIssues(_ drive: MonitoredDrive) -> [(file: URL, issue: IntegrityIssue)] {
        existingManifests(drive).flatMap { volume, manifest in
            manifest.issues().compactMap { issue in
                volume.volumePath.map { ($0.appendingPathComponent(issue.path), issue) }
            }
        }
    }

    public func acceptIntegrityIssues(_ drive: MonitoredDrive) {
        existingManifests(drive).forEach { $0.manifest.acceptIssues() }
    }

    public func deleteChecksums(_ drive: MonitoredDrive) {
        drive.volumes.forEach { IntegrityManifest.delete(volumeKey: MonitoredDrive.volumeKey($0), directory: directory) }
    }
}

/// Remembers which problems were already reported, so each is announced once and not on every launch or flicker.
public struct FindingAlertTracker: Codable, Sendable, Equatable {
    struct Entry: Codable, Sendable, Equatable {
        var level: DriveVerdictLevel
        var lastSeen: Date
    }

    static let quietPeriod: TimeInterval = 86_400
    private var entries: [String: Entry] = [:]

    public init() {}

    /// Returns findings that are new, worse than before, or back after a day without them.
    public mutating func newFindings(_ findings: [DriveFinding], drive: String, now: Date = Date()) -> [DriveFinding] {
        entries = entries.filter { now.timeIntervalSince($0.value.lastSeen) < Self.quietPeriod }
        return findings.filter { finding in
            let key = "\(drive)|\(finding.kind.rawValue)"
            let previous = entries[key]
            entries[key] = Entry(level: max(finding.level, previous?.level ?? .unknown), lastSeen: now)
            return previous.map { finding.level > $0.level } ?? true
        }
    }
}

/// A running file check or drive test. Ejecting or sleeping cancels it, because open files block unmounting.
public final class DriveJob: @unchecked Sendable {
    public let driveKey: String
    fileprivate let wholeDisks: Set<String>
    private let condition = NSCondition()
    private var cancelled = false
    private var finished = false

    fileprivate init(driveKey: String, wholeDisks: Set<String>) {
        self.driveKey = driveKey
        self.wholeDisks = wholeDisks
    }

    public var isCancelled: Bool { condition.withLock { cancelled } }

    public func cancel() {
        condition.withLock { cancelled = true }
    }

    fileprivate func finish() {
        condition.withLock {
            finished = true
            condition.broadcast()
        }
    }

    fileprivate func wait(until deadline: Date) {
        condition.withLock {
            while !finished, condition.wait(until: deadline) {}
        }
    }
}

public final class DriveJobRegistry: @unchecked Sendable {
    private let lock = NSLock()
    private var jobs: [String: DriveJob] = [:]

    public init() {}

    public var busyDrives: Set<String> { lock.withLock { Set(jobs.keys) } }

    /// Returns nil if the drive already has a job.
    public func begin(_ drive: MonitoredDrive) -> DriveJob? {
        lock.withLock {
            guard jobs[drive.key] == nil else { return nil }
            let job = DriveJob(driveKey: drive.key, wholeDisks: drive.wholeDiskBSDNames)
            jobs[drive.key] = job
            return job
        }
    }

    public func finish(_ job: DriveJob) {
        lock.withLock { jobs[job.driveKey] = nil }
        job.finish()
    }

    public func cancel(driveKey: String) {
        lock.withLock { jobs[driveKey] }?.cancel()
    }

    /// Stops jobs on these disks (or all, if nil) and waits for them to close their files.
    public func cancelAndWait(wholeDisks: Set<String>?, timeout: TimeInterval) {
        let affected = lock.withLock {
            jobs.values.filter { job in wholeDisks.map { !$0.isDisjoint(with: job.wholeDisks) } ?? true }
        }
        affected.forEach { $0.cancel() }
        let deadline = Date().addingTimeInterval(timeout)
        affected.forEach { $0.wait(until: deadline) }
    }
}
