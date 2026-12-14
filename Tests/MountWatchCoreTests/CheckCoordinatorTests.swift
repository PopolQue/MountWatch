import Foundation
import Testing
@testable import MountWatchCore

private final class MockProcessScanner: ProcessScanning, @unchecked Sendable {
    var processes: [FsckProcessInfo] = []
    func scanFsckProcesses() -> [FsckProcessInfo] { processes }
}

private final class MockDiskCatalog: DiskCatalogProviding, @unchecked Sendable {
    var volumes: [DiskVolumeInfo] = []
    func currentVolumes() -> [DiskVolumeInfo] { volumes }
    func volume(forBSDName bsdName: String) -> DiskVolumeInfo? {
        volumes.first { $0.bsdName == bsdName }
    }
    func start(onChange: @escaping @Sendable () -> Void) {}
    func stop() {}
}

private final class MockStatsReader: DiskStatsReading, @unchecked Sendable {
    var statsByDisk: [String: IOBlockStorageStats] = [:]
    func readStats(forWholeDiskBSDName wholeDiskBSDName: String, at timestamp: Date) -> IOBlockStorageStats? {
        statsByDisk[wholeDiskBSDName]
    }
}

private final class MockSleepPreventer: SleepPreventing, @unchecked Sendable {
    var isAssertionActive: Bool = false
    var transitions: [Bool] = []
    func setActive(_ active: Bool, reason: String) {
        if isAssertionActive != active {
            isAssertionActive = active
            transitions.append(active)
        }
    }
}

@Suite("CheckCoordinator")
struct CheckCoordinatorTests {
    private func makeUnmountedLaCie() -> DiskVolumeInfo {
        DiskVolumeInfo(
            bsdName: "disk4s1",
            wholeDiskBSDName: "disk4",
            volumeName: "LaCie",
            deviceVendor: "LaCie",
            deviceModel: "Rugged USB-C",
            mediaSizeBytes: 2_000_397_795_328,
            filesystemKind: "exfat",
            volumePath: nil,
            volumeUUID: "00000000-1111-2222-3333-444444444444",
            isInternal: false,
            isMountable: true,
            isWholeDisk: false,
            isWritable: true
        )
    }

    private func makeFsckProcess(cpu: Double = 4.9, elapsed: TimeInterval = 60) -> FsckProcessInfo {
        FsckProcessInfo(
            pid: 21910,
            ppid: 125,
            executableName: "fsck_exfat",
            filesystemDisplayName: "exFAT",
            mode: .autoRepair,
            targetPartitionBSDName: "disk4s1",
            wholeDiskBSDName: "disk4",
            cpuPercent: cpu,
            elapsedSeconds: elapsed,
            processState: "U",
            rawCommand: "/System/Library/Filesystems/exfat.fs/Contents/Resources/./fsck_exfat -y /dev/rdisk4s1",
            isSystemTriggered: true
        )
    }

