import Foundation

public protocol CheckHistoryStoring: Sendable {
    var storageFileURL: URL? { get }
    func loadRecords() -> [CompletedCheckRecord]
    func loadBaselines() -> [String: VolumeCheckBaseline]
    func baseline(forVolumeKey key: String) -> VolumeCheckBaseline?
    func recordCompletion(_ record: CompletedCheckRecord, includeInlineErrors: Bool)
    func removeBaseline(forVolumeKey key: String)
    func clearBaselines()
    func clearRecords()
    func setMaxRecords(_ limit: Int)
    func loadDriveLedgers() -> [String: DriveReliabilityLedger]
    func recordDriveObservation(
        volumeKey: String,
        volumeName: String,
        filesystem: String?,
        deltaReadErrors: UInt64,
        deltaWriteErrors: UInt64,
        deltaRetries: UInt64,
        linkSpeedLabel: String?,
        at timestamp: Date
    )
    func recordSmartSnapshot(
        volumeKey: String,
        volumeName: String,
        passed: Bool?,
        temperatureCelsius: Int?,
        at timestamp: Date
    )
    func recordSmartReport(
        volumeKey: String,
        volumeName: String,
        report: SmartHealthReport,
        at timestamp: Date
    )
    func removeDriveLedger(forVolumeKey key: String)
    func clearDriveLedgers()
}

public extension CheckHistoryStoring {
    func recordCompletion(_ record: CompletedCheckRecord) {
        recordCompletion(record, includeInlineErrors: true)
    }

    func loadDriveLedgers() -> [String: DriveReliabilityLedger] { [:] }

    func recordDriveObservation(
        volumeKey: String,
        volumeName: String,
        filesystem: String?,
        deltaReadErrors: UInt64,
        deltaWriteErrors: UInt64,
        deltaRetries: UInt64,
        linkSpeedLabel: String?,
        at timestamp: Date
    ) {}

    func recordSmartSnapshot(
        volumeKey: String,
        volumeName: String,
        passed: Bool?,
        temperatureCelsius: Int?,
        at timestamp: Date
    ) {}

    func recordSmartReport(
        volumeKey: String,
        volumeName: String,
        report: SmartHealthReport,
        at timestamp: Date
    ) {}

    func removeDriveLedger(forVolumeKey key: String) {}
    func clearDriveLedgers() {}
}

public enum CheckHistoryKeys {
    public static func volumeKey(for volume: DiskVolumeInfo?, fallbackBSDName: String) -> String {
        if let uuid = volume?.volumeUUID, !uuid.isEmpty {
            return uuid
        }
        if let volume, volume.mediaSizeBytes > 0 {
            return "\(volume.displayName)-\(volume.mediaSizeBytes)"
        }
        return fallbackBSDName
    }

    public static func isEphemeralSystemArtifact(_ record: CompletedCheckRecord) -> Bool {
        record.volumeName == record.bsdName
            && record.durationSeconds < 1.0
            && record.totalBytesRead == 0
            && record.readErrors == 0
            && record.writeErrors == 0
    }

    public static func canCoalesce(existing: CompletedCheckRecord, incoming: CompletedCheckRecord) -> Bool {
        guard existing.volumeName == incoming.volumeName,
              (existing.volumeKey ?? existing.bsdName) == (incoming.volumeKey ?? incoming.bsdName),
              existing.readErrors == 0,
              existing.writeErrors == 0,
              incoming.readErrors == 0,
              incoming.writeErrors == 0,
              abs(incoming.finishedAt.timeIntervalSince(existing.finishedAt)) <= 600 else {
            return false
        }
        switch (existing.outcome, incoming.outcome) {
        case (.mounted, .mounted),
             (.interrupted, .interrupted),
             (.failedToMount, .failedToMount),
             (.unexpectedDisconnect, .unexpectedDisconnect):
            return true
        default:
            return false
        }
    }

