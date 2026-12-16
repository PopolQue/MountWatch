import Foundation
import Testing
@testable import MountWatchCore

private final class V04MockProcessScanner: ProcessScanning, @unchecked Sendable {
    var processes: [FsckProcessInfo] = []
    func scanFsckProcesses() -> [FsckProcessInfo] { processes }
}

private final class V04MockDiskCatalog: DiskCatalogProviding, @unchecked Sendable {
    var volumes: [DiskVolumeInfo] = []
    func currentVolumes() -> [DiskVolumeInfo] { volumes }
    func volume(forBSDName bsdName: String) -> DiskVolumeInfo? {
        volumes.first { $0.bsdName == bsdName }
    }
    func start(onChange: @escaping @Sendable () -> Void) {}
    func stop() {}
}

private final class V04MockStatsReader: DiskStatsReading, @unchecked Sendable {
    var statsByDisk: [String: IOBlockStorageStats] = [:]
    func readStats(forWholeDiskBSDName wholeDiskBSDName: String, at timestamp: Date) -> IOBlockStorageStats? {
        statsByDisk[wholeDiskBSDName]
    }
}

private final class V04MockLinkReader: USBLinkReading, @unchecked Sendable {
    var linksByDisk: [String: DiskLinkInfo] = [:]
    func readLinkInfo(forWholeDiskBSDName wholeDiskBSDName: String, protocolHint: String?) -> DiskLinkInfo? {
        linksByDisk[wholeDiskBSDName]
    }
}

private final class V04MockCapacityReader: VolumeCapacityReading, @unchecked Sendable {
    var capacityByPath: [String: (totalBytes: UInt64, freeBytes: UInt64)] = [:]
    func readCapacity(forVolumePath url: URL) -> (totalBytes: UInt64, freeBytes: UInt64)? {
        capacityByPath[url.path]
    }
}

private final class V04MockSleepPreventer: SleepPreventing, @unchecked Sendable {
    var isAssertionActive = false
    func setActive(_ active: Bool, reason: String) {
        isAssertionActive = active
    }
}

@Suite("v0.4 Features")
struct V04FeatureTests {
    @Test("PCIeThunderboltLinkParser decodes PCIe Gen3/Gen4 lanes, tunneled 40G, and Thunderbolt speed downgrades")
    func pcieAndThunderboltLinkParser() {
        let tbTunnel = PCIeThunderboltLinkParser.parsePCIeLink(
            speedCode: 3,
            width: 4,
            maxSpeedCode: 3,
            maxWidth: 4,
            isTunneled: true
        )
        #expect(tbTunnel?.speedLabel == "40 Gbps")
        #expect(tbTunnel?.pcieLabel == "PCIe Gen3 ×4")
        #expect(tbTunnel?.isDegraded == false)

        let laneDegraded = PCIeThunderboltLinkParser.parsePCIeLink(
            speedCode: 4,
            width: 1,
            maxSpeedCode: 4,
            maxWidth: 4,
            isTunneled: false
        )
        #expect(laneDegraded?.pcieLabel == "PCIe Gen4 ×1")
        #expect(laneDegraded?.speedLabel == "16 Gbps")
        #expect(laneDegraded?.isDegraded == true)

        let tbOk = PCIeThunderboltLinkParser.parseThunderboltSpeed(currentSpeedGbps: 20, lanes: 2, maxSpeedGbps: 40)
        #expect(tbOk?.label == "40 Gbps")
        #expect(tbOk?.isDegraded == false)

        let tbSlow = PCIeThunderboltLinkParser.parseThunderboltSpeed(currentSpeedGbps: 10, lanes: 2, maxSpeedGbps: 40)
        #expect(tbSlow?.label == "20 Gbps")
        #expect(tbSlow?.isDegraded == true)

        let tb4Aggregate = PCIeThunderboltLinkParser.parseThunderboltSpeed(currentSpeedGbps: 40, lanes: 2, maxSpeedGbps: 40)
        #expect(tb4Aggregate?.label == "40 Gbps")
        #expect(tb4Aggregate?.isDegraded == false)

        let tb4NilMax = PCIeThunderboltLinkParser.parseThunderboltSpeed(currentSpeedGbps: 40, lanes: 2, maxSpeedGbps: nil)
        #expect(tb4NilMax?.label == "40 Gbps")
        #expect(tb4NilMax?.isDegraded == false)

        let tb5PerLane = PCIeThunderboltLinkParser.parseThunderboltSpeed(currentSpeedGbps: 40, lanes: 2, maxSpeedGbps: 80)
        #expect(tb5PerLane?.label == "80 Gbps")
        #expect(tb5PerLane?.isDegraded == false)
    }

