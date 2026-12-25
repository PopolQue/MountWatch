import Foundation
import MountWatchCore

@main
enum MountWatchCLI {
    static func main() {
        L10n.useEnglishOnly()
        let args = Array(CommandLine.arguments.dropFirst())
        switch CLICommandParser.parse(args) {
        case .error(let message):
            fputs("Error: \(message)\n\n", stderr)
            printHelp()
            Foundation.exit(64)
        case .command(let command):
            execute(command)
        }
    }

    private static func execute(_ command: CLICommand) {
        switch command {
        case .help:
            printHelp()
        case .version:
            printVersion()
        case .status(let json):
            runStatus(json: json)
        case .hubs(let json):
            runHubs(json: json)
        case .ledger(let json):
            runLedger(json: json)
        case .smart(let disk, let smartctlPath, let json):
            runSmart(disk: disk, smartctlPath: smartctlPath, json: json)
        case .wait(let disk, let timeoutSeconds, let intervalSeconds, let waitForStart, let json):
            runWait(
                diskFilter: disk,
                timeoutSeconds: timeoutSeconds,
                intervalSeconds: intervalSeconds,
                waitForStart: waitForStart,
                json: json
            )
        case .eject(let target, let json):
            runDiskAction(.eject, target: target, json: json)
        case .ejectAll(let json):
            runEjectAll(json: json)
        case .unmount(let target, let json):
            runDiskAction(.unmount, target: target, json: json)
        case .mount(let target, let readOnly, let json):
            runDiskAction(.mount(readOnly: readOnly), target: target, json: json)
        case .logs(let disk, let lookbackMinutes, let json):
            runLogs(disk: disk, lookbackMinutes: lookbackMinutes, json: json)
        case .report(let outputPath):
            runReport(outputPath: outputPath)
        case .health(let json):
            runHealth(json: json)
        case .verify(let target, let accept, let json):
            runVerify(target: target, accept: accept, json: json)
        case .test(let target, let full, let json):
            runTest(target: target, full: full, json: json)
        case .metrics(let outputPath):
            runMetrics(outputPath: outputPath)
        }
    }

    static func makeCoordinator(loadHistory: Bool = true) -> (coordinator: CheckCoordinator, monitor: DiskArbitrationMonitor) {
        let monitor = DiskArbitrationMonitor()
        monitor.start {}
        // Allow DiskArbitration's initial snapshot callbacks to populate before first tick.
        Thread.sleep(forTimeInterval: 0.35)

        let historyStore: (any CheckHistoryStoring)? = loadHistory ? FileCheckHistoryStore() : nil
        let coordinator = CheckCoordinator(
            processScanner: SystemProcessScanner(),
            diskCatalog: monitor,
            statsReader: IOKitDiskStatsReader(),
            sleepPreventer: NoOpSleepPreventer(),
            usbLinkReader: IOKitUSBLinkReader(),
            hubReader: IOKitUSBHubReader(),
            historyStore: historyStore,
            capacityReader: SystemVolumeCapacityReader(),
            backgroundWorkReader: SystemBackgroundDiskWorkReader(),
            physicalStoreResolver: IOKitAPFSPhysicalStoreResolver()
        )
        return (coordinator, monitor)
    }

    static func loadSavedSettings() -> MountWatchSettings {
        let appID = "io.github.popolque.MountWatch"
        // Inside the app bundle these are the standard defaults, and macOS logs a warning if asked for them by name.
        let suiteDefaults = Bundle.main.bundleIdentifier == appID ? nil : UserDefaults(suiteName: appID)
        let data = suiteDefaults?.data(forKey: "MountWatch.settings.v1")
            ?? UserDefaults.standard.data(forKey: "MountWatch.settings.v1")
        if let data, let decoded = try? JSONDecoder().decode(MountWatchSettings.self, from: data) {
            return decoded.sanitized()
        }
        return .defaultValue
    }