    @Test("Active check lifecycle, throughput, health degradation, and mount completion")
    func activeCheckLifecycleThroughputHealthAndMountCompletion() {
        let scanner = MockProcessScanner()
        let catalog = MockDiskCatalog()
        let statsReader = MockStatsReader()
        let sleepPreventer = MockSleepPreventer()

        let coordinator = CheckCoordinator(
            processScanner: scanner,
            diskCatalog: catalog,
            statsReader: statsReader,
            sleepPreventer: sleepPreventer,
            completionGracePeriod: 5.0,
            stallThresholdSeconds: 45.0
        )

        let t0 = Date(timeIntervalSince1970: 1_000)
        catalog.volumes = [makeUnmountedLaCie()]
        scanner.processes = [makeFsckProcess()]
        statsReader.statsByDisk["disk4"] = IOBlockStorageStats(
            wholeDiskBSDName: "disk4",
            bytesRead: 10_000_000,
            bytesWritten: 0,
            readOperations: 100,
            writeOperations: 0,
            readErrors: 0,
            writeErrors: 0,
            readRetries: 0,
            writeRetries: 0,
            sampledAt: t0
        )

        let tick1 = coordinator.tick(now: t0)
        #expect(tick1.activeSessions.count == 1)
        #expect(tick1.isSleepPrevented)
        #expect(tick1.recommendedPollInterval == 1.0)
        #expect(tick1.events.count == 1)
        if case .started(let session) = tick1.events[0] {
            #expect(session.displayVolumeName == "LaCie")
            #expect(session.health == .healthy)
        } else {
            Issue.record("Expected .started event")
        }

        // Tick 2: +2s, +36 MB read -> 18 MB/s
        let t1 = t0.addingTimeInterval(2)
        statsReader.statsByDisk["disk4"] = IOBlockStorageStats(
            wholeDiskBSDName: "disk4",
            bytesRead: 46_000_000,
            bytesWritten: 0,
            readOperations: 380,
            writeOperations: 0,
            readErrors: 0,
            writeErrors: 0,
            readRetries: 0,
            writeRetries: 0,
            sampledAt: t1
        )
        let tick2 = coordinator.tick(now: t1)
        #expect(abs(tick2.activeSessions[0].readBytesPerSecond - 18_000_000) < 1.0)
        #expect(abs(tick2.activeSessions[0].iops - 140) < 0.1)
        #expect(tick2.activeSessions[0].throughputHistory.count == 2)

        // Tick 3: Hardware read errors appear -> healthDegraded event
        let t2 = t1.addingTimeInterval(1)
        statsReader.statsByDisk["disk4"] = IOBlockStorageStats(
            wholeDiskBSDName: "disk4",
            bytesRead: 46_500_000,
            bytesWritten: 0,
            readOperations: 385,
            writeOperations: 0,
            readErrors: 2,
            writeErrors: 0,
            readRetries: 1,
            writeRetries: 0,
            sampledAt: t2
        )
        let tick3 = coordinator.tick(now: t2)
        #expect(tick3.activeSessions[0].health == .hardwareErrors(readErrors: 2, writeErrors: 0))
        #expect(tick3.events.count == 1)
        if case .healthDegraded(let session, let previous) = tick3.events[0] {
            #expect(previous == .healthy)
            #expect(session.health.severity == .critical)
        } else {
            Issue.record("Expected .healthDegraded event")
        }

        // Tick 4: fsck exits and volume mounts at /Volumes/LaCie
        let t3 = t2.addingTimeInterval(2)
        scanner.processes = []
        let mountedURL = URL(fileURLWithPath: "/Volumes/LaCie")
        catalog.volumes = [
            DiskVolumeInfo(
                bsdName: "disk4s1",
                wholeDiskBSDName: "disk4",
                volumeName: "LaCie",
                deviceVendor: "LaCie",
                deviceModel: "Rugged USB-C",
                mediaSizeBytes: 2_000_397_795_328,
                filesystemKind: "exfat",
                volumePath: mountedURL,
                volumeUUID: "00000000-1111-2222-3333-444444444444",
                isInternal: false,
                isMountable: true,
                isWholeDisk: false,
                isWritable: true
            )
        ]

        let tick4 = coordinator.tick(now: t3)
        #expect(tick4.activeSessions.isEmpty)
        #expect(!tick4.isSleepPrevented)
        #expect(tick4.recentHistory.count == 1)
        #expect(tick4.recentHistory[0].outcome == .mounted(mountedURL))
        #expect(sleepPreventer.transitions == [true, false])
    }

