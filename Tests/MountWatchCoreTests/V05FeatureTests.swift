import Foundation
import MountWatchIOKitSmart
import Testing
@testable import MountWatchCore

private final class V05MockProcessScanner: ProcessScanning, @unchecked Sendable {
    var processes: [FsckProcessInfo] = []
    func scanFsckProcesses() -> [FsckProcessInfo] { processes }
}

private final class V05MockCatalog: DiskCatalogProviding, @unchecked Sendable {
    var volumes: [DiskVolumeInfo] = []
    func currentVolumes() -> [DiskVolumeInfo] { volumes }
    func volume(forBSDName bsdName: String) -> DiskVolumeInfo? { volumes.first { $0.bsdName == bsdName } }
    func start(onChange: @escaping @Sendable () -> Void) {}
    func stop() {}
}

private struct V05MockStatsReader: DiskStatsReading {
    func readStats(forWholeDiskBSDName wholeDiskBSDName: String, at timestamp: Date) -> IOBlockStorageStats? { nil }
}

private final class V05MockSleepPreventer: SleepPreventing, @unchecked Sendable {
    var isAssertionActive = false
    func setActive(_ active: Bool, reason: String) { isAssertionActive = active }
}

private struct V05MockStoreResolver: APFSPhysicalStoreResolving {
    let map: [String: String]
    func physicalWholeDiskBSDName(forWholeDisk wholeDiskBSDName: String) -> String? { map[wholeDiskBSDName] }
    func physicalDiskMap(forVolumes volumes: [DiskVolumeInfo]) -> [String: String] { map }
}

@Suite("v0.5 Features")
struct V05FeatureTests {
    @Test("AppHealthSummary escalates idle I/O errors, SMART alerts, and hub faults")
    func appHealthSummaryEscalation() {
        let healthy = AppHealthSummary.evaluate(
            activeSessions: [],
            unmountedExternalVolumes: [],
            externalDiskStats: ["disk4": IOBlockStorageStats(
                wholeDiskBSDName: "disk4",
                bytesRead: 1000,
                bytesWritten: 0,
                readOperations: 10,
                writeOperations: 0,
                readErrors: 0,
                writeErrors: 0,
                readRetries: 0,
                writeRetries: 0,
                sampledAt: Date()
            )],
            hubReports: [],
            smartReports: [:]
        )
        #expect(healthy.symbolName == "externaldrive.badge.checkmark")
        #expect(healthy.severity == .ok)
        #expect(healthy.idleAlertHeadline == nil)

        let ioErrors = AppHealthSummary.evaluate(
            activeSessions: [],
            unmountedExternalVolumes: [],
            externalDiskStats: ["disk4": IOBlockStorageStats(
                wholeDiskBSDName: "disk4",
                bytesRead: 1000,
                bytesWritten: 0,
                readOperations: 10,
                writeOperations: 0,
                readErrors: 2,
                writeErrors: 0,
                readRetries: 0,
                writeRetries: 0,
                sampledAt: Date()
            )],
            hubReports: [],
            smartReports: [:]
        )
        #expect(ioErrors.symbolName == "externaldrive.badge.exclamationmark")
        #expect(ioErrors.severity == .critical)
        #expect(ioErrors.idleAlertHeadline?.contains("Hardware I/O errors") == true)

        let smartWarning = SmartHealthReport(
            wholeDiskBSDName: "disk5",
            passed: true,
            temperatureCelsius: 78,
            powerOnHours: 100,
            reallocatedSectors: 0,
            pendingSectors: 0,
            modelName: "NVMe",
            summary: "78°C",
            source: .iokitNVMe,
            driveKind: .nvme
        )
        let idleCaution = AppHealthSummary.evaluate(
            activeSessions: [],
            unmountedExternalVolumes: [],
            externalDiskStats: [:],
            hubReports: [],
            smartReports: ["disk5": smartWarning],
            nvmeTempThresholdC: 75,
            hddTempThresholdC: 55
        )
        #expect(idleCaution.symbolName == "externaldrive.badge.exclamationmark")
        #expect(idleCaution.severity == .caution)

        let warmButWithinLimit = SmartHealthReport(
            wholeDiskBSDName: "disk5",
            passed: true,
            temperatureCelsius: 68,
            powerOnHours: 100,
            reallocatedSectors: 0,
            pendingSectors: 0,
            modelName: "NVMe",
            summary: "68°C",
            source: .iokitNVMe,
            driveKind: .nvme
        )
        for (limit, expected) in [(75, DriveHealthStatus.Severity.ok), (65, .caution)] {
            let state = AppHealthSummary.evaluate(
                activeSessions: [],
                unmountedExternalVolumes: [],
                externalDiskStats: [:],
                hubReports: [],
                smartReports: ["disk5": warmButWithinLimit],
                nvmeTempThresholdC: limit,
                hddTempThresholdC: 55
            )
            #expect(state.severity == expected)
        }
        #expect(warmButWithinLimit.health(temperatureWarningCelsius: 75) == .healthy)
        #expect(warmButWithinLimit.healthAlerts(temperatureWarningCelsius: 75).isEmpty)

        let smartFailing = SmartHealthReport(
            wholeDiskBSDName: "disk5",
            passed: false,
            temperatureCelsius: 45,
            powerOnHours: 100,
            reallocatedSectors: 0,
            pendingSectors: 0,
            modelName: "NVMe",
            summary: "FAILED",
            source: .iokitNVMe,
            driveKind: .nvme
        )
        let idleCritical = AppHealthSummary.evaluate(
            activeSessions: [],
            unmountedExternalVolumes: [],
            externalDiskStats: [:],
            hubReports: [],
            smartReports: ["disk5": smartFailing]
        )
        #expect(idleCritical.severity == .critical)
        #expect(idleCritical.idleAlertHeadline?.contains("S.M.A.R.T. failure") == true)
    }

