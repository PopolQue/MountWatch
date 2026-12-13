import Foundation

public struct TickResult: Sendable {
    public let activeSessions: [ActiveCheckSession]
    public let externalVolumes: [DiskVolumeInfo]
    public let externalDiskStats: [String: IOBlockStorageStats]
    public let recentHistory: [CompletedCheckRecord]
    public let events: [CheckEvent]
    public let isSleepPrevented: Bool
    public let recommendedPollInterval: TimeInterval

    public init(
        activeSessions: [ActiveCheckSession],
        externalVolumes: [DiskVolumeInfo],
        externalDiskStats: [String: IOBlockStorageStats],
        recentHistory: [CompletedCheckRecord],
        events: [CheckEvent],
        isSleepPrevented: Bool,
        recommendedPollInterval: TimeInterval
    ) {
        self.activeSessions = activeSessions
        self.externalVolumes = externalVolumes
        self.externalDiskStats = externalDiskStats
        self.recentHistory = recentHistory
        self.events = events
        self.isSleepPrevented = isSleepPrevented
        self.recommendedPollInterval = recommendedPollInterval
    }
}

public final class CheckCoordinator: @unchecked Sendable {
    public var preventSleepEnabled: Bool = true

    private let processScanner: any ProcessScanning
    private let diskCatalog: any DiskCatalogProviding
    private let statsReader: any DiskStatsReading
    private let sleepPreventer: any SleepPreventing
    private let completionGracePeriod: TimeInterval
    private let stallThresholdSeconds: TimeInterval
    private let maxHistorySamples: Int
    private let maxCompletedHistory: Int

    private var activeSessionsByKey: [String: ActiveCheckSession] = [:]
    private var pendingCompletions: [String: PendingCompletion] = [:]
    private var recentHistory: [CompletedCheckRecord] = []

    private struct PendingCompletion {
        let session: ActiveCheckSession
        let exitedAt: Date
    }

    public init(
        processScanner: any ProcessScanning,
        diskCatalog: any DiskCatalogProviding,
        statsReader: any DiskStatsReading,
        sleepPreventer: any SleepPreventing,
        completionGracePeriod: TimeInterval = 5.0,
        stallThresholdSeconds: TimeInterval = 45.0,
        maxHistorySamples: Int = 60,
        maxCompletedHistory: Int = 10
    ) {
        self.processScanner = processScanner
        self.diskCatalog = diskCatalog
        self.statsReader = statsReader
        self.sleepPreventer = sleepPreventer
        self.completionGracePeriod = completionGracePeriod
        self.stallThresholdSeconds = stallThresholdSeconds
        self.maxHistorySamples = maxHistorySamples
        self.maxCompletedHistory = maxCompletedHistory
    }

