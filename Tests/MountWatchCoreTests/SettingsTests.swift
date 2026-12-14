import Foundation
import Testing
@testable import MountWatchCore

private final class SettingsMockScanner: ProcessScanning, @unchecked Sendable {
    var processes: [FsckProcessInfo] = []
    func scanFsckProcesses() -> [FsckProcessInfo] { processes }
}

private final class SettingsMockCatalog: DiskCatalogProviding, @unchecked Sendable {
    var volumes: [DiskVolumeInfo] = []
    func currentVolumes() -> [DiskVolumeInfo] { volumes }
    func volume(forBSDName bsdName: String) -> DiskVolumeInfo? {
        volumes.first { $0.bsdName == bsdName }
    }
    func start(onChange: @escaping @Sendable () -> Void) {}
    func stop() {}
}

private final class SettingsMockStats: DiskStatsReading, @unchecked Sendable {
    var statsByDisk: [String: IOBlockStorageStats] = [:]
    func readStats(forWholeDiskBSDName wholeDiskBSDName: String, at timestamp: Date) -> IOBlockStorageStats? {
        statsByDisk[wholeDiskBSDName]
    }
}

private final class SettingsMockSleep: SleepPreventing, @unchecked Sendable {
    var isAssertionActive: Bool = false
    func setActive(_ active: Bool, reason: String) {
        isAssertionActive = active
    }
}

@Suite("Advanced Settings")
struct SettingsTests {
    @Test("MountWatchSettings sanitizes out-of-range values and deduplicates ignored volumes")
    func settingsSanitizeAndCodable() throws {
        let raw = MountWatchSettings(
            preventSleepWhileChecking: false,
            autoOpenFinderOnMount: true,
            menuBarReadoutMode: .eta,
            showNonJournaledReminder: false,
            activePollIntervalSeconds: 0.1,
            idlePollIntervalSeconds: 99.0,
            stallThresholdSeconds: 2.0,
            completionGracePeriodSeconds: 100.0,
            systemLogLookbackMinutes: 500,
            historyRetentionLimit: 2,
            notifications: NotificationPreferences(enabled: true, playSound: false, onCheckStarted: false),
            includeMountedDiskImages: true,
            ignoredVolumeIdentifiers: [" TimeMachine ", "timemachine", "", "Backup"],
            customSmartCtlPath: " /opt/homebrew/bin/smartctl "
        )

        let clean = raw.sanitized()
        #expect(clean.activePollIntervalSeconds == 0.5)
        #expect(clean.idlePollIntervalSeconds == 30.0)
        #expect(clean.stallThresholdSeconds == 15.0)
        #expect(clean.completionGracePeriodSeconds == 30.0)
        #expect(clean.systemLogLookbackMinutes == 120)
        #expect(clean.historyRetentionLimit == 10)
        #expect(clean.ignoredVolumeIdentifiers == ["TimeMachine", "Backup"])
        #expect(clean.customSmartCtlPath == "/opt/homebrew/bin/smartctl")

        let data = try JSONEncoder().encode(clean)
        let decoded = try JSONDecoder().decode(MountWatchSettings.self, from: data)
        #expect(decoded == clean)
    }