    @Test("MountSafetyGuard and SleepGuardPlanner block across APFS physical and synthesized disks")
    func apfsPhysicalToSynthesizedSafetyGuard() {
        let physicalFsck = FsckProcessInfo(
            pid: 4321,
            ppid: 1,
            executableName: "fsck_apfs",
            filesystemDisplayName: "APFS",
            mode: .autoRepair,
            targetPartitionBSDName: "disk5s2",
            wholeDiskBSDName: "disk5",
            cpuPercent: 12.0,
            elapsedSeconds: 18,
            processState: "R",
            rawCommand: "/sbin/fsck_apfs -y /dev/rdisk5s2",
            isSystemTriggered: true
        )
        let physicalMap = ["disk6": "disk5"]

        let blocked = MountSafetyGuard.blockingFsckProcess(
            forPartitionBSDName: "disk6s1",
            wholeDiskBSDName: "disk6",
            activeProcesses: [physicalFsck],
            physicalDiskMap: physicalMap
        )
        #expect(blocked?.pid == 4321)

        let synthesizedVol = DiskVolumeInfo(
            bsdName: "disk6s1",
            wholeDiskBSDName: "disk6",
            volumeName: "SecureData",
            deviceVendor: "Apple",
            deviceModel: "APFS Volume",
            mediaSizeBytes: 500_000_000_000,
            filesystemKind: "apfs",
            volumePath: URL(fileURLWithPath: "/Volumes/SecureData"),
            volumeUUID: "UUID-APFS-6",
            isInternal: false,
            isMountable: true,
            isWholeDisk: false,
            isWritable: true
        )
        var settings = MountWatchSettings.defaultValue
        settings.sleepGuardMode = .allExternal
        let plan = SleepGuardPlanner.planSleepUnmounts(
            externalVolumes: [synthesizedVol],
            activeProcesses: [physicalFsck],
            settings: settings,
            physicalDiskMap: physicalMap
        )
        #expect(plan.candidates.isEmpty)
        #expect(plan.skippedForFsckNames == ["SecureData"])
    }

