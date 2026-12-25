import Foundation

public struct SleepUnmountCandidate: Sendable, Equatable {
    public let wholeDiskBSDName: String
    public let volumeKeys: [String]
    public let displayNames: [String]
    public let volumeBSDNames: [String]
    public let volumePaths: [URL]
    public let unmountWholeDisk: Bool

    public init(
        wholeDiskBSDName: String,
        volumeKeys: [String],
        displayNames: [String],
        volumeBSDNames: [String],
        volumePaths: [URL],
        unmountWholeDisk: Bool = true
    ) {
        self.wholeDiskBSDName = wholeDiskBSDName
        self.volumeKeys = volumeKeys
        self.displayNames = displayNames
        self.volumeBSDNames = volumeBSDNames
        self.volumePaths = volumePaths
        self.unmountWholeDisk = unmountWholeDisk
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
        settings: MountWatchSettings,
        physicalDiskMap: [String: String] = [:]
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

            let targetVolumes: [DiskVolumeInfo]
            let unmountWholeDisk: Bool

            switch settings.sleepGuardMode {
            case .off:
                continue
            case .allExternal:
                let allAllowed = volumes.allSatisfy { vol in
                    let key = CheckHistoryKeys.volumeKey(for: vol, fallbackBSDName: vol.bsdName)
                    return settings.shouldUnmountOnSleep(volumeKey: key)
                }
                guard allAllowed else { continue }
                targetVolumes = volumes
                unmountWholeDisk = true
            case .selectedDrives:
                let excluded = Set(settings.sleepGuardExcludedVolumeKeys)
                let selected = volumes.filter { vol in
                    let key = CheckHistoryKeys.volumeKey(for: vol, fallbackBSDName: vol.bsdName)
                    return settings.shouldUnmountOnSleep(volumeKey: key) && !excluded.contains(key)
                }
                guard !selected.isEmpty else { continue }
                targetVolumes = selected
                unmountWholeDisk = (selected.count == volumes.count)
            }

            let isBlockedByFsck = targetVolumes.contains { vol in
                MountSafetyGuard.blockingFsckProcess(
                    forPartitionBSDName: vol.bsdName,
                    wholeDiskBSDName: wholeDisk,
                    activeProcesses: activeProcesses,
                    physicalDiskMap: physicalDiskMap
                ) != nil
            }
            if isBlockedByFsck {
                skippedForFsckNames.append(contentsOf: targetVolumes.map(\.displayName))
                continue
            }

            let keys = targetVolumes.map { CheckHistoryKeys.volumeKey(for: $0, fallbackBSDName: $0.bsdName) }
            let names = targetVolumes.map(\.displayName)
            let bsdNames = targetVolumes.map(\.bsdName)
            let paths = targetVolumes.compactMap(\.volumePath)

            candidates.append(
                SleepUnmountCandidate(
                    wholeDiskBSDName: wholeDisk,
                    volumeKeys: keys,
                    displayNames: names,
                    volumeBSDNames: bsdNames,
                    volumePaths: paths,
                    unmountWholeDisk: unmountWholeDisk
                )
            )
        }

        return SleepUnmountPlan(candidates: candidates, skippedForFsckNames: skippedForFsckNames)
    }

    public static func planWakeRemounts(
        previouslyUnmountedKeys: Set<String>,
        currentExternalVolumes: [DiskVolumeInfo],
        activeProcesses: [FsckProcessInfo],
        physicalDiskMap: [String: String] = [:]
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
                activeProcesses: activeProcesses,
                physicalDiskMap: physicalDiskMap
            ) == nil
        }
    }

    public static func alreadyMountedKeys(
        from previouslyUnmountedKeys: Set<String>,
        in currentExternalVolumes: [DiskVolumeInfo]
    ) -> Set<String> {
        guard !previouslyUnmountedKeys.isEmpty else { return [] }
        var mounted: Set<String> = []
        for volume in currentExternalVolumes where !volume.isWholeDisk && volume.isMounted {
            let key = CheckHistoryKeys.volumeKey(for: volume, fallbackBSDName: volume.bsdName)
            if previouslyUnmountedKeys.contains(key) {
                mounted.insert(key)
            }
        }
        return mounted
    }
}
