import Foundation

public protocol CheckHistoryStoring: Sendable {
    var storageFileURL: URL? { get }
    func loadRecords() -> [CompletedCheckRecord]
    func loadBaselines() -> [String: VolumeCheckBaseline]
    func baseline(forVolumeKey key: String) -> VolumeCheckBaseline?
    func recordCompletion(_ record: CompletedCheckRecord)
    func removeBaseline(forVolumeKey key: String)
    func clearBaselines()
    func clearRecords()
    func setMaxRecords(_ limit: Int)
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
        !record.isSimulated
            && record.volumeName == record.bsdName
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

    public func recordCompletion(_ record: CompletedCheckRecord) {
        guard !record.isSimulated else { return }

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
            return try decoder.decode(Snapshot.self, from: data)
        } catch {
            MountWatchLog.persistence.error("Failed decoding history store: \(error.localizedDescription, privacy: .public)")
            return Snapshot()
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