    public static func estimateProgress(
        bytesScanned: UInt64,
        elapsedSeconds: TimeInterval,
        readBytesPerSecond: Double,
        baseline: VolumeCheckBaseline
    ) -> EstimatedProgress? {
        guard baseline.lastBytesScanned >= 10_000_000 else {
            return nil
        }

        let fraction = min(0.99, max(0.0, Double(bytesScanned) / Double(baseline.lastBytesScanned)))
        let remaining: TimeInterval?
        if readBytesPerSecond >= 250_000 && bytesScanned < baseline.lastBytesScanned {
            remaining = Double(baseline.lastBytesScanned - bytesScanned) / readBytesPerSecond
        } else if baseline.lastDurationSeconds > elapsedSeconds {
            remaining = baseline.lastDurationSeconds - elapsedSeconds
        } else {
            remaining = nil
        }

        return EstimatedProgress(
            fraction: fraction,
            expectedTotalBytes: baseline.lastBytesScanned,
            estimatedRemainingSeconds: remaining,
            basedOnCheckCount: baseline.checkCount
        )
    }
}

public final class FileCheckHistoryStore: CheckHistoryStoring, @unchecked Sendable {
    private struct Snapshot: Codable {
        var records: [CompletedCheckRecord] = []
        var baselines: [String: VolumeCheckBaseline] = [:]
        var driveLedgers: [String: DriveReliabilityLedger] = [:]

        init(
            records: [CompletedCheckRecord] = [],
            baselines: [String: VolumeCheckBaseline] = [:],
            driveLedgers: [String: DriveReliabilityLedger] = [:]
        ) {
            self.records = records
            self.baselines = baselines
            self.driveLedgers = driveLedgers
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.records = try c.decodeIfPresent([CompletedCheckRecord].self, forKey: .records) ?? []
            self.baselines = try c.decodeIfPresent([String: VolumeCheckBaseline].self, forKey: .baselines) ?? [:]
            self.driveLedgers = try c.decodeIfPresent([String: DriveReliabilityLedger].self, forKey: .driveLedgers) ?? [:]
        }
    }

    private let fileURL: URL
    private let lock = NSLock()
    private var maxRecords: Int

