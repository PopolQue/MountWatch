import Foundation
import Testing
@testable import MountWatchCore

private final class EmptyScanner: ProcessScanning, @unchecked Sendable {
    func scanFsckProcesses() -> [FsckProcessInfo] { [] }
}

private final class MutableCatalog: DiskCatalogProviding, @unchecked Sendable {
    var volumes: [DiskVolumeInfo] = []
    func currentVolumes() -> [DiskVolumeInfo] { volumes }
    func volume(forBSDName bsdName: String) -> DiskVolumeInfo? {
        volumes.first { $0.bsdName == bsdName }
    }
    func start(onChange: @escaping @Sendable () -> Void) {}
    func stop() {}
}

private final class EmptyStatsReader: DiskStatsReading, @unchecked Sendable {
    func readStats(forWholeDiskBSDName wholeDiskBSDName: String, at timestamp: Date) -> IOBlockStorageStats? {
        nil
    }
}

private final class NoopSleepPreventer: SleepPreventing, @unchecked Sendable {
    var isAssertionActive: Bool = false
    func setActive(_ active: Bool, reason: String) {
        isAssertionActive = active
    }
}

@Suite("v0.2 Features")
struct V02FeatureTests {
    @Test("FileCheckHistoryStore persists records, updates baselines, and computes learned ETA")
    func historyStorePersistenceAndETA() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mountwatch-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let historyURL = tempDir.appendingPathComponent("history.json")
        let store = FileCheckHistoryStore(fileURL: historyURL)

        let record1 = CompletedCheckRecord(
            volumeName: "LaCie",
            bsdName: "disk4s1",
            filesystem: "exFAT",
            startedAt: Date(timeIntervalSince1970: 1_000),
            finishedAt: Date(timeIntervalSince1970: 1_600),
            durationSeconds: 600,
            outcome: .mounted(URL(fileURLWithPath: "/Volumes/LaCie")),
            totalBytesRead: 20_000_000_000,
            totalBytesWritten: 1_000_000,
            readErrors: 0,
            writeErrors: 0,
            readRetries: 1,
            volumeKey: "UUID-123"
        )
        store.recordCompletion(record1)

        // Reload from disk with a fresh instance
        let reloaded = FileCheckHistoryStore(fileURL: historyURL)
        #expect(reloaded.loadRecords().count == 1)

        let baseline = reloaded.baseline(forVolumeKey: "UUID-123")
        #expect(baseline != nil)
        #expect(baseline?.checkCount == 1)
        #expect(baseline?.lastBytesScanned == 20_000_000_000)
        #expect(baseline?.totalHistoricalRetries == 1)

        // Non-mounted outcome should not overwrite lastBytesScanned
        let failedRecord = CompletedCheckRecord(
            volumeName: "LaCie",
            bsdName: "disk4s1",
            filesystem: "exFAT",
            startedAt: Date(timeIntervalSince1970: 2_000),
            finishedAt: Date(timeIntervalSince1970: 2_100),
            durationSeconds: 100,
            outcome: .failedToMount,
            totalBytesRead: 1_000_000,
            totalBytesWritten: 0,
            readErrors: 2,
            writeErrors: 0,
            readRetries: 0,
            volumeKey: "UUID-123"
        )
        reloaded.recordCompletion(failedRecord)
        let afterFail = reloaded.baseline(forVolumeKey: "UUID-123")
        #expect(afterFail?.lastBytesScanned == 20_000_000_000)
        #expect(afterFail?.totalHistoricalErrors == 2)

