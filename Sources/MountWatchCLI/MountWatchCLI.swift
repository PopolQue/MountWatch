import Foundation
import MountWatchCore

@main
enum MountWatchCLI {
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        guard let first = args.first else {
            runStatus(json: false)
            return
        }

        switch first {
        case "--help", "-h", "help":
            printHelp()
        case "--version", "-v", "version":
            printVersion()
        case "status":
            runStatus(json: args.contains("--json"))
        case "hubs":
            runHubs(json: args.contains("--json"))
        case "ledger":
            runLedger(json: args.contains("--json"))
        case "wait":
            runWait(args: Array(args.dropFirst()))
        default:
            fputs("Unknown command: \(first)\n\n", stderr)
            printHelp()
            Foundation.exit(64)
        }
    }

    private static func makeCoordinator(loadHistory: Bool = true) -> (coordinator: CheckCoordinator, monitor: DiskArbitrationMonitor) {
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
            backgroundWorkReader: SystemBackgroundDiskWorkReader()
        )
        return (coordinator, monitor)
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
            let state = vol.isMounted ? "mounted" : (vol.isEncrypted ? "locked" : "unmounted")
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
                if case let .lengthening(ratio, _, _, _) = ledger.repairTrend {
                    print("    Repairs (\(count)): \(progression) [↑ \(String(format: "%.1f", ratio))× slower]")
                } else {
                    print("    Repairs (\(count)): \(progression)")
                }
            }
        }
    }

    private static func runWait(args: [String]) {
        var diskFilter: String?
        var timeoutSeconds: TimeInterval?

        var idx = 0
        while idx < args.count {
            let arg = args[idx]
            if arg == "--disk", idx + 1 < args.count {
                diskFilter = args[idx + 1]
                idx += 2
            } else if arg == "--timeout", idx + 1 < args.count {
                timeoutSeconds = Double(args[idx + 1])
                idx += 2
            } else {
                idx += 1
            }
        }

        let (coordinator, monitor) = makeCoordinator(loadHistory: false)
        defer { monitor.stop() }

        let start = Date()
        var sawActiveMatch = false

        while true {
            let tick = coordinator.tick()
            let matchingActive = tick.activeSessions.filter { session in
                guard let diskFilter, !diskFilter.isEmpty else { return true }
                return session.partitionBSDName.localizedCaseInsensitiveCompare(diskFilter) == .orderedSame
                    || session.wholeDiskBSDName.localizedCaseInsensitiveCompare(diskFilter) == .orderedSame
                    || session.displayVolumeName.localizedCaseInsensitiveContains(diskFilter)
            }

            if matchingActive.isEmpty {
                if sawActiveMatch {
                    let hasFailure = tick.recentHistory.prefix(3).contains {
                        $0.outcome == .interrupted || $0.outcome == .failedToMount
                    }
                    fputs("MountWatch: check completed.\n", stderr)
                    Foundation.exit(hasFailure ? 2 : 0)
                }
                fputs("MountWatch: no active fsck running.\n", stderr)
                Foundation.exit(0)
            }

            sawActiveMatch = true
            if let primary = matchingActive.first {
                fputs("Waiting on \(primary.displayVolumeName) (/dev/\(primary.partitionBSDName)): \(MountWatchFormatters.formatElapsed(primary.process.elapsedSeconds)) · \(MountWatchFormatters.formatSpeed(primary.readBytesPerSecond))\n", stderr)
            }

            if let timeoutSeconds, Date().timeIntervalSince(start) >= timeoutSeconds {
                fputs("MountWatch: timed out waiting for fsck.\n", stderr)
                Foundation.exit(1)
            }

            Thread.sleep(forTimeInterval: 1.0)
        }
    }

    private static func printVersion() {
        let envVer = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? MountWatchVersion.fallback
        print("mountwatch \(envVer)")
    }

    private static func printHelp() {
        print(
            """
            mountwatch — Zero-sudo macOS external storage & fsck diagnostic CLI

            USAGE:
              mountwatch status [--json]            Show active fsck checks and external volumes
              mountwatch hubs [--json]              Show USB hub topology, power budgets, and hints
              mountwatch ledger [--json]            Show per-drive reliability ledger from history.json
              mountwatch wait [--disk <name|bsd>] [--timeout <sec>]
                                                    Block until matching fsck checks finish
                                                    (exit 0: clear/completed, 1: timed out, 2: failed while waiting)
              mountwatch --version                  Print version
              mountwatch --help                     Show this help

            LOCATION:
              Bundled at MountWatch.app/Contents/MacOS/mountwatch-cli
              Symlinked as 'mountwatch' on PATH when installed via Homebrew Cask.
            """
        )
    }

    private static func printJSON<T: Encodable>(_ value: T) {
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
    let severity: Int
    let findings: [String]
}