    @Test("Stalled detection and failed-to-mount outcome after grace period")
    func stalledVsVerifyingMetadataAndDisconnectOutcomes() {
        let scanner = MockProcessScanner()
        let catalog = MockDiskCatalog()
        let statsReader = MockStatsReader()
        let sleepPreventer = MockSleepPreventer()

        let coordinator = CheckCoordinator(
            processScanner: scanner,
            diskCatalog: catalog,
            statsReader: statsReader,
            sleepPreventer: sleepPreventer,
            completionGracePeriod: 5.0,
            stallThresholdSeconds: 45.0
        )

        let t0 = Date(timeIntervalSince1970: 2_000)
        catalog.volumes = [makeUnmountedLaCie()]
        scanner.processes = [makeFsckProcess(cpu: 0.3)]
        let flatStats = IOBlockStorageStats(
            wholeDiskBSDName: "disk4",
            bytesRead: 5_000_000,
            bytesWritten: 0,
            readOperations: 50,
            writeOperations: 0,
            readErrors: 0,
            writeErrors: 0,
            readRetries: 0,
            writeRetries: 0,
            sampledAt: t0
        )
        statsReader.statsByDisk["disk4"] = flatStats
        _ = coordinator.tick(now: t0)

        // After 50s of zero I/O and low CPU -> stalled
        let t1 = t0.addingTimeInterval(50)
        statsReader.statsByDisk["disk4"] = IOBlockStorageStats(
            wholeDiskBSDName: "disk4",
            bytesRead: 5_000_000,
            bytesWritten: 0,
            readOperations: 50,
            writeOperations: 0,
            readErrors: 0,
            writeErrors: 0,
            readRetries: 0,
            writeRetries: 0,
            sampledAt: t1
        )
        let stalledTick = coordinator.tick(now: t1)
        #expect(stalledTick.activeSessions[0].health == .stalled(seconds: 50))

        // If fsck exits and disk remains unmounted past grace period -> .failedToMount
        let t2 = t1.addingTimeInterval(1)
        scanner.processes = []
        let pendingTick = coordinator.tick(now: t2)
        #expect(pendingTick.recentHistory.isEmpty)

        let t3 = t2.addingTimeInterval(6)
        let failedTick = coordinator.tick(now: t3)
        #expect(failedTick.recentHistory.first?.outcome == .failedToMount)
    }

    @Test("Ignores fsck on virtual disk images and internal disks")
    func ignoresFsckOnVirtualDiskImagesAndInternalDisks() {
        let scanner = MockProcessScanner()
        let catalog = MockDiskCatalog()
        let statsReader = MockStatsReader()
        let sleepPreventer = MockSleepPreventer()

        let coordinator = CheckCoordinator(
            processScanner: scanner,
            diskCatalog: catalog,
            statsReader: statsReader,
            sleepPreventer: sleepPreventer
        )

        let dmgVolume = DiskVolumeInfo(
            bsdName: "disk11s1",
            wholeDiskBSDName: "disk11",
            volumeName: "MountWatch-0.2.0",
            deviceVendor: "Apple",
            deviceModel: "Disk Image",
            mediaSizeBytes: 50_000_000,
            filesystemKind: "apfs",
            volumePath: nil,
            volumeUUID: nil,
            isInternal: false,
            isMountable: true,
            isWholeDisk: false,
            isWritable: true,
            protocolName: "Disk Image"
        )
        let internalVolume = DiskVolumeInfo(
            bsdName: "disk3s1",
            wholeDiskBSDName: "disk3",
            volumeName: "Data",
            deviceVendor: "Apple",
            deviceModel: "APPLE SSD",
            mediaSizeBytes: 500_000_000_000,
            filesystemKind: "apfs",
            volumePath: nil,
            volumeUUID: nil,
            isInternal: true,
            isMountable: true,
            isWholeDisk: false,
            isWritable: true
        )

        catalog.volumes = [dmgVolume, internalVolume]
        scanner.processes = [
            FsckProcessInfo(
                pid: 31001,
                ppid: 1,
                executableName: "fsck_apfs",
                filesystemDisplayName: "APFS",
                mode: .autoRepair,
                targetPartitionBSDName: "disk11s1",
                wholeDiskBSDName: "disk11",
                cpuPercent: 1.0,
                elapsedSeconds: 0,
                processState: "R",
                rawCommand: "fsck_apfs -y /dev/rdisk11s1",
                isSystemTriggered: true
            ),
            FsckProcessInfo(
                pid: 31002,
                ppid: 1,
                executableName: "fsck_apfs",
                filesystemDisplayName: "APFS",
                mode: .verifyOnly,
                targetPartitionBSDName: "disk3s1",
                wholeDiskBSDName: "disk3",
                cpuPercent: 1.0,
                elapsedSeconds: 0,
                processState: "R",
                rawCommand: "fsck_apfs -n /dev/rdisk3s1",
                isSystemTriggered: true
            ),
        ]

        let tick1 = coordinator.tick(now: Date(timeIntervalSince1970: 10_000))
        #expect(tick1.activeSessions.isEmpty)

        scanner.processes = []
        let tick2 = coordinator.tick(now: Date(timeIntervalSince1970: 10_010))
        #expect(tick2.recentHistory.isEmpty)
    }