    @Test("USBHubReport.containsRotationalDisk traverses nested sub-hubs")
    func recursiveRotationalDetection() {
        let nestedHDD = USBHubDeviceNode(
            id: "hdd-node",
            name: "WD Elements",
            isStorageDrive: true,
            isRotational: true,
            wholeDiskBSDName: "disk7"
        )
        let nestedSSD = USBHubDeviceNode(
            id: "ssd-node",
            name: "Samsung T7",
            isStorageDrive: true,
            isRotational: false,
            wholeDiskBSDName: "disk8"
        )
        let subHub = USBHubDeviceNode(
            id: "subhub",
            name: "USB 3.0 Hub",
            isHub: true,
            children: [nestedHDD, nestedSSD]
        )
        let report = USBHubReport(
            id: "hub-1",
            displayName: "CalDigit Hub",
            powerMode: .selfPowered,
            totalAllocatedMilliAmps: 900,
            maxHubDepth: 1,
            attachedWholeDiskBSDNames: ["disk7", "disk8"],
            rootNodes: [subHub]
        )

        #expect(report.containsRotationalDisk("disk7") == true)
        #expect(report.containsRotationalDisk("disk7s1") == true)
        #expect(report.containsRotationalDisk("disk8") == false)
    }

    @Test("MountWatchURLCommand parses deep link routes and rejects malformed URLs")
    func urlCommandParsing() {
        #expect(MountWatchURLCommand.parse(URL(string: "mountwatch://open")!) == .open)
        #expect(MountWatchURLCommand.parse(URL(string: "mountwatch://")!) == .open)
        #expect(MountWatchURLCommand.parse(URL(string: "mountwatch://settings?pane=smartHealth")!) == .settings(pane: "smartHealth"))
        #expect(MountWatchURLCommand.parse(URL(string: "mountwatch://refresh")!) == .refresh)
        #expect(MountWatchURLCommand.parse(URL(string: "mountwatch://eject-all")!) == .ejectAll)
        #expect(MountWatchURLCommand.parse(URL(string: "mountwatch://eject?disk=disk4s1")!) == .eject(disk: "disk4s1"))
        #expect(MountWatchURLCommand.parse(URL(string: "mountwatch://smart?disk=disk5")!) == .smart(disk: "disk5"))
        #expect(MountWatchURLCommand.parse(URL(string: "mountwatch://smart")!) == .smart(disk: nil))
        #expect(MountWatchURLCommand.parse(URL(string: "mountwatch://report")!) == .report)
        #expect(MountWatchURLCommand.parse(URL(string: "https://example.com/open")!) == nil)
        #expect(MountWatchURLCommand.parse(URL(string: "mountwatch://eject")!) == nil)
        #expect(MountWatchURLCommand.parse(URL(string: "mountwatch://unknown")!) == nil)
    }

    @Test("CLICommandParser parses all subcommands, flags, and errors")
    func cliCommandParsing() {
        #expect(CLICommandParser.parse([]) == .command(.status(json: false)))
        #expect(CLICommandParser.parse(["status", "--json"]) == .command(.status(json: true)))
        #expect(CLICommandParser.parse(["hubs", "--json"]) == .command(.hubs(json: true)))
        #expect(CLICommandParser.parse(["ledger"]) == .command(.ledger(json: false)))
        #expect(CLICommandParser.parse(["smart", "disk4", "--smartctl", "/opt/homebrew/bin/smartctl", "--json"]) == .command(.smart(disk: "disk4", smartctlPath: "/opt/homebrew/bin/smartctl", json: true)))
        #expect(CLICommandParser.parse(["wait", "--disk", "Backup", "--timeout", "30", "--interval", "0.5", "--wait-for-start", "--json"]) == .command(.wait(disk: "Backup", timeoutSeconds: 30, intervalSeconds: 0.5, waitForStart: true, json: true)))
        #expect(CLICommandParser.parse(["eject", "disk4s1", "--json"]) == .command(.eject(target: "disk4s1", json: true)))
        #expect(CLICommandParser.parse(["eject-all", "--json"]) == .command(.ejectAll(json: true)))
        #expect(CLICommandParser.parse(["unmount", "Backup"]) == .command(.unmount(target: "Backup", json: false)))
        #expect(CLICommandParser.parse(["mount", "disk4s1", "--read-only", "--json"]) == .command(.mount(target: "disk4s1", readOnly: true, json: true)))
        #expect(CLICommandParser.parse(["logs", "disk4s1", "--last", "15", "--json"]) == .command(.logs(disk: "disk4s1", lookbackMinutes: 15, json: true)))
        #expect(CLICommandParser.parse(["report", "--output", "/tmp/report.md"]) == .command(.report(outputPath: "/tmp/report.md")))
        #expect(CLICommandParser.parse(["--version"]) == .command(.version))
        #expect(CLICommandParser.parse(["--help"]) == .command(.help))

        if case .error = CLICommandParser.parse(["eject"]) {} else {
            Issue.record("Expected error for missing target in eject")
        }
        if case .error = CLICommandParser.parse(["unknown-cmd"]) {} else {
            Issue.record("Expected error for unknown command")
        }
    }

