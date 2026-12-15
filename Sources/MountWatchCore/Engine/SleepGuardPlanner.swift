import Foundation

public struct SleepUnmountCandidate: Sendable, Equatable {
    public let wholeDiskBSDName: String
    public let volumeKeys: [String]
    public let displayNames: [String]
    public let volumeBSDNames: [String]
    public let volumePaths: [URL]

    public init(
        wholeDiskBSDName: String,
        volumeKeys: [String],
        displayNames: [String],
        volumeBSDNames: [String],
        volumePaths: [URL]
    ) {
        self.wholeDiskBSDName = wholeDiskBSDName
        self.volumeKeys = volumeKeys
        self.displayNames = displayNames
        self.volumeBSDNames = volumeBSDNames
        self.volumePaths = volumePaths
    }
}

public struct SleepUnmountPlan: Sendable, Equatable {
    public let candidates: [SleepUnmountCandidate]
    public let skippedForFsckNames: [String]

    public init(candidates: [SleepUnmountCandidate], skippedForFsckNames: [String]) {
        self.candidates = candidates
        self.skippedForFsckNames = skippedForFsckNames
    }
}

public enum SleepGuardPlanner: Sendable {
    public static func planSleepUnmounts(
        externalVolumes: [DiskVolumeInfo],
        activeProcesses: [FsckProcessInfo],
        settings: MountWatchSettings
    ) -> SleepUnmountPlan {
        guard settings.sleepGuardMode != .off else {
            return SleepUnmountPlan(candidates: [], skippedForFsckNames: [])
        }

        let mountedLeaves = externalVolumes.filter { volume in
            !volume.isInternal
                && !volume.isWholeDisk
                && !volume.isVirtualDiskImage
                && !volume.isSystemHiddenMount
                && !volume.isNonMountableContainerOrScheme
                && volume.isMounted
        }

        let grouped = Dictionary(grouping: mountedLeaves) { volume in
            MountWatchFormatters.extractWholeDiskBSDName(from: volume.wholeDiskBSDName)
        }

        var candidates: [SleepUnmountCandidate] = []
        var skippedForFsckNames: [String] = []

        for wholeDisk in grouped.keys.sorted() {
            guard let volumes = grouped[wholeDisk], !volumes.isEmpty else { continue }

            let eligibleForPolicy: Bool
            switch settings.sleepGuardMode {
            case .off:
                eligibleForPolicy = false
            case .allExternal:
                eligibleForPolicy = volumes.allSatisfy { vol in
                    let key = CheckHistoryKeys.volumeKey(for: vol, fallbackBSDName: vol.bsdName)
                    return settings.shouldUnmountOnSleep(volumeKey: key)
                }
            case .selectedDrives:
                eligibleForPolicy = volumes.contains { vol in
                    let key = CheckHistoryKeys.volumeKey(for: vol, fallbackBSDName: vol.bsdName)
                    return settings.shouldUnmountOnSleep(volumeKey: key)
                }
            }
            guard eligibleForPolicy else { continue }

            let isBlockedByFsck = volumes.contains { vol in
                MountSafetyGuard.blockingFsckProcess(
                    forPartitionBSDName: vol.bsdName,
                    wholeDiskBSDName: wholeDisk,
                    activeProcesses: activeProcesses
                ) != nil
            }
            if isBlockedByFsck {
                skippedForFsckNames.append(contentsOf: volumes.map(\.displayName))
                continue
            }

            let keys = volumes.map { CheckHistoryKeys.volumeKey(for: $0, fallbackBSDName: $0.bsdName) }
            let names = volumes.map(\.displayName)
            let bsdNames = volumes.map(\.bsdName)
            let paths = volumes.compactMap(\.volumePath)

            candidates.append(
                SleepUnmountCandidate(
                    wholeDiskBSDName: wholeDisk,
                    volumeKeys: keys,
                    displayNames: names,
                    volumeBSDNames: bsdNames,
                    volumePaths: paths
                )
            )
        }

        return SleepUnmountPlan(candidates: candidates, skippedForFsckNames: skippedForFsckNames)
    }

    public static func planWakeRemounts(
        previouslyUnmountedKeys: Set<String>,
        currentExternalVolumes: [DiskVolumeInfo],
        activeProcesses: [FsckProcessInfo]
    ) -> [DiskVolumeInfo] {
        guard !previouslyUnmountedKeys.isEmpty else { return [] }

        return currentExternalVolumes.filter { volume in
            guard volume.isExternalUnmountedPartition, !volume.isVirtualDiskImage else {
                return false
            }
            let key = CheckHistoryKeys.volumeKey(for: volume, fallbackBSDName: volume.bsdName)
            guard previouslyUnmountedKeys.contains(key) else {
                return false
            }
            return MountSafetyGuard.blockingFsckProcess(
                forPartitionBSDName: volume.bsdName,
                wholeDiskBSDName: volume.wholeDiskBSDName,
                activeProcesses: activeProcesses
            ) == nil
        }
    }
}