    public func tick(now: Date = Date()) -> TickResult {
        let volumes = diskCatalog.currentVolumes()
        let externalVolumes = volumes.filter { !$0.isInternal }
        let processes = processScanner.scanFsckProcesses()

        var events: [CheckEvent] = []
        var nextSessionsByKey: [String: ActiveCheckSession] = [:]
        var diskStatsCache: [String: IOBlockStorageStats] = [:]

        func cachedStats(forWholeDisk wholeDisk: String) -> IOBlockStorageStats? {
            if let existing = diskStatsCache[wholeDisk] {
                return existing
            }
            if let fetched = statsReader.readStats(forWholeDiskBSDName: wholeDisk, at: now) {
                diskStatsCache[wholeDisk] = fetched
                return fetched
            }
            return nil
        }

        for volume in externalVolumes {
            _ = cachedStats(forWholeDisk: volume.wholeDiskBSDName)
        }

        for process in processes {
            let key = sessionKey(for: process)
            let matchedVolume = resolveVolume(for: process, in: volumes)
            let wholeDisk = process.wholeDiskBSDName
                ?? matchedVolume?.wholeDiskBSDName
                ?? process.targetPartitionBSDName.map { MountWatchFormatters.extractWholeDiskBSDName(from: $0) }
            let currentStats = wholeDisk.flatMap { cachedStats(forWholeDisk: $0) }

            if let previous = activeSessionsByKey[key] {
                let updated = updateSession(
                    previous: previous,
                    process: process,
                    volume: matchedVolume ?? previous.volume,
                    currentStats: currentStats,
                    now: now
                )
                nextSessionsByKey[key] = updated

                if updated.health.severity > previous.health.severity {
                    events.append(.healthDegraded(updated, previous: previous.health))
                }
            } else {
                let initialHealth = classifyHealth(
                    stats: currentStats,
                    previousStats: nil,
                    cpuPercent: process.cpuPercent,
                    lastIOActivityAt: now,
                    now: now
                )
                let session = ActiveCheckSession(
                    process: process,
                    volume: matchedVolume,
                    detectedAt: now,
                    latestStats: currentStats,
                    readBytesPerSecond: 0,
                    writeBytesPerSecond: 0,
                    iops: 0,
                    throughputHistory: [
                        ThroughputSample(timestamp: now, readBytesPerSecond: 0, writeBytesPerSecond: 0)
                    ],
                    health: initialHealth,
                    lastIOActivityAt: now,
                    isSimulated: false
                )
                nextSessionsByKey[key] = session
                events.append(.started(session))
            }
        }

        // Detect sessions whose fsck PID exited since the last tick.
        for (key, previous) in activeSessionsByKey where nextSessionsByKey[key] == nil {
            pendingCompletions[key] = PendingCompletion(session: previous, exitedAt: now)
        }

        // Resolve pending completions via DiskArbitration state or grace timeout.
        var remainingPending: [String: PendingCompletion] = [:]
        for (key, pending) in pendingCompletions {
            // If the same partition restarted an fsck, cancel the pending completion.
            if nextSessionsByKey[key] != nil {
                continue
            }

            if let outcome = resolveOutcome(for: pending, volumes: volumes, now: now) {
                let record = CompletedCheckRecord(
                    volumeName: pending.session.displayVolumeName,
                    bsdName: pending.session.partitionBSDName,
                    filesystem: pending.session.filesystemLabel,
                    startedAt: pending.session.detectedAt,
                    finishedAt: now,
                    durationSeconds: max(pending.session.process.elapsedSeconds, now.timeIntervalSince(pending.session.detectedAt)),
                    outcome: outcome,
                    totalBytesRead: pending.session.latestStats?.bytesRead ?? 0,
                    totalBytesWritten: pending.session.latestStats?.bytesWritten ?? 0,
                    readErrors: pending.session.latestStats?.readErrors ?? 0,
                    writeErrors: pending.session.latestStats?.writeErrors ?? 0,
                    readRetries: pending.session.latestStats?.readRetries ?? 0,
                    isSimulated: false
                )
                recentHistory.insert(record, at: 0)
                if recentHistory.count > maxCompletedHistory {
                    recentHistory.removeLast(recentHistory.count - maxCompletedHistory)
                }
                events.append(.completed(record))
            } else {
                remainingPending[key] = pending
            }
        }

        pendingCompletions = remainingPending
        activeSessionsByKey = nextSessionsByKey

        let activeSessions = nextSessionsByKey.values.sorted { lhs, rhs in
            lhs.detectedAt < rhs.detectedAt
        }

        let shouldPreventSleep = preventSleepEnabled && !activeSessions.isEmpty
        sleepPreventer.setActive(
            shouldPreventSleep,
            reason: "MountWatch: macOS filesystem check in progress"
        )

        let hasUnmountedExternalPartition = externalVolumes.contains { $0.isExternalUnmountedPartition }
        let recommendedInterval: TimeInterval = (!activeSessions.isEmpty || !pendingCompletions.isEmpty || hasUnmountedExternalPartition) ? 1.0 : 3.0

        return TickResult(
            activeSessions: activeSessions,
            externalVolumes: externalVolumes,
            externalDiskStats: diskStatsCache,
            recentHistory: recentHistory,
            events: events,
            isSleepPrevented: sleepPreventer.isAssertionActive,
            recommendedPollInterval: recommendedInterval
        )
    }

    private func sessionKey(for process: FsckProcessInfo) -> String {
        "\(process.pid)-\(process.targetPartitionBSDName ?? "unknown")"
    }

    private func resolveVolume(for process: FsckProcessInfo, in volumes: [DiskVolumeInfo]) -> DiskVolumeInfo? {
        if let partition = process.targetPartitionBSDName,
           let exact = volumes.first(where: { $0.bsdName == partition }) {
            return exact
        }
        if let wholeDisk = process.wholeDiskBSDName,
           let whole = volumes.first(where: { $0.bsdName == wholeDisk }) {
            return whole
        }
        return nil
    }