    @Test("Drops transient unnamed zero-byte interrupted fsck from recent history")
    func dropsTransientUnnamedZeroByteInterruptedFsck() {
        let scanner = MockProcessScanner()
        let catalog = MockDiskCatalog()
        let statsReader = MockStatsReader()
        let sleepPreventer = MockSleepPreventer()

        let coordinator = CheckCoordinator(
            processScanner: scanner,
            diskCatalog: catalog,
            statsReader: statsReader,
            sleepPreventer: sleepPreventer,
            completionGracePeriod: 1.0
        )

        scanner.processes = [
            FsckProcessInfo(
                pid: 32001,
                ppid: 1,
                executableName: "fsck_apfs",
                filesystemDisplayName: "APFS",
                mode: .autoRepair,
                targetPartitionBSDName: "disk11s1",
                wholeDiskBSDName: "disk11",
                cpuPercent: 0.2,
                elapsedSeconds: 0,
                processState: "R",
                rawCommand: "fsck_apfs -y /dev/rdisk11s1",
                isSystemTriggered: true
            )
        ]

        let t0 = Date(timeIntervalSince1970: 20_000)
        _ = coordinator.tick(now: t0)
        scanner.processes = []
        _ = coordinator.tick(now: t0.addingTimeInterval(0.3))
        let tick3 = coordinator.tick(now: t0.addingTimeInterval(1.5))
        #expect(tick3.recentHistory.isEmpty)
    }

    @Test("Coalesces repeated clean mounts of the same external volume within 10 minutes")
    func coalescesRepeatedCleanMountsWithinTenMinutes() {
        let scanner = MockProcessScanner()
        let catalog = MockDiskCatalog()
        let statsReader = MockStatsReader()
        let sleepPreventer = MockSleepPreventer()

        let coordinator = CheckCoordinator(
            processScanner: scanner,
            diskCatalog: catalog,
            statsReader: statsReader,
            sleepPreventer: sleepPreventer
        )

        let mountedURL = URL(fileURLWithPath: "/Volumes/LaCie")
        let mountedLaCie = DiskVolumeInfo(
            bsdName: "disk4s1",
            wholeDiskBSDName: "disk4",
            volumeName: "LaCie",
            deviceVendor: "LaCie",
            deviceModel: "Rugged USB-C",
            mediaSizeBytes: 2_000_397_795_328,
            filesystemKind: "exfat",
            volumePath: mountedURL,
            volumeUUID: "00000000-1111-2222-3333-444444444444",
            isInternal: false,
            isMountable: true,
            isWholeDisk: false,
            isWritable: true
        )

        // Mount cycle 1
        let t0 = Date(timeIntervalSince1970: 30_000)
        catalog.volumes = [makeUnmountedLaCie()]
        scanner.processes = [makeFsckProcess()]
        _ = coordinator.tick(now: t0)
        scanner.processes = []
        catalog.volumes = [mountedLaCie]
        let tick1 = coordinator.tick(now: t0.addingTimeInterval(10))
        #expect(tick1.recentHistory.count == 1)

        // Mount cycle 2 (2 minutes later)
        let t1 = t0.addingTimeInterval(120)
        catalog.volumes = [makeUnmountedLaCie()]
        scanner.processes = [makeFsckProcess()]
        _ = coordinator.tick(now: t1)
        scanner.processes = []
        catalog.volumes = [mountedLaCie]
        let tick2 = coordinator.tick(now: t1.addingTimeInterval(10))
        #expect(tick2.recentHistory.count == 1)
        #expect(tick2.recentHistory[0].finishedAt == t1.addingTimeInterval(10))
    }
}
