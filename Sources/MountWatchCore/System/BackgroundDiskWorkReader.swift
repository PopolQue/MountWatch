import Darwin
import Foundation

public protocol VolumeCapacityReading: Sendable {
    func readCapacity(forVolumePath url: URL) -> (totalBytes: UInt64, freeBytes: UInt64)?
}

public final class SystemVolumeCapacityReader: VolumeCapacityReading {
    public init() {}

    public func readCapacity(forVolumePath url: URL) -> (totalBytes: UInt64, freeBytes: UInt64)? {
        var st = statfs()
        guard statfs(url.path, &st) == 0 else { return nil }
        let blockSize = UInt64(st.f_bsize)
        guard blockSize > 0, st.f_blocks > 0 else { return nil }
        let total = UInt64(st.f_blocks) &* blockSize
        let free = UInt64(st.f_bavail) &* blockSize
        return (total, free)
    }
}

public enum BackgroundWorkParser: Sendable {
    public struct TmutilStatus: Sendable, Equatable {
        public let isRunning: Bool
        public let destinationMountPoint: String?
        public let percent: Double?

        public init(isRunning: Bool, destinationMountPoint: String?, percent: Double?) {
            self.isRunning = isRunning
            self.destinationMountPoint = destinationMountPoint
            self.percent = percent
        }
    }

    public static func parseTmutilStatus(_ output: String) -> TmutilStatus {
        var isRunning = false
        var mountPoint: String?
        var percent: Double?

        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("Running =") {
                isRunning = line.contains("1")
            } else if line.hasPrefix("DestinationMountPoint =") {
                mountPoint = extractPlistStringValue(afterEqualsIn: line)
            } else if line.hasPrefix("Percent =") || line.hasPrefix("\"_raw_totalBytes\"") {
                if line.hasPrefix("Percent ="),
                   let rawVal = extractPlistStringValue(afterEqualsIn: line),
                   let parsed = Double(rawVal) {
                    percent = parsed
                }
            }
        }

        return TmutilStatus(
            isRunning: isRunning,
            destinationMountPoint: mountPoint,
            percent: percent
        )
    }

    public static func parseMdutilIndexingEnabled(_ output: String) -> Bool {
        let lower = output.lowercased()
        if lower.contains("indexing disabled") {
            return false
        }
        return lower.contains("indexing enabled")
    }

    private static func extractPlistStringValue(afterEqualsIn line: String) -> String? {
        guard let eqIndex = line.firstIndex(of: "=") else { return nil }
        var value = String(line[line.index(after: eqIndex)...])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasSuffix(";") {
            value.removeLast()
        }
        value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("\""), value.hasSuffix("\""), value.count >= 2 {
            value.removeFirst()
            value.removeLast()
        }
        return value.isEmpty ? nil : value
    }
}

public protocol BackgroundDiskWorkReading: Sendable {
    func detectContexts(
        forExternalVolumes volumes: [DiskVolumeInfo],
        activeFsckWholeDisks: Set<String>,
        diskActivity: [String: DiskLiveActivity],
        now: Date
    ) -> [String: DiskBackgroundContext]
}

public final class SystemBackgroundDiskWorkReader: BackgroundDiskWorkReading, @unchecked Sendable {
    private let processScanner = SystemProcessScanner()
    private let lock = NSLock()
    private var lastTmutilQueryAt: Date?
    private var cachedTmutilStatus: BackgroundWorkParser.TmutilStatus?
    private var spotlightEnabledCache: [String: (enabled: Bool, checkedAt: Date)] = [:]

    public init() {}

