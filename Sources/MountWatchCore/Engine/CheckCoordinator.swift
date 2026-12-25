import Foundation

public struct TickResult: Sendable {
    public let activeSessions: [ActiveCheckSession]
    public let externalVolumes: [DiskVolumeInfo]
    public let externalDiskStats: [String: IOBlockStorageStats]
    public let externalDiskLinks: [String: DiskLinkInfo]
    public let externalDiskActivity: [String: DiskLiveActivity]
    public let externalDiskContexts: [String: DiskBackgroundContext]
    public let volumeBaselines: [String: VolumeCheckBaseline]
    public let driveLedgers: [String: DriveReliabilityLedger]
    public let hubReports: [USBHubReport]
    public let discoveredUSB3DriveKeys: Set<String>
    public let recentHistory: [CompletedCheckRecord]
    public let events: [CheckEvent]
    public let isSleepPrevented: Bool
    public let recommendedPollInterval: TimeInterval
    public let physicalDiskBySynthesizedDisk: [String: String]
    /// Checks whose process has exited but whose outcome (mounted, failed, disconnected) is not known yet.
    public let settlingSessions: [ActiveCheckSession]

    public init(
        activeSessions: [ActiveCheckSession],
        externalVolumes: [DiskVolumeInfo],
        externalDiskStats: [String: IOBlockStorageStats],
        externalDiskLinks: [String: DiskLinkInfo] = [:],
        externalDiskActivity: [String: DiskLiveActivity] = [:],
        externalDiskContexts: [String: DiskBackgroundContext] = [:],
        volumeBaselines: [String: VolumeCheckBaseline] = [:],
        driveLedgers: [String: DriveReliabilityLedger] = [:],
        hubReports: [USBHubReport] = [],
        discoveredUSB3DriveKeys: Set<String> = [],
        recentHistory: [CompletedCheckRecord],
        events: [CheckEvent],
        isSleepPrevented: Bool,
        recommendedPollInterval: TimeInterval,
        physicalDiskBySynthesizedDisk: [String: String] = [:],
        settlingSessions: [ActiveCheckSession] = []
    ) {
        self.activeSessions = activeSessions
        self.externalVolumes = externalVolumes
        self.externalDiskStats = externalDiskStats
        self.externalDiskLinks = externalDiskLinks
        self.externalDiskActivity = externalDiskActivity
        self.externalDiskContexts = externalDiskContexts
        self.volumeBaselines = volumeBaselines
        self.driveLedgers = driveLedgers
        self.hubReports = hubReports
        self.discoveredUSB3DriveKeys = discoveredUSB3DriveKeys
        self.recentHistory = recentHistory
        self.events = events
        self.isSleepPrevented = isSleepPrevented
        self.recommendedPollInterval = recommendedPollInterval
        self.physicalDiskBySynthesizedDisk = physicalDiskBySynthesizedDisk
        self.settlingSessions = settlingSessions
    }
}

public final class CheckCoordinator: @unchecked Sendable {
    public var preventSleepEnabled: Bool = true

    private let processScanner: any ProcessScanning
    private let diskCatalog: any DiskCatalogProviding
    private let statsReader: any DiskStatsReading
    private let sleepPreventer: any SleepPreventing
    private let usbLinkReader: (any USBLinkReading)?
    private let hubReader: (any USBHubReading)?
    private let historyStore: (any CheckHistoryStoring)?
    private let capacityReader: (any VolumeCapacityReading)?
    private let backgroundWorkReader: (any BackgroundDiskWorkReading)?
    private let physicalStoreResolver: (any APFSPhysicalStoreResolving)?
    private var completionGracePeriod: TimeInterval
    private var stallThresholdSeconds: TimeInterval
    private var activePollInterval: TimeInterval = 1.0
    private var idlePollInterval: TimeInterval = 3.0
    private var includeMountedDiskImages: Bool = false
    private var ignoredVolumeIdentifiers: [String] = []
    private var knownUSB3DriveKeys: Set<String> = []
    private let maxHistorySamples: Int
    private let maxCompletedHistory: Int

    private var activeSessionsByKey: [String: ActiveCheckSession] = [:]
    private var pendingCompletions: [String: PendingCompletion] = [:]
    private var recentHistory: [CompletedCheckRecord] = []
    private var previouslyMountedExternal: [String: DiskVolumeInfo] = [:]
    private var expectedCleanUnmountPaths: Set<String> = []
    private var expectedCleanUnmountBSDNames: Set<String> = []
    private var previousDiskStatsByWholeDisk: [String: IOBlockStorageStats] = [:]
    private var creditedStatsByWholeDisk: [String: (readErrors: UInt64, writeErrors: UInt64, retries: UInt64)] = [:]
    private var lastLiveErrorAlertByWholeDisk: [String: (errorTotal: UInt64, alertedAt: Date)] = [:]
    private var hasCompletedInitialTick = false
    private let lock = NSLock()