    private func updateSession(
        previous: ActiveCheckSession,
        process: FsckProcessInfo,
        volume: DiskVolumeInfo?,
        currentStats: IOBlockStorageStats?,
        now: Date
    ) -> ActiveCheckSession {
        var readBps = 0.0
        var writeBps = 0.0
        var iops = 0.0
        var lastIOActivityAt = previous.lastIOActivityAt

        if let current = currentStats, let prev = previous.latestStats {
            let dt = current.sampledAt.timeIntervalSince(prev.sampledAt)
            if dt > 0.05 {
                let dRead = current.bytesRead >= prev.bytesRead ? Double(current.bytesRead - prev.bytesRead) : 0
                let dWrite = current.bytesWritten >= prev.bytesWritten ? Double(current.bytesWritten - prev.bytesWritten) : 0
                let dReadOps = current.readOperations >= prev.readOperations ? Double(current.readOperations - prev.readOperations) : 0
                let dWriteOps = current.writeOperations >= prev.writeOperations ? Double(current.writeOperations - prev.writeOperations) : 0

                let instantRead = dRead / dt
                let instantWrite = dWrite / dt
                let instantIops = (dReadOps + dWriteOps) / dt

                // Gentle smoothing to avoid jitter while staying responsive.
                readBps = previous.readBytesPerSecond > 0
                    ? (previous.readBytesPerSecond * 0.35 + instantRead * 0.65)
                    : instantRead
                writeBps = previous.writeBytesPerSecond > 0
                    ? (previous.writeBytesPerSecond * 0.35 + instantWrite * 0.65)
                    : instantWrite
                iops = instantIops

                if dRead > 0 || dWrite > 0 {
                    lastIOActivityAt = now
                }
            }
        } else if currentStats != nil {
            lastIOActivityAt = now
        }

        var history = previous.throughputHistory
        history.append(
            ThroughputSample(
                timestamp: now,
                readBytesPerSecond: readBps,
                writeBytesPerSecond: writeBps
            )
        )
        if history.count > maxHistorySamples {
            history.removeFirst(history.count - maxHistorySamples)
        }

        let health = classifyHealth(
            stats: currentStats,
            previousStats: previous.latestStats,
            cpuPercent: process.cpuPercent,
            lastIOActivityAt: lastIOActivityAt,
            now: now
        )

        return ActiveCheckSession(
            process: process,
            volume: volume,
            detectedAt: previous.detectedAt,
            latestStats: currentStats ?? previous.latestStats,
            readBytesPerSecond: readBps,
            writeBytesPerSecond: writeBps,
            iops: iops,
            throughputHistory: history,
            health: health,
            lastIOActivityAt: lastIOActivityAt,
            isSimulated: false
        )
    }

    private func classifyHealth(
        stats: IOBlockStorageStats?,
        previousStats: IOBlockStorageStats?,
        cpuPercent: Double,
        lastIOActivityAt: Date,
        now: Date
    ) -> DriveHealthStatus {
        if let stats, stats.totalErrors > 0 {
            return .hardwareErrors(readErrors: stats.readErrors, writeErrors: stats.writeErrors)
        }
        if let stats, stats.totalRetries > 0 {
            return .retrying(readRetries: stats.readRetries, writeRetries: stats.writeRetries)
        }

        let idleSeconds = Int(now.timeIntervalSince(lastIOActivityAt).rounded(.down))
        if let stats, let previousStats {
            let ioMoved = stats.bytesRead > previousStats.bytesRead || stats.bytesWritten > previousStats.bytesWritten
            if !ioMoved && TimeInterval(idleSeconds) >= stallThresholdSeconds {
                if cpuPercent >= 5.0 {
                    return .verifyingMetadata
                }
                return .stalled(seconds: idleSeconds)
            }
        }

        return .healthy
    }

    private func resolveOutcome(
        for pending: PendingCompletion,
        volumes: [DiskVolumeInfo],
        now: Date
    ) -> CheckOutcome? {
        let partitionName = pending.session.partitionBSDName
        let wholeDiskName = pending.session.wholeDiskBSDName

        if let partition = volumes.first(where: { $0.bsdName == partitionName }),
           let volumePath = partition.volumePath {
            return .mounted(volumePath)
        }

        let wholeDiskStillPresent = volumes.contains(where: {
            $0.bsdName == wholeDiskName || $0.wholeDiskBSDName == wholeDiskName
        })
        if !wholeDiskStillPresent {
            return .interrupted
        }

        if now.timeIntervalSince(pending.exitedAt) >= completionGracePeriod {
            return .failedToMount
        }

        return nil
    }
}
