import Foundation
import Testing
@testable import MountWatchCore

private final class V03MockProcessScanner: ProcessScanning, @unchecked Sendable {
    var processes: [FsckProcessInfo] = []
    func scanFsckProcesses() -> [FsckProcessInfo] { processes }
}

private final class V03MockDiskCatalog: DiskCatalogProviding, @unchecked Sendable {
    var volumes: [DiskVolumeInfo] = []
    func currentVolumes() -> [DiskVolumeInfo] { volumes }
    func volume(forBSDName bsdName: String) -> DiskVolumeInfo? {
        volumes.first { $0.bsdName == bsdName }
    }
    func start(onChange: @escaping @Sendable () -> Void) {}
    func stop() {}
}

private final class V03MockStatsReader: DiskStatsReading, @unchecked Sendable {
    var statsByDisk: [String: IOBlockStorageStats] = [:]
    func readStats(forWholeDiskBSDName wholeDiskBSDName: String, at timestamp: Date) -> IOBlockStorageStats? {
        statsByDisk[wholeDiskBSDName]
    }
}

private final class V03MockLinkReader: USBLinkReading, @unchecked Sendable {
    var linksByDisk: [String: DiskLinkInfo] = [:]
    func readLinkInfo(forWholeDiskBSDName wholeDiskBSDName: String, protocolHint: String?) -> DiskLinkInfo? {
        linksByDisk[wholeDiskBSDName]
    }
}

private final class V03MockSleepPreventer: SleepPreventing, @unchecked Sendable {
    var isAssertionActive = false
    func setActive(_ active: Bool, reason: String) {
        isAssertionActive = active
    }
}

@Suite("v0.3 Features")
struct V03FeatureTests {
    private func makeMountedVolume(
        bsdName: String = "disk4s1",
        wholeDisk: String = "disk4",
        name: String = "Archive SSD",
        uuid: String = "UUID-ARCHIVE-001",
        isVirtual: Bool = false
    ) -> DiskVolumeInfo {
        DiskVolumeInfo(
            bsdName: bsdName,
            wholeDiskBSDName: wholeDisk,
            volumeName: name,
            deviceVendor: "Samsung",
            deviceModel: isVirtual ? "Disk Image" : "T7 Shield",
            mediaSizeBytes: 1_000_000_000_000,
            filesystemKind: "exfat",
            volumePath: URL(fileURLWithPath: "/Volumes/\(name)"),
            volumeUUID: uuid,
            isInternal: false,
            isMountable: true,
            isWholeDisk: false,
            isWritable: true,
            protocolName: isVirtual ? "Disk Image" : "USB",
            isBrowsable: true
        )
    }

    private func makeFsckProcess(partition: String = "disk4s1", wholeDisk: String = "disk4") -> FsckProcessInfo {
        FsckProcessInfo(
            pid: 9912,
            ppid: 1,
            executableName: "fsck_exfat",
            filesystemDisplayName: "exFAT",
            mode: .autoRepair,
            targetPartitionBSDName: partition,
            wholeDiskBSDName: wholeDisk,
            cpuPercent: 12.0,
            elapsedSeconds: 15,
            processState: "R",
            rawCommand: "/System/Library/Filesystems/exfat.fs/Contents/Resources/fsck_exfat -y /dev/r\(partition)",
            isSystemTriggered: true
        )
    }

