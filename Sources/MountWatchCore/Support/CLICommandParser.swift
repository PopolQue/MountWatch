import Foundation

public enum CLICommand: Sendable, Equatable {
    case status(json: Bool)
    case hubs(json: Bool)
    case ledger(json: Bool)
    case smart(disk: String?, smartctlPath: String?, json: Bool)
    case wait(disk: String?, timeoutSeconds: TimeInterval?, intervalSeconds: TimeInterval, waitForStart: Bool, json: Bool)
    case eject(target: String, json: Bool)
    case ejectAll(json: Bool)
    case unmount(target: String, json: Bool)
    case mount(target: String, readOnly: Bool, json: Bool)
    case logs(disk: String?, lookbackMinutes: Int, json: Bool)
    case report(outputPath: String?)
    case health(json: Bool)
    case verify(target: String, accept: Bool, json: Bool)
    case test(target: String, full: Bool, json: Bool)
    case metrics(outputPath: String?)
    case help
    case version
}

public enum CLIParseResult: Sendable, Equatable {
    case command(CLICommand)
    case error(String)
}

public enum CLICommandParser: Sendable {
    public static func parse(_ arguments: [String]) -> CLIParseResult {
        guard let first = arguments.first else {
            return .command(.status(json: false))
        }

        let rest = Array(arguments.dropFirst())
        switch first {
        case "--help", "-h", "help":
            return .command(.help)
        case "--version", "-v", "version":
            return .command(.version)
        case "status":
            return .command(.status(json: rest.contains("--json")))
        case "hubs":
            return .command(.hubs(json: rest.contains("--json")))
        case "ledger":
            return .command(.ledger(json: rest.contains("--json")))
        case "eject-all":
            return .command(.ejectAll(json: rest.contains("--json")))
        case "smart":
            return parseSmart(rest)
        case "wait":
            return parseWait(rest)
        case "eject":
            return parseDiskTargetCommand(rest, name: "eject") { .eject(target: $0, json: $1) }
        case "unmount":
            return parseDiskTargetCommand(rest, name: "unmount") { .unmount(target: $0, json: $1) }
        case "mount":
            return parseTarget(rest, name: "mount", flag: "--read-only", shortFlag: "-r") { .mount(target: $0, readOnly: $1, json: $2) }
        case "logs":
            return parseLogs(rest)
        case "report":
            return parseOutputPath(rest, name: "report") { .report(outputPath: $0) }
        case "health":
            if let unknown = rest.first(where: { $0 != "--json" }) {
                return .error("Unknown option for health: \(unknown)")
            }
            return .command(.health(json: !rest.isEmpty))
        case "verify":
            return parseTarget(rest, name: "verify", flag: "--accept") { .verify(target: $0, accept: $1, json: $2) }
        case "test":
            return parseTarget(rest, name: "test", flag: "--full") { .test(target: $0, full: $1, json: $2) }
        case "metrics":
            return parseOutputPath(rest, name: "metrics") { .metrics(outputPath: $0) }
        default:
            return .error("Unknown command: \(first)")
        }
    }

    private static func parseSmart(_ args: [String]) -> CLIParseResult {
        var json = false
        var smartctlPath: String?
        var disk: String?
        var idx = 0
        while idx < args.count {
            let arg = args[idx]
            if arg == "--json" {
                json = true
                idx += 1
            } else if arg == "--smartctl" {
                guard idx + 1 < args.count else {
                    return .error("Missing value for --smartctl")
                }
                smartctlPath = args[idx + 1]
                idx += 2
            } else if arg.hasPrefix("-") {
                return .error("Unknown option for smart: \(arg)")
            } else if disk == nil {
                disk = arg
                idx += 1
            } else {
                return .error("Unexpected argument for smart: \(arg)")
            }
        }
        return .command(.smart(disk: disk, smartctlPath: smartctlPath, json: json))
    }