    private static func runStatus(json: Bool) {
        let (coordinator, monitor) = makeCoordinator()
        defer { monitor.stop() }
        let tick = coordinator.tick()

        if json {
            let payload = CLIStatusOutput(
                activeChecks: tick.activeSessions.map { session in
                    CLIActiveCheck(
                        pid: session.process.pid,
                        executable: session.process.executableName,
                        bsdName: session.partitionBSDName,
                        volumeName: session.displayVolumeName,
                        filesystem: session.filesystemLabel,
                        elapsedSeconds: session.process.elapsedSeconds,
                        readBytesPerSecond: session.readBytesPerSecond,
                        health: session.health.headline
                    )
                },
                volumes: tick.externalVolumes
                    .filter { !$0.isWholeDisk && !$0.isNonMountableContainerOrScheme }
                    .map { vol in
                        let link = tick.externalDiskLinks[vol.wholeDiskBSDName]
                        let stats = tick.externalDiskStats[vol.wholeDiskBSDName]
                        return CLIVolume(
                            bsdName: vol.bsdName,
                            wholeDiskBSDName: vol.wholeDiskBSDName,
                            name: vol.displayName,
                            filesystem: vol.filesystemKind,
                            mounted: vol.isMounted,
                            mountPath: vol.volumePath?.path,
                            totalBytes: vol.volumeTotalBytes ?? vol.mediaSizeBytes,
                            freeBytes: vol.volumeFreeBytes,
                            lowFreeSpace: vol.isLowFreeSpace,
                            encrypted: vol.isEncrypted,
                            link: link?.badgeText,
                            downgradedFromPeak: link?.downgradedFromPeakLabel,
                            readErrors: stats?.readErrors ?? 0,
                            writeErrors: stats?.writeErrors ?? 0,
                            backgroundContext: tick.externalDiskContexts[vol.bsdName]?.badgeLabel
                        )
                    }
            )
            printJSON(payload)
            return
        }

        print("Active Checks: \(tick.activeSessions.count)")
        for session in tick.activeSessions {
            print("  [\(session.partitionBSDName)] \(session.displayVolumeName) (\(session.filesystemLabel)) — \(session.process.executableName) PID \(session.process.pid) · \(MountWatchFormatters.formatElapsed(session.process.elapsedSeconds)) · \(MountWatchFormatters.formatSpeed(session.readBytesPerSecond)) · \(session.health.headline)")
        }

        let leaves = tick.externalVolumes.filter { !$0.isWholeDisk && !$0.isNonMountableContainerOrScheme }
        print("\nExternal Volumes: \(leaves.count)")
        for vol in leaves {
            let state = vol.isMounted ? "mounted" : (vol.isLocked ? "locked" : "unmounted")
            let fs = (vol.filesystemKind ?? "disk").uppercased()
            let freeStr = vol.volumeFreeBytes.map { " · \(MountWatchFormatters.formatBytes($0)) free" + (vol.isLowFreeSpace ? " [LOW]" : "") } ?? ""
            let linkStr = tick.externalDiskLinks[vol.wholeDiskBSDName].map {
                " · \($0.badgeText)" + ($0.downgradedFromPeakLabel.map { " [↓ from \($0)]" } ?? "")
            } ?? ""
            let ctxStr = tick.externalDiskContexts[vol.bsdName].map { " · [\($0.badgeLabel)]" } ?? ""
            print("  [\(vol.bsdName)] \(vol.displayName) (\(fs), \(state))\(freeStr)\(linkStr)\(ctxStr)")
        }
    }