    @Test("CheckCoordinator computes mounted DiskLiveActivity deltas and throttles live error alerts")
    func liveActivityAndMountedErrorAlerts() {
        let scanner = V03MockProcessScanner()
        let catalog = V03MockDiskCatalog()
        let statsReader = V03MockStatsReader()
        let sleepPreventer = V03MockSleepPreventer()
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let store = FileCheckHistoryStore(fileURL: tmpDir.appendingPathComponent("history.json"))
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let coordinator = CheckCoordinator(
            processScanner: scanner,
            diskCatalog: catalog,
            statsReader: statsReader,
            sleepPreventer: sleepPreventer,
            historyStore: store
        )

        let volume = makeMountedVolume()
        catalog.volumes = [volume]

        let t0 = Date(timeIntervalSince1970: 1_000)
        statsReader.statsByDisk["disk4"] = IOBlockStorageStats(
            wholeDiskBSDName: "disk4",
            bytesRead: 10_000_000,
            bytesWritten: 2_000_000,
            readOperations: 100,
            writeOperations: 20,
            readErrors: 0,
            writeErrors: 0,
            readRetries: 0,
            writeRetries: 0,
            sampledAt: t0
        )
        let tick0 = coordinator.tick(now: t0)
        #expect(tick0.events.isEmpty)
        #expect(tick0.externalDiskActivity["disk4"]?.isActivelyTransferring == false)

        // 2s later: +20 MB read, +50 MB written, +2 read errors
        let t1 = t0.addingTimeInterval(2.0)
        statsReader.statsByDisk["disk4"] = IOBlockStorageStats(
            wholeDiskBSDName: "disk4",
            bytesRead: 30_000_000,
            bytesWritten: 52_000_000,
            readOperations: 500,
            writeOperations: 420,
            readErrors: 2,
            writeErrors: 0,
            readRetries: 1,
            writeRetries: 0,
            sampledAt: t1
        )
        let tick1 = coordinator.tick(now: t1)
        let activity1 = tick1.externalDiskActivity["disk4"]
        #expect(activity1 != nil)
        #expect(activity1?.isActivelyTransferring == true)
        #expect((activity1?.readBytesPerSecond ?? 0) == 10_000_000)
        #expect((activity1?.writeBytesPerSecond ?? 0) == 25_000_000)
        #expect(activity1?.compactRateLabel.hasPrefix("⇅") == true)

        let errorEvents1 = tick1.events.compactMap { event -> MountedDriveErrorEvent? in
            if case .mountedDriveErrorsDetected(let payload) = event { return payload }
            return nil
        }
        #expect(errorEvents1.count == 1)
        #expect(errorEvents1.first?.readErrors == 2)
        #expect(errorEvents1.first?.deltaErrors == 2)

        // 30s later: another error within 5-minute cooldown should NOT spam another notification
        let t2 = t1.addingTimeInterval(30)
        statsReader.statsByDisk["disk4"] = IOBlockStorageStats(
            wholeDiskBSDName: "disk4",
            bytesRead: 30_000_000,
            bytesWritten: 52_000_000,
            readOperations: 500,
            writeOperations: 420,
            readErrors: 3,
            writeErrors: 0,
            readRetries: 1,
            writeRetries: 0,
            sampledAt: t2
        )
        let tick2 = coordinator.tick(now: t2)
        let errorEvents2 = tick2.events.compactMap { event -> MountedDriveErrorEvent? in
            if case .mountedDriveErrorsDetected(let payload) = event { return payload }
            return nil
        }
        #expect(errorEvents2.isEmpty)

        // 5m+ later: climbing errors fire again
        let t3 = t1.addingTimeInterval(305)
        statsReader.statsByDisk["disk4"] = IOBlockStorageStats(
            wholeDiskBSDName: "disk4",
            bytesRead: 30_000_000,
            bytesWritten: 52_000_000,
            readOperations: 500,
            writeOperations: 420,
            readErrors: 5,
            writeErrors: 1,
            readRetries: 2,
            writeRetries: 0,
            sampledAt: t3
        )
        let tick3 = coordinator.tick(now: t3)
        let errorEvents3 = tick3.events.compactMap { event -> MountedDriveErrorEvent? in
            if case .mountedDriveErrorsDetected(let payload) = event { return payload }
            return nil
        }
        #expect(errorEvents3.count == 1)
        #expect(tick3.driveLedgers["UUID-ARCHIVE-001"]?.totalCumulativeErrors == 6)
        #expect(tick3.driveLedgers["UUID-ARCHIVE-001"]?.tier == .atRisk)
    }