    private static func parseWait(_ args: [String]) -> CLIParseResult {
        var disk: String?
        var timeoutSeconds: TimeInterval?
        var intervalSeconds: TimeInterval = 1.0
        var waitForStart = false
        var json = false
        var idx = 0
        while idx < args.count {
            let arg = args[idx]
            switch arg {
            case "--disk":
                guard idx + 1 < args.count else { return .error("Missing value for --disk") }
                disk = args[idx + 1]
                idx += 2
            case "--timeout":
                guard idx + 1 < args.count, let val = Double(args[idx + 1]), val > 0 else {
                    return .error("Invalid or missing value for --timeout")
                }
                timeoutSeconds = val
                idx += 2
            case "--interval":
                guard idx + 1 < args.count, let val = Double(args[idx + 1]), val > 0 else {
                    return .error("Invalid or missing value for --interval")
                }
                intervalSeconds = min(10.0, max(0.2, val))
                idx += 2
            case "--wait-for-start":
                waitForStart = true
                idx += 1
            case "--json":
                json = true
                idx += 1
            default:
                return .error("Unknown option for wait: \(arg)")
            }
        }
        return .command(.wait(
            disk: disk,
            timeoutSeconds: timeoutSeconds,
            intervalSeconds: intervalSeconds,
            waitForStart: waitForStart,
            json: json
        ))
    }

    private static func parseDiskTargetCommand(
        _ args: [String],
        name: String,
        build: (String, Bool) -> CLICommand
    ) -> CLIParseResult {
        var json = false
        var target: String?
        for arg in args {
            if arg == "--json" {
                json = true
            } else if arg.hasPrefix("-") {
                return .error("Unknown option for \(name): \(arg)")
            } else if target == nil {
                target = arg
            } else {
                return .error("Unexpected argument for \(name): \(arg)")
            }
        }
        guard let target, !target.isEmpty else {
            return .error("Missing <disk|name> argument for \(name)")
        }
        return .command(build(target, json))
    }

    private static func parseTarget(
        _ args: [String],
        name: String,
        flag: String,
        shortFlag: String? = nil,
        build: (String, Bool, Bool) -> CLICommand
    ) -> CLIParseResult {
        var json = false
        var isFlagSet = false
        var target: String?
        for arg in args {
            if arg == "--json" {
                json = true
            } else if arg == flag || arg == shortFlag {
                isFlagSet = true
            } else if arg.hasPrefix("-") {
                return .error("Unknown option for \(name): \(arg)")
            } else if target == nil {
                target = arg
            } else {
                return .error("Unexpected argument for \(name): \(arg)")
            }
        }
        guard let target, !target.isEmpty else {
            return .error("Missing <disk|name> argument for \(name)")
        }
        return .command(build(target, isFlagSet, json))
    }

    private static func parseLogs(_ args: [String]) -> CLIParseResult {
        var json = false
        var lookback = 10
        var disk: String?
        var idx = 0
        while idx < args.count {
            let arg = args[idx]
            if arg == "--json" {
                json = true
                idx += 1
            } else if arg == "--last" {
                guard idx + 1 < args.count, let mins = Int(args[idx + 1]), mins >= 1 else {
                    return .error("Invalid or missing value for --last")
                }
                lookback = min(120, mins)
                idx += 2
            } else if arg.hasPrefix("-") {
                return .error("Unknown option for logs: \(arg)")
            } else if disk == nil {
                disk = arg
                idx += 1
            } else {
                return .error("Unexpected argument for logs: \(arg)")
            }
        }
        return .command(.logs(disk: disk, lookbackMinutes: lookback, json: json))
    }

    private static func parseOutputPath(
        _ args: [String],
        name: String,
        build: (String?) -> CLICommand
    ) -> CLIParseResult {
        var outputPath: String?
        var idx = 0
        while idx < args.count {
            let arg = args[idx]
            if arg == "--output" || arg == "-o" {
                guard idx + 1 < args.count else { return .error("Missing value for \(arg)") }
                outputPath = args[idx + 1]
                idx += 2
            } else {
                return .error("Unknown option for \(name): \(arg)")
            }
        }
        return .command(build(outputPath))
    }
}