    private static func runHubs(json: Bool) {
        let (coordinator, monitor) = makeCoordinator()
        defer { monitor.stop() }
        let tick = coordinator.tick()

        if json {
            let payload = tick.hubReports.map { report in
                CLIHubOutput(
                    id: report.id,
                    name: report.displayName,
                    macPort: report.macPortLabel,
                    powerMode: report.powerMode.shortLabel,
                    allocatedMilliAmps: report.totalAllocatedMilliAmps,
                    limitMilliAmps: report.portCurrentLimitMilliAmps,
                    totalFaults: report.totalFaults.totalFaults,
                    earlierFaults: report.earlierFaults.totalFaults,
                    severity: report.overallSeverity.rawValue,
                    findings: report.findings.map { "\($0.title): \($0.detail)" }
                )
            }
            printJSON(payload)
            return
        }

        if tick.hubReports.isEmpty {
            print("No external USB hubs detected.")
            return
        }
        for report in tick.hubReports {
            print(report.diagnosticText(alias: nil))
            print("")
        }
    }

    private static func runLedger(json: Bool) {
        let store = FileCheckHistoryStore()
        let ledgers = store.loadDriveLedgers().values.sorted {
            $0.volumeName.localizedCaseInsensitiveCompare($1.volumeName) == .orderedAscending
        }

        if json {
            printJSON(ledgers)
            return
        }

        if ledgers.isEmpty {
            print("No drive reliability ledger entries recorded yet.")
            return
        }
        for ledger in ledgers {
            print("[\(ledger.tier.label)] \(ledger.volumeName) (\(ledger.volumeKey)) — \(ledger.summaryLine)")
            if let progression = ledger.recentDurationProgression {
                let count = ledger.meaningfulRepairSamples.count
                if case let .lengthening(ratio, _, _, _, basis) = ledger.repairTrend {
                    if case let .bytesScanned(baseBps, latestBps) = basis {
                        print("    Repairs (\(count)): \(progression) [↑ \(String(format: "%.1f", ratio))× slower per GB: \(MountWatchFormatters.formatSpeed(baseBps)) → \(MountWatchFormatters.formatSpeed(latestBps))]")
                    } else {
                        print("    Repairs (\(count)): \(progression) [↑ \(String(format: "%.1f", ratio))× slower]")
                    }
                } else {
                    print("    Repairs (\(count)): \(progression)")
                }
            }
        }
    }

    private static func runWait(
        diskFilter: String?,
        timeoutSeconds: TimeInterval?,
        intervalSeconds: TimeInterval,
        waitForStart: Bool,
        json: Bool
    ) {
        let (coordinator, monitor) = makeCoordinator(loadHistory: false)
        defer { monitor.stop() }

        let start = Date()
        var tracker = FsckWaitTracker(diskFilter: diskFilter)

        while true {
            switch tracker.update(with: coordinator.tick()) {
            case .checking(let primary):
                fputs("Waiting on \(primary.displayVolumeName) (/dev/\(primary.partitionBSDName)): \(MountWatchFormatters.formatElapsed(primary.process.elapsedSeconds)) · \(MountWatchFormatters.formatSpeed(primary.readBytesPerSecond))\n", stderr)
            case .settling:
                fputs("Check finished; waiting for the volume to mount…\n", stderr)
            case .finished(let failed):
                let exitCode: Int32 = failed ? 2 : 0
                if json {
                    printJSON(CLIWaitOutput(
                        status: failed ? "failed" : "completed",
                        elapsedSeconds: Date().timeIntervalSince(start),
                        sawActiveCheck: true,
                        exitCode: Int(exitCode)
                    ))
                } else {
                    fputs("MountWatch: check \(failed ? "was interrupted or the volume did not mount" : "completed").\n", stderr)
                }
                Foundation.exit(exitCode)
            case .idle:
                if !waitForStart {
                    if json {
                        printJSON(CLIWaitOutput(
                            status: "clear",
                            elapsedSeconds: Date().timeIntervalSince(start),
                            sawActiveCheck: false,
                            exitCode: 0
                        ))
                    } else {
                        fputs("MountWatch: no active fsck running.\n", stderr)
                    }
                    Foundation.exit(0)
                }
            }

            if let timeoutSeconds, Date().timeIntervalSince(start) >= timeoutSeconds {
                if json {
                    printJSON(CLIWaitOutput(
                        status: "timeout",
                        elapsedSeconds: Date().timeIntervalSince(start),
                        sawActiveCheck: tracker.hasSeenCheck,
                        exitCode: 1
                    ))
                } else {
                    fputs("MountWatch: timed out waiting for fsck.\n", stderr)
                }
                Foundation.exit(1)
            }

            Thread.sleep(forTimeInterval: intervalSeconds)
        }
    }