    @Test("DriveReliabilityLedger avoids double-counting errors across fsck lifecycle and tracks peak speed + SMART")
    func ledgerZeroDoubleCountingAndPeakSpeed() {
        let scanner = V03MockProcessScanner()
        let catalog = V03MockDiskCatalog()
        let statsReader = V03MockStatsReader()
        let linkReader = V03MockLinkReader()
        let sleepPreventer = V03MockSleepPreventer()
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let historyURL = tmpDir.appendingPathComponent("history.json")
        let store = FileCheckHistoryStore(fileURL: historyURL)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let coordinator = CheckCoordinator(
            processScanner: scanner,
            diskCatalog: catalog,
            statsReader: statsReader,
            sleepPreventer: sleepPreventer,
            usbLinkReader: linkReader,
            historyStore: store
        )

        let unmounted = DiskVolumeInfo(
            bsdName: "disk4s1",
            wholeDiskBSDName: "disk4",
            volumeName: "LaCie",
            deviceVendor: "LaCie",
            deviceModel: "Rugged",
            mediaSizeBytes: 2_000_000_000_000,
            filesystemKind: "exfat",
            volumePath: nil,
            volumeUUID: "UUID-LACIE-01",
            isInternal: false,
            isMountable: true,
            isWholeDisk: false,
            isWritable: true
        )
        catalog.volumes = [unmounted]
        scanner.processes = [makeFsckProcess()]
        linkReader.linksByDisk["disk4"] = DiskLinkInfo(
            wholeDiskBSDName: "disk4",
            protocolName: "USB",
            usbSpeedLabel: "5 Gbps",
            isDegradedUSB2: false,
            isUSB4Tunnel: false,
            busCurrentMilliAmps: 896
        )

        let t0 = Date(timeIntervalSince1970: 2_000)
        statsReader.statsByDisk["disk4"] = IOBlockStorageStats(
            wholeDiskBSDName: "disk4",
            bytesRead: 0,
            bytesWritten: 0,
            readOperations: 0,
            writeOperations: 0,
            readErrors: 0,
            writeErrors: 0,
            readRetries: 0,
            writeRetries: 0,
            sampledAt: t0
        )
        _ = coordinator.tick(now: t0)

        // While fsck runs, 3 read errors happen; live mounted alert must NOT fire because fsck is active.
        let t1 = t0.addingTimeInterval(4)
        statsReader.statsByDisk["disk4"] = IOBlockStorageStats(
            wholeDiskBSDName: "disk4",
            bytesRead: 50_000_000,
            bytesWritten: 0,
            readOperations: 200,
            writeOperations: 0,
            readErrors: 3,
            writeErrors: 0,
            readRetries: 2,
            writeRetries: 0,
            sampledAt: t1
        )
        let activeTick = coordinator.tick(now: t1)
        let liveErrorAlertsDuringFsck = activeTick.events.filter {
            if case .mountedDriveErrorsDetected = $0 { return true }
            return false
        }
        #expect(liveErrorAlertsDuringFsck.isEmpty)

        // fsck finishes and volume mounts cleanly; link later drops to 480 Mbps — peak speed must stay 5 Gbps.
        scanner.processes = []
        catalog.volumes = [
            makeMountedVolume(bsdName: "disk4s1", wholeDisk: "disk4", name: "LaCie", uuid: "UUID-LACIE-01")
        ]
        linkReader.linksByDisk["disk4"] = DiskLinkInfo(
            wholeDiskBSDName: "disk4",
            protocolName: "USB",
            usbSpeedLabel: "480 Mbps",
            isDegradedUSB2: true,
            isUSB4Tunnel: false,
            busCurrentMilliAmps: 500
        )
        let t2 = t1.addingTimeInterval(2)
        let finalTick = coordinator.tick(now: t2)
        let ledger = finalTick.driveLedgers["UUID-LACIE-01"]
        #expect(ledger != nil)
        #expect(ledger?.dirtyMountCount == 1)
        #expect(ledger?.cumulativeReadErrors == 3)
        #expect(ledger?.cumulativeRetries == 2)
        #expect(ledger?.peakLinkSpeedLabel == "5 Gbps")
        #expect(ledger?.peakLinkSpeedMbps == 5_000)

        store.recordSmartSnapshot(
            volumeKey: "UUID-LACIE-01",
            volumeName: "LaCie",
            passed: false,
            temperatureCelsius: 44,
            at: t2
        )
        let afterSmart = store.loadDriveLedgers()["UUID-LACIE-01"]
        #expect(afterSmart?.lastSmartPassed == false)
        #expect(afterSmart?.lastSmartTemperatureC == 44)
        #expect(afterSmart?.tier == .atRisk)
    }