        if let afterFail {
            let estimate = CheckHistoryKeys.estimateProgress(
                bytesScanned: 10_000_000_000,
                elapsedSeconds: 300,
                readBytesPerSecond: 20_000_000,
                baseline: afterFail
            )
            #expect(estimate != nil)
            #expect(abs((estimate?.fraction ?? 0) - 0.5) < 0.01)
            #expect(abs((estimate?.estimatedRemainingSeconds ?? 0) - 500) < 1.0)
        }
    }

    @Test("LsofParser parses -F pcn output, deduplicates paths, and excludes own PID")
    func lsofParser() {
        let output = """
        p1234
        cBitwig Studio
        n/Volumes/LaCie/Projects/Kick.wav
        n/Volumes/LaCie/Projects/Kick.wav
        n/Volumes/LaCie/Projects/Snare.wav
        n/Volumes/LaCie/Projects/Hat.wav
        n/Volumes/LaCie/Projects/ExtraIgnored.wav
        p9999
        cMountWatch
        n/Volumes/LaCie
        p555
        cFinder
        n/Volumes/LaCie/Folder
        """

        let blockers = LsofParser.parse(output: output, excludingPID: 9999)
        #expect(blockers.count == 2)
        #expect(blockers[0].processName == "Bitwig Studio")
        #expect(blockers[0].pid == 1234)
        #expect(blockers[0].openPaths.count == 3)
        #expect(blockers[1].processName == "Finder")
        #expect(blockers[1].pid == 555)
    }

    @Test("SystemLogParser filters FSModule/media-not-present noise and keeps relevant events")
    func systemLogParser() {
        let raw = """
        Timestamp                       Ty Process[PID:TID]
        2026-12-12 10:31:38.013 Df kernel[0:dfa3f] (IOStorageFamily) disk4s1: media is not present.
        2026-12-12 10:31:58.893 Df diskarbitrationd[125:dfb1c] Found FSModule: exfat_fskit
        2026-12-12 10:31:58.893 Df diskarbitrationd[125:dfb1c] fsck status -56 /dev/rdisk4s1
        2026-12-12 10:31:59.048 E  diskarbitrationd[125:dfa31] unable to mount /dev/disk4s1 (status code 0x00001001).
        """

        let entries = SystemLogParser.parse(output: raw)
        #expect(entries.count == 2)
        #expect(entries[0].process == "diskarbitrationd")
        #expect(entries[0].level == "Df")
        #expect(entries[0].message.contains("fsck status -56"))
        #expect(entries[1].level == "E")
        #expect(entries[1].message.contains("unable to mount"))
    }

    @Test("SmartCtlParser parses ATA and NVMe JSON outputs")
    func smartCtlParser() throws {
        let ataJSON = """
        {
          "model_name": "ST2000LM007-1R8174",
          "smart_status": { "passed": true },
          "temperature": { "current": 36 },
          "power_on_time": { "hours": 1420 },
          "ata_smart_attributes": {
            "table": [
              { "id": 5, "name": "Reallocated_Sector_Ct", "raw": { "value": 3 } },
              { "id": 197, "name": "Current_Pending_Sector", "raw": { "value": 1 } }
            ]
          }
        }
        """.data(using: .utf8)!

        let report = SmartCtlParser.parse(jsonData: ataJSON, wholeDiskBSDName: "disk4")
        #expect(report != nil)
        #expect(report?.passed == true)
        #expect(report?.temperatureCelsius == 36)
        #expect(report?.powerOnHours == 1420)
        #expect(report?.reallocatedSectors == 3)
        #expect(report?.pendingSectors == 1)
        #expect(report?.summary.contains("3 reallocated") == true)

        let nvmeJSON = """
        {
          "model_name": "Samsung SSD 980",
          "smart_status": { "passed": true },
          "nvme_smart_health_information_log": {
            "temperature": 41,
            "media_errors": 0
          }
        }
        """.data(using: .utf8)!
        let nvmeReport = SmartCtlParser.parse(jsonData: nvmeJSON, wholeDiskBSDName: "disk5")
        #expect(nvmeReport?.temperatureCelsius == 41)
        #expect(nvmeReport?.reallocatedSectors == 0)
    }

    @Test("SmartCtlReader.supportsNativeSmart gates inline SMART to native SMART transports")
    func smartCtlSupportsNativeSmartGating() {
        #expect(SmartCtlReader.supportsNativeSmart(protocolName: "Thunderbolt", isUSB4Tunnel: false) == true)
        #expect(SmartCtlReader.supportsNativeSmart(protocolName: "NVMe", isUSB4Tunnel: false) == true)
        #expect(SmartCtlReader.supportsNativeSmart(protocolName: "PCI-Express", isUSB4Tunnel: false) == true)
        #expect(SmartCtlReader.supportsNativeSmart(protocolName: "SATA", isUSB4Tunnel: false) == true)
        #expect(SmartCtlReader.supportsNativeSmart(protocolName: "SAS", isUSB4Tunnel: false) == true)
        #expect(SmartCtlReader.supportsNativeSmart(protocolName: "Apple Fabric", isUSB4Tunnel: false) == true)
        #expect(SmartCtlReader.supportsNativeSmart(protocolName: "USB", isUSB4Tunnel: true) == true)

        #expect(SmartCtlReader.supportsNativeSmart(protocolName: "USB", isUSB4Tunnel: false) == false)
        #expect(SmartCtlReader.supportsNativeSmart(protocolName: "Secure Digital", isUSB4Tunnel: false) == false)
        #expect(SmartCtlReader.supportsNativeSmart(protocolName: "Disk Image", isUSB4Tunnel: false) == false)
        #expect(SmartCtlReader.supportsNativeSmart(protocolName: nil, isUSB4Tunnel: false) == false)
        #expect(SmartCtlReader.supportsNativeSmart(protocolName: "", isUSB4Tunnel: false) == false)
    }

    @Test("USBLinkParser maps XHCI and legacy USB speed codes")
    func usbLinkParser() {
        #expect(USBLinkParser.parseXHCISpeed(3)?.label == "480 Mbps")
        #expect(USBLinkParser.parseXHCISpeed(3)?.isDegradedUSB2 == true)
        #expect(USBLinkParser.parseXHCISpeed(4)?.label == "5 Gbps")
        #expect(USBLinkParser.parseXHCISpeed(4)?.isDegradedUSB2 == false)
        #expect(USBLinkParser.parseXHCISpeed(5)?.label == "10 Gbps")
        #expect(USBLinkParser.parseLegacySpeed(2)?.isDegradedUSB2 == true)
        #expect(USBLinkParser.parseLegacySpeed(3)?.label == "5 Gbps")
    }

    @Test("CheckCoordinator distinguishes unexpected disconnect from clean unmount")
    func unexpectedDisconnectDetection() {
        let catalog = MutableCatalog()
        let coordinator = CheckCoordinator(
            processScanner: EmptyScanner(),
            diskCatalog: catalog,
            statsReader: EmptyStatsReader(),
            sleepPreventer: NoopSleepPreventer()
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
            volumeUUID: "UUID-123",
            isInternal: false,
            isMountable: true,
            isWholeDisk: false,
            isWritable: true
        )

        // 1. Mount appears, then vanishes without expected unmount -> .unexpectedDisconnect
        catalog.volumes = [mountedLaCie]
        _ = coordinator.tick(now: Date(timeIntervalSince1970: 100))

        catalog.volumes = []
        let disconnectTick = coordinator.tick(now: Date(timeIntervalSince1970: 103))
        #expect(disconnectTick.events.count == 1)
        if case .completed(let record) = disconnectTick.events[0] {
            #expect(record.outcome == .unexpectedDisconnect)
        } else {
            Issue.record("Expected .unexpectedDisconnect event")
        }

        // 2. Mount appears, markExpectedUnmount called, then vanishes -> NO unexpectedDisconnect
        catalog.volumes = [mountedLaCie]
        _ = coordinator.tick(now: Date(timeIntervalSince1970: 200))

        coordinator.markExpectedUnmount(bsdName: "disk4s1", volumePath: mountedURL)
        catalog.volumes = []
        let cleanTick = coordinator.tick(now: Date(timeIntervalSince1970: 203))
        #expect(cleanTick.events.isEmpty)
    }

    @Test("isUserExternalVolume excludes CoreSimulator, virtual disk images, and nobrowse mounts")
    func filtersVirtualAndSystemMounts() {
        let simRuntime = DiskVolumeInfo(
            bsdName: "disk8s1",
            wholeDiskBSDName: "disk8",
            volumeName: "iOS 18.4",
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
        #expect(!simRuntime.isUserExternalVolume)

        let dmgMount = DiskVolumeInfo(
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
        #expect(!dmgMount.isUserExternalVolume)

        let systemHidden = DiskVolumeInfo(
            bsdName: "disk2s1",
            wholeDiskBSDName: "disk2",
            volumeName: "Recovery",
            deviceVendor: nil,
            deviceModel: nil,
            mediaSizeBytes: 5_000_000_000,
            filesystemKind: "apfs",
            volumePath: URL(fileURLWithPath: "/System/Volumes/Update/SFR/mnt1"),
            volumeUUID: nil,
            isInternal: false,
            isMountable: true,
            isWholeDisk: false,
            isWritable: false,
            protocolName: nil,
            isBrowsable: false
        )
        #expect(!systemHidden.isUserExternalVolume)

        let realMounted = DiskVolumeInfo(
            bsdName: "disk4s1",
            wholeDiskBSDName: "disk4",
            volumeName: "Portable 2TB",
            deviceVendor: "Generic",
            deviceModel: "USB-C Drive",
            mediaSizeBytes: 2_000_000_000_000,
            filesystemKind: "exfat",
            volumePath: URL(fileURLWithPath: "/Volumes/Portable 2TB"),
            volumeUUID: "00000000-1111-2222-3333-444444444444",
            isInternal: false,
            isMountable: true,
            isWholeDisk: false,
            isWritable: true,
            protocolName: "USB",
            isBrowsable: true
        )
        #expect(realMounted.isUserExternalVolume)

        let realUnmounted = DiskVolumeInfo(
            bsdName: "disk4s1",
            wholeDiskBSDName: "disk4",
            volumeName: "Portable 2TB",
            deviceVendor: "Generic",
            deviceModel: "USB-C Drive",
            mediaSizeBytes: 2_000_000_000_000,
            filesystemKind: "exfat",
            volumePath: nil,
            volumeUUID: "00000000-1111-2222-3333-444444444444",
            isInternal: false,
            isMountable: true,
            isWholeDisk: false,
            isWritable: true,
            protocolName: "USB",
            isBrowsable: true
        )
        #expect(realUnmounted.isUserExternalVolume)
    }

    @Test("SystemProcessScanner.isDiskArbitrationProcessName handles MAXCOMLEN 16-char truncation")
    func matchesTruncatedDiskArbitrationName() {
        #expect(SystemProcessScanner.isDiskArbitrationProcessName("diskarbitrationd"))
        #expect(SystemProcessScanner.isDiskArbitrationProcessName("diskarbitration"))
        #expect(!SystemProcessScanner.isDiskArbitrationProcessName("diskutility"))
        #expect(!SystemProcessScanner.isDiskArbitrationProcessName("diskarbitrationd-helper"))
    }
}

@Suite("SubprocessRunner", .serialized)
struct SubprocessRunnerTests {
    @Test("SubprocessRunner drains large concurrent stdout and stderr without pipe deadlock")
    func subprocessRunnerDrainsLargeStdoutAndStderr() {
        let script = """
        /usr/bin/awk 'BEGIN { for (i = 0; i < 90000; i++) { printf "A"; } for (i = 0; i < 90000; i++) { printf "B" > "/dev/stderr"; } }'
        """
        let result = SubprocessRunner.run(
            executableURL: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", script],
            timeoutSeconds: 5.0
        )
        #expect(result != nil)
        #expect(result?.timedOut == false)
        #expect(result?.exitCode == 0)
        #expect((result?.stdout.count ?? 0) >= 90_000)
        #expect((result?.stderr.count ?? 0) >= 90_000)
    }

    @Test("SubprocessRunner terminates hung subprocesses after timeout")
    func subprocessRunnerEnforcesTimeout() {
        let start = Date()
        let result = SubprocessRunner.run(
            executableURL: URL(fileURLWithPath: "/bin/sleep"),
            arguments: ["10"],
            timeoutSeconds: 0.35
        )
        let elapsed = Date().timeIntervalSince(start)
        #expect(result != nil)
        #expect(result?.timedOut == true)
        #expect(elapsed < 3.0)
    }

    @Test("SubprocessRunner works while the shared dispatch queue has no free thread")
    func subprocessRunnerIgnoresBusySharedQueue() {
        // On a machine with few cores, parallel callers caused this and every call hung, timeout included.
        let release = DispatchSemaphore(value: 0)
        let blockers = 200
        for _ in 0..<blockers {
            DispatchQueue.global(qos: .utility).async { release.wait() }
        }
        defer {
            for _ in 0..<blockers { release.signal() }
        }

        let finished = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            let echoed = SubprocessRunner.run(
                executableURL: URL(fileURLWithPath: "/bin/cat"),
                arguments: [],
                standardInputData: Data("ok".utf8),
                timeoutSeconds: 5
            )
            let hung = SubprocessRunner.run(
                executableURL: URL(fileURLWithPath: "/bin/sleep"),
                arguments: ["30"],
                timeoutSeconds: 0.2
            )
            #expect(echoed?.stdout == Data("ok".utf8))
            #expect(hung?.timedOut == true)
            finished.signal()
        }
        #expect(finished.wait(timeout: .now() + 10) == .success)
    }

    @Test("SubprocessRunner detaches stdin so reading tools do not hang")
    func subprocessRunnerDetachesStandardInput() {
        let result = SubprocessRunner.run(
            executableURL: URL(fileURLWithPath: "/bin/cat"),
            arguments: [],
            timeoutSeconds: 2.0
        )
        #expect(result != nil)
        #expect(result?.timedOut == false)
        #expect(result?.exitCode == 0)
        #expect(result?.stdout.isEmpty == true)
    }
}