    private enum CLIDiskActionKind {
        case eject
        case unmount
        case mount(readOnly: Bool)
    }

    private static func runDiskAction(_ action: CLIDiskActionKind, target: String, json: Bool) {
        let (coordinator, monitor) = makeCoordinator(loadHistory: false)
        defer { monitor.stop() }
        let tick = coordinator.tick()
        let executor = DiskActionExecutor()

        guard let volume = resolveTargetVolume(target: target, in: tick.externalVolumes) else {
            let msg = "External volume '\(target)' not found."
            if json {
                printJSON(CLIActionOutput(target: target, status: "not_found", message: msg, blockers: []))
            } else {
                fputs("Error: \(msg)\n", stderr)
            }
            Foundation.exit(64)
        }

        let result: DiskOperationResult
        switch action {
        case .eject:
            let wholeDisk = MountWatchFormatters.extractWholeDiskBSDName(from: volume.wholeDiskBSDName)
            let mountedURLs = tick.externalVolumes
                .filter { MountWatchFormatters.extractWholeDiskBSDName(from: $0.wholeDiskBSDName) == wholeDisk }
                .compactMap(\.volumePath)
            result = executor.ejectWholeDisk(
                bsdName: wholeDisk,
                mountedVolumeURLs: mountedURLs,
                physicalDiskMap: tick.physicalDiskBySynthesizedDisk
            )
        case .unmount:
            result = executor.unmountVolume(
                bsdName: volume.bsdName,
                volumeURL: volume.volumePath,
                physicalDiskMap: tick.physicalDiskBySynthesizedDisk
            )
        case .mount(let readOnly):
            result = executor.mountVolume(
                bsdName: volume.bsdName,
                readOnly: readOnly,
                physicalDiskMap: tick.physicalDiskBySynthesizedDisk
            )
        }

        switch result {
        case .succeeded(let message):
            if json {
                printJSON(CLIActionOutput(target: volume.bsdName, status: "ok", message: message, blockers: []))
            } else {
                print(message)
            }
            Foundation.exit(0)
        case .blockedByFsck(let process):
            let msg = "Blocked: \(process.executableName) (PID \(process.pid)) is active on /dev/\(process.targetPartitionBSDName ?? volume.wholeDiskBSDName)."
            if json {
                printJSON(CLIActionOutput(target: volume.bsdName, status: "blocked_by_fsck", message: msg, blockers: []))
            } else {
                fputs("\(msg)\n", stderr)
            }
            Foundation.exit(3)
        case .blocked(let message, let blockers):
            if json {
                printJSON(CLIActionOutput(target: volume.bsdName, status: "blocked", message: message, blockers: blockers))
            } else {
                fputs("Blocked: \(message)\n", stderr)
                for blocker in blockers {
                    fputs("  - \(blocker.processName) (PID \(blocker.pid))\n", stderr)
                }
            }
            Foundation.exit(1)
        case .failed(let message):
            if json {
                printJSON(CLIActionOutput(target: volume.bsdName, status: "failed", message: message, blockers: []))
            } else {
                fputs("Error: \(message)\n", stderr)
            }
            Foundation.exit(1)
        }
    }

