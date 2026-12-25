import CryptoKit
import Foundation
import Testing
@testable import MountWatchCore

private let day: TimeInterval = 86_400

private final class TemporaryFolder {
    let url: URL
    init() throws {
        url = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath()
            .appendingPathComponent("MountWatchTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: url) }

    func folder(_ name: String) throws -> URL {
        let folder = url.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
}

private func stats(
    reads: UInt64, bytes: UInt64, milliseconds: Double, at date: Date
) -> IOBlockStorageStats {
    IOBlockStorageStats(
        wholeDiskBSDName: "disk4", bytesRead: bytes, bytesWritten: 0, readOperations: reads, writeOperations: 0,
        readErrors: 0, writeErrors: 0, readRetries: 0, writeRetries: 0,
        readTimeNanoseconds: UInt64(milliseconds * 1_000_000), sampledAt: date
    )
}

private func smart(
    passed: Bool? = true, temperature: Int? = 40, wear: Int? = 5, media: UInt64? = 0, flags: UInt8? = 0, crc: Int? = nil
) -> SmartHealthReport {
    SmartHealthReport(
        wholeDiskBSDName: "disk4", passed: passed, temperatureCelsius: temperature, powerOnHours: 10,
        reallocatedSectors: 0, pendingSectors: 0, modelName: "Test", summary: "", source: .iokitNVMe, driveKind: .nvme,
        percentageUsed: wear, mediaErrors: media, criticalWarningFlags: flags, crcErrorCount: crc
    )
}

@Suite("Drive health history")
struct DriveMetricsTests {
    private let folder: TemporaryFolder
    let metrics: DriveMetricsStore
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    init() throws {
        folder = try TemporaryFolder()
        metrics = try #require(DriveMetricsStore(fileURL: folder.url.appendingPathComponent("m.sqlite")))
    }

    @Test("Readings on one day are merged into weighted min, mean, and max")
    func dailyRollup() throws {
        metrics.record(.readLatencySmall, 2, weight: 300, drive: "A", at: now)
        metrics.record(.readLatencySmall, 6, weight: 100, drive: "A", at: now.addingTimeInterval(60))
        metrics.record(.readLatencySmall, 99, drive: "B", at: now)
        let series = metrics.series(.readLatencySmall, drive: "A")
        let only = try #require(series.first)
        #expect(series.count == 1)
        #expect(only.minimum == 2 && only.maximum == 6 && only.mean == 3 && only.last == 6)
    }

    @Test("History survives reopening, keeps years, and can be deleted per drive")
    func persistenceAndRetention() throws {
        for offset in [0.0, 400, 1_500, 3_000] {
            metrics.record(.temperature, 40, drive: "A", at: now.addingTimeInterval(-offset * day))
        }
        metrics.record(.temperature, 40, drive: "B", at: now)
        metrics.prune(now: now)
        let reopened = try #require(DriveMetricsStore(fileURL: folder.url.appendingPathComponent("m.sqlite")))
        #expect(reopened.series(.temperature, drive: "A").count == 3)
        reopened.removeDrive("A")
        #expect(reopened.series(.temperature, drive: "A").isEmpty)
        #expect(reopened.series(.temperature, drive: "B").count == 1)
    }

    @Test("Latency is averaged per request size and ignores idle periods and counter resets")
    func latencySampler() {
        var sampler = LatencySampler(flushInterval: 300)
        #expect(sampler.ingest(stats(reads: 1_000, bytes: 0, milliseconds: 0, at: now), drive: "A").isEmpty)
        // 200 requests of 4 KiB taking 2 ms each.
        #expect(sampler.ingest(stats(reads: 1_200, bytes: 819_200, milliseconds: 400, at: now + 10), drive: "A").isEmpty)
        // A spin-up: two requests, eight seconds. Must not count.
        #expect(sampler.ingest(stats(reads: 1_202, bytes: 827_392, milliseconds: 8_400, at: now + 20), drive: "A").isEmpty)
        let flushed = sampler.ingest(stats(reads: 1_202, bytes: 827_392, milliseconds: 8_400, at: now + 301), drive: "A")
        #expect(flushed == [.init(metric: .readLatencySmall, milliseconds: 2, operations: 200)])
        // Reconnected: counters start over.
        #expect(sampler.ingest(stats(reads: 5, bytes: 10, milliseconds: 1, at: now + 700), drive: "A").isEmpty)
    }

    private func fillLatency(baseline: Double, recent: Double, metric: DriveMetric = .readLatencySmall) {
        for offset in 0..<40 {
            metrics.record(metric, offset < 7 ? recent : baseline, drive: "A", at: now.addingTimeInterval(-Double(offset) * day))
        }
    }

    @Test("Latency trend compares a drive with its own past")
    func latencyTrend() {
        #expect(LatencyTrend.evaluate(drive: "A", metrics: metrics, now: now) == .learning)
        fillLatency(baseline: 5, recent: 15)
        #expect(LatencyTrend.evaluate(drive: "A", metrics: metrics, now: now) == .slowing(ratio: 3, baselineMs: 5, recentMs: 15))
        metrics.removeAll()
        // Three times slower, but still far too fast to matter.
        fillLatency(baseline: 0.1, recent: 0.3)
        #expect(LatencyTrend.evaluate(drive: "A", metrics: metrics, now: now) == .stable(baselineMs: 0.1, recentMs: 0.3))
    }

    @Test("Forecasts need a steady trend and enough history")
    func forecasts() throws {
        func series(_ days: Int, _ value: (Int) -> Double) -> [DailyMetric] {
            (0..<days).map {
                let number = value($0)
                return DailyMetric(day: now.addingTimeInterval(Double($0 - days + 1) * day), minimum: number, maximum: number, mean: number, last: number, total: number)
            }
        }
        // 1% every 10 days, now at 59%: 410 days left.
        let wearOut = try #require(DriveForecast.wearOut(series(100) { 50 + Double($0) / 10 }, now: now))
        #expect(abs(wearOut.timeIntervalSince(now) / day - 401) < 3)
        #expect(DriveForecast.wearOut(series(100) { _ in 50 }, now: now) == nil)
        #expect(DriveForecast.wearOut(series(10) { 50 + Double($0) }, now: now) == nil)

        let full = try #require(DriveForecast.diskFull(series(30) { 700 + Double($0) * 10 }, capacityBytes: 1_000, now: now))
        #expect(abs(full.timeIntervalSince(now) / day - 1) < 0.1)
        #expect(DriveForecast.diskFull(series(30) { $0.isMultiple(of: 2) ? 100 : 900 }, capacityBytes: 1_000, now: now) == nil)
        #expect(DriveForecast.diskFull(series(30) { 900 - Double($0) }, capacityBytes: 1_000, now: now) == nil)
    }

    private func verdict(
        _ report: SmartHealthReport?, integrity: IntegritySummary? = nil, backup: BackupStatus = .unknown
    ) -> DriveVerdict {
        DriveHealthAssessor.assess(
            .init(driveKey: "A", name: "Backup", ledger: nil, smart: report, temperatureLimitCelsius: 75,
                  capacityBytes: nil, integrity: integrity, backup: backup),
            metrics: metrics, now: now
        ).verdict
    }

    @Test("Verdict separates failing drives, bad connections, heat, and missing data")
    func verdicts() {
        #expect(verdict(nil).level == .unknown)
        #expect(verdict(smart()) == DriveVerdict(level: .healthy))
        #expect(verdict(smart(passed: false)).level == .replaceSoon)
        #expect(verdict(smart(media: 3)).level == .replaceSoon)
        #expect(verdict(smart(temperature: 80)).level == .watch)
        #expect(verdict(smart(temperature: 80, flags: 0x02)).level == .watch)
        #expect(verdict(smart(flags: 0x04)).level == .replaceSoon)

        metrics.record(.ioErrors, 12, drive: "A", at: now)
        #expect(verdict(smart()).level == .replaceSoon)
        // The same errors with constant disconnects point to the cable.
        metrics.record(.disconnects, 4, drive: "A", at: now)
        let cable = verdict(smart())
        #expect(cable.level == .watch)
        #expect(cable.reasons.first?.contains("cable") == true)
    }

    @Test("Old errors expire, and the backup note appears only when there is a problem")
    func expiryAndBackup() {
        metrics.record(.ioErrors, 50, drive: "A", at: now.addingTimeInterval(-60 * day))
        #expect(verdict(smart(), backup: .excluded).reasons.isEmpty)
        let old = BackupStatus.included(lastBackup: now.addingTimeInterval(-40 * day))
        let failing = DriveHealthAssessor.assess(
            .init(driveKey: "A", name: "B", ledger: nil, smart: smart(passed: false), temperatureLimitCelsius: 75, capacityBytes: nil, integrity: nil, backup: old),
            metrics: metrics, now: now
        ).verdict
        #expect(failing.reasons.last == "Time Machine last ran 40 days ago.")
    }

    @Test("File problems and failed drive tests reach the verdict")
    func fileFindings() {
        func summary(_ counts: [IntegrityIssueKind: Int]) -> IntegritySummary {
            IntegritySummary(trackedFiles: 10, lastCompletedAt: now, issueCounts: counts)
        }
        #expect(verdict(nil, integrity: summary([:])).level == .healthy)
        #expect(verdict(nil, integrity: summary([.unclear: 2])).level == .healthy)
        #expect(verdict(nil, integrity: summary([.corrupted: 1])).level == .watch)
        #expect(verdict(nil, integrity: summary([.unreadable: 1])).level == .replaceSoon)
        metrics.saveTest(DriveTestResult(status: .dataMismatch, isFullCapacity: true, bytesTested: 5, finishedAt: now), drive: "A")
        #expect(verdict(smart()).level == .replaceSoon)
    }

    @Test("Prometheus output escapes names and leaves out unknown values")
    func prometheus() {
        let assessment = DriveHealthAssessor.assess(
            .init(driveKey: "A", name: "My \"Disk\"", ledger: nil, smart: smart(temperature: 41), temperatureLimitCelsius: 75, capacityBytes: nil, integrity: nil),
            metrics: metrics, now: now
        )
        let text = PrometheusExporter.render(
            [.init(device: "disk4", assessment: assessment, freeBytes: 500, capacityBytes: nil, isMounted: true)], activeChecks: 1
        )
        #expect(text.contains("mountwatch_drive_temperature_celsius{device=\"disk4\",name=\"My \\\"Disk\\\"\"} 41\n"))
        #expect(text.contains("mountwatch_drive_verdict{device=\"disk4\",name=\"My \\\"Disk\\\"\"} 0\n"))
        #expect(!text.contains("latency") && !text.contains("size_bytes"))
        #expect(text.hasSuffix("\n"))
    }
}

@Suite("File integrity and drive test")
struct FileIntegrityTests {
    private let folder: TemporaryFolder
    let root: URL
    let manifest: IntegrityManifest

    init() throws {
        folder = try TemporaryFolder()
        root = try folder.folder("volume")
        manifest = try #require(IntegrityManifest(volumeKey: "V/1", directory: folder.url))
        try write("a.txt", "alpha")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("sub"), withIntermediateDirectories: true)
        try write("sub/b.txt", "bravo")
    }

    private func write(_ path: String, _ text: String) throws {
        try Data(text.utf8).write(to: root.appendingPathComponent(path))
    }

    private func scan(reverifyBefore: Date? = nil) -> IntegrityScanResult {
        IntegrityScanner(manifest: manifest).scan(root: root, reverifyBefore: reverifyBefore)
    }

    @Test("Tracks added, unchanged, edited, and deleted files without raising issues")
    func normalChanges() throws {
        #expect(scan().added == 2)
        #expect(manifest.record(for: "sub/b.txt")?.sha256 == Data(SHA256.hash(data: Data("bravo".utf8))))
        #expect(scan().verified == 2)
        try write("a.txt", "alpha, edited")
        try FileManager.default.removeItem(at: root.appendingPathComponent("sub/b.txt"))
        let result = scan()
        #expect(result.updated == 1 && result.removed == 1 && result.issues.isEmpty)
        #expect(manifest.summary().trackedFiles == 1)
        #expect(manifest.summary().lastCompletedAt != nil)
    }

    @Test("Flags silent corruption until it is accepted")
    func corruption() throws {
        _ = scan()
        // Same size and dates, different contents: rewrite the stored checksum instead of the file.
        var record = try #require(manifest.record(for: "a.txt"))
        record.sha256 = Data(repeating: 0, count: 32)
        manifest.save(record, path: "a.txt", run: 1)
        #expect(scan().issues.map(\.kind) == [.corrupted])
        #expect(scan().issues.map(\.path) == ["a.txt"])
        manifest.acceptIssues()
        #expect(scan().issues.isEmpty)
        #expect(scan().verified == 2)
    }

    @Test("A file rewritten under its old date is unclear, not corrupted")
    func preservedDate() throws {
        _ = scan()
        let file = root.appendingPathComponent("a.txt")
        let date = try #require(FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date)
        var times = stat()
        stat(file.path, &times)
        try write("a.txt", "ALPHA")
        var restored = [times.st_atimespec, times.st_mtimespec]
        #expect(utimensat(AT_FDCWD, file.path, &restored, 0) == 0)
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date == date)
        #expect(scan().issues.map(\.kind) == [.unclear])
    }

    @Test("Resumes without rereading, and never forgets files after an incomplete check")
    func interruptedChecks() throws {
        _ = scan()
        let resumed = scan(reverifyBefore: Date().addingTimeInterval(-60))
        #expect(resumed.recentlyVerified == 2 && resumed.bytesRead == 0)

        try FileManager.default.removeItem(at: root.appendingPathComponent("a.txt"))
        let cancelled = IntegrityScanner(manifest: manifest).scan(root: root, isCancelled: { true })
        #expect(cancelled.status == .cancelled)
        #expect(manifest.summary().trackedFiles == 2)

        let missing = IntegrityScanner(manifest: manifest).scan(root: folder.url.appendingPathComponent("gone"))
        #expect(missing.status == .volumeUnavailable)
        #expect(manifest.summary().trackedFiles == 2)
    }

    @Test("A folder macOS refuses to list is an error, not an empty success")
    func accessDenied() {
        chmod(root.path, 0)
        defer { chmod(root.path, 0o700) }
        #expect(scan().status == .accessDenied)
        #expect(manifest.summary().lastCompletedAt == nil)
    }

    @Test("Files that may not be opened are skipped, not reported as damaged")
    func unreadablePermissions() throws {
        chmod(root.appendingPathComponent("a.txt").path, 0)
        let result = scan()
        #expect(result.skipped == 1 && result.added == 1 && result.issues.isEmpty)
    }

    @Test("Drive test passes, measures speed, and leaves nothing behind")
    func driveTest() throws {
        let leftover = try folder.folder("volume/\(DriveTester.folderPrefix)\(UUID().uuidString)")
        try Data([1]).write(to: leftover.appendingPathComponent("block-0.bin"))
        let foreign = try folder.folder("volume/\(DriveTester.folderPrefix)notes")
        let result = DriveTester().run(root: root, bytes: 32 << 20)
        #expect(result.status == .passed && result.bytesTested == 32 << 20)
        #expect((result.writeMegabytesPerSecond ?? 0) > 0 && (result.readMegabytesPerSecond ?? 0) > 0)
        #expect(!FileManager.default.fileExists(atPath: leftover.path))
        #expect(FileManager.default.fileExists(atPath: foreign.path))
        #expect(DriveTester().run(root: root, bytes: 32 << 20, isCancelled: { true }).status == .cancelled)
        #expect(DriveTester().run(root: root, bytes: .max / 2).status == .notEnoughSpace)
        let names = try FileManager.default.contentsOfDirectory(atPath: root.path).sorted()
        #expect(names == [foreign.lastPathComponent, "a.txt", "sub"].sorted())
    }

    @Test("Sustained speed compares the end of a long write with its start")
    func sustainedRatio() {
        #expect(DriveTester.sustainedRatio(Array(repeating: 1, count: 10)) == nil)
        #expect(DriveTester.sustainedRatio(Array(repeating: 1, count: 10) + Array(repeating: 2, count: 10) + Array(repeating: 4, count: 10)) == 0.25)
    }
}

@Suite("Backup status and remote alerts")
struct RemoteAlertTests {
    @Test("Reads Time Machine destinations and exclusions")
    func timeMachine() throws {
        let last = Date(timeIntervalSince1970: 1_700_000_000)
        let plist: [String: Any] = ["Destinations": [["SnapshotDates": [last.addingTimeInterval(-100), last]]]]
        let parsed = try #require(TimeMachineBackupReader.parseDestinations(
            PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
        ))
        #expect(parsed.isConfigured && parsed.lastBackup == last)
        let empty = try PropertyListSerialization.data(fromPropertyList: ["PreferencesVersion": 5], format: .xml, options: 0)
        #expect(TimeMachineBackupReader.parseDestinations(empty)?.isConfigured == false)
        #expect(TimeMachineBackupReader.parseIsExcluded("[Excluded]    /Volumes/A") == true)
        #expect(TimeMachineBackupReader.parseIsExcluded("[Included]    /Volumes/A") == false)
        #expect(TimeMachineBackupReader.parseIsExcluded("?") == nil)
    }

    @Test("Allows plain http only on the local network", arguments: [
        ("https://ntfy.sh/topic", true), ("http://192.168.1.5:8080/x", true), ("http://nas.local/x", true),
        ("http://172.20.0.1/x", true), ("http://172.32.0.1/x", false), ("http://example.com/x", false),
        ("http://10.evil.com/x", false), ("file:///etc/passwd", false), ("", false),
    ])
    func addresses(text: String, isAllowed: Bool) {
        #expect((RemoteAlertRequest.validatedURL(text) != nil) == isAllowed)
    }

    private let alert = RemoteAlert(title: "Backup: Replace soon", body: "3 files can't be read.", isCritical: true, host: "mini")

    @Test("Builds the request each service expects")
    func payloads() throws {
        func body(_ service: RemoteAlertService, _ address: String) throws -> (URL?, [String: Any]) {
            let request = try RemoteAlertRequest.make(alert, service: service, address: address)
            let json = try JSONSerialization.jsonObject(with: #require(request.httpBody))
            return (request.url, try #require(json as? [String: Any]))
        }
        let ntfy = try body(.ntfy, "https://ntfy.sh/my-drives")
        #expect(ntfy.0?.absoluteString == "https://ntfy.sh/")
        #expect(ntfy.1["topic"] as? String == "my-drives" && ntfy.1["priority"] as? Int == 5)
        #expect(try body(.slack, "https://hooks.slack.com/x").1["text"] as? String == "Backup: Replace soon\n3 files can't be read.\n(mini)")
        #expect(try body(.json, "https://example.com/x").1["severity"] as? String == "critical")
        #expect(throws: RemoteAlertError.invalidURL) { try body(.ntfy, "https://ntfy.sh") }
    }

    private actor Responses {
        var remaining: [Int]
        private(set) var requests = 0
        init(_ codes: [Int]) { remaining = codes }
        func next() throws -> Int {
            requests += 1
            let code = remaining.removeFirst()
            if code == 0 { throw URLError(.notConnectedToInternet) }
            return code
        }
    }

    @Test("Retries outages but not rejections", arguments: [
        ([200], 1, true), ([0, 503, 200], 3, true), ([0, 0, 0], 3, false), ([404], 1, false),
    ])
    func retries(codes: [Int], expectedRequests: Int, succeeds: Bool) async {
        let responses = Responses(codes)
        let sender = RemoteAlertSender(retryDelays: [.zero, .zero]) { _ in try await responses.next() }
        var didSucceed = true
        do {
            try await sender.send(alert, service: .json, address: "https://example.com/x")
        } catch {
            didSucceed = false
        }
        #expect(didSucceed == succeeds)
        #expect(await responses.requests == expectedRequests)
    }
}

@Suite("Drive health monitor")
struct DriveHealthMonitorTests {
    private let folder: TemporaryFolder
    private let monitor: DriveHealthMonitor
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    init() throws {
        folder = try TemporaryFolder()
        monitor = try #require(DriveHealthMonitor(directory: folder.url))
    }

    private func volume(_ name: String, disk: String, mounted: Bool = true) -> DiskVolumeInfo {
        DiskVolumeInfo(
            bsdName: name, wholeDiskBSDName: disk, volumeName: "Vol \(name)", deviceVendor: "Test", deviceModel: "Drive",
            mediaSizeBytes: 1_000_000_000, filesystemKind: "apfs",
            volumePath: mounted ? URL(fileURLWithPath: "/Volumes/\(name)") : nil,
            volumeUUID: "UUID-\(name)", isInternal: false, isMountable: true, isWholeDisk: false, isWritable: true
        )
    }

    private func tick(
        _ volumes: [DiskVolumeInfo], map: [String: String] = [:], errors: UInt64 = 0, events: [CheckEvent] = []
    ) -> TickResult {
        TickResult(
            activeSessions: [], externalVolumes: volumes, externalDiskStats: [:],
            externalDiskActivity: Dictionary(uniqueKeysWithValues: Set(volumes.map(\.wholeDiskBSDName)).map {
                ($0, DiskLiveActivity(
                    wholeDiskBSDName: $0, readBytesPerSecond: 0, writeBytesPerSecond: 0, iops: 0,
                    deltaReadErrors: errors, deltaWriteErrors: 0, deltaReadRetries: 0, deltaWriteRetries: 0, sampledAt: now
                ))
            }),
            recentHistory: [], events: events, isSleepPrevented: false, recommendedPollInterval: 5, physicalDiskBySynthesizedDisk: map
        )
    }

    private func disconnect(_ name: String) -> CheckEvent {
        .completed(CompletedCheckRecord(
            volumeName: name, bsdName: name, filesystem: "APFS", startedAt: now, finishedAt: now, durationSeconds: 0,
            outcome: .unexpectedDisconnect, totalBytesRead: 0, totalBytesWritten: 0, readErrors: 0, writeErrors: 0,
            readRetries: 0, volumeKey: "UUID-\(name)"
        ))
    }

    @Test("APFS containers join their physical disk, and the key does not depend on what is mounted")
    func grouping() throws {
        let map = ["disk5": "disk4"]
        let both = MonitoredDrive.group([volume("disk5s2", disk: "disk5"), volume("disk4s1", disk: "disk4"), volume("disk6s1", disk: "disk6")], physicalDiskMap: map)
        #expect(both.map(\.key) == ["UUID-disk4s1", "UUID-disk6s1"])
        #expect(both[0].wholeDiskBSDNames == ["disk4", "disk5"])
        let unmounted = MonitoredDrive.group([volume("disk5s2", disk: "disk5"), volume("disk4s1", disk: "disk4", mounted: false)], physicalDiskMap: map)
        #expect(unmounted.map(\.key) == ["UUID-disk4s1"])
    }

    @Test("Errors and disconnects are counted once per drive, not once per volume")
    func countsPerDrive() {
        let volumes = [volume("disk4s1", disk: "disk4"), volume("disk5s1", disk: "disk5")]
        monitor.record(tick(volumes, map: ["disk5": "disk4"], errors: 2), now: now)
        monitor.record(tick([], events: [disconnect("disk4s1"), disconnect("disk5s1")]), now: now)
        let since = now.addingTimeInterval(-day)
        #expect(monitor.metrics.total(.ioErrors, drive: "UUID-disk4s1", since: since) == 2)
        #expect(monitor.metrics.total(.disconnects, drive: "UUID-disk4s1", since: since) == 1)
        #expect(monitor.metrics.total(.disconnects, drive: "UUID-disk5s1", since: since) == 0)
    }

    @Test("S.M.A.R.T. readings and file checks reach the drive's assessment")
    func assessment() throws {
        let files = try folder.folder("files")
        try Data("x".utf8).write(to: files.appendingPathComponent("a"))
        let volume = volume("disk4s1", disk: "disk4", mounted: false)
        monitor.record(tick([volume]), now: now)
        monitor.recordSmart(smart(), wholeDisk: "disk4", at: now)
        #expect(monitor.metrics.series(.temperature, drive: "UUID-disk4s1").count == 1)

        let manifest = try #require(monitor.manifest(for: volume))
        _ = IntegrityScanner(manifest: manifest).scan(root: files)
        var context = DriveHealthMonitor.Context(
            volumes: [volume], physicalDiskMap: [:], ledgers: [:], smartReports: [:], hubReports: [], settings: .defaultValue
        )
        let first = try #require(monitor.assess(context, now: now).first)
        #expect(first.verdict.level == .healthy && first.integrity?.trackedFiles == 1)
        context.smartReports = ["disk4": smart(passed: false)]
        #expect(monitor.assess(context, now: now).first?.verdict.level == .replaceSoon)

        let drive = try #require(MonitoredDrive.group([volume]).first)
        monitor.deleteChecksums(drive)
        #expect(monitor.integritySummary(drive) == nil)
    }

    @Test("A problem is reported once, again when it gets worse, and again after a day without it")
    func alertTracker() {
        var tracker = FindingAlertTracker()
        let warm = DriveFinding(.heat, .watch, "80°C")
        #expect(tracker.newFindings([warm], drive: "A", now: now) == [warm])
        #expect(tracker.newFindings([DriveFinding(.heat, .watch, "81°C")], drive: "A", now: now + 60).isEmpty)
        #expect(tracker.newFindings([], drive: "A", now: now + 3_600).isEmpty)
        #expect(tracker.newFindings([warm], drive: "A", now: now + 7_200).isEmpty)
        #expect(tracker.newFindings([warm], drive: "B", now: now + 7_200) == [warm])
        let files = DriveFinding(.corruptedFiles, .watch, "1 file")
        #expect(tracker.newFindings([warm, files], drive: "A", now: now + 7_300) == [files])
        let worse = DriveFinding(.heat, .replaceSoon, "worse")
        #expect(tracker.newFindings([worse], drive: "A", now: now + 7_400) == [worse])
        #expect(tracker.newFindings([warm], drive: "A", now: now + 7_400 + day) == [warm])
    }

    @Test("Ejecting stops a running job and waits until its files are closed")
    func jobs() async throws {
        let registry = DriveJobRegistry()
        let drive = try #require(MonitoredDrive.group([volume("disk5s1", disk: "disk5")], physicalDiskMap: ["disk5": "disk4"]).first)
        let job = try #require(registry.begin(drive))
        #expect(registry.begin(drive) == nil)
        registry.cancelAndWait(wholeDisks: ["disk9"], timeout: 0)
        #expect(!job.isCancelled)
        DispatchQueue.global().async {
            while !job.isCancelled { usleep(1_000) }
            usleep(50_000)
            registry.finish(job)
        }
        registry.cancelAndWait(wholeDisks: ["disk5"], timeout: 5)
        #expect(registry.busyDrives.isEmpty)
        #expect(registry.begin(drive) != nil)
    }

    @Test("New CLI commands and settings parse, and older settings files still load")
    func parsing() throws {
        #expect(CLICommandParser.parse(["health", "--json"]) == .command(.health(json: true)))
        #expect(CLICommandParser.parse(["verify", "Backup", "--accept"]) == .command(.verify(target: "Backup", accept: true, json: false)))
        #expect(CLICommandParser.parse(["test", "disk4", "--full", "--json"]) == .command(.test(target: "disk4", full: true, json: true)))
        #expect(CLICommandParser.parse(["metrics", "--output", "/tmp/m.prom"]) == .command(.metrics(outputPath: "/tmp/m.prom")))
        #expect(CLICommandParser.parse(["mount", "disk4s1", "-r"]) == .command(.mount(target: "disk4s1", readOnly: true, json: false)))
        #expect(CLICommandParser.parse(["test"]) == .error("Missing <disk|name> argument for test"))
        #expect(CLICommandParser.parse(["health", "--bad"]) == .error("Unknown option for health: --bad"))

        let old = try JSONDecoder().decode(MountWatchSettings.self, from: Data("{}".utf8))
        #expect(!old.remoteAlertsEnabled && old.integrityCheckIntervalDays == 30 && old.notifications.onHealthFinding)
    }
}