    @Test("CheckCoordinator applySettings updates poll intervals, dmg filter, and ignored volumes")
    func coordinatorAppliesSettingsLive() {
        let scanner = SettingsMockScanner()
        let catalog = SettingsMockCatalog()
        let stats = SettingsMockStats()
        let sleep = SettingsMockSleep()

        let coordinator = CheckCoordinator(
            processScanner: scanner,
            diskCatalog: catalog,
            statsReader: stats,
            sleepPreventer: sleep
        )

        let dmgVolume = DiskVolumeInfo(
            bsdName: "disk9s1",
            wholeDiskBSDName: "disk9",
            volumeName: "Installer",
            deviceVendor: "Apple",
            deviceModel: "Disk Image",
            mediaSizeBytes: 100_000_000,
            filesystemKind: "apfs",
            volumePath: URL(fileURLWithPath: "/Volumes/Installer"),
            volumeUUID: nil,
            isInternal: false,
            isMountable: true,
            isWholeDisk: false,
            isWritable: false,
            protocolName: "Disk Image",
            isBrowsable: true
        )
        let simHidden = DiskVolumeInfo(
            bsdName: "disk8s1",
            wholeDiskBSDName: "disk8",
            volumeName: "iOS_22E238",
            deviceVendor: "Apple",
            deviceModel: "Disk Image",
            mediaSizeBytes: 8_000_000_000,
            filesystemKind: "apfs",
            volumePath: URL(fileURLWithPath: "/Library/Developer/CoreSimulator/Volumes/iOS_22E238"),
            volumeUUID: nil,
            isInternal: false,
            isMountable: true,
            isWholeDisk: false,
            isWritable: false,
            protocolName: "Disk Image",
            isBrowsable: false
        )
        let timeMachine = DiskVolumeInfo(
            bsdName: "disk5s1",
            wholeDiskBSDName: "disk5",
            volumeName: "TimeMachine",
            deviceVendor: "Generic",
            deviceModel: "USB-C Drive",
            mediaSizeBytes: 2_000_000_000_000,
            filesystemKind: "apfs",
            volumePath: URL(fileURLWithPath: "/Volumes/TimeMachine"),
            volumeUUID: "UUID-TM",
            isInternal: false,
            isMountable: true,
            isWholeDisk: false,
            isWritable: true,
            protocolName: "USB",
            isBrowsable: true
        )

        catalog.volumes = [dmgVolume, simHidden, timeMachine]

        var settings = MountWatchSettings.defaultValue
        settings.idlePollIntervalSeconds = 7.0
        settings.includeMountedDiskImages = true
        settings.ignoredVolumeIdentifiers = ["TimeMachine"]
        coordinator.applySettings(settings)

        let tick1 = coordinator.tick(now: Date(timeIntervalSince1970: 100))
        #expect(tick1.recommendedPollInterval == 7.0)
        // Browsable .dmg included, CoreSimulator nobrowse excluded, TimeMachine ignored
        #expect(tick1.externalVolumes.map(\.bsdName) == ["disk9s1"])

        // Removing TimeMachine while ignored should NOT emit unexpectedDisconnect
        catalog.volumes = [dmgVolume, simHidden]
        let tick2 = coordinator.tick(now: Date(timeIntervalSince1970: 103))
        #expect(tick2.events.isEmpty)
    }

    @Test("FileCheckHistoryStore removes individual baselines and clears all baselines")
    func historyStoreBaselineRemoval() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mountwatch-settings-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = FileCheckHistoryStore(fileURL: tempDir.appendingPathComponent("history.json"))
        let r1 = CompletedCheckRecord(
            volumeName: "DriveA",
            bsdName: "disk4s1",
            filesystem: "exFAT",
            startedAt: Date(timeIntervalSince1970: 100),
            finishedAt: Date(timeIntervalSince1970: 200),
            durationSeconds: 100,
            outcome: .mounted(URL(fileURLWithPath: "/Volumes/DriveA")),
            totalBytesRead: 20_000_000,
            totalBytesWritten: 0,
            readErrors: 0,
            writeErrors: 0,
            readRetries: 0,
            volumeKey: "KEY-A"
        )
        let r2 = CompletedCheckRecord(
            volumeName: "DriveB",
            bsdName: "disk5s1",
            filesystem: "exFAT",
            startedAt: Date(timeIntervalSince1970: 300),
            finishedAt: Date(timeIntervalSince1970: 400),
            durationSeconds: 100,
            outcome: .mounted(URL(fileURLWithPath: "/Volumes/DriveB")),
            totalBytesRead: 30_000_000,
            totalBytesWritten: 0,
            readErrors: 0,
            writeErrors: 0,
            readRetries: 0,
            volumeKey: "KEY-B"
        )

        store.recordCompletion(r1)
        store.recordCompletion(r2)
        #expect(store.loadBaselines().count == 2)

        store.removeBaseline(forVolumeKey: "KEY-A")
        #expect(store.baseline(forVolumeKey: "KEY-A") == nil)
        #expect(store.baseline(forVolumeKey: "KEY-B") != nil)