    private static func runEjectAll(json: Bool) {
        let (coordinator, monitor) = makeCoordinator(loadHistory: false)
        defer { monitor.stop() }
        let tick = coordinator.tick()
        let executor = DiskActionExecutor()

        let mounted = tick.externalVolumes.filter { !$0.isWholeDisk && $0.isMounted }
        if mounted.isEmpty {
            if json {
                printJSON([CLIActionOutput]())
            } else {
                print("No mounted external drives to eject.")
            }
            Foundation.exit(0)
        }

        let grouped = Dictionary(grouping: mounted) {
            MountWatchFormatters.extractWholeDiskBSDName(from: $0.wholeDiskBSDName)
        }
        var outputs: [CLIActionOutput] = []
        var anyFsckBlocked = false
        var anyFailed = false

        for wholeDisk in grouped.keys.sorted() {
            let urls = (grouped[wholeDisk] ?? []).compactMap(\.volumePath)
            let res = executor.ejectWholeDisk(
                bsdName: wholeDisk,
                mountedVolumeURLs: urls,
                physicalDiskMap: tick.physicalDiskBySynthesizedDisk
            )
            switch res {
            case .succeeded(let message):
                outputs.append(CLIActionOutput(target: wholeDisk, status: "ok", message: message, blockers: []))
            case .blockedByFsck(let process):
                anyFsckBlocked = true
                let msg = "Skipped: \(process.executableName) (PID \(process.pid)) active."
                outputs.append(CLIActionOutput(target: wholeDisk, status: "blocked_by_fsck", message: msg, blockers: []))
            case .blocked(let message, let blockers):
                anyFailed = true
                outputs.append(CLIActionOutput(target: wholeDisk, status: "blocked", message: message, blockers: blockers))
            case .failed(let message):
                anyFailed = true
                outputs.append(CLIActionOutput(target: wholeDisk, status: "failed", message: message, blockers: []))
            }
        }

        if json {
            printJSON(outputs)
        } else {
            for item in outputs {
                print("[\(item.target)] \(item.status): \(item.message)")
            }
        }

        if anyFsckBlocked {
            Foundation.exit(3)
        }
        Foundation.exit(anyFailed ? 1 : 0)
    }

    private static func runLogs(disk: String?, lookbackMinutes: Int, json: Bool) {
        let (coordinator, monitor) = makeCoordinator(loadHistory: false)
        defer { monitor.stop() }
        let tick = coordinator.tick()
        let reader = SystemLogReader()

        let targets: [(partition: String, whole: String)]
        if let disk, !disk.isEmpty {
            let clean = disk
                .replacingOccurrences(of: "/dev/r", with: "")
                .replacingOccurrences(of: "/dev/", with: "")
            let whole = MountWatchFormatters.extractWholeDiskBSDName(from: clean)
            targets = [(clean, whole)]
        } else {
            var seen = Set<String>()
            var resolved: [(String, String)] = []
            for vol in tick.externalVolumes where !vol.isWholeDisk && !vol.isVirtualDiskImage {
                if seen.insert(vol.bsdName).inserted {
                    resolved.append((vol.bsdName, vol.wholeDiskBSDName))
                }
            }
            targets = resolved.isEmpty ? [("disk", "disk")] : resolved
        }

        let box = LogResultsBox()
        let group = DispatchGroup()
        for target in targets {
            group.enter()
            Task {
                let entries = await reader.fetchRecentLogs(
                    partitionBSDName: target.partition,
                    wholeDiskBSDName: target.whole,
                    lookbackMinutes: lookbackMinutes
                )
                box.append(entries)
                group.leave()
            }
        }
        group.wait()

        let entries = box.allEntries()
        if json {
            printJSON(entries.map {
                CLILogEntry(timestamp: $0.timestamp, level: $0.level, process: $0.process, message: $0.message)
            })
            return
        }

        if entries.isEmpty {
            print("No recent diskarbitrationd or kernel storage events found in the last \(lookbackMinutes)m.")
            return
        }
        for entry in entries {
            print("\(entry.timestamp) [\(entry.level)] \(entry.process): \(entry.message)")
        }
    }