    public func detectContexts(
        forExternalVolumes volumes: [DiskVolumeInfo],
        activeFsckWholeDisks: Set<String>,
        diskActivity: [String: DiskLiveActivity],
        now: Date
    ) -> [String: DiskBackgroundContext] {
        var contexts: [String: DiskBackgroundContext] = [:]

        for volume in volumes where !volume.isWholeDisk && !volume.isMounted && volume.isEncrypted {
            let whole = MountWatchFormatters.extractWholeDiskBSDName(from: volume.wholeDiskBSDName)
            if !activeFsckWholeDisks.contains(whole) {
                contexts[volume.bsdName] = DiskBackgroundContext(kind: .encryptedLocked, detail: nil)
            }
        }

        let mountedExternal = volumes.filter { !$0.isWholeDisk && $0.isMounted && !$0.isVirtualDiskImage }
        guard !mountedExternal.isEmpty else { return contexts }

        let pids = processScanner.pidsForProcessNames(["backupd", "mds_stores"])

        // 1. Time Machine (`backupd` active)
        if !(pids["backupd"] ?? []).isEmpty, let tmStatus = readTmutilStatusRateLimited(now: now), tmStatus.isRunning {
            if let destPath = tmStatus.destinationMountPoint {
                let normalizedDest = URL(fileURLWithPath: destPath).standardizedFileURL.path
                for volume in mountedExternal {
                    guard let volPath = volume.volumePath?.standardizedFileURL.path else { continue }
                    if volPath == normalizedDest || normalizedDest.hasPrefix(volPath + "/") {
                        let detail: String? = tmStatus.percent.map { pct in
                            let bounded = min(100, max(0, Int((pct * 100.0).rounded())))
                            return "\(bounded)%"
                        }
                        contexts[volume.bsdName] = DiskBackgroundContext(kind: .timeMachine, detail: detail)
                    }
                }
            }
        }

        // 2. Spotlight indexing (`mds_stores` busy while a mounted volume has active I/O)
        let mdsPIDs = pids["mds_stores"] ?? []
        if !mdsPIDs.isEmpty {
            let activeVolumes = mountedExternal.filter { vol in
                let whole = MountWatchFormatters.extractWholeDiskBSDName(from: vol.wholeDiskBSDName)
                guard !activeFsckWholeDisks.contains(whole), contexts[vol.bsdName] == nil else {
                    return false
                }
                return (diskActivity[whole]?.totalBytesPerSecond ?? 0) >= 500_000
            }

            if !activeVolumes.isEmpty, isMdsStoresBusy(pids: mdsPIDs) {
                for vol in activeVolumes {
                    guard let path = vol.volumePath?.standardizedFileURL.path else { continue }
                    if isSpotlightEnabled(forMountPath: path, now: now) {
                        contexts[vol.bsdName] = DiskBackgroundContext(kind: .spotlightIndexing, detail: nil)
                    }
                }
            }
        }

        return contexts
    }

    private func readTmutilStatusRateLimited(now: Date) -> BackgroundWorkParser.TmutilStatus? {
        let cached: BackgroundWorkParser.TmutilStatus? = lock.withLock {
            if let last = lastTmutilQueryAt, now.timeIntervalSince(last) < 10.0 {
                return cachedTmutilStatus
            }
            return nil
        }
        if let cached { return cached }

        guard let result = SubprocessRunner.run(
            executableURL: URL(fileURLWithPath: "/usr/bin/tmutil"),
            arguments: ["status"],
            timeoutSeconds: 3.0
        ), !result.timedOut, result.exitCode == 0,
           let text = String(data: result.stdout, encoding: .utf8) else {
            return nil
        }

        let parsed = BackgroundWorkParser.parseTmutilStatus(text)
        lock.withLock {
            lastTmutilQueryAt = now
            cachedTmutilStatus = parsed
        }
        return parsed
    }

    private func isMdsStoresBusy(pids: [Int32]) -> Bool {
        let pidList = pids.map(String.init).joined(separator: ",")
        guard let result = SubprocessRunner.run(
            executableURL: URL(fileURLWithPath: "/bin/ps"),
            arguments: ["-p", pidList, "-o", "pcpu="],
            environment: ["LC_ALL": "C", "LANG": "C"],
            timeoutSeconds: 1.5
        ), !result.timedOut, result.exitCode == 0,
           let text = String(data: result.stdout, encoding: .utf8) else {
            return false
        }

        let totalCPU = text
            .components(separatedBy: .newlines)
            .compactMap { Double($0.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")) }
            .reduce(0, +)
        return totalCPU >= 10.0
    }

    private func isSpotlightEnabled(forMountPath path: String, now: Date) -> Bool {
        let cached: Bool? = lock.withLock {
            if let entry = spotlightEnabledCache[path], now.timeIntervalSince(entry.checkedAt) < 300 {
                return entry.enabled
            }
            return nil
        }
        if let cached { return cached }

        guard let result = SubprocessRunner.run(
            executableURL: URL(fileURLWithPath: "/usr/bin/mdutil"),
            arguments: ["-s", path],
            timeoutSeconds: 2.0
        ), !result.timedOut,
           let text = String(data: result.stdout, encoding: .utf8) else {
            return false
        }

        let enabled = BackgroundWorkParser.parseMdutilIndexingEnabled(text)
        lock.withLock {
            spotlightEnabledCache[path] = (enabled, now)
        }
        return enabled
    }
}