    @Test("GlobalHotkey validation, ReleaseUpdateChecker asset selection, and Settings decoding")
    func hotkeyReleaseAndSettingsBackCompat() throws {
        #expect(GlobalHotkey.isValid(keyCode: 46, modifiers: GlobalHotkey.cmdModifier) == true)
        #expect(GlobalHotkey.isValid(keyCode: 46, modifiers: GlobalHotkey.shiftModifier) == false)
        #expect(GlobalHotkey(keyCode: 122, modifiers: GlobalHotkey.cmdModifier).displayString == "⌘F1")

        let legacyJSON = "{}"
        let decoded = try JSONDecoder().decode(MountWatchSettings.self, from: Data(legacyJSON.utf8))
        #expect(decoded.monitorInternalSystemSSDInBackground == true)
        #expect(decoded.checkForUpdatesAutomatically == false)

        let releaseJSON = """
        {
          "tag_name": "v0.5.0",
          "html_url": "https://github.com/PopolQue/MountWatch/releases/tag/v0.5.0",
          "name": "MountWatch v0.5.0",
          "assets": [
            {
              "name": "MountWatch-0.5.0-universal.zip",
              "browser_download_url": "https://github.com/PopolQue/MountWatch/releases/download/v0.5.0/MountWatch-0.5.0-universal.zip"
            },
            {
              "name": "MountWatch-0.5.0-universal.dmg",
              "browser_download_url": "https://github.com/PopolQue/MountWatch/releases/download/v0.5.0/MountWatch-0.5.0-universal.dmg"
            }
          ]
        }
        """
        let update = ReleaseUpdateChecker.parseGitHubReleaseJSON(Data(releaseJSON.utf8), currentVersion: "0.4.1")
        if case .updateAvailable(let latest, _, _, let assetURL) = update {
            #expect(latest == "0.5.0")
            #expect(assetURL?.lastPathComponent == "MountWatch-0.5.0-universal.dmg")
        } else {
            Issue.record("Expected updateAvailable with DMG asset URL")
        }
    }

    @Test("DiskActionExecutor blocks while fsck is active and SubprocessRunner delivers stdin")
    func diskActionExecutorAndSubprocessStdin() {
        let scanner = V05MockProcessScanner()
        scanner.processes = [
            FsckProcessInfo(
                pid: 9911,
                ppid: 1,
                executableName: "fsck_exfat",
                filesystemDisplayName: "exFAT",
                mode: .autoRepair,
                targetPartitionBSDName: "disk9s1",
                wholeDiskBSDName: "disk9",
                cpuPercent: 5.0,
                elapsedSeconds: 10,
                processState: "R",
                rawCommand: "/sbin/fsck_exfat -y /dev/rdisk9s1",
                isSystemTriggered: true
            )
        ]

        let executor = DiskActionExecutor(processScanner: scanner)
        let res = executor.mountVolume(bsdName: "disk9s1", readOnly: true)
        if case .blockedByFsck(let proc) = res {
            #expect(proc.pid == 9911)
        } else {
            Issue.record("Expected blockedByFsck")
        }

        let catResult = SubprocessRunner.run(
            executableURL: URL(fileURLWithPath: "/bin/cat"),
            arguments: [],
            standardInputData: Data("mountwatch-stdin-ok\n".utf8),
            timeoutSeconds: 2.0
        )
        #expect(catResult?.exitCode == 0)
        #expect(String(data: catResult?.stdout ?? Data(), encoding: .utf8) == "mountwatch-stdin-ok\n")
    }