    @Test("FileCheckHistoryStore decodes legacy v0.2 JSON without driveLedgers and seeds ledgers")
    func legacyHistoryStoreSeeding() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let fileURL = tmpDir.appendingPathComponent("history.json")
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)

        let legacyJSON = """
        {
          "baselines" : {
            "UUID-OLD-1" : {
              "checkCount" : 3,
              "lastBytesScanned" : 120000000,
              "lastCheckedAt" : "2026-12-10T10:00:00Z",
              "lastDurationSeconds" : 18.0,
              "totalHistoricalErrors" : 2,
              "totalHistoricalRetries" : 1,
              "volumeKey" : "UUID-OLD-1",
              "volumeName" : "LegacyUSB"
            }
          },
          "records" : []
        }
        """
        try legacyJSON.data(using: .utf8)?.write(to: fileURL)

        let store = FileCheckHistoryStore(fileURL: fileURL)
        let ledgers = store.loadDriveLedgers()
        #expect(ledgers["UUID-OLD-1"]?.dirtyMountCount == 3)
        #expect(ledgers["UUID-OLD-1"]?.cumulativeReadErrors == 2)
        #expect(ledgers["UUID-OLD-1"]?.tier == .watch)
    }

    @Test("SleepGuardPlanner respects mode, exclusions, fsck safety, and wake UUID remounting across BSD shifts")
    func sleepGuardPlannerRules() {
        let disk4Part1 = makeMountedVolume(bsdName: "disk4s1", wholeDisk: "disk4", name: "Work", uuid: "UUID-WORK")
        let disk4Part2 = makeMountedVolume(bsdName: "disk4s2", wholeDisk: "disk4", name: "Scratch", uuid: "UUID-SCRATCH")
        let disk6Part1 = makeMountedVolume(bsdName: "disk6s1", wholeDisk: "disk6", name: "Backup", uuid: "UUID-BACKUP")
        let dmgVol = makeMountedVolume(bsdName: "disk8s1", wholeDisk: "disk8", name: "Installer", uuid: "UUID-DMG", isVirtual: true)

        let allVolumes = [disk4Part1, disk4Part2, disk6Part1, dmgVol]

        // 1. Off mode -> empty
        let offPlan = SleepGuardPlanner.planSleepUnmounts(
            externalVolumes: allVolumes,
            activeProcesses: [],
            settings: MountWatchSettings(sleepGuardMode: .off)
        )
        #expect(offPlan.candidates.isEmpty)

        // 2. All external, excluding one partition on multi-partition disk4 protects disk4; dmg excluded automatically
        let allSettings = MountWatchSettings(
            sleepGuardMode: .allExternal,
            sleepGuardExcludedVolumeKeys: ["UUID-SCRATCH"]
        )
        let allPlan = SleepGuardPlanner.planSleepUnmounts(
            externalVolumes: allVolumes,
            activeProcesses: [],
            settings: allSettings
        )
        #expect(allPlan.candidates.count == 1)
        #expect(allPlan.candidates.first?.wholeDiskBSDName == "disk6")

        // 3. Selected drives on multi-partition disk only targets selected partition (per-partition unmount) + fsck guard on disk6
        let selectedSettings = MountWatchSettings(
            sleepGuardMode: .selectedDrives,
            sleepGuardVolumeKeys: ["UUID-WORK", "UUID-BACKUP"],
            sleepGuardExcludedVolumeKeys: ["UUID-SCRATCH"]
        )
        let fsckPlan = SleepGuardPlanner.planSleepUnmounts(
            externalVolumes: allVolumes,
            activeProcesses: [makeFsckProcess(partition: "disk6s1", wholeDisk: "disk6")],
            settings: selectedSettings
        )
        #expect(fsckPlan.candidates.count == 1)
        #expect(fsckPlan.candidates.first?.wholeDiskBSDName == "disk4")
        #expect(fsckPlan.candidates.first?.unmountWholeDisk == false)
        #expect(fsckPlan.candidates.first?.volumeBSDNames == ["disk4s1"])
        #expect(fsckPlan.candidates.first?.volumeKeys == ["UUID-WORK"])
        #expect(fsckPlan.skippedForFsckNames == ["Backup"])

        // Selecting both partitions on disk4 enables whole-disk unmount
        let bothSelectedPlan = SleepGuardPlanner.planSleepUnmounts(
            externalVolumes: [disk4Part1, disk4Part2],
            activeProcesses: [],
            settings: MountWatchSettings(
                sleepGuardMode: .selectedDrives,
                sleepGuardVolumeKeys: ["UUID-WORK", "UUID-SCRATCH"]
            )
        )
        #expect(bothSelectedPlan.candidates.first?.unmountWholeDisk == true)

        // 4. Wake remount retry & alreadyMountedKeys across slow USB re-enumeration
        var pendingWakeKeys: Set<String> = ["UUID-WORK", "UUID-BACKUP"]
        // Attempt 1: UUID-WORK already mounted by macOS, UUID-BACKUP not enumerated yet
        let already1 = SleepGuardPlanner.alreadyMountedKeys(from: pendingWakeKeys, in: [disk4Part1])
        #expect(already1 == ["UUID-WORK"])
        pendingWakeKeys.subtract(already1)
        let attempt1Remounts = SleepGuardPlanner.planWakeRemounts(
            previouslyUnmountedKeys: pendingWakeKeys,
            currentExternalVolumes: [disk4Part1],
            activeProcesses: []
        )
        #expect(attempt1Remounts.isEmpty)
        #expect(pendingWakeKeys == ["UUID-BACKUP"])

        // Attempt 2: UUID-BACKUP finally enumerates as disk9s1
        let remountedDisk9 = DiskVolumeInfo(
            bsdName: "disk9s1",
            wholeDiskBSDName: "disk9",
            volumeName: "Backup",
            deviceVendor: "Samsung",
            deviceModel: "T7",
            mediaSizeBytes: 1_000_000_000_000,
            filesystemKind: "exfat",
            volumePath: nil,
            volumeUUID: "UUID-BACKUP",
            isInternal: false,
            isMountable: true,
            isWholeDisk: false,
            isWritable: true,
            isBrowsable: true
        )
        let attempt2Remounts = SleepGuardPlanner.planWakeRemounts(
            previouslyUnmountedKeys: pendingWakeKeys,
            currentExternalVolumes: [disk4Part1, remountedDisk9],
            activeProcesses: []
        )
        #expect(attempt2Remounts.map(\.bsdName) == ["disk9s1"])
    }

    @Test("MountWatchSettings decodes legacy JSON without Sleep-Guard fields and sanitizes duplicates")
    func settingsLegacySleepGuardDefaults() throws {
        let legacyJSON = """
        {
          "preventSleepWhileChecking": true,
          "menuBarReadoutMode": "speed"
        }
        """
        let decoded = try JSONDecoder().decode(MountWatchSettings.self, from: Data(legacyJSON.utf8))
        #expect(decoded.sleepGuardMode == .off)
        #expect(decoded.sleepGuardAutoRemountOnWake == true)
        #expect(decoded.sleepGuardVolumeKeys.isEmpty)
        #expect(decoded.showInDock == false)

        var withDock = decoded
        withDock.showInDock = true
        let encoded = try JSONEncoder().encode(withDock)
        let roundTripped = try JSONDecoder().decode(MountWatchSettings.self, from: encoded)
        #expect(roundTripped.showInDock == true)

        var dirty = decoded
        dirty.sleepGuardVolumeKeys = [" UUID-1 ", "", "UUID-1", "UUID-2"]
        let clean = dirty.sanitized()
        #expect(clean.sleepGuardVolumeKeys == ["UUID-1", "UUID-2"])
    }

    @Test("CheckCoordinator skips stale errors at launch but credits initial errors on newly plugged drives")
    func initialLaunchVsNewlyAttachedErrorCrediting() {
        let scanner = V03MockProcessScanner()
        let catalog = V03MockDiskCatalog()
        let statsReader = V03MockStatsReader()
        let sleepPreventer = V03MockSleepPreventer()
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let store = FileCheckHistoryStore(fileURL: tmpDir.appendingPathComponent("history.json"))
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let coordinator = CheckCoordinator(
            processScanner: scanner,
            diskCatalog: catalog,
            statsReader: statsReader,
            sleepPreventer: sleepPreventer,
            historyStore: store
        )

        let staleDrive = makeMountedVolume(bsdName: "disk4s1", wholeDisk: "disk4", name: "StaleDrive", uuid: "UUID-STALE")
        catalog.volumes = [staleDrive]
        let t0 = Date(timeIntervalSince1970: 5_000)
        statsReader.statsByDisk["disk4"] = IOBlockStorageStats(
            wholeDiskBSDName: "disk4",
            bytesRead: 1_000,
            bytesWritten: 0,
            readOperations: 10,
            writeOperations: 0,
            readErrors: 4,
            writeErrors: 0,
            readRetries: 2,
            writeRetries: 0,
            sampledAt: t0
        )

        let tick0 = coordinator.tick(now: t0)
        #expect(tick0.driveLedgers["UUID-STALE"]?.totalCumulativeErrors == 0)

        // Plug in a second drive on tick 1 that already had 2 read errors during probe.
        let newDrive = makeMountedVolume(bsdName: "disk6s1", wholeDisk: "disk6", name: "FailingNew", uuid: "UUID-NEWFAIL")
        catalog.volumes = [staleDrive, newDrive]
        let t1 = t0.addingTimeInterval(2)
        statsReader.statsByDisk["disk6"] = IOBlockStorageStats(
            wholeDiskBSDName: "disk6",
            bytesRead: 500,
            bytesWritten: 0,
            readOperations: 5,
            writeOperations: 0,
            readErrors: 2,
            writeErrors: 0,
            readRetries: 1,
            writeRetries: 0,
            sampledAt: t1
        )

        let tick1 = coordinator.tick(now: t1)
        #expect(tick1.driveLedgers["UUID-NEWFAIL"]?.totalCumulativeErrors == 2)
        #expect(tick1.driveLedgers["UUID-NEWFAIL"]?.cumulativeRetries == 1)
    }
}