    private static func runReport(outputPath: String?) {
        let (coordinator, monitor) = makeCoordinator()
        defer { monitor.stop() }
        let tick = coordinator.tick()

        var smartReports: [String: SmartHealthReport] = [:]
        var seenWhole = Set<String>()
        for vol in tick.externalVolumes where !vol.isVirtualDiskImage {
            let whole = MountWatchFormatters.extractWholeDiskBSDName(from: vol.wholeDiskBSDName)
            guard seenWhole.insert(whole).inserted else { continue }
            if let report = IOKitSmartReader.readSmartHealth(forWholeDiskBSDName: whole) {
                smartReports[whole] = report
            }
        }

        let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? MountWatchVersion.fallback
        let appBuild = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        let settings = loadSavedSettings()

        let markdown = DiagnosticReportBuilder.buildMarkdownReport(
            appVersion: appVersion,
            appBuild: appBuild,
            macOSVersion: ProcessInfo.processInfo.operatingSystemVersionString,
            activeSessions: tick.activeSessions,
            externalVolumes: tick.externalVolumes,
            diskStats: tick.externalDiskStats,
            diskLinks: tick.externalDiskLinks,
            diskContexts: tick.externalDiskContexts,
            hubReports: tick.hubReports,
            driveLedgers: tick.driveLedgers,
            smartReports: smartReports,
            customHubAliases: settings.customHubNames,
            customDriveAliases: settings.customDriveNames,
            recentHistory: tick.recentHistory,
            systemLogs: []
        )

        if let outputPath, !outputPath.isEmpty {
            let url = URL(fileURLWithPath: outputPath)
            do {
                try markdown.write(to: url, atomically: true, encoding: .utf8)
                print("Wrote diagnostic report to \(url.path)")
            } catch {
                fputs("Error writing report: \(error.localizedDescription)\n", stderr)
                Foundation.exit(1)
            }
        } else {
            print(markdown)
        }
    }