    @Test("SubprocessRunner survives a child that exits without reading stdin")
    func subprocessStdinBrokenPipe() {
        // Larger than the pipe buffer, so the write is guaranteed to hit a closed read end.
        let result = SubprocessRunner.run(
            executableURL: URL(fileURLWithPath: "/usr/bin/true"),
            arguments: [],
            standardInputData: Data(repeating: 0x41, count: 1_048_576),
            timeoutSeconds: 5.0
        )
        #expect(result?.exitCode == 0)
        #expect(result?.timedOut == false)
        // The write happens on a background queue; give a stray SIGPIPE time to surface here.
        Thread.sleep(forTimeInterval: 0.2)
    }

    @Test("MountWatchIOKitSmart C bridge handles invalid disk names safely")
    func iokitSmartBridgeSafety() {
        let emptyCap = "".withCString { mw_iokit_smart_capability($0) }
        #expect(emptyCap == MW_SMART_CAPABILITY_NONE)

        let bogusCap = "disk999999".withCString { mw_iokit_smart_capability($0) }
        #expect(bogusCap == MW_SMART_CAPABILITY_NONE)

        var raw = [UInt8](repeating: 0, count: 512)
        var model = [CChar](repeating: 0, count: 64)
        let nvmeStatus = "disk999999".withCString { cName in
            raw.withUnsafeMutableBufferPointer { rawPtr in
                model.withUnsafeMutableBufferPointer { modelPtr in
                    mw_iokit_read_nvme_smart(cName, rawPtr.baseAddress, modelPtr.baseAddress, modelPtr.count)
                }
            }
        }
        #expect(nvmeStatus != 0)
    }

    @Test("EN and DE localization catalogs have identical keys and valid plist format")
    func localizationCatalogsParity() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let enURL = repoRoot.appendingPathComponent("Resources/Localization/en.lproj/Localizable.strings")
        let deURL = repoRoot.appendingPathComponent("Resources/Localization/de.lproj/Localizable.strings")

        let enData = try Data(contentsOf: enURL)
        let deData = try Data(contentsOf: deURL)

        let enDict = try #require(PropertyListSerialization.propertyList(from: enData, format: nil) as? [String: String])
        let deDict = try #require(PropertyListSerialization.propertyList(from: deData, format: nil) as? [String: String])

        #expect(!enDict.isEmpty)
        #expect(Set(enDict.keys) == Set(deDict.keys))