    private struct PendingCompletion {
        let session: ActiveCheckSession
        let exitedAt: Date
    }

    public init(
        processScanner: any ProcessScanning,
        diskCatalog: any DiskCatalogProviding,
        statsReader: any DiskStatsReading,
        sleepPreventer: any SleepPreventing,
        usbLinkReader: (any USBLinkReading)? = nil,
        hubReader: (any USBHubReading)? = nil,
        historyStore: (any CheckHistoryStoring)? = nil,
        capacityReader: (any VolumeCapacityReading)? = nil,
        backgroundWorkReader: (any BackgroundDiskWorkReading)? = nil,
        physicalStoreResolver: (any APFSPhysicalStoreResolving)? = nil,
        completionGracePeriod: TimeInterval = 5.0,
        stallThresholdSeconds: TimeInterval = 45.0,
        maxHistorySamples: Int = 60,
        maxCompletedHistory: Int = 10
    ) {
        self.processScanner = processScanner
        self.diskCatalog = diskCatalog
        self.statsReader = statsReader
        self.sleepPreventer = sleepPreventer
        self.usbLinkReader = usbLinkReader
        self.hubReader = hubReader
        self.historyStore = historyStore
        self.capacityReader = capacityReader
        self.backgroundWorkReader = backgroundWorkReader
        self.physicalStoreResolver = physicalStoreResolver
        self.completionGracePeriod = completionGracePeriod
        self.stallThresholdSeconds = stallThresholdSeconds
        self.maxHistorySamples = maxHistorySamples
        self.maxCompletedHistory = maxCompletedHistory
        if let loaded = historyStore?.loadRecords() {
            self.recentHistory = Array(loaded.prefix(maxCompletedHistory))
        }
    }

    public func markExpectedUnmount(bsdName: String?, volumePath: URL?) {
        lock.withLock {
            if let bsdName, !bsdName.isEmpty {
                expectedCleanUnmountBSDNames.insert(bsdName)
            }
            if let path = volumePath?.standardizedFileURL.path, !path.isEmpty {
                expectedCleanUnmountPaths.insert(path)
            }
        }
    }

    public func clearHistory() {
        lock.withLock {
            recentHistory.removeAll()
            historyStore?.clearRecords()
        }
    }

    public func applySettings(_ settings: MountWatchSettings) {
        lock.withLock {
            let clean = settings.sanitized()
            preventSleepEnabled = clean.preventSleepWhileChecking
            activePollInterval = clean.activePollIntervalSeconds
            idlePollInterval = clean.idlePollIntervalSeconds
            stallThresholdSeconds = clean.stallThresholdSeconds
            completionGracePeriod = clean.completionGracePeriodSeconds
            includeMountedDiskImages = clean.includeMountedDiskImages
            ignoredVolumeIdentifiers = clean.ignoredVolumeIdentifiers
            knownUSB3DriveKeys = Set(clean.knownUSB3DriveKeys)
        }
    }

    public func tick(now: Date = Date()) -> TickResult {
        lock.withLock {
            tickLocked(now: now)
        }
    }