    public init(fileURL: URL? = nil, maxRecords: Int = 50) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let appSupport = FileManager.default.urls(
                for: .applicationSupportDirectory,
                in: .userDomainMask
            ).first ?? URL(fileURLWithPath: NSTemporaryDirectory())
            self.fileURL = appSupport
                .appendingPathComponent("MountWatch", isDirectory: true)
                .appendingPathComponent("history.json")
        }
        self.maxRecords = maxRecords
    }

    public var storageFileURL: URL? {
        fileURL
    }

    public func loadRecords() -> [CompletedCheckRecord] {
        lock.withLock {
            readSnapshot().records.filter { !CheckHistoryKeys.isEphemeralSystemArtifact($0) }
        }
    }

    public func loadBaselines() -> [String: VolumeCheckBaseline] {
        lock.withLock {
            readSnapshot().baselines
        }
    }

    public func baseline(forVolumeKey key: String) -> VolumeCheckBaseline? {
        lock.withLock {
            readSnapshot().baselines[key]
        }
    }

    public func loadDriveLedgers() -> [String: DriveReliabilityLedger] {
        lock.withLock {
            readSnapshot().driveLedgers
        }
    }

    public func recordDriveObservation(
        volumeKey: String,
        volumeName: String,
        filesystem: String?,
        deltaReadErrors: UInt64,
        deltaWriteErrors: UInt64,
        deltaRetries: UInt64,
        linkSpeedLabel: String?,
        at timestamp: Date
    ) {
        lock.withLock {
            var snapshot = readSnapshot()
            let existing = snapshot.driveLedgers[volumeKey]
            var updated = existing ?? DriveReliabilityLedger(
                volumeKey: volumeKey,
                volumeName: volumeName,
                filesystem: filesystem,
                firstSeenAt: timestamp,
                lastSeenAt: timestamp
            )

            var didChange = existing == nil
            if !volumeName.isEmpty, updated.volumeName != volumeName {
                updated.volumeName = volumeName
                didChange = true
            }
            if let filesystem, !filesystem.isEmpty, updated.filesystem != filesystem {
                updated.filesystem = filesystem
                didChange = true
            }
            if deltaReadErrors > 0 {
                updated.cumulativeReadErrors += deltaReadErrors
                updated.lastErrorAt = timestamp
                didChange = true
            }
            if deltaWriteErrors > 0 {
                updated.cumulativeWriteErrors += deltaWriteErrors
                updated.lastErrorAt = timestamp
                didChange = true
            }
            if deltaRetries > 0 {
                updated.cumulativeRetries += deltaRetries
                didChange = true
            }
            if let speedMbps = MountWatchFormatters.parseSpeedMbps(from: linkSpeedLabel),
               speedMbps > (updated.peakLinkSpeedMbps ?? 0) {
                updated.peakLinkSpeedMbps = speedMbps
                updated.peakLinkSpeedLabel = linkSpeedLabel
                didChange = true
            }
            if abs(timestamp.timeIntervalSince(updated.lastSeenAt)) >= 600 {
                updated.lastSeenAt = timestamp
                didChange = true
            }

            guard didChange else { return }
            snapshot.driveLedgers[volumeKey] = updated
            writeSnapshot(snapshot)
        }
    }

    public func recordSmartSnapshot(
        volumeKey: String,
        volumeName: String,
        passed: Bool?,
        temperatureCelsius: Int?,
        at timestamp: Date
    ) {
        lock.withLock {
            var snapshot = readSnapshot()
            var ledger = snapshot.driveLedgers[volumeKey] ?? DriveReliabilityLedger(
                volumeKey: volumeKey,
                volumeName: volumeName,
                firstSeenAt: timestamp,
                lastSeenAt: timestamp
            )
            if !volumeName.isEmpty {
                ledger.volumeName = volumeName
            }
            ledger.lastSeenAt = timestamp
            ledger.lastSmartPassed = passed
            ledger.lastSmartTemperatureC = temperatureCelsius
            if let temperatureCelsius {
                ledger.peakSmartTemperatureC = max(ledger.peakSmartTemperatureC ?? temperatureCelsius, temperatureCelsius)
            }
            ledger.lastSmartCheckedAt = timestamp
            snapshot.driveLedgers[volumeKey] = ledger
            writeSnapshot(snapshot)
        }
    }

    public static let maxSmartSnapshotsPerDrive = 20

    public func recordSmartReport(
        volumeKey: String,
        volumeName: String,
        report: SmartHealthReport,
        at timestamp: Date = Date()
    ) {
        lock.withLock {
            var snapshot = readSnapshot()
            var ledger = snapshot.driveLedgers[volumeKey] ?? DriveReliabilityLedger(
                volumeKey: volumeKey,
                volumeName: volumeName,
                firstSeenAt: timestamp,
                lastSeenAt: timestamp
            )
            if !volumeName.isEmpty {
                ledger.volumeName = volumeName
            }
            ledger.lastSeenAt = max(ledger.lastSeenAt, timestamp)
            ledger.lastSmartPassed = report.passed
            ledger.lastSmartTemperatureC = report.temperatureCelsius
            if let temp = report.temperatureCelsius {
                ledger.peakSmartTemperatureC = max(ledger.peakSmartTemperatureC ?? temp, temp)
            }
            if let wear = report.percentageUsed {
                ledger.lastSmartWearPercent = wear
            }
            if let written = report.dataUnitsWrittenBytes {
                ledger.lastSmartTotalWrittenBytes = written
            }
            let mediaErrs = report.totalMediaOrSectorErrors
            if mediaErrs > 0 || ledger.lastSmartMediaErrors != nil {
                ledger.lastSmartMediaErrors = max(ledger.lastSmartMediaErrors ?? 0, mediaErrs)
            }
            if let crc = report.crcErrorCount {
                ledger.lastSmartCrcErrors = max(ledger.lastSmartCrcErrors ?? 0, crc)
            }
            ledger.lastSmartCheckedAt = timestamp

            let entry = DriveSmartSnapshot(
                recordedAt: timestamp,
                temperatureCelsius: report.temperatureCelsius,
                percentageUsed: report.percentageUsed,
                mediaOrSectorErrors: mediaErrs,
                crcErrors: report.crcErrorCount,
                passed: report.passed
            )

            if let last = ledger.smartSnapshots.last,
               abs(timestamp.timeIntervalSince(last.recordedAt)) < 1800,
               last.temperatureCelsius == entry.temperatureCelsius,
               last.percentageUsed == entry.percentageUsed,
               last.mediaOrSectorErrors == entry.mediaOrSectorErrors,
               last.crcErrors == entry.crcErrors,
               last.passed == entry.passed {
                ledger.smartSnapshots[ledger.smartSnapshots.count - 1] = entry
            } else {
                ledger.smartSnapshots.append(entry)
                if ledger.smartSnapshots.count > Self.maxSmartSnapshotsPerDrive {
                    ledger.smartSnapshots.removeFirst(ledger.smartSnapshots.count - Self.maxSmartSnapshotsPerDrive)
                }
            }

            snapshot.driveLedgers[volumeKey] = ledger
            writeSnapshot(snapshot)
        }
    }

    public func removeDriveLedger(forVolumeKey key: String) {
        lock.withLock {
            var snapshot = readSnapshot()
            snapshot.driveLedgers.removeValue(forKey: key)
            writeSnapshot(snapshot)
        }
    }

    public func clearDriveLedgers() {
        lock.withLock {
            var snapshot = readSnapshot()
            snapshot.driveLedgers.removeAll()
            writeSnapshot(snapshot)
        }
    }

    public func recordCompletion(_ record: CompletedCheckRecord, includeInlineErrors: Bool = true) {
        lock.withLock {
            var snapshot = readSnapshot()
            snapshot.records.removeAll { CheckHistoryKeys.isEphemeralSystemArtifact($0) }
            if let existingIdx = snapshot.records.firstIndex(where: { CheckHistoryKeys.canCoalesce(existing: $0, incoming: record) }) {
                snapshot.records.remove(at: existingIdx)
            }
            snapshot.records.insert(record, at: 0)
            if snapshot.records.count > maxRecords {
                snapshot.records.removeLast(snapshot.records.count - maxRecords)
            }

            let key = record.volumeKey ?? record.bsdName
            if case .mounted = record.outcome, record.totalBytesRead > 0 {
                if let existing = snapshot.baselines[key] {
                    let blendedBytes = UInt64(Double(record.totalBytesRead) * 0.7 + Double(existing.lastBytesScanned) * 0.3)
                    let blendedDuration = record.durationSeconds * 0.7 + existing.lastDurationSeconds * 0.3
                    snapshot.baselines[key] = VolumeCheckBaseline(
                        volumeKey: key,
                        volumeName: record.volumeName,
                        lastBytesScanned: blendedBytes,
                        lastDurationSeconds: blendedDuration,
                        checkCount: existing.checkCount + 1,
                        totalHistoricalErrors: existing.totalHistoricalErrors + record.readErrors + record.writeErrors,
                        totalHistoricalRetries: existing.totalHistoricalRetries + record.readRetries,
                        lastCheckedAt: record.finishedAt
                    )
                } else {
                    snapshot.baselines[key] = VolumeCheckBaseline(
                        volumeKey: key,
                        volumeName: record.volumeName,
                        lastBytesScanned: record.totalBytesRead,
                        lastDurationSeconds: record.durationSeconds,
                        checkCount: 1,
                        totalHistoricalErrors: record.readErrors + record.writeErrors,
                        totalHistoricalRetries: record.readRetries,
                        lastCheckedAt: record.finishedAt
                    )
                }
            } else if let existing = snapshot.baselines[key] {
                snapshot.baselines[key] = VolumeCheckBaseline(
                    volumeKey: key,
                    volumeName: existing.volumeName,
                    lastBytesScanned: existing.lastBytesScanned,
                    lastDurationSeconds: existing.lastDurationSeconds,
                    checkCount: existing.checkCount,
                    totalHistoricalErrors: existing.totalHistoricalErrors + record.readErrors + record.writeErrors,
                    totalHistoricalRetries: existing.totalHistoricalRetries + record.readRetries,
                    lastCheckedAt: record.finishedAt
                )
            }

            var ledger = snapshot.driveLedgers[key] ?? DriveReliabilityLedger(
                volumeKey: key,
                volumeName: record.volumeName,
                filesystem: record.filesystem,
                firstSeenAt: record.startedAt,
                lastSeenAt: record.finishedAt
            )
            ledger.volumeName = record.volumeName
            if ledger.filesystem == nil {
                ledger.filesystem = record.filesystem
            }
            ledger.lastSeenAt = max(ledger.lastSeenAt, record.finishedAt)
            switch record.outcome {
            case .mounted, .interrupted:
                ledger.dirtyMountCount += 1
            case .failedToMount:
                ledger.dirtyMountCount += 1
                ledger.failedMountCount += 1
            case .unexpectedDisconnect:
                ledger.unexpectedDisconnectCount += 1
            }
            if includeInlineErrors {
                ledger.cumulativeReadErrors += record.readErrors
                ledger.cumulativeWriteErrors += record.writeErrors
                ledger.cumulativeRetries += record.readRetries
                if record.readErrors + record.writeErrors > 0 {
                    ledger.lastErrorAt = record.finishedAt
                }
            }
            if let sample = Self.makeRepairSample(from: record) {
                Self.appendRepairSample(sample, to: &ledger.repairHistory)
            }
            snapshot.driveLedgers[key] = ledger

            writeSnapshot(snapshot)
        }
    }

    public func clearRecords() {
        lock.withLock {
            var snapshot = readSnapshot()
            snapshot.records.removeAll()
            writeSnapshot(snapshot)
        }
    }

    public func removeBaseline(forVolumeKey key: String) {
        lock.withLock {
            var snapshot = readSnapshot()
            snapshot.baselines.removeValue(forKey: key)
            writeSnapshot(snapshot)
        }
    }

    public func clearBaselines() {
        lock.withLock {
            var snapshot = readSnapshot()
            snapshot.baselines.removeAll()
            writeSnapshot(snapshot)
        }
    }

    public func setMaxRecords(_ limit: Int) {
        let clamped = min(200, max(10, limit))
        lock.withLock {
            maxRecords = clamped
            var snapshot = readSnapshot()
            if snapshot.records.count > clamped {
                snapshot.records.removeLast(snapshot.records.count - clamped)
                writeSnapshot(snapshot)
            }
        }
    }

    private func readSnapshot() -> Snapshot {
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError {
            return Snapshot()
        } catch {
            MountWatchLog.persistence.error("Failed reading history store: \(error.localizedDescription, privacy: .public)")
            return Snapshot()
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            var snapshot = try decoder.decode(Snapshot.self, from: data)
            if snapshot.driveLedgers.isEmpty && (!snapshot.baselines.isEmpty || !snapshot.records.isEmpty) {
                snapshot.driveLedgers = Self.seedLedgers(from: snapshot)
            } else if !snapshot.records.isEmpty {
                Self.backfillRepairHistory(into: &snapshot.driveLedgers, from: snapshot.records)
            }
            return snapshot
        } catch {
            MountWatchLog.persistence.error("Failed decoding history store: \(error.localizedDescription, privacy: .public)")
            return Snapshot()
        }
    }

    private static func seedLedgers(from snapshot: Snapshot) -> [String: DriveReliabilityLedger] {
        var ledgers: [String: DriveReliabilityLedger] = [:]
        for (key, baseline) in snapshot.baselines {
            ledgers[key] = DriveReliabilityLedger(
                volumeKey: key,
                volumeName: baseline.volumeName,
                firstSeenAt: baseline.lastCheckedAt,
                lastSeenAt: baseline.lastCheckedAt,
                dirtyMountCount: baseline.checkCount,
                cumulativeReadErrors: baseline.totalHistoricalErrors,
                cumulativeRetries: baseline.totalHistoricalRetries
            )
        }
        for record in snapshot.records {
            let key = record.volumeKey ?? record.bsdName
            if var existing = ledgers[key] {
                if case .unexpectedDisconnect = record.outcome {
                    existing.unexpectedDisconnectCount += 1
                } else if case .failedToMount = record.outcome {
                    existing.failedMountCount += 1
                }
                existing.lastSeenAt = max(existing.lastSeenAt, record.finishedAt)
                if existing.filesystem == nil {
                    existing.filesystem = record.filesystem
                }
                ledgers[key] = existing
            } else {
                let isDisconnect = record.outcome == .unexpectedDisconnect
                let isFailed = record.outcome == .failedToMount
                ledgers[key] = DriveReliabilityLedger(
                    volumeKey: key,
                    volumeName: record.volumeName,
                    filesystem: record.filesystem,
                    firstSeenAt: record.startedAt,
                    lastSeenAt: record.finishedAt,
                    dirtyMountCount: isDisconnect ? 0 : 1,
                    unexpectedDisconnectCount: isDisconnect ? 1 : 0,
                    failedMountCount: isFailed ? 1 : 0,
                    cumulativeReadErrors: record.readErrors,
                    cumulativeWriteErrors: record.writeErrors,
                    cumulativeRetries: record.readRetries,
                    lastErrorAt: (record.readErrors + record.writeErrors) > 0 ? record.finishedAt : nil
                )
            }
        }
        backfillRepairHistory(into: &ledgers, from: snapshot.records)
        return ledgers
    }

    public static let maxRepairSamplesPerDrive = 20

    private static func makeRepairSample(from record: CompletedCheckRecord) -> DriveRepairSample? {
        guard record.outcome != .unexpectedDisconnect, record.durationSeconds >= 1.0 else {
            return nil
        }
        return DriveRepairSample(
            completedAt: record.finishedAt,
            durationSeconds: record.durationSeconds,
            bytesScanned: record.totalBytesRead,
            readErrors: record.readErrors,
            writeErrors: record.writeErrors,
            retries: record.readRetries,
            outcome: record.outcome,
            volumeUsedBytes: record.volumeUsedBytes
        )
    }

    private static func appendRepairSample(_ sample: DriveRepairSample, to history: inout [DriveRepairSample]) {
        if let existingIdx = history.lastIndex(where: {
            $0.outcome == sample.outcome && abs($0.completedAt.timeIntervalSince(sample.completedAt)) < 60
        }) {
            history[existingIdx] = sample
        } else {
            history.append(sample)
        }
        history.sort { $0.completedAt < $1.completedAt }
        if history.count > maxRepairSamplesPerDrive {
            history.removeFirst(history.count - maxRepairSamplesPerDrive)
        }
    }

    private static func backfillRepairHistory(
        into ledgers: inout [String: DriveReliabilityLedger],
        from records: [CompletedCheckRecord]
    ) {
        let grouped = Dictionary(grouping: records) { $0.volumeKey ?? $0.bsdName }
        for (key, var ledger) in ledgers where ledger.repairHistory.isEmpty {
            guard let matchingRecords = grouped[key], !matchingRecords.isEmpty else { continue }
            var history: [DriveRepairSample] = []
            for record in matchingRecords.sorted(by: { $0.finishedAt < $1.finishedAt }) {
                if let sample = makeRepairSample(from: record) {
                    appendRepairSample(sample, to: &history)
                }
            }
            if !history.isEmpty {
                ledger.repairHistory = history
                ledgers[key] = ledger
            }
        }
    }

    private func writeSnapshot(_ snapshot: Snapshot) {
        let dir = fileURL.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(snapshot)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            MountWatchLog.persistence.error("Failed writing history store: \(error.localizedDescription, privacy: .public)")
        }
    }
}
