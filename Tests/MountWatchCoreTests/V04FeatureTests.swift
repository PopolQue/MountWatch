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
        if case .updateAvailable(let latest, let url, _, _) = updateRes {
            #expect(latest == "0.4.0")
            #expect(url.absoluteString == "https://github.com/PopolQue/MountWatch/releases/tag/v0.4.0")
        } else {
            Issue.record("Expected updateAvailable")
        }

        let sameRes = ReleaseUpdateChecker.parseGitHubReleaseJSON(Data(newerJSON.utf8), currentVersion: "0.4.0")
        #expect(sameRes == .upToDate(currentVersion: "0.4.0"))
    }

    @Test("DriveRepairTrend normalizes by bytes scanned / used capacity, resists hub outliers via median, and confirms consecutive slowdowns")
    func repairTrendClassificationAndTier() {
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
        let mounted = CheckOutcome.mounted(URL(fileURLWithPath: "/Volumes/Test"))

        // 1. < 3 meaningful samples (ignores < 3s and .unexpectedDisconnect)
        let insufficient = DriveReliabilityLedger(
            volumeKey: "VOL-1",
            volumeName: "Backup",
            firstSeenAt: baseDate,
            lastSeenAt: baseDate,
            repairHistory: [
                DriveRepairSample(completedAt: baseDate, durationSeconds: 2.0, bytesScanned: 100_000_000, outcome: mounted),
                DriveRepairSample(completedAt: baseDate.addingTimeInterval(120), durationSeconds: 20.0, bytesScanned: 1_000_000_000, outcome: .unexpectedDisconnect),
                DriveRepairSample(completedAt: baseDate.addingTimeInterval(240), durationSeconds: 20.0, bytesScanned: 1_000_000_000, outcome: mounted),
                DriveRepairSample(completedAt: baseDate.addingTimeInterval(360), durationSeconds: 50.0, bytesScanned: 1_000_000_000, outcome: mounted)
            ]
        )
        #expect(insufficient.meaningfulRepairSamples.count == 2)
        #expect(insufficient.repairTrend == .insufficientData)
        #expect(insufficient.tier == .ok)

        // 2. Jitter below +15s excess noise floor stays stable
        let jitter = DriveReliabilityLedger(
            volumeKey: "VOL-2",
            volumeName: "Thumb",
            firstSeenAt: baseDate,
            lastSeenAt: baseDate,
            repairHistory: [
                DriveRepairSample(completedAt: baseDate, durationSeconds: 5.0, bytesScanned: 500_000_000, outcome: mounted),
                DriveRepairSample(completedAt: baseDate.addingTimeInterval(120), durationSeconds: 8.0, bytesScanned: 500_000_000, outcome: mounted),
                DriveRepairSample(completedAt: baseDate.addingTimeInterval(240), durationSeconds: 12.0, bytesScanned: 500_000_000, outcome: mounted)
            ]
        )
        #expect(jitter.repairTrend == .stable)
        #expect(jitter.tier == .ok)

        // 3. Growing drive at constant 100 MB/s throughput stays .stable (no false positive from more files)
        let growingDrive = DriveReliabilityLedger(
            volumeKey: "VOL-3",
            volumeName: "Archive",
            firstSeenAt: baseDate,
            lastSeenAt: baseDate,
            repairHistory: [
                DriveRepairSample(completedAt: baseDate, durationSeconds: 20.0, bytesScanned: 2_000_000_000, outcome: mounted),
                DriveRepairSample(completedAt: baseDate.addingTimeInterval(120), durationSeconds: 24.0, bytesScanned: 2_400_000_000, outcome: mounted),
                DriveRepairSample(completedAt: baseDate.addingTimeInterval(240), durationSeconds: 44.0, bytesScanned: 4_400_000_000, outcome: mounted)
            ]
        )
        #expect(growingDrive.repairTrend == .stable)
        #expect(growingDrive.tier == .ok)

        // 4. Single congested-hub outlier on latest run does not trigger warning
        let singleHubOutlier = DriveReliabilityLedger(
            volumeKey: "VOL-4",
            volumeName: "HubDrive",
            firstSeenAt: baseDate,
            lastSeenAt: baseDate,
            repairHistory: [
                DriveRepairSample(completedAt: baseDate, durationSeconds: 20.0, bytesScanned: 2_000_000_000, outcome: mounted),
                DriveRepairSample(completedAt: baseDate.addingTimeInterval(120), durationSeconds: 20.0, bytesScanned: 2_000_000_000, outcome: mounted),
                DriveRepairSample(completedAt: baseDate.addingTimeInterval(240), durationSeconds: 20.0, bytesScanned: 2_000_000_000, outcome: mounted),
                DriveRepairSample(completedAt: baseDate.addingTimeInterval(360), durationSeconds: 60.0, bytesScanned: 2_000_000_000, outcome: mounted)
            ]
        )
        #expect(singleHubOutlier.repairTrend == .stable)
        #expect(singleHubOutlier.tier == .ok)

        // 5. Historical congested-hub outlier ignored by median + steady consecutive decay -> .watch
        let outlierIgnoredDecay = DriveReliabilityLedger(
            volumeKey: "VOL-5",
            volumeName: "WatchDrive",
            firstSeenAt: baseDate,
            lastSeenAt: baseDate,
            repairHistory: [
                DriveRepairSample(completedAt: baseDate, durationSeconds: 20.0, bytesScanned: 2_000_000_000, outcome: mounted),
                DriveRepairSample(completedAt: baseDate.addingTimeInterval(120), durationSeconds: 80.0, bytesScanned: 2_000_000_000, outcome: mounted),
                DriveRepairSample(completedAt: baseDate.addingTimeInterval(240), durationSeconds: 20.0, bytesScanned: 2_000_000_000, outcome: mounted),
                DriveRepairSample(completedAt: baseDate.addingTimeInterval(360), durationSeconds: 32.0, bytesScanned: 2_000_000_000, outcome: mounted),
                DriveRepairSample(completedAt: baseDate.addingTimeInterval(480), durationSeconds: 45.0, bytesScanned: 2_000_000_000, outcome: mounted)
            ]
        )
        if case let .lengthening(ratio, baseline, latest, throughputDropped, basis) = outlierIgnoredDecay.repairTrend {
            #expect(abs(ratio - 2.25) < 0.01)
            #expect(baseline == 20.0)
            #expect(latest == 45.0)
            #expect(throughputDropped == true)
            if case let .bytesScanned(baseBps, latestBps) = basis {
                #expect(abs(baseBps - 100_000_000.0) < 1.0)
                #expect(abs(latestBps - (2_000_000_000.0 / 45.0)) < 1.0)
            } else {
                Issue.record("Expected .bytesScanned basis")
            }
        } else {
            Issue.record("Expected lengthening trend")
        }
        #expect(outlierIgnoredDecay.tier == .watch)

        // 6. Severe consecutive throughput decay (>= 2.5x) -> .atRisk
        let degradedThroughput = DriveReliabilityLedger(
            volumeKey: "VOL-6",
            volumeName: "FailingHDD",
            firstSeenAt: baseDate,
            lastSeenAt: baseDate,
            repairHistory: [
                DriveRepairSample(completedAt: baseDate, durationSeconds: 20.0, bytesScanned: 2_000_000_000, outcome: mounted),
                DriveRepairSample(completedAt: baseDate.addingTimeInterval(120), durationSeconds: 20.0, bytesScanned: 2_000_000_000, outcome: mounted),
                DriveRepairSample(completedAt: baseDate.addingTimeInterval(240), durationSeconds: 50.0, bytesScanned: 2_000_000_000, outcome: mounted),
                DriveRepairSample(completedAt: baseDate.addingTimeInterval(360), durationSeconds: 60.0, bytesScanned: 2_000_000_000, outcome: mounted)
            ]
        )
        if case let .lengthening(ratio, _, _, throughputDropped, basis) = degradedThroughput.repairTrend {
            #expect(abs(ratio - 3.0) < 0.01)
            #expect(throughputDropped == true)
            if case .bytesScanned = basis {} else { Issue.record("Expected .bytesScanned basis") }
        } else {
            Issue.record("Expected severe lengthening trend")
        }
        #expect(degradedThroughput.tier == .atRisk)
        #expect(degradedThroughput.compactBadgeLabel == "↑ 3.0×")
        #expect(degradedThroughput.recentDurationProgression == "00:20 → 00:20 → 00:50 → 01:00")

        // 7. Rolling 6-run baseline window ignores older slow runs once 6 fast runs intervene
        var rollingSamples: [DriveRepairSample] = []
        for idx in 0..<5 {
            rollingSamples.append(
                DriveRepairSample(
                    completedAt: baseDate.addingTimeInterval(Double(idx) * 120),
                    durationSeconds: 60.0,
                    bytesScanned: 2_000_000_000,
                    outcome: mounted
                )
            )
        }
        for idx in 5..<11 {
            rollingSamples.append(
                DriveRepairSample(
                    completedAt: baseDate.addingTimeInterval(Double(idx) * 120),
                    durationSeconds: 15.0,
                    bytesScanned: 2_000_000_000,
                    outcome: mounted
                )
            )
        }
        rollingSamples.append(
            DriveRepairSample(
                completedAt: baseDate.addingTimeInterval(11 * 120),
                durationSeconds: 25.0,
                bytesScanned: 2_000_000_000,
                outcome: mounted
            )
        )
        rollingSamples.append(
            DriveRepairSample(
                completedAt: baseDate.addingTimeInterval(12 * 120),
                durationSeconds: 38.0,
                bytesScanned: 2_000_000_000,
                outcome: mounted
            )
        )
        let rollingLedger = DriveReliabilityLedger(
            volumeKey: "VOL-7",
            volumeName: "RollingWindow",
            firstSeenAt: baseDate,
            lastSeenAt: baseDate,
            repairHistory: rollingSamples
        )
        if case let .lengthening(ratio, baseline, _, _, _) = rollingLedger.repairTrend {
            #expect(baseline == 15.0)
            #expect(abs(ratio - (38.0 / 15.0)) < 0.01)
        } else {
            Issue.record("Expected lengthening trend against rolling 6-run baseline")
        }

        // 8. Used-capacity fallback when bytesScanned == 0
        let growingUsedCapacity = DriveReliabilityLedger(
            volumeKey: "VOL-8",
            volumeName: "UsedGrowing",
            firstSeenAt: baseDate,
            lastSeenAt: baseDate,
            repairHistory: [
                DriveRepairSample(completedAt: baseDate, durationSeconds: 20.0, bytesScanned: 0, outcome: mounted, volumeUsedBytes: 200_000_000_000),
                DriveRepairSample(completedAt: baseDate.addingTimeInterval(120), durationSeconds: 30.0, bytesScanned: 0, outcome: mounted, volumeUsedBytes: 300_000_000_000),
                DriveRepairSample(completedAt: baseDate.addingTimeInterval(240), durationSeconds: 50.0, bytesScanned: 0, outcome: mounted, volumeUsedBytes: 500_000_000_000)
            ]
        )
        #expect(growingUsedCapacity.repairTrend == .stable)

        let degradingUsedCapacity = DriveReliabilityLedger(
            volumeKey: "VOL-9",
            volumeName: "UsedDegrading",
            firstSeenAt: baseDate,
            lastSeenAt: baseDate,
            repairHistory: [
                DriveRepairSample(completedAt: baseDate, durationSeconds: 20.0, bytesScanned: 0, outcome: mounted, volumeUsedBytes: 200_000_000_000),
                DriveRepairSample(completedAt: baseDate.addingTimeInterval(120), durationSeconds: 28.0, bytesScanned: 0, outcome: mounted, volumeUsedBytes: 200_000_000_000),
                DriveRepairSample(completedAt: baseDate.addingTimeInterval(240), durationSeconds: 45.0, bytesScanned: 0, outcome: mounted, volumeUsedBytes: 200_000_000_000)
            ]
        )
        if case let .lengthening(ratio, _, _, throughputDropped, basis) = degradingUsedCapacity.repairTrend {
            #expect(abs(ratio - 2.25) < 0.01)
            #expect(throughputDropped == false)
            if case .usedCapacity = basis {} else { Issue.record("Expected .usedCapacity basis") }
        } else {
            Issue.record("Expected lengthening trend on .usedCapacity basis")
        }

        // 9. Raw duration fallback when neither bytesScanned nor volumeUsedBytes is present
        let rawDurationFallback = DriveReliabilityLedger(
            volumeKey: "VOL-10",
            volumeName: "RawFallback",
            firstSeenAt: baseDate,
            lastSeenAt: baseDate,
            repairHistory: [
                DriveRepairSample(completedAt: baseDate, durationSeconds: 20.0, bytesScanned: 0, outcome: mounted),
                DriveRepairSample(completedAt: baseDate.addingTimeInterval(120), durationSeconds: 28.0, bytesScanned: 0, outcome: mounted),
                DriveRepairSample(completedAt: baseDate.addingTimeInterval(240), durationSeconds: 45.0, bytesScanned: 0, outcome: mounted)
            ]
        )
        if case let .lengthening(ratio, _, _, throughputDropped, basis) = rawDurationFallback.repairTrend {
            #expect(abs(ratio - 2.25) < 0.01)
            #expect(throughputDropped == false)
            #expect(basis == .rawDuration)
        } else {
            Issue.record("Expected lengthening trend on .rawDuration basis")
        }
    }

    @Test("FileCheckHistoryStore caps repairHistory at 20 samples and backfills v0.3 JSON ledgers")
    func repairHistoryPersistenceCapAndBackfill() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mw-repair-history-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let historyURL = tempDir.appendingPathComponent("history.json")
        let store = FileCheckHistoryStore(fileURL: historyURL)
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)

        for idx in 0..<25 {
            let started = baseDate.addingTimeInterval(Double(idx) * 300)
            let duration = TimeInterval(10 + idx)
            let record = CompletedCheckRecord(
                volumeName: "CapDrive",
                bsdName: "disk9s1",
                filesystem: "exfat",
                startedAt: started,
                finishedAt: started.addingTimeInterval(duration),
                durationSeconds: duration,
                outcome: .mounted(URL(fileURLWithPath: "/Volumes/CapDrive")),
                totalBytesRead: 1_000_000_000,
                totalBytesWritten: 0,
                readErrors: 0,
                writeErrors: 0,
                readRetries: 0,
                volumeKey: "UUID-CAP",
                volumeUsedBytes: 250_000_000_000
            )
            store.recordCompletion(record)
        }

        let loaded = store.loadDriveLedgers()["UUID-CAP"]
        #expect(loaded?.repairHistory.count == FileCheckHistoryStore.maxRepairSamplesPerDrive)
        #expect(loaded?.repairHistory.first?.durationSeconds == 15.0)
        #expect(loaded?.repairHistory.last?.durationSeconds == 34.0)
        #expect(loaded?.repairHistory.last?.volumeUsedBytes == 250_000_000_000)

        // Verify v0.3 JSON without repairHistory field decodes and backfills from records
        let legacyURL = tempDir.appendingPathComponent("legacy-history.json")
        let legacyJSON = """
        {
          "baselines": {},
          "driveLedgers": {
            "UUID-LEGACY": {
              "cumulativeReadErrors": 0,
              "cumulativeRetries": 0,
              "cumulativeWriteErrors": 0,
              "dirtyMountCount": 3,
              "failedMountCount": 0,
              "firstSeenAt": "2026-01-01T00:00:00Z",
              "lastSeenAt": "2026-01-03T00:00:00Z",
              "unexpectedDisconnectCount": 0,
              "volumeKey": "UUID-LEGACY",
              "volumeName": "LegacyDrive"
            }
          },
          "records": [
            {
              "bsdName": "disk7s1",
              "durationSeconds": 60,
              "filesystem": "exfat",
              "finishedAt": "2026-01-03T00:01:00Z",
              "id": "00000000-0000-0000-0000-000000000003",
              "outcome": {"mounted":{"_0":"file:///Volumes/LegacyDrive"}},
              "readErrors": 0,
              "readRetries": 0,
              "startedAt": "2026-01-03T00:00:00Z",
              "totalBytesRead": 1000000000,
              "totalBytesWritten": 0,
              "volumeKey": "UUID-LEGACY",
              "volumeName": "LegacyDrive",
              "writeErrors": 0
            },
            {
              "bsdName": "disk7s1",
              "durationSeconds": 22,
              "filesystem": "exfat",
              "finishedAt": "2026-01-02T00:00:22Z",
              "id": "00000000-0000-0000-0000-000000000002",
              "outcome": {"mounted":{"_0":"file:///Volumes/LegacyDrive"}},
              "readErrors": 0,
              "readRetries": 0,
              "startedAt": "2026-01-02T00:00:00Z",
              "totalBytesRead": 1000000000,
              "totalBytesWritten": 0,
              "volumeKey": "UUID-LEGACY",
              "volumeName": "LegacyDrive",
              "writeErrors": 0
            },
            {
              "bsdName": "disk7s1",
              "durationSeconds": 20,
              "filesystem": "exfat",
              "finishedAt": "2026-01-01T00:00:20Z",
              "id": "00000000-0000-0000-0000-000000000001",
              "outcome": {"mounted":{"_0":"file:///Volumes/LegacyDrive"}},
              "readErrors": 0,
              "readRetries": 0,
              "startedAt": "2026-01-01T00:00:00Z",
              "totalBytesRead": 1000000000,
              "totalBytesWritten": 0,
              "volumeKey": "UUID-LEGACY",
              "volumeName": "LegacyDrive",
              "writeErrors": 0
            }
          ]
        }
        """
        try Data(legacyJSON.utf8).write(to: legacyURL)
        let legacyStore = FileCheckHistoryStore(fileURL: legacyURL)
        let legacyLedger = legacyStore.loadDriveLedgers()["UUID-LEGACY"]
        #expect(legacyLedger?.repairHistory.count == 3)
        #expect(legacyLedger?.repairHistory.map(\.durationSeconds) == [20.0, 22.0, 60.0])
        #expect(legacyLedger?.repairTrend == .stable)

        // Verify calling recordCompletion directly on a legacy v0.3 store backfills before appending
        let legacyWriteURL = tempDir.appendingPathComponent("legacy-write-history.json")
        try Data(legacyJSON.utf8).write(to: legacyWriteURL)
        let legacyWriteStore = FileCheckHistoryStore(fileURL: legacyWriteURL)
        let newStarted = Date(timeIntervalSince1970: 1_770_000_000)
        legacyWriteStore.recordCompletion(
            CompletedCheckRecord(
                volumeName: "LegacyDrive",
                bsdName: "disk7s1",
                filesystem: "exfat",
                startedAt: newStarted,
                finishedAt: newStarted.addingTimeInterval(65),
                durationSeconds: 65,
                outcome: .mounted(URL(fileURLWithPath: "/Volumes/LegacyDrive")),
                totalBytesRead: 1_000_000_000,
                totalBytesWritten: 0,
                readErrors: 0,
                writeErrors: 0,
                readRetries: 0,
                volumeKey: "UUID-LEGACY"
            )
        )
        let updatedLegacyLedger = legacyWriteStore.loadDriveLedgers()["UUID-LEGACY"]
        #expect(updatedLegacyLedger?.repairHistory.map(\.durationSeconds) == [20.0, 22.0, 60.0, 65.0])
        #expect(updatedLegacyLedger?.repairTrend.isLengthening == true)
        #expect(updatedLegacyLedger?.tier == .atRisk)
    }
}