    private func tickLocked(now: Date) -> TickResult {
        let volumes = diskCatalog.currentVolumes()
        var externalVolumes = volumes.filter { volume in
            guard !volume.isInternal, !volume.isSystemHiddenMount, !volume.isNonMountableContainerOrScheme else { return false }
            if volume.isVirtualDiskImage && !includeMountedDiskImages { return false }
            return !isIgnored(volume)
        }
        if let capacityReader {
            externalVolumes = externalVolumes.map { volume in
                guard volume.isMounted, let path = volume.volumePath,
                      let cap = capacityReader.readCapacity(forVolumePath: path) else {
                    return volume
                }
                return volume.withCapacity(totalBytes: cap.totalBytes, freeBytes: cap.freeBytes)
            }
        }
        let processes = processScanner.scanFsckProcesses()

        var events: [CheckEvent] = []
        var nextSessionsByKey: [String: ActiveCheckSession] = [:]
        var diskStatsCache: [String: IOBlockStorageStats] = [:]
        var diskLinksCache: [String: DiskLinkInfo] = [:]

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

        func cachedLink(forWholeDisk wholeDisk: String, protocolHint: String?) -> DiskLinkInfo? {
            if let existing = diskLinksCache[wholeDisk] {
                return existing
            }
            if let fetched = usbLinkReader?.readLinkInfo(forWholeDiskBSDName: wholeDisk, protocolHint: protocolHint) {
                diskLinksCache[wholeDisk] = fetched
                return fetched
            }
            return nil
        }

        for volume in externalVolumes {
            _ = cachedStats(forWholeDisk: volume.wholeDiskBSDName)
            _ = cachedLink(forWholeDisk: volume.wholeDiskBSDName, protocolHint: volume.protocolName)
        }

        let activeFsckWholeDisks: Set<String> = Set(
            processes.compactMap { process in
                if let whole = process.wholeDiskBSDName {
                    return MountWatchFormatters.extractWholeDiskBSDName(from: whole)
                }
                if let part = process.targetPartitionBSDName {
                    return MountWatchFormatters.extractWholeDiskBSDName(from: part)
                }
                return nil
            }
        )

        let hubReports: [USBHubReport]
        if !externalVolumes.isEmpty, let hubReader {
            hubReports = hubReader.analyzeHubs(
                forExternalVolumes: externalVolumes,
                activeFsckWholeDisks: activeFsckWholeDisks,
                knownUSB3DriveKeys: knownUSB3DriveKeys
            )
            enrichDiskLinks(&diskLinksCache, with: hubReports)
        } else {
            hubReports = []
        }

        let discoveredUSB3Keys = collectDiscoveredUSB3Keys(
            hubReports: hubReports,
            externalVolumes: externalVolumes,
            diskLinks: diskLinksCache
        )
        knownUSB3DriveKeys.formUnion(discoveredUSB3Keys)

        let diskActivity = updateLiveDiskTelemetryAndLedgers(
            externalVolumes: externalVolumes,
            diskStatsCache: diskStatsCache,
            diskLinksCache: diskLinksCache,
            activeFsckWholeDisks: activeFsckWholeDisks,
            now: now,
            events: &events
        )

        let physicalDiskMap = physicalStoreResolver?.physicalDiskMap(forVolumes: externalVolumes) ?? [:]

        for process in processes {
            let key = sessionKey(for: process)
            let matchedVolume = resolveVolume(for: process, in: volumes, physicalDiskMap: physicalDiskMap)
            let wholeDisk = process.wholeDiskBSDName
                ?? matchedVolume?.wholeDiskBSDName
                ?? process.targetPartitionBSDName.map { MountWatchFormatters.extractWholeDiskBSDName(from: $0) }
            guard shouldTrackFsck(for: matchedVolume, wholeDisk: wholeDisk, in: volumes, physicalDiskMap: physicalDiskMap) else {
                continue
            }
            let currentStats = wholeDisk.flatMap { cachedStats(forWholeDisk: $0) }
            let linkInfo = wholeDisk.flatMap { cachedLink(forWholeDisk: $0, protocolHint: matchedVolume?.protocolName) }

            let volumeKey = CheckHistoryKeys.volumeKey(
                for: matchedVolume,
                fallbackBSDName: process.targetPartitionBSDName ?? wholeDisk ?? "unknown"
            )
            let baseline = historyStore?.baseline(forVolumeKey: volumeKey)

            if let previous = activeSessionsByKey[key] {
                let updated = updateSession(
                    previous: previous,
                    process: process,
                    volume: matchedVolume ?? previous.volume,
                    currentStats: currentStats,
                    linkInfo: linkInfo ?? previous.linkInfo,
                    baseline: baseline,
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
                let initialEstimate = baseline.flatMap {
                    CheckHistoryKeys.estimateProgress(
                        bytesScanned: currentStats?.bytesRead ?? 0,
                        elapsedSeconds: process.elapsedSeconds,
                        readBytesPerSecond: 0,
                        baseline: $0
                    )
                }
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
                    linkInfo: linkInfo,
                    estimatedProgress: initialEstimate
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

            if let outcome = resolveOutcome(for: pending, volumes: volumes, physicalDiskMap: physicalDiskMap, now: now) {
                let resolvedVolume = resolveVolume(for: pending.session.process, in: volumes, physicalDiskMap: physicalDiskMap) ?? pending.session.volume
                guard shouldTrackFsck(for: resolvedVolume, wholeDisk: pending.session.wholeDiskBSDName, in: volumes, physicalDiskMap: physicalDiskMap) else {
                    continue
                }
                if case .mounted(let url) = outcome {
                    let path = url.standardizedFileURL.path
                    if path == "/"
                        || path.hasPrefix("/System/")
                        || path.hasPrefix("/Library/Developer/")
                        || path.hasPrefix("/private/")
                        || path.hasPrefix("/dev/") {
                        continue
                    }
                }
                let durationSeconds = max(pending.session.process.elapsedSeconds, now.timeIntervalSince(pending.session.detectedAt))
                let bytesRead = pending.session.latestStats?.bytesRead ?? 0
                if resolvedVolume == nil && durationSeconds < 2.0 && bytesRead == 0 && (outcome == .interrupted || outcome == .failedToMount) {
                    continue
                }

                let volumeKey = CheckHistoryKeys.volumeKey(
                    for: resolvedVolume,
                    fallbackBSDName: pending.session.partitionBSDName
                )
                let record = CompletedCheckRecord(
                    volumeName: resolvedVolume?.displayName ?? pending.session.displayVolumeName,
                    bsdName: pending.session.partitionBSDName,
                    filesystem: pending.session.filesystemLabel,
                    startedAt: pending.session.detectedAt,
                    finishedAt: now,
                    durationSeconds: durationSeconds,
                    outcome: outcome,
                    totalBytesRead: bytesRead,
                    totalBytesWritten: pending.session.latestStats?.bytesWritten ?? 0,
                    readErrors: pending.session.latestStats?.readErrors ?? 0,
                    writeErrors: pending.session.latestStats?.writeErrors ?? 0,
                    readRetries: pending.session.latestStats?.readRetries ?? 0,
                    volumeKey: volumeKey,
                    volumeUsedBytes: resolvedVolume?.volumeUsedBytes
                )
                appendRecord(record)
                events.append(.completed(record))
            } else {
                remainingPending[key] = pending
            }
        }

        pendingCompletions = remainingPending
        activeSessionsByKey = nextSessionsByKey

        // Detect unexpected disconnects of previously mounted external partitions.
        let activePartitionNames = Set(nextSessionsByKey.values.map(\.partitionBSDName))
        let pendingPartitionNames = Set(remainingPending.values.map { $0.session.partitionBSDName })
        let currentVolumeByBSD = Dictionary(uniqueKeysWithValues: externalVolumes.map { ($0.bsdName, $0) })

        for (bsdName, prevVolume) in previouslyMountedExternal {
            let stillPresentAndMounted = currentVolumeByBSD[bsdName]?.isMounted == true
            if stillPresentAndMounted { continue }

            let wholeDiskStillPresent = volumes.contains {
                $0.bsdName == prevVolume.wholeDiskBSDName || $0.wholeDiskBSDName == prevVolume.wholeDiskBSDName
            }
            if wholeDiskStillPresent && currentVolumeByBSD[bsdName] != nil {
                // Partition unmounted cleanly or is still attached.
                continue
            }

            let prevPath = prevVolume.volumePath?.standardizedFileURL.path
            let wasExpected = expectedCleanUnmountBSDNames.remove(bsdName) != nil
                || (prevPath != nil && expectedCleanUnmountPaths.remove(prevPath!) != nil)
            if wasExpected {
                continue
            }

            if activePartitionNames.contains(bsdName) || pendingPartitionNames.contains(bsdName) {
                continue
            }

            let volumeKey = CheckHistoryKeys.volumeKey(for: prevVolume, fallbackBSDName: bsdName)
            let stats = diskStatsCache[prevVolume.wholeDiskBSDName]
            let record = CompletedCheckRecord(
                volumeName: prevVolume.displayName,
                bsdName: bsdName,
                filesystem: (prevVolume.filesystemKind ?? "Disk").uppercased(),
                startedAt: now,
                finishedAt: now,
                durationSeconds: 0,
                outcome: .unexpectedDisconnect,
                totalBytesRead: stats?.bytesRead ?? 0,
                totalBytesWritten: stats?.bytesWritten ?? 0,
                readErrors: stats?.readErrors ?? 0,
                writeErrors: stats?.writeErrors ?? 0,
                readRetries: stats?.readRetries ?? 0,
                volumeKey: volumeKey,
                volumeUsedBytes: prevVolume.volumeUsedBytes
            )
            appendRecord(record)
            events.append(.completed(record))
        }

        previouslyMountedExternal = Dictionary(
            uniqueKeysWithValues: externalVolumes
                .filter { !$0.isWholeDisk && $0.isMounted }
                .map { ($0.bsdName, $0) }
        )

        let activeSessions = nextSessionsByKey.values.sorted { lhs, rhs in
            lhs.detectedAt < rhs.detectedAt
        }

        let shouldPreventSleep = preventSleepEnabled && !activeSessions.isEmpty
        sleepPreventer.setActive(
            shouldPreventSleep,
            reason: "MountWatch: macOS filesystem check in progress"
        )

        let hasUnmountedExternalPartition = externalVolumes.contains { $0.isExternalUnmountedPartition }
        let recommendedInterval: TimeInterval = (!activeSessions.isEmpty || !pendingCompletions.isEmpty || hasUnmountedExternalPartition)
            ? activePollInterval
            : idlePollInterval

        let driveLedgers = historyStore?.loadDriveLedgers() ?? [:]
        enrichPeakSpeedDowngrades(
            &diskLinksCache,
            externalVolumes: externalVolumes,
            driveLedgers: driveLedgers
        )

        var diskContexts = backgroundWorkReader?.detectContexts(
            forExternalVolumes: externalVolumes,
            activeFsckWholeDisks: activeFsckWholeDisks,
            diskActivity: diskActivity,
            now: now
        ) ?? [:]
        for volume in externalVolumes where !volume.isWholeDisk && volume.isLocked {
            let whole = MountWatchFormatters.extractWholeDiskBSDName(from: volume.wholeDiskBSDName)
            if !activeFsckWholeDisks.contains(whole), diskContexts[volume.bsdName] == nil {
                diskContexts[volume.bsdName] = DiskBackgroundContext(kind: .encryptedLocked, detail: nil)
            }
        }

        return TickResult(
            activeSessions: activeSessions,
            externalVolumes: externalVolumes,
            externalDiskStats: diskStatsCache,
            externalDiskLinks: diskLinksCache,
            externalDiskActivity: diskActivity,
            externalDiskContexts: diskContexts,
            volumeBaselines: historyStore?.loadBaselines() ?? [:],
            driveLedgers: driveLedgers,
            hubReports: hubReports,
            discoveredUSB3DriveKeys: discoveredUSB3Keys,
            recentHistory: recentHistory,
            events: events,
            isSleepPrevented: sleepPreventer.isAssertionActive,
            recommendedPollInterval: recommendedInterval,
            physicalDiskBySynthesizedDisk: physicalDiskMap,
            settlingSessions: pendingCompletions.values.map(\.session)
        )
    }

    private func enrichPeakSpeedDowngrades(
        _ links: inout [String: DiskLinkInfo],
        externalVolumes: [DiskVolumeInfo],
        driveLedgers: [String: DriveReliabilityLedger]
    ) {
        let volumesByWholeDisk = Dictionary(grouping: externalVolumes) {
            MountWatchFormatters.extractWholeDiskBSDName(from: $0.wholeDiskBSDName)
        }
        for (wholeDisk, link) in links {
            guard let currentMbps = MountWatchFormatters.parseSpeedMbps(from: link.usbSpeedLabel),
                  let volumes = volumesByWholeDisk[wholeDisk] else {
                continue
            }
            var bestPeakMbps = 0
            var bestPeakLabel: String?
            for vol in volumes {
                let key = CheckHistoryKeys.volumeKey(for: vol, fallbackBSDName: wholeDisk)
                if let ledger = driveLedgers[key],
                   let peakMbps = ledger.peakLinkSpeedMbps,
                   let peakLabel = ledger.peakLinkSpeedLabel,
                   peakMbps >= 5_000,
                   peakMbps > bestPeakMbps {
                    bestPeakMbps = peakMbps
                    bestPeakLabel = peakLabel
                }
            }
            if let bestPeakLabel, currentMbps < bestPeakMbps {
                links[wholeDisk] = link.withDowngradedFromPeak(bestPeakLabel)
            }
        }
    }

    private func updateLiveDiskTelemetryAndLedgers(
        externalVolumes: [DiskVolumeInfo],
        diskStatsCache: [String: IOBlockStorageStats],
        diskLinksCache: [String: DiskLinkInfo],
        activeFsckWholeDisks: Set<String>,
        now: Date,
        events: inout [CheckEvent]
    ) -> [String: DiskLiveActivity] {
        let volumesByWholeDisk = Dictionary(grouping: externalVolumes) {
            MountWatchFormatters.extractWholeDiskBSDName(from: $0.wholeDiskBSDName)
        }
        let presentWholeDisks = Set(volumesByWholeDisk.keys).union(activeFsckWholeDisks)

        for key in previousDiskStatsByWholeDisk.keys where !presentWholeDisks.contains(key) {
            previousDiskStatsByWholeDisk.removeValue(forKey: key)
            creditedStatsByWholeDisk.removeValue(forKey: key)
            lastLiveErrorAlertByWholeDisk.removeValue(forKey: key)
        }

        var activityByWholeDisk: [String: DiskLiveActivity] = [:]

        for wholeDisk in volumesByWholeDisk.keys.sorted() {
            guard let current = diskStatsCache[wholeDisk] else { continue }
            let volumes = volumesByWholeDisk[wholeDisk] ?? []
            let preferredVolume = volumes.first(where: { !$0.isWholeDisk && $0.isMounted })
                ?? volumes.first(where: { !$0.isWholeDisk })
                ?? volumes.first
            guard let preferredVolume, !preferredVolume.isVirtualDiskImage else {
                previousDiskStatsByWholeDisk[wholeDisk] = current
                continue
            }

            let volumeKey = CheckHistoryKeys.volumeKey(for: preferredVolume, fallbackBSDName: wholeDisk)
            let linkSpeed = diskLinksCache[wholeDisk]?.usbSpeedLabel ?? diskLinksCache[wholeDisk]?.protocolName
            let prev = previousDiskStatsByWholeDisk[wholeDisk]

            var readBps = 0.0
            var writeBps = 0.0
            var iops = 0.0

            if let prev {
                let dt = current.sampledAt.timeIntervalSince(prev.sampledAt)
                if dt > 0.05 {
                    let dRead = current.bytesRead >= prev.bytesRead ? Double(current.bytesRead - prev.bytesRead) : 0
                    let dWrite = current.bytesWritten >= prev.bytesWritten ? Double(current.bytesWritten - prev.bytesWritten) : 0
                    let dReadOps = current.readOperations >= prev.readOperations ? Double(current.readOperations - prev.readOperations) : 0
                    let dWriteOps = current.writeOperations >= prev.writeOperations ? Double(current.writeOperations - prev.writeOperations) : 0
                    readBps = dRead / dt
                    writeBps = dWrite / dt
                    iops = (dReadOps + dWriteOps) / dt
                }
            }

            let deltaReadErrors: UInt64
            let deltaWriteErrors: UInt64
            let deltaRetries: UInt64

            if let credited = creditedStatsByWholeDisk[wholeDisk] {
                deltaReadErrors = current.readErrors >= credited.readErrors ? (current.readErrors - credited.readErrors) : current.readErrors
                deltaWriteErrors = current.writeErrors >= credited.writeErrors ? (current.writeErrors - credited.writeErrors) : current.writeErrors
                deltaRetries = current.totalRetries >= credited.retries ? (current.totalRetries - credited.retries) : current.totalRetries
            } else if hasCompletedInitialTick {
                // Newly attached drive after app launch: credit any errors/retries already recorded during probe.
                deltaReadErrors = current.readErrors
                deltaWriteErrors = current.writeErrors
                deltaRetries = current.totalRetries
            } else {
                // Initial tick at app launch: avoid re-crediting stale pre-launch kernel counters.
                deltaReadErrors = 0
                deltaWriteErrors = 0
                deltaRetries = 0
            }
            creditedStatsByWholeDisk[wholeDisk] = (current.readErrors, current.writeErrors, current.totalRetries)

            let deltaReadRetries: UInt64
            let deltaWriteRetries: UInt64
            if let prev {
                deltaReadRetries = current.readRetries >= prev.readRetries ? (current.readRetries - prev.readRetries) : 0
                deltaWriteRetries = current.writeRetries >= prev.writeRetries ? (current.writeRetries - prev.writeRetries) : 0
            } else {
                deltaReadRetries = 0
                deltaWriteRetries = 0
            }

            activityByWholeDisk[wholeDisk] = DiskLiveActivity(
                wholeDiskBSDName: wholeDisk,
                readBytesPerSecond: readBps,
                writeBytesPerSecond: writeBps,
                iops: iops,
                deltaReadErrors: deltaReadErrors,
                deltaWriteErrors: deltaWriteErrors,
                deltaReadRetries: deltaReadRetries,
                deltaWriteRetries: deltaWriteRetries,
                sampledAt: now
            )

            historyStore?.recordDriveObservation(
                volumeKey: volumeKey,
                volumeName: preferredVolume.displayName,
                filesystem: preferredVolume.filesystemKind?.uppercased(),
                deltaReadErrors: deltaReadErrors,
                deltaWriteErrors: deltaWriteErrors,
                deltaRetries: deltaRetries,
                linkSpeedLabel: linkSpeed,
                at: now
            )

            let newErrorCount = deltaReadErrors + deltaWriteErrors
            if newErrorCount > 0,
               !activeFsckWholeDisks.contains(wholeDisk),
               volumes.contains(where: { !$0.isWholeDisk && $0.isMounted }) {
                let lastAlert = lastLiveErrorAlertByWholeDisk[wholeDisk]
                let cooldownElapsed = lastAlert.map { now.timeIntervalSince($0.alertedAt) >= 300 } ?? true
                let errorsClimbed = lastAlert.map { current.totalErrors > $0.errorTotal } ?? true
                if cooldownElapsed && errorsClimbed {
                    lastLiveErrorAlertByWholeDisk[wholeDisk] = (current.totalErrors, now)
                    events.append(
                        .mountedDriveErrorsDetected(
                            MountedDriveErrorEvent(
                                wholeDiskBSDName: wholeDisk,
                                displayName: preferredVolume.displayName,
                                volumeKey: volumeKey,
                                readErrors: current.readErrors,
                                writeErrors: current.writeErrors,
                                deltaErrors: newErrorCount,
                                occurredAt: now
                            )
                        )
                    )
                }
            }

            previousDiskStatsByWholeDisk[wholeDisk] = current
        }

        hasCompletedInitialTick = true
        return activityByWholeDisk
    }

    private func enrichDiskLinks(_ links: inout [String: DiskLinkInfo], with hubReports: [USBHubReport]) {
        for report in hubReports {
            var pathByDisk: [String: (hubName: String?, depth: Int, portLimit: Int?, faultCount: Int, isThrottled: Bool)] = [:]
            func walk(_ node: USBHubDeviceNode, depth: Int, nearestHubName: String?) {
                if node.isStorageDrive, let bsd = node.wholeDiskBSDName {
                    pathByDisk[bsd] = (
                        hubName: nearestHubName ?? (report.attachedWholeDiskBSDNames.count >= 2 ? report.displayName : nil),
                        depth: depth,
                        portLimit: node.portLimitMilliAmps,
                        faultCount: report.totalFaults.totalFaults,
                        isThrottled: node.isThrottledUSB3
                    )
                }
                let nextDepth = node.isHub ? depth + 1 : depth
                let nextHub = node.isHub ? node.name : nearestHubName
                for child in node.children {
                    walk(child, depth: nextDepth, nearestHubName: nextHub)
                }
            }
            for root in report.rootNodes {
                walk(root, depth: 0, nearestHubName: nil)
            }

            for (bsd, info) in pathByDisk {
                if let existing = links[bsd] {
                    links[bsd] = DiskLinkInfo(
                        wholeDiskBSDName: existing.wholeDiskBSDName,
                        protocolName: existing.protocolName,
                        usbSpeedLabel: existing.usbSpeedLabel,
                        isDegradedUSB2: existing.isDegradedUSB2 || info.isThrottled,
                        isUSB4Tunnel: existing.isUSB4Tunnel,
                        busCurrentMilliAmps: existing.busCurrentMilliAmps,
                        hubName: info.hubName,
                        hubDepth: info.depth,
                        macPortLabel: report.macPortLabel,
                        portCurrentLimitMilliAmps: info.portLimit,
                        portFaultCount: info.faultCount
                    )
                }
            }
        }
    }

    private func collectDiscoveredUSB3Keys(
        hubReports: [USBHubReport],
        externalVolumes: [DiskVolumeInfo],
        diskLinks: [String: DiskLinkInfo]
    ) -> Set<String> {
        var keys: Set<String> = []
        let volumeByWholeDisk: [String: DiskVolumeInfo] = Dictionary(
            externalVolumes.map { (MountWatchFormatters.extractWholeDiskBSDName(from: $0.wholeDiskBSDName), $0) },
            uniquingKeysWith: { first, second in
                (!first.isWholeDisk) ? first : second
            }
        )

        for (wholeDisk, link) in diskLinks where !link.isDegradedUSB2 && (link.usbSpeedLabel?.contains("Gbps") == true) {
            if let vol = volumeByWholeDisk[wholeDisk] {
                keys.insert(CheckHistoryKeys.volumeKey(for: vol, fallbackBSDName: wholeDisk))
            }
        }

        func walkNodes(_ nodes: [USBHubDeviceNode]) {
            for node in nodes {
                if node.isStorageDrive && (node.isUSB3Capable || (!node.isDegradedUSB2 && (node.speedLabel?.contains("Gbps") == true))) {
                    if let serial = node.usbSerialNumber, !serial.isEmpty {
                        keys.insert(serial)
                    }
                    if let bsd = node.wholeDiskBSDName, let vol = volumeByWholeDisk[bsd] {
                        keys.insert(CheckHistoryKeys.volumeKey(for: vol, fallbackBSDName: bsd))
                    }
                }
                walkNodes(node.children)
            }
        }
        for report in hubReports {
            walkNodes(report.rootNodes)
        }
        return keys
    }

    private func shouldTrackFsck(
        for matchedVolume: DiskVolumeInfo?,
        wholeDisk: String?,
        in volumes: [DiskVolumeInfo],
        physicalDiskMap: [String: String] = [:]
    ) -> Bool {
        if let matchedVolume {
            if matchedVolume.isInternal || matchedVolume.isSystemHiddenMount || isIgnored(matchedVolume) {
                return false
            }
            if matchedVolume.isVirtualDiskImage && !includeMountedDiskImages {
                return false
            }
        }

        if let wholeDisk {
            let normalizedWhole = MountWatchFormatters.extractWholeDiskBSDName(from: wholeDisk)
            var relatedWholeDisks: Set<String> = [normalizedWhole]
            if let physical = physicalDiskMap[normalizedWhole] {
                relatedWholeDisks.insert(physical)
            }
            for (synth, phys) in physicalDiskMap where phys == normalizedWhole {
                relatedWholeDisks.insert(synth)
            }
            let related = volumes.filter {
                relatedWholeDisks.contains($0.wholeDiskBSDName) || relatedWholeDisks.contains($0.bsdName)
            }
            if related.contains(where: \.isInternal) {
                return false
            }
            if !includeMountedDiskImages && related.contains(where: \.isVirtualDiskImage) {
                return false
            }
        }

        return true
    }

    private func isIgnored(_ volume: DiskVolumeInfo) -> Bool {
        guard !ignoredVolumeIdentifiers.isEmpty else { return false }
        let needles = Set(ignoredVolumeIdentifiers.map { $0.lowercased() })
        let candidates = [
            volume.displayName,
            volume.volumeName,
            volume.volumeUUID,
            volume.bsdName,
            volume.wholeDiskBSDName,
        ]
        .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        .filter { !$0.isEmpty }
        return candidates.contains { needles.contains($0) }
    }

    private func appendRecord(_ record: CompletedCheckRecord) {
        if let existingIdx = recentHistory.firstIndex(where: { CheckHistoryKeys.canCoalesce(existing: $0, incoming: record) }) {
            recentHistory.remove(at: existingIdx)
        }
        recentHistory.insert(record, at: 0)
        if recentHistory.count > maxCompletedHistory {
            recentHistory.removeLast(recentHistory.count - maxCompletedHistory)
        }
        historyStore?.recordCompletion(record, includeInlineErrors: false)
    }

    private func sessionKey(for process: FsckProcessInfo) -> String {
        "\(process.pid)-\(process.targetPartitionBSDName ?? "unknown")"
    }

    private func resolveVolume(
        for process: FsckProcessInfo,
        in volumes: [DiskVolumeInfo],
        physicalDiskMap: [String: String] = [:]
    ) -> DiskVolumeInfo? {
        if let partition = process.targetPartitionBSDName,
           let exact = volumes.first(where: { $0.bsdName == partition }) {
            return exact
        }
        if let wholeDisk = process.wholeDiskBSDName {
            let normalized = MountWatchFormatters.extractWholeDiskBSDName(from: wholeDisk)
            if let whole = volumes.first(where: { $0.wholeDiskBSDName == normalized || $0.bsdName == normalized }) {
                return whole
            }
            let matchingSynthesized = Set(physicalDiskMap.filter { $0.value == normalized }.keys)
            if !matchingSynthesized.isEmpty {
                if let leaf = volumes.first(where: { !$0.isWholeDisk && !$0.isNonMountableContainerOrScheme && matchingSynthesized.contains($0.wholeDiskBSDName) }) {
                    return leaf
                }
                if let whole = volumes.first(where: { matchingSynthesized.contains($0.wholeDiskBSDName) }) {
                    return whole
                }
            }
        }
        return nil
    }

    private func updateSession(
        previous: ActiveCheckSession,
        process: FsckProcessInfo,
        volume: DiskVolumeInfo?,
        currentStats: IOBlockStorageStats?,
        linkInfo: DiskLinkInfo?,
        baseline: VolumeCheckBaseline?,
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

        let estimated = baseline.flatMap {
            CheckHistoryKeys.estimateProgress(
                bytesScanned: currentStats?.bytesRead ?? previous.latestStats?.bytesRead ?? 0,
                elapsedSeconds: process.elapsedSeconds,
                readBytesPerSecond: readBps,
                baseline: $0
            )
        }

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
            linkInfo: linkInfo,
            estimatedProgress: estimated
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
        physicalDiskMap: [String: String],
        now: Date
    ) -> CheckOutcome? {
        let partitionName = pending.session.partitionBSDName
        let wholeDiskName = pending.session.wholeDiskBSDName

        if let partition = volumes.first(where: { $0.bsdName == partitionName }),
           let volumePath = partition.volumePath {
            return .mounted(volumePath)
        }

        // fsck_apfs targets the physical store, which never mounts itself; its synthesized volumes do.
        if let volumePath = volumes.first(where: {
            physicalDiskMap[$0.wholeDiskBSDName] == wholeDiskName && $0.isMounted && !$0.isSystemHiddenMount
        })?.volumePath {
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

public enum MountSafetyGuard: Sendable {
    public static func blockingFsckProcess(
        forPartitionBSDName partitionBSDName: String,
        wholeDiskBSDName: String,
        activeProcesses: [FsckProcessInfo],
        physicalDiskMap: [String: String] = [:]
    ) -> FsckProcessInfo? {
        let normalizedWhole = MountWatchFormatters.extractWholeDiskBSDName(from: wholeDiskBSDName)
        var equivalentWholeDisks: Set<String> = [normalizedWhole]
        if let physical = physicalDiskMap[normalizedWhole] {
            equivalentWholeDisks.insert(physical)
        }
        for (synthesized, physical) in physicalDiskMap where physical == normalizedWhole || physical == physicalDiskMap[normalizedWhole] {
            equivalentWholeDisks.insert(synthesized)
        }

        return activeProcesses.first { process in
            if process.targetPartitionBSDName == partitionBSDName {
                return true
            }
            if let procWhole = process.wholeDiskBSDName {
                let normalizedProcWhole = MountWatchFormatters.extractWholeDiskBSDName(from: procWhole)
                return equivalentWholeDisks.contains(normalizedProcWhole)
            }
            return false
        }
    }
}