        store.clearBaselines()
        #expect(store.loadBaselines().isEmpty)
    }

    @Test("SmartCtlReader.detectExecutablePath validates custom paths")
    func smartCtlPathDetection() {
        #expect(SmartCtlReader.detectExecutablePath(customPath: "/nonexistent/smartctl") == nil)
        #expect(SmartCtlReader.detectExecutablePath(customPath: "/bin/ls") == "/bin/ls")
    }

    @Test("FileCheckHistoryStore.setMaxRecords trims persisted records dynamically")
    func historyStoreRetentionTrimming() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mountwatch-retention-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = FileCheckHistoryStore(fileURL: tempDir.appendingPathComponent("history.json"))
        for i in 0..<15 {
            store.recordCompletion(
                CompletedCheckRecord(
                    volumeName: "Drive\(i)",
                    bsdName: "disk4s1",
                    filesystem: "exFAT",
                    startedAt: Date(timeIntervalSince1970: Double(i * 100)),
                    finishedAt: Date(timeIntervalSince1970: Double(i * 100 + 50)),
                    durationSeconds: 50,
                    outcome: .mounted(URL(fileURLWithPath: "/Volumes/Drive\(i)")),
                    totalBytesRead: 10_000_000,
                    totalBytesWritten: 0,
                    readErrors: 0,
                    writeErrors: 0,
                    readRetries: 0
                )
            )
        }
        #expect(store.loadRecords().count == 15)

        store.setMaxRecords(10)
        #expect(store.loadRecords().count == 10)
    }

    @Test("MountSafetyGuard blocks active fsck on same partition or sibling partition on same physical disk")
    func mountSafetyGuardBlocksSameOrSiblingPartition() {
        let activeExFAT = FsckProcessInfo(
            pid: 4201,
            ppid: 1,
            executableName: "fsck_exfat",
            filesystemDisplayName: "exFAT",
            mode: .autoRepair,
            targetPartitionBSDName: "disk4s1",
            wholeDiskBSDName: "disk4",
            cpuPercent: 12.0,
            elapsedSeconds: 15,
            processState: "R",
            rawCommand: "/System/Library/Filesystems/exfat.fs/Contents/Resources/fsck_exfat -y /dev/rdisk4s1",
            isSystemTriggered: true
        )

        let samePartition = MountSafetyGuard.blockingFsckProcess(
            forPartitionBSDName: "disk4s1",
            wholeDiskBSDName: "disk4",
            activeProcesses: [activeExFAT]
        )
        #expect(samePartition?.pid == 4201)

        let siblingPartition = MountSafetyGuard.blockingFsckProcess(
            forPartitionBSDName: "disk4s2",
            wholeDiskBSDName: "disk4",
            activeProcesses: [activeExFAT]
        )
        #expect(siblingPartition?.pid == 4201)

        let unrelatedDisk = MountSafetyGuard.blockingFsckProcess(
            forPartitionBSDName: "disk5s1",
            wholeDiskBSDName: "disk5",
            activeProcesses: [activeExFAT]
        )
        #expect(unrelatedDisk == nil)
    }

    @Test("MountWatchSettings decodes legacy JSON without alias maps and sanitizes custom names")
    func settingsBackwardCompatibleDecodingAndAliasSanitization() throws {
        let legacyJSON = """
        {
          "preventSleepWhileChecking": false,
          "autoOpenFinderOnMount": true,
          "menuBarReadoutMode": "eta",
          "showNonJournaledReminder": false,
          "activePollIntervalSeconds": 2.0,
          "idlePollIntervalSeconds": 5.0,
          "stallThresholdSeconds": 60.0,
          "completionGracePeriodSeconds": 6.0,
          "systemLogLookbackMinutes": 15,
          "historyRetentionLimit": 100,
          "notifications": {
            "enabled": true,
            "playSound": false,
            "onCheckStarted": true,
            "onMountedCleanly": true,
            "onHealthWarning": true,
            "onUnexpectedDisconnect": true,
            "onFailedToMount": true
          },
          "includeMountedDiskImages": false,
          "ignoredVolumeIdentifiers": ["Backup"],
          "customSmartCtlPath": ""
        }
        """

        let decoded = try JSONDecoder().decode(MountWatchSettings.self, from: Data(legacyJSON.utf8))
        #expect(decoded.preventSleepWhileChecking == false)
        #expect(decoded.autoOpenFinderOnMount == true)
        #expect(decoded.customHubNames.isEmpty)
        #expect(decoded.customDriveNames.isEmpty)

        var withAliases = decoded
        withAliases.customHubNames = [
            " hub-cc-3679:0001 ": " Hama Desk Hub ",
            "empty-hub": "   ",
        ]
        withAliases.customDriveNames = [
            "UUID-1": " DJ Backup ",
            " ": "Ignored",
        ]
        let clean = withAliases.sanitized()
        #expect(clean.customHubNames == ["hub-cc-3679:0001": "Hama Desk Hub"])
        #expect(clean.customDriveNames == ["UUID-1": "DJ Backup"])
        #expect(clean.resolvedHubName(hardwareKey: "hub-cc-3679:0001", fallback: "GsCooLink") == "Hama Desk Hub")
        #expect(clean.resolvedHubName(hardwareKey: "unknown", fallback: "GsCooLink") == "GsCooLink")
        #expect(clean.resolvedDriveName(volumeKey: "UUID-1", fallback: "USBDRIVE") == "DJ Backup")
        #expect(clean.resolvedDriveName(volumeKey: "UUID-2", fallback: "USB128") == "USB128")
    }

    @Test("Default idle poll interval is 5 seconds")
    func defaultIdlePollIntervalIsFiveSeconds() {
        #expect(MountWatchSettings.defaultValue.idlePollIntervalSeconds == 5.0)
    }
}