    @Test("CheckCoordinator flags peak-speed downgrade, refreshes free space, and detects encrypted locked APFS")
    func coordinatorDowngradeFreeSpaceAndEncryptedContext() {
        let scanner = V04MockProcessScanner()
        let catalog = V04MockDiskCatalog()
        let statsReader = V04MockStatsReader()
        let linkReader = V04MockLinkReader()
        let capacityReader = V04MockCapacityReader()
        let sleepPreventer = V04MockSleepPreventer()
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let store = FileCheckHistoryStore(fileURL: tmpDir.appendingPathComponent("history.json"))
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let now = Date(timeIntervalSince1970: 10_000)
        // Record historical 40 Gbps peak for UUID-NVME-1
        store.recordDriveObservation(
            volumeKey: "UUID-NVME-1",
            volumeName: "Pro NVMe",
            filesystem: "APFS",
            deltaReadErrors: 0,
            deltaWriteErrors: 0,
            deltaRetries: 0,
            linkSpeedLabel: "40 Gbps",
            at: now.addingTimeInterval(-3600)
        )

        let mountedNVMe = DiskVolumeInfo(
            bsdName: "disk4s1",
            wholeDiskBSDName: "disk4",
            volumeName: "Pro NVMe",
            deviceVendor: "OWC",
            deviceModel: "Express 1M2",
            mediaSizeBytes: 2_000_000_000_000,
            filesystemKind: "apfs",
            volumePath: URL(fileURLWithPath: "/Volumes/Pro NVMe"),
            volumeUUID: "UUID-NVME-1",
            isInternal: false,
            isMountable: true,
            isWholeDisk: false,
            isWritable: true,
            protocolName: "USB"
        )
        let lockedAPFS = DiskVolumeInfo(
            bsdName: "disk6s1",
            wholeDiskBSDName: "disk6",
            volumeName: "Vault",
            deviceVendor: "SanDisk",
            deviceModel: "Extreme",
            mediaSizeBytes: 500_000_000_000,
            filesystemKind: "apfs",
            volumePath: nil,
            volumeUUID: "UUID-VAULT",
            isInternal: false,
            isMountable: true,
            isWholeDisk: false,
            isWritable: true,
            protocolName: "USB",
            isEncrypted: true
        )
        catalog.volumes = [mountedNVMe, lockedAPFS]
        linkReader.linksByDisk["disk4"] = DiskLinkInfo(
            wholeDiskBSDName: "disk4",
            protocolName: "USB",
            usbSpeedLabel: "10 Gbps",
            isDegradedUSB2: false,
            isUSB4Tunnel: false,
            busCurrentMilliAmps: 896
        )
        capacityReader.capacityByPath["/Volumes/Pro NVMe"] = (
            totalBytes: 2_000_000_000_000,
            freeBytes: 50_000_000_000 // 2.5% free -> Low Space
        )

        let coordinator = CheckCoordinator(
            processScanner: scanner,
            diskCatalog: catalog,
            statsReader: statsReader,
            sleepPreventer: sleepPreventer,
            usbLinkReader: linkReader,
            historyStore: store,
            capacityReader: capacityReader
        )

        let tick = coordinator.tick(now: now)
        #expect(tick.externalDiskLinks["disk4"]?.downgradedFromPeakLabel == "40 Gbps")
        let refreshedNVMe = tick.externalVolumes.first { $0.bsdName == "disk4s1" }
        #expect(refreshedNVMe?.volumeFreeBytes == 50_000_000_000)
        #expect(refreshedNVMe?.isLowFreeSpace == true)
        #expect(tick.externalDiskContexts["disk6s1"]?.kind == .encryptedLocked)
        #expect(tick.externalDiskContexts["disk6s1"]?.badgeLabel == "Locked")
    }

    @Test("BackgroundWorkParser parses tmutil status and mdutil indexing state")
    func backgroundWorkParsers() {
        let tmRunning = """
        Backup session status:
        {
            ClientID = "com.apple.backupd";
            DestinationMountPoint = "/Volumes/TM Backup";
            Percent = "0.42";
            Running = 1;
        }
        """
        let parsedTM = BackgroundWorkParser.parseTmutilStatus(tmRunning)
        #expect(parsedTM.isRunning == true)
        #expect(parsedTM.destinationMountPoint == "/Volumes/TM Backup")
        #expect(parsedTM.percent == 0.42)

        let tmIdle = """
        Backup session status:
        {
            ClientID = "com.apple.backupd";
            Running = 0;
        }
        """
        #expect(BackgroundWorkParser.parseTmutilStatus(tmIdle).isRunning == false)

        #expect(BackgroundWorkParser.parseMdutilIndexingEnabled("/Volumes/Archive:\n\tIndexing enabled.") == true)
        #expect(BackgroundWorkParser.parseMdutilIndexingEnabled("/Volumes/Archive:\n\tIndexing disabled.") == false)
    }

