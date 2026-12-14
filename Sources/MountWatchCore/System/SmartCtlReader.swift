import Foundation

public enum SmartCtlResult: Sendable, Equatable {
    case report(SmartHealthReport)
    case notInstalled
    case unsupported(String)
}

public enum SmartCtlParser {
    public static func parse(jsonData: Data, wholeDiskBSDName: String) -> SmartHealthReport? {
        guard let root = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
            return nil
        }

        let modelName = root["model_name"] as? String
        let smartStatusDict = root["smart_status"] as? [String: Any]
        let passed = smartStatusDict?["passed"] as? Bool

        let tempDict = root["temperature"] as? [String: Any]
        var temperature = tempDict?["current"] as? Int

        let powerDict = root["power_on_time"] as? [String: Any]
        let powerOnHours = powerDict?["hours"] as? Int

        var reallocated: Int?
        var pending: Int?

        if let ataAttrs = root["ata_smart_attributes"] as? [String: Any],
           let table = ataAttrs["table"] as? [[String: Any]] {
            for row in table {
                guard let id = row["id"] as? Int,
                      let raw = row["raw"] as? [String: Any],
                      let rawVal = raw["value"] as? Int
                else {
                    continue
                }
                if id == 5 {
                    reallocated = rawVal
                } else if id == 197 {
                    pending = rawVal
                }
            }
        }

        if let nvme = root["nvme_smart_health_information_log"] as? [String: Any] {
            if temperature == nil {
                temperature = nvme["temperature"] as? Int
            }
            if reallocated == nil, let mediaErrors = nvme["media_errors"] as? Int {
                reallocated = mediaErrors
            }
        }

        // If smartctl returned no useful SMART fields at all, treat as unsupported.
        if passed == nil && temperature == nil && powerOnHours == nil && reallocated == nil && pending == nil {
            return nil
        }

        var summaryParts: [String] = []
        if let passed {
            summaryParts.append(passed ? "PASSED" : "FAILED")
        }
        if let temperature {
            summaryParts.append("\(temperature)°C")
        }
        if let powerOnHours {
            summaryParts.append("\(powerOnHours)h")
        }
        if let reallocated, reallocated > 0 {
            summaryParts.append("\(reallocated) reallocated")
        }
        if let pending, pending > 0 {
            summaryParts.append("\(pending) pending")
        }

        return SmartHealthReport(
            wholeDiskBSDName: wholeDiskBSDName,
            passed: passed,
            temperatureCelsius: temperature,
            powerOnHours: powerOnHours,
            reallocatedSectors: reallocated,
            pendingSectors: pending,
            modelName: modelName,
            summary: summaryParts.isEmpty ? "S.M.A.R.T. data available" : summaryParts.joined(separator: " · ")
        )
    }
}

public protocol SmartHealthReading: Sendable {
    func readSmartHealth(forWholeDiskBSDName wholeDiskBSDName: String, customPath: String?) async -> SmartCtlResult
}

public extension SmartHealthReading {
    func readSmartHealth(forWholeDiskBSDName wholeDiskBSDName: String) async -> SmartCtlResult {
        await readSmartHealth(forWholeDiskBSDName: wholeDiskBSDName, customPath: nil)
    }
}

public final class SmartCtlReader: SmartHealthReading {
    private static let candidatePaths = [
        "/opt/homebrew/bin/smartctl",
        "/usr/local/bin/smartctl",
        "/opt/local/bin/smartctl",
    ]

    public init() {}

    public static func supportsNativeSmart(protocolName: String?, isUSB4Tunnel: Bool) -> Bool {
        if isUSB4Tunnel {
            return true
        }
        let proto = (protocolName ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let supportedMarkers = ["thunderbolt", "usb4", "nvme", "pci", "sata", "sas", "apple fabric", "fibre"]
        return supportedMarkers.contains { proto.contains($0) }
    }

    public static func detectExecutablePath(customPath: String? = nil) -> String? {
        if let customPath {
            let trimmed = customPath.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return FileManager.default.isExecutableFile(atPath: trimmed) ? trimmed : nil
            }
        }
        return candidatePaths.first(where: { FileManager.default.isExecutableFile(atPath: $0) })
    }

    public func readSmartHealth(forWholeDiskBSDName wholeDiskBSDName: String, customPath: String? = nil) async -> SmartCtlResult {
        let trimmedCustom = customPath?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard let executablePath = Self.detectExecutablePath(customPath: customPath) else {
            if !trimmedCustom.isEmpty {
                return .unsupported("Custom smartctl binary not found or not executable at: \(trimmedCustom)")
            }
            return .notInstalled
        }

        let normalized = MountWatchFormatters.extractWholeDiskBSDName(from: wholeDiskBSDName)
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let devicePath = "/dev/\(normalized)"
                let direct = Self.runSmartCtl(executablePath: executablePath, arguments: ["-j", "-a", devicePath])
                if let data = direct.data,
                   let report = SmartCtlParser.parse(jsonData: data, wholeDiskBSDName: normalized) {
                    continuation.resume(returning: .report(report))
                    return
                }

                // USB-SATA bridges frequently require -d sat.
                let sat = Self.runSmartCtl(executablePath: executablePath, arguments: ["-j", "-a", "-d", "sat", devicePath])
                if let satData = sat.data,
                   let satReport = SmartCtlParser.parse(jsonData: satData, wholeDiskBSDName: normalized) {
                    continuation.resume(returning: .report(satReport))
                    return
                }

                if direct.timedOut || sat.timedOut {
                    continuation.resume(returning: .unsupported("S.M.A.R.T. query timed out — this USB bridge may be unresponsive."))
                } else {
                    continuation.resume(returning: .unsupported("USB enclosure did not expose S.M.A.R.T. attributes (macOS blocks SAT pass-through on most USB drives)"))
                }
            }
        }
    }

    private static func runSmartCtl(executablePath: String, arguments: [String]) -> (data: Data?, timedOut: Bool) {
        guard let result = SubprocessRunner.run(
            executableURL: URL(fileURLWithPath: executablePath),
            arguments: arguments,
            timeoutSeconds: 8.0
        ) else {
            return (nil, false)
        }
        if result.timedOut {
            MountWatchLog.actions.warning("smartctl timed out for arguments: \(arguments.joined(separator: " "), privacy: .public)")
            return (nil, true)
        }
        return (result.stdout.isEmpty ? nil : result.stdout, false)
    }
}
