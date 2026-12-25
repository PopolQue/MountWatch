import Foundation
import MountWatchCore

extension MountWatchCLI {
    private static let problemExitCode: Int32 = 4

    // MARK: - health, metrics

    static func runHealth(json: Bool) {
        let snapshot = healthSnapshot()
        if json {
            printJSON(snapshot.assessments.map(CLIHealthOutput.init))
            return
        }
        guard !snapshot.assessments.isEmpty else {
            print("No drives to assess.")
            return
        }
        for drive in snapshot.assessments {
            print("[\(drive.verdict.level.label.uppercased())] \(drive.name)")
            for reason in drive.verdict.reasons {
                print("    ! \(reason)")
            }
            for fact in drive.facts() {
                print("    - \(fact)")
            }
        }
    }

    static func runMetrics(outputPath: String?) {
        let snapshot = healthSnapshot()
        let drives = snapshot.assessments.map { assessment in
            let drive = snapshot.drives.first { $0.key == assessment.driveKey }
            return PrometheusExporter.Drive(
                device: drive?.main.wholeDiskBSDName ?? assessment.driveKey.replacingOccurrences(of: "internal-", with: ""),
                assessment: assessment,
                freeBytes: drive?.main.volumeFreeBytes,
                capacityBytes: drive?.main.volumeTotalBytes,
                isMounted: drive?.main.isMounted ?? true
            )
        }
        let text = PrometheusExporter.render(drives, activeChecks: snapshot.activeChecks)
        guard let outputPath else {
            print(text, terminator: "")
            return
        }
        do {
            // Atomic, so a collector never reads half a file.
            try text.write(to: URL(fileURLWithPath: outputPath), atomically: true, encoding: .utf8)
        } catch {
            fail("Cannot write metrics: \(error.localizedDescription)", code: 1)
        }
    }

    private static func healthSnapshot() -> (assessments: [DriveAssessment], drives: [MonitoredDrive], activeChecks: Int) {
        let (coordinator, diskMonitor) = makeCoordinator()
        defer { diskMonitor.stop() }
        let tick = coordinator.tick()
        let settings = loadSavedSettings()
        let monitor = openMonitor()
        monitor.record(tick)

        let drives = MonitoredDrive.group(tick.externalVolumes, physicalDiskMap: tick.physicalDiskBySynthesizedDisk)
        // A disk that is being repaired is left alone.
        let checking = Set(tick.activeSessions.map(\.wholeDiskBSDName))
        let internalDisk = IOKitSmartReader.detectInternalSystemDiskBSDName()
        let disks = drives.filter { $0.wholeDiskBSDNames.isDisjoint(with: checking) }.map(\.main.wholeDiskBSDName)
        let box = SmartResultsBox()
        let group = DispatchGroup()
        for disk in disks + [internalDisk].compactMap({ $0 }) {
            group.enter()
            Task {
                box.set(await SmartCtlReader().readSmartHealth(forWholeDiskBSDName: disk, customPath: settings.customSmartCtlPath), for: disk)
                group.leave()
            }
        }
        group.wait()

        func report(_ disk: String) -> SmartHealthReport? {
            if case .report(let report) = box.get(for: disk) { return report }
            return nil
        }
        var reports: [String: SmartHealthReport] = [:]
        for disk in disks {
            guard let found = report(disk) else { continue }
            reports[disk] = found
            monitor.recordSmart(found, wholeDisk: disk)
        }
        let internalReport = internalDisk.flatMap(report)
        if let internalDisk, let internalReport {
            monitor.metrics.recordSmart(internalReport, drive: DriveHealthMonitor.internalDriveKey(internalDisk))
        }

        let assessments = monitor.assess(.init(
            volumes: tick.externalVolumes,
            physicalDiskMap: tick.physicalDiskBySynthesizedDisk,
            ledgers: tick.driveLedgers,
            smartReports: reports,
            internalSmartReport: internalReport,
            hubReports: tick.hubReports,
            settings: settings
        ))
        return (assessments, drives, tick.activeSessions.count)
    }

    // MARK: - verify, test

    static func runVerify(target: String, accept: Bool, json: Bool) {
        let (volume, root, _) = mountedVolume(target)
        guard let manifest = openMonitor().manifest(for: volume) else {
            fail("Cannot open the checksum database.", code: 1)
        }
        if accept {
            let count = manifest.issues().count
            manifest.acceptIssues()
            if json {
                printJSON(CLIAcceptOutput(accepted: count))
            } else {
                print("Accepted the current contents of \(count) \(count == 1 ? "file" : "files").")
            }
            return
        }

        let interrupt = InterruptFlag()
        let reporter = ProgressReporter()
        // Continues an interrupted check from the last week instead of starting over.
        let result = IntegrityScanner(manifest: manifest).scan(
            root: root,
            reverifyBefore: manifest.resumePoint(window: 7 * 86_400),
            isCancelled: { interrupt.isSet },
            progress: { state in
                reporter.show("\(state.filesChecked) files, \(MountWatchFormatters.formatBytes(state.bytesRead)) read, \(state.issues) problems")
            }
        )
        reporter.clear()

        if json {
            printJSON(result)
        } else {
            print("\(volume.displayName): \(result.verified + result.recentlyVerified) unchanged, \(result.added) new, \(result.updated) edited, \(result.removed) deleted, \(result.skipped) skipped · \(MountWatchFormatters.formatBytes(result.bytesRead)) read")
            for issue in result.issues {
                print("  [\(issue.kind.rawValue.uppercased())] \(issue.path)")
            }
            if result.issues.contains(where: { $0.kind != .unreadable }) {
                print("If you changed these files on purpose, run: mountwatch verify \(volume.bsdName) --accept")
            }
        }
        switch result.status {
        case .completed:
            break
        case .cancelled:
            fail("Stopped. Run the command again to continue.", code: 1)
        case .volumeUnavailable:
            fail("The volume disappeared during the check.", code: 1)
        case .accessDenied:
            fail("macOS denied access. Allow your terminal under System Settings → Privacy & Security → Files & Folders.", code: 1)
        }
        // "Unclear" files were touched by something, so they are no evidence of damage.
        if result.issues.contains(where: { $0.kind != .unclear }) {
            Foundation.exit(problemExitCode)
        }
    }