    @Test("GlobalHotkey formats display strings and decodes backwards-compatibly")
    func globalHotkeySettings() throws {
        #expect(GlobalHotkey.togglePopoverDefault.displayString == "⌃⌥M")
        #expect(GlobalHotkey.ejectAllAlt.displayString == "⇧⌘E")

        let legacyJSON = """
        {
          "preventSleepWhileChecking": true
        }
        """
        let decoded = try JSONDecoder().decode(MountWatchSettings.self, from: Data(legacyJSON.utf8))
        #expect(decoded.togglePopoverHotkey == nil)
        #expect(decoded.ejectAllHotkey == nil)

        var updated = decoded
        updated.togglePopoverHotkey = .togglePopoverDefault
        updated.ejectAllHotkey = .ejectAllDefault
        let data = try JSONEncoder().encode(updated)
        let roundTrip = try JSONDecoder().decode(MountWatchSettings.self, from: data)
        #expect(roundTrip.togglePopoverHotkey == .togglePopoverDefault)
        #expect(roundTrip.ejectAllHotkey == .ejectAllDefault)
    }

    @Test("DiagnosticReportBuilder and ReleaseUpdateChecker produce accurate outputs")
    func diagnosticBuilderAndUpdateChecker() throws {
        let vol = DiskVolumeInfo(
            bsdName: "disk4s1",
            wholeDiskBSDName: "disk4",
            volumeName: "Backup",
            deviceVendor: "LaCie",
            deviceModel: "Rugged",
            mediaSizeBytes: 2_000_000_000_000,
            filesystemKind: "exfat",
            volumePath: URL(fileURLWithPath: "/Volumes/Backup"),
            volumeUUID: "UUID-BKP",
            isInternal: false,
            isMountable: true,
            isWholeDisk: false,
            isWritable: true,
            volumeTotalBytes: 2_000_000_000_000,
            volumeFreeBytes: 40_000_000_000
        )

        let report = DiagnosticReportBuilder.buildMarkdownReport(
            appVersion: "0.4.0",
            appBuild: "55",
            macOSVersion: "Version 15.2",
            activeSessions: [],
            externalVolumes: [vol],
            diskStats: [:],
            diskLinks: ["disk4": DiskLinkInfo(wholeDiskBSDName: "disk4", protocolName: "USB", usbSpeedLabel: "5 Gbps", isDegradedUSB2: false, isUSB4Tunnel: false, busCurrentMilliAmps: 896, downgradedFromPeakLabel: "10 Gbps")],
            diskContexts: ["disk4s1": DiskBackgroundContext(kind: .timeMachine, detail: "35%")],
            hubReports: [],
            driveLedgers: [:],
            customHubAliases: [:],
            customDriveAliases: ["UUID-BKP": "Studio Backup"],
            recentHistory: [],
            systemLogs: []
        )
        #expect(report.contains("# MountWatch Diagnostic Report"))
        #expect(report.contains("(alias: Studio Backup)"))
        #expect(report.contains("[LOW SPACE]"))
        #expect(report.contains("downgraded from peak 10 Gbps"))
        #expect(report.contains("Context: Time Machine 35%"))

        #expect(ReleaseUpdateChecker.compareVersions("0.3.0", "0.4.0") == .orderedAscending)
        #expect(ReleaseUpdateChecker.compareVersions("v0.4.0", "0.4.0") == .orderedSame)
        #expect(ReleaseUpdateChecker.compareVersions("0.4.1", "0.4.0") == .orderedDescending)

        let newerJSON = """
        {
          "tag_name": "v0.4.0",
          "html_url": "https://github.com/PopolQue/MountWatch/releases/tag/v0.4.0",
          "name": "MountWatch v0.4.0"
        }
        """
        let updateRes = ReleaseUpdateChecker.parseGitHubReleaseJSON(Data(newerJSON.utf8), currentVersion: "0.3.0")
        if case .updateAvailable(let latest, let url, _) = updateRes {
            #expect(latest == "0.4.0")
            #expect(url.absoluteString == "https://github.com/PopolQue/MountWatch/releases/tag/v0.4.0")
        } else {
            Issue.record("Expected updateAvailable")
        }

        let sameRes = ReleaseUpdateChecker.parseGitHubReleaseJSON(Data(newerJSON.utf8), currentVersion: "0.4.0")
        #expect(sameRes == .upToDate(currentVersion: "0.4.0"))
    }
}