    static func resolveTargetVolume(target: String, in volumes: [DiskVolumeInfo]) -> DiskVolumeInfo? {
        let clean = target
            .replacingOccurrences(of: "/dev/r", with: "")
            .replacingOccurrences(of: "/dev/", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let candidates = volumes.filter { !$0.isNonMountableContainerOrScheme }
        if let exactBSD = candidates.first(where: { $0.bsdName.localizedCaseInsensitiveCompare(clean) == .orderedSame }) {
            return exactBSD
        }
        if let exactName = candidates.first(where: { !$0.isWholeDisk && $0.displayName.localizedCaseInsensitiveCompare(clean) == .orderedSame }) {
            return exactName
        }
        if let wholeLeaf = candidates.first(where: { !$0.isWholeDisk && $0.wholeDiskBSDName.localizedCaseInsensitiveCompare(clean) == .orderedSame }) {
            return wholeLeaf
        }
        return candidates.first(where: { $0.wholeDiskBSDName.localizedCaseInsensitiveCompare(clean) == .orderedSame })
    }

    private static func printVersion() {
        let envVer = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? MountWatchVersion.fallback
        print("mountwatch \(envVer)")
    }

    private static func runSmart(disk: String?, smartctlPath: String?, json: Bool) {
        let reader = SmartCtlReader()
        let effectiveSmartctl = smartctlPath ?? loadSavedSettings().customSmartCtlPath

        let targets: [String]
        if let disk {
            targets = [MountWatchFormatters.extractWholeDiskBSDName(from: disk)]
        } else {
            let (coordinator, monitor) = makeCoordinator(loadHistory: false)
            defer { monitor.stop() }
            let tick = coordinator.tick()
            var seen = Set<String>()
            var ordered: [String] = []
            for vol in tick.externalVolumes where !vol.isVirtualDiskImage {
                if seen.insert(vol.wholeDiskBSDName).inserted {
                    ordered.append(vol.wholeDiskBSDName)
                }
            }
            targets = ordered
        }

        if targets.isEmpty {
            if json {
                print("[]")
            } else {
                print("No external disks attached. Pass a disk name (e.g. 'mountwatch smart disk0') to inspect a specific drive.")
            }
            return
        }

        let box = SmartResultsBox()
        let group = DispatchGroup()
        for bsd in targets {
            group.enter()
            Task {
                let res = await reader.readSmartHealth(forWholeDiskBSDName: bsd, customPath: effectiveSmartctl)
                box.set(res, for: bsd)
                group.leave()
            }
        }
        group.wait()

        let results = targets.compactMap { bsd -> CLISmartEntry? in
            guard let res = box.get(for: bsd) else { return nil }
            switch res {
            case .report(let report):
                return CLISmartEntry(wholeDiskBSDName: bsd, status: "ok", report: report, message: nil)
            case .notInstalled:
                return CLISmartEntry(wholeDiskBSDName: bsd, status: "not_installed", report: nil, message: "No native IOKit SMART interface and smartctl not installed")
            case .unsupported(let reason):
                return CLISmartEntry(wholeDiskBSDName: bsd, status: "unsupported", report: nil, message: reason)
            }
        }

        if json {
            if disk != nil, let single = results.first {
                printJSON(single)
            } else {
                printJSON(results)
            }
            return
        }

        let settings = loadSavedSettings()
        for entry in results {
            if let report = entry.report {
                let limit = AppHealthSummary.temperatureLimit(
                    for: report,
                    disk: entry.wholeDiskBSDName,
                    hubReports: [],
                    nvme: settings.smartTempWarningCelsiusNVMe,
                    hdd: settings.smartTempWarningCelsiusHDD
                )
                let model = report.modelName.map { " (\($0))" } ?? ""
                print("[\(report.health(temperatureWarningCelsius: limit).label.uppercased())] /dev/\(entry.wholeDiskBSDName)\(model) [\(report.source.displayLabel)]")
                print("  \(report.summary)")
                for attr in report.keyAttributes {
                    print("    - \(attr.name): \(attr.formattedValue)")
                }
                for alert in report.healthAlerts(temperatureWarningCelsius: limit) {
                    print("    ! \(alert)")
                }
            } else {
                print("[UNAVAILABLE] /dev/\(entry.wholeDiskBSDName) — \(entry.message ?? entry.status)")
            }
        }
    }

    private static func printHelp() {
        print(
            """
            mountwatch — Zero-sudo macOS external storage & fsck diagnostic CLI

            USAGE:
              mountwatch status [--json]            Show active fsck checks and external volumes
              mountwatch hubs [--json]              Show USB hub topology, power budgets, and hints
              mountwatch ledger [--json]            Show per-drive reliability ledger from history.json
              mountwatch smart [<disk>] [--smartctl <path>] [--json]
                                                    Inspect S.M.A.R.T. health (native IOKit + smartctl)
              mountwatch wait [--disk <name|bsd>] [--timeout <sec>] [--interval <sec>] [--wait-for-start] [--json]
                                                    Block until matching fsck checks finish
                                                    (exit 0: clear/completed, 1: timed out, 2: failed while waiting)
              mountwatch eject <disk|name> [--json] Safely eject drive (refuses while fsck is active)
              mountwatch eject-all [--json]         Safely eject all mounted external drives
              mountwatch unmount <disk|name> [--json]
                                                    Unmount volume while keeping drive connected
              mountwatch mount <disk|name> [--read-only] [--json]
                                                    Mount volume (refuses while fsck is active)
              mountwatch logs [<disk>] [--last <min>] [--json]
                                                    Show recent diskarbitrationd & kernel storage logs
              mountwatch report [--output <path>]   Generate Markdown diagnostic report
              mountwatch health [--json]            Show one verdict per drive, with reasons and forecasts
              mountwatch verify <disk|name> [--accept] [--json]
                                                    Check files against stored checksums (first run creates them)
                                                    --accept: trust the current contents of flagged files
              mountwatch test <disk|name> [--full] [--json]
                                                    Measure speed and verify 1 GB of temporary data
                                                    --full: fill the free space to expose fake capacity.
                                                    Back up first: on a fake drive this can overwrite files.
              mountwatch metrics [--output <path>]  Print health metrics in Prometheus text format
              mountwatch --version                  Print version
              mountwatch --help                     Show this help

            EXIT CODES:
              0   Success / clear
              1   Timeout / blocked by open files / error
              2   fsck failed or was interrupted while waiting
              3   Blocked by active fsck repair
              4   verify or test found a problem with the drive or its files
              64  Invalid CLI usage or target not found

            LOCATION:
              Bundled at MountWatch.app/Contents/MacOS/mountwatch-cli
              Symlinked as 'mountwatch' on PATH when installed via Homebrew Cask or Settings.
            """
        )
    }

    static func printJSON<T: Encodable>(_ value: T) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(value),
              let text = String(data: data, encoding: .utf8) else {
            return
        }
        print(text)
    }
}