        // Every translated string must be used, and every used key must be translated.
        let sources = repoRoot.appendingPathComponent("Sources")
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        var usedKeys = Set<String>()
        for case let url as URL in files where url.pathExtension == "swift" {
            let text = try String(contentsOf: url, encoding: .utf8)
            for match in text.matches(of: /L10n\.tr\(\s*"([^"]+)"/) {
                usedKeys.insert(String(match.1))
            }
        }
        #expect(usedKeys.subtracting(enDict.keys).isEmpty)
        #expect(Set(enDict.keys).subtracting(usedKeys).isEmpty)
    }

    private func makeVolume(
        _ bsdName: String,
        disk: String,
        mountedAt path: String? = nil,
        isEncrypted: Bool = false,
        lockState: Bool? = nil
    ) -> DiskVolumeInfo {
        DiskVolumeInfo(
            bsdName: bsdName,
            wholeDiskBSDName: disk,
            volumeName: "Backup",
            deviceVendor: "Test",
            deviceModel: "Drive",
            mediaSizeBytes: 1_000_000_000_000,
            filesystemKind: "apfs",
            volumePath: path.map { URL(fileURLWithPath: $0) },
            volumeUUID: "UUID-\(bsdName)",
            isInternal: false,
            isMountable: true,
            isWholeDisk: false,
            isWritable: true,
            isEncrypted: isEncrypted,
            reportedLockState: lockState
        )
    }

    @Test("Only encrypted, unmounted volumes that are not already unlocked count as locked")
    func lockedVolumeState() {
        #expect(makeVolume("disk6s1", disk: "disk6", isEncrypted: true, lockState: true).isLocked)
        #expect(makeVolume("disk6s1", disk: "disk6", isEncrypted: true, lockState: nil).isLocked)
        #expect(!makeVolume("disk6s1", disk: "disk6", isEncrypted: true, lockState: false).isLocked)
        #expect(!makeVolume("disk6s1", disk: "disk6", mountedAt: "/Volumes/Backup", isEncrypted: true).isLocked)
        #expect(!makeVolume("disk6s1", disk: "disk6").isLocked)
        let unlocked = makeVolume("disk6s1", disk: "disk6", isEncrypted: true, lockState: false)
        #expect(!unlocked.withCapacity(totalBytes: 10, freeBytes: 5).isLocked)
    }

    /// Runs one check to exit, then ticks at each offset (seconds after exit) and returns the tracker states.
    private func waitStates(
        fsckTarget: String,
        fsckDisk: String,
        during: [DiskVolumeInfo],
        after: [DiskVolumeInfo],
        physicalDiskMap: [String: String] = [:],
        offsets: [TimeInterval]
    ) -> [FsckWaitTracker.State] {
        let scanner = V05MockProcessScanner()
        let catalog = V05MockCatalog()
        let coordinator = CheckCoordinator(
            processScanner: scanner,
            diskCatalog: catalog,
            statsReader: V05MockStatsReader(),
            sleepPreventer: V05MockSleepPreventer(),
            physicalStoreResolver: V05MockStoreResolver(map: physicalDiskMap)
        )
        scanner.processes = [FsckProcessInfo(
            pid: 777,
            ppid: 1,
            executableName: "fsck_apfs",
            filesystemDisplayName: "APFS",
            mode: .autoRepair,
            targetPartitionBSDName: fsckTarget,
            wholeDiskBSDName: fsckDisk,
            cpuPercent: 5,
            elapsedSeconds: 30,
            processState: "R",
            rawCommand: "/sbin/fsck_apfs -y /dev/r\(fsckTarget)",
            isSystemTriggered: true
        )]
        catalog.volumes = during
        var tracker = FsckWaitTracker(diskFilter: nil)
        let start = Date()
        guard case .checking = tracker.update(with: coordinator.tick(now: start)) else {
            Issue.record("Expected an active check")
            return []
        }
        scanner.processes = []
        catalog.volumes = after
        return offsets.map { tracker.update(with: coordinator.tick(now: start.addingTimeInterval(1 + $0))) }
    }

    @Test("wait reports failure when the volume never mounts, not success at process exit")
    func waitSettlesBeforeReporting() {
        let unmounted = makeVolume("disk4s1", disk: "disk4")
        let mounted = makeVolume("disk4s1", disk: "disk4", mountedAt: "/Volumes/Backup")

        #expect(waitStates(fsckTarget: "disk4s1", fsckDisk: "disk4", during: [unmounted], after: [unmounted], offsets: [0, 2, 6])
            == [.settling, .settling, .finished(failed: true)])
        #expect(waitStates(fsckTarget: "disk4s1", fsckDisk: "disk4", during: [unmounted], after: [mounted], offsets: [0])
            == [.finished(failed: false)])
        #expect(waitStates(fsckTarget: "disk4s1", fsckDisk: "disk4", during: [unmounted], after: [], offsets: [0])
            == [.finished(failed: true)])
    }

    @Test("An APFS check on the physical store counts as mounted when its synthesized volume mounts")
    func apfsPhysicalStoreOutcome() {
        let states = waitStates(
            fsckTarget: "disk5s2",
            fsckDisk: "disk5",
            during: [makeVolume("disk6s1", disk: "disk6")],
            after: [makeVolume("disk6s1", disk: "disk6", mountedAt: "/Volumes/Backup")],
            physicalDiskMap: ["disk6": "disk5"],
            offsets: [0]
        )
        #expect(states == [.finished(failed: false)])
    }
}