    static func runTest(target: String, full: Bool, json: Bool) {
        let (volume, root, driveKey) = mountedVolume(target)
        let interrupt = InterruptFlag()
        let reporter = ProgressReporter()
        let result = DriveTester().run(
            root: root,
            bytes: full ? nil : DriveTester.quickTestBytes,
            isCancelled: { interrupt.isSet },
            progress: { reporter.show("\($0.phase.rawValue) \(Int($0.fraction * 100))%") }
        )
        reporter.clear()
        if result.status == .passed || result.foundProblem {
            openMonitor().metrics.saveTest(result, drive: driveKey)
        }

        if json {
            printJSON(result)
        } else {
            print("\(volume.displayName): \(result.summary)")
        }
        if result.foundProblem {
            Foundation.exit(problemExitCode)
        }
        Foundation.exit(result.status == .passed ? 0 : 1)
    }

    private static func mountedVolume(_ target: String) -> (volume: DiskVolumeInfo, root: URL, driveKey: String) {
        let (coordinator, diskMonitor) = makeCoordinator(loadHistory: false)
        defer { diskMonitor.stop() }
        var settings = MountWatchSettings.defaultValue
        settings.includeMountedDiskImages = true
        coordinator.applySettings(settings)
        let tick = coordinator.tick()
        guard let volume = resolveTargetVolume(target: target, in: tick.externalVolumes) else {
            fail("External volume '\(target)' not found.", code: 64)
        }
        guard let root = volume.volumePath else {
            fail("'\(volume.displayName)' is not mounted.", code: 1)
        }
        let drive = MonitoredDrive.group(tick.externalVolumes, physicalDiskMap: tick.physicalDiskBySynthesizedDisk)
            .first { $0.volumes.contains(volume) }
        return (volume, root, drive?.key ?? MonitoredDrive.volumeKey(volume))
    }

    private static func openMonitor() -> DriveHealthMonitor {
        guard let monitor = DriveHealthMonitor() else {
            fail("Cannot open the health database in \(MountWatchStorage.defaultDirectory.path).", code: 1)
        }
        return monitor
    }

    private static func fail(_ message: String, code: Int32) -> Never {
        fputs("Error: \(message)\n", stderr)
        Foundation.exit(code)
    }
}

/// Turns Ctrl-C into a request to stop, so a drive test can delete its files first.
private final class InterruptFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    private var sources: [DispatchSourceSignal] = []

    init() {
        for number in [SIGINT, SIGTERM, SIGHUP] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
            source.setEventHandler { [weak self] in
                guard let self else { return }
                self.lock.withLock { self.value = true }
            }
            source.resume()
            sources.append(source)
        }
    }

    var isSet: Bool { lock.withLock { value } }
}

/// One updating line on the terminal; silent when output goes to a file.
private final class ProgressReporter {
    private let isTerminal = isatty(STDERR_FILENO) == 1
    private var lastUpdate = Date.distantPast

    func show(_ text: String) {
        guard isTerminal, Date().timeIntervalSince(lastUpdate) >= 0.2 else { return }
        lastUpdate = Date()
        fputs("\r\u{1B}[K\(text)", stderr)
    }

    func clear() {
        if isTerminal { fputs("\r\u{1B}[K", stderr) }
    }
}

private struct CLIAcceptOutput: Encodable {
    let accepted: Int
}

private struct CLIHealthOutput: Encodable {
    let key: String
    let name: String
    let verdict: String
    let findings: [DriveFinding]
    let backupNote: String?
    let temperatureCelsius: Int?
    let wearPercent: Int?
    let latencyMilliseconds: Double?
    let usualLatencyMilliseconds: Double?
    let wearOutDate: Date?
    let diskFullDate: Date?
    let ioErrors30Days: Int
    let disconnects30Days: Int
    let integrity: IntegritySummary?
    let lastTest: DriveTestResult?

    init(_ drive: DriveAssessment) {
        key = drive.driveKey
        name = drive.name
        verdict = drive.verdict.level.rawValue
        findings = drive.verdict.findings
        backupNote = drive.verdict.backupNote
        temperatureCelsius = drive.temperatureCelsius
        wearPercent = drive.wearPercent
        latencyMilliseconds = drive.latency.recentMilliseconds
        usualLatencyMilliseconds = drive.latency.baselineMilliseconds
        wearOutDate = drive.wearOutDate
        diskFullDate = drive.diskFullDate
        ioErrors30Days = drive.recentIOErrors
        disconnects30Days = drive.recentDisconnects
        integrity = drive.integrity
        lastTest = drive.lastTest
    }
}