private final class NoOpSleepPreventer: SleepPreventing {
    var isAssertionActive: Bool { false }
    func setActive(_ active: Bool, reason: String) {}
}

private struct CLIStatusOutput: Encodable {
    let activeChecks: [CLIActiveCheck]
    let volumes: [CLIVolume]
}

private struct CLIActiveCheck: Encodable {
    let pid: Int32
    let executable: String
    let bsdName: String
    let volumeName: String
    let filesystem: String
    let elapsedSeconds: TimeInterval
    let readBytesPerSecond: Double
    let health: String
}

private struct CLIVolume: Encodable {
    let bsdName: String
    let wholeDiskBSDName: String
    let name: String
    let filesystem: String?
    let mounted: Bool
    let mountPath: String?
    let totalBytes: UInt64
    let freeBytes: UInt64?
    let lowFreeSpace: Bool
    let encrypted: Bool
    let link: String?
    let downgradedFromPeak: String?
    let readErrors: UInt64
    let writeErrors: UInt64
    let backgroundContext: String?
}

private struct CLIHubOutput: Encodable {
    let id: String
    let name: String
    let macPort: String?
    let powerMode: String
    let allocatedMilliAmps: Int?
    let limitMilliAmps: Int?
    let totalFaults: Int
    let earlierFaults: Int
    let severity: Int
    let findings: [String]
}

private struct CLISmartEntry: Encodable {
    let wholeDiskBSDName: String
    let status: String
    let report: SmartHealthReport?
    let message: String?
}

private struct CLIWaitOutput: Encodable {
    let status: String
    let elapsedSeconds: TimeInterval
    let sawActiveCheck: Bool
    let exitCode: Int
}

private struct CLIActionOutput: Encodable {
    let target: String
    let status: String
    let message: String
    let blockers: [EjectBlocker]
}

private struct CLILogEntry: Encodable {
    let timestamp: String
    let level: String
    let process: String
    let message: String
}

final class SmartResultsBox: @unchecked Sendable {
    private let lock = NSLock()
    private var map: [String: SmartCtlResult] = [:]

    func set(_ value: SmartCtlResult, for key: String) {
        lock.withLock { map[key] = value }
    }

    func get(for key: String) -> SmartCtlResult? {
        lock.withLock { map[key] }
    }
}

private final class LogResultsBox: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [SystemLogEntry] = []

    func append(_ newEntries: [SystemLogEntry]) {
        lock.withLock { entries.append(contentsOf: newEntries) }
    }

    func allEntries() -> [SystemLogEntry] {
        lock.withLock { entries }
    }
}
