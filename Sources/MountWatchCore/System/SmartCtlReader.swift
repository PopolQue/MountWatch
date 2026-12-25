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
        var uncorrectable: Int?
        var crcErrors: Int?
        var commandTimeouts: Int?
        var powerCycles: UInt64?
        var percentageUsed: Int?
        var availableSpare: Int?
        var availableSpareThreshold: Int?
        var dataUnitsReadBytes: UInt64?
        var dataUnitsWrittenBytes: UInt64?
        var unsafeShutdowns: UInt64?
        var mediaErrors: UInt64?
        var criticalWarningFlags: UInt8?
        var driveKind: SmartDriveKind = .unknown
        var keyAttributes: [SmartAttribute] = []

        if let ataAttrs = root["ata_smart_attributes"] as? [String: Any],
           let table = ataAttrs["table"] as? [[String: Any]] {
            driveKind = .ata
            for row in table {
                guard let id = row["id"] as? Int,
                      let raw = row["raw"] as? [String: Any],
                      let rawVal = raw["value"] as? Int
                else {
                    continue
                }
                let current = row["value"] as? Int
                let worst = row["worst"] as? Int
                let thresh = row["thresh"] as? Int
                let rawUInt = UInt64(max(0, rawVal))

                switch id {
                case 5:
                    reallocated = rawVal
                    keyAttributes.append(SmartAttribute(
                        id: 5,
                        name: L10n.text("Reallocated Sectors"),
                        rawValue: rawUInt,
                        formattedValue: "\(rawVal)",
                        current: current,
                        worst: worst,
                        threshold: thresh,
                        severity: rawVal > 0 ? .warning : .healthy
                    ))
                case 9:
                    keyAttributes.append(SmartAttribute(
                        id: 9,
                        name: L10n.text("Power-On Hours"),
                        rawValue: rawUInt,
                        formattedValue: "\(rawVal)h",
                        current: current,
                        worst: worst,
                        threshold: thresh
                    ))
                case 12:
                    powerCycles = rawUInt
                    keyAttributes.append(SmartAttribute(
                        id: 12,
                        name: L10n.text("Power Cycles"),
                        rawValue: rawUInt,
                        formattedValue: "\(rawVal)",
                        current: current,
                        worst: worst,
                        threshold: thresh
                    ))
                case 187:
                    uncorrectable = max(uncorrectable ?? 0, rawVal)
                    keyAttributes.append(SmartAttribute(
                        id: 187,
                        name: L10n.text("Reported Uncorrectable"),
                        rawValue: rawUInt,
                        formattedValue: "\(rawVal)",
                        current: current,
                        worst: worst,
                        threshold: thresh,
                        severity: rawVal > 0 ? .failing : .healthy
                    ))
                case 188:
                    commandTimeouts = rawVal
                    if rawVal > 0 {
                        keyAttributes.append(SmartAttribute(
                            id: 188,
                            name: L10n.text("Command Timeouts"),
                            rawValue: rawUInt,
                            formattedValue: "\(rawVal)",
                            current: current,
                            worst: worst,
                            threshold: thresh,
                            severity: .warning
                        ))
                    }
                case 194:
                    keyAttributes.append(SmartAttribute(
                        id: 194,
                        name: L10n.text("Temperature"),
                        rawValue: rawUInt,
                        formattedValue: "\(rawVal)°C",
                        current: current,
                        worst: worst,
                        threshold: thresh,
                        severity: rawVal >= 60 ? .warning : .healthy
                    ))
                case 197:
                    pending = rawVal
                    keyAttributes.append(SmartAttribute(
                        id: 197,
                        name: L10n.text("Current Pending Sectors"),
                        rawValue: rawUInt,
                        formattedValue: "\(rawVal)",
                        current: current,
                        worst: worst,
                        threshold: thresh,
                        severity: rawVal > 0 ? .failing : .healthy
                    ))
                case 198:
                    uncorrectable = max(uncorrectable ?? 0, rawVal)
                    keyAttributes.append(SmartAttribute(
                        id: 198,
                        name: L10n.text("Offline Uncorrectable"),
                        rawValue: rawUInt,
                        formattedValue: "\(rawVal)",
                        current: current,
                        worst: worst,
                        threshold: thresh,
                        severity: rawVal > 0 ? .failing : .healthy
                    ))
                case 199:
                    crcErrors = rawVal
                    keyAttributes.append(SmartAttribute(
                        id: 199,
                        name: L10n.text("UDMA CRC Errors"),
                        rawValue: rawUInt,
                        formattedValue: "\(rawVal)",
                        current: current,
                        worst: worst,
                        threshold: thresh,
                        severity: rawVal >= 5 ? .warning : .healthy
                    ))
                case 231, 233:
                    if percentageUsed == nil, let current, (0...100).contains(current) {
                        let used = max(0, min(100, 100 - current))
                        percentageUsed = used
                        keyAttributes.append(SmartAttribute(
                            id: id,
                            name: L10n.text("SSD Life Left"),
                            rawValue: rawUInt,
                            formattedValue: "\(current)%",
                            current: current,
                            worst: worst,
                            threshold: thresh,
                            severity: used >= 98 ? .failing : (used >= 85 ? .warning : .healthy)
                        ))
                    }
                default:
                    break
                }
            }
        }

        if let nvme = root["nvme_smart_health_information_log"] as? [String: Any] {
            driveKind = .nvme
            if temperature == nil {
                temperature = nvme["temperature"] as? Int
            }
            if let cw = nvme["critical_warning"] as? Int {
                criticalWarningFlags = UInt8(clamping: cw)
            }
            if let spare = nvme["available_spare"] as? Int {
                availableSpare = spare
            }
            if let spareThresh = nvme["available_spare_threshold"] as? Int {
                availableSpareThreshold = spareThresh
            }
            if let used = nvme["percentage_used"] as? Int {
                percentageUsed = used
            }
            if let readUnits = (nvme["data_units_read"] as? NSNumber)?.uint64Value {
                let (bytes, overflow) = readUnits.multipliedReportingOverflow(by: 512_000)
                dataUnitsReadBytes = overflow ? UInt64.max : bytes
            }
            if let writeUnits = (nvme["data_units_written"] as? NSNumber)?.uint64Value {
                let (bytes, overflow) = writeUnits.multipliedReportingOverflow(by: 512_000)
                dataUnitsWrittenBytes = overflow ? UInt64.max : bytes
            }
            if let cycles = (nvme["power_cycles"] as? NSNumber)?.uint64Value {
                powerCycles = cycles
            }
            if let unsafe = (nvme["unsafe_shutdowns"] as? NSNumber)?.uint64Value {
                unsafeShutdowns = unsafe
            }
            if let nvmeMediaErrors = (nvme["media_errors"] as? NSNumber)?.uint64Value {
                mediaErrors = nvmeMediaErrors
                if reallocated == nil {
                    reallocated = Int(min(nvmeMediaErrors, UInt64(Int.max)))
                }
            }

            if let temperature {
                keyAttributes.append(SmartAttribute(
                    id: 1,
                    name: L10n.text("Composite Temperature"),
                    rawValue: UInt64(max(0, temperature)),
                    formattedValue: "\(temperature)°C",
                    severity: temperature >= 75 ? .failing : (temperature >= 65 ? .warning : .healthy)
                ))
            }
            if let percentageUsed {
                keyAttributes.append(SmartAttribute(
                    id: 2,
                    name: L10n.text("SSD Life Used"),
                    rawValue: UInt64(max(0, percentageUsed)),
                    formattedValue: L10n.text("\(percentageUsed)% (\(max(0, 100 - percentageUsed))% left)"),
                    severity: percentageUsed >= 98 ? .failing : (percentageUsed >= 85 ? .warning : .healthy)
                ))
            }
            if let availableSpare {
                let threshText = availableSpareThreshold.map { L10n.text(" (min \($0)%)") } ?? ""
                let sev: SmartHealthStatus = (availableSpareThreshold.map { availableSpare <= $0 } ?? false) ? .failing : .healthy
                keyAttributes.append(SmartAttribute(
                    id: 3,
                    name: L10n.text("Available Spare"),
                    rawValue: UInt64(max(0, availableSpare)),
                    formattedValue: "\(availableSpare)%\(threshText)",
                    severity: sev
                ))
            }
            if let dataUnitsWrittenBytes {
                keyAttributes.append(SmartAttribute(
                    id: 4,
                    name: L10n.text("Data Written"),
                    rawValue: dataUnitsWrittenBytes,
                    formattedValue: MountWatchFormatters.formatBytes(dataUnitsWrittenBytes)
                ))
            }
            if let unsafeShutdowns {
                keyAttributes.append(SmartAttribute(
                    id: 8,
                    name: L10n.text("Unsafe Shutdowns"),
                    rawValue: unsafeShutdowns,
                    formattedValue: "\(unsafeShutdowns)"
                ))
            }
            if let mediaErrors {
                keyAttributes.append(SmartAttribute(
                    id: 9,
                    name: L10n.text("Media Errors"),
                    rawValue: mediaErrors,
                    formattedValue: "\(mediaErrors)",
                    severity: mediaErrors > 0 ? .failing : .healthy
                ))
            }
        }

        // If smartctl returned no useful SMART fields at all, treat as unsupported.
        if passed == nil && temperature == nil && powerOnHours == nil && reallocated == nil && pending == nil && percentageUsed == nil {
            return nil
        }

        var summaryParts: [String] = []
        if let passed {
            summaryParts.append(passed ? "PASSED" : "FAILED")
        }
        if let temperature {
            summaryParts.append("\(temperature)°C")
        }
        if let percentageUsed {
            summaryParts.append("\(max(0, 100 - percentageUsed))% life")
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
        if let crcErrors, crcErrors > 0 {
            summaryParts.append("\(crcErrors) CRC err")
        }

        return SmartHealthReport(
            wholeDiskBSDName: wholeDiskBSDName,
            passed: passed,
            temperatureCelsius: temperature,
            powerOnHours: powerOnHours,
            reallocatedSectors: reallocated,
            pendingSectors: pending,
            modelName: modelName,
            summary: summaryParts.isEmpty ? "S.M.A.R.T. data available" : summaryParts.joined(separator: " · "),
            source: .smartctl,
            driveKind: driveKind,
            percentageUsed: percentageUsed,
            availableSparePercent: availableSpare,
            availableSpareThresholdPercent: availableSpareThreshold,
            dataUnitsReadBytes: dataUnitsReadBytes,
            dataUnitsWrittenBytes: dataUnitsWrittenBytes,
            unsafeShutdowns: unsafeShutdowns,
            powerCycles: powerCycles,
            mediaErrors: mediaErrors,
            criticalWarningFlags: criticalWarningFlags,
            uncorrectableSectors: uncorrectable,
            crcErrorCount: crcErrors,
            commandTimeouts: commandTimeouts,
            keyAttributes: keyAttributes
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

    public static func isNativelySmartCapable(
        wholeDiskBSDName: String,
        protocolName: String?,
        isUSB4Tunnel: Bool
    ) -> Bool {
        if IOKitSmartReader.capability(forWholeDiskBSDName: wholeDiskBSDName) != .none {
            return true
        }
        return supportsNativeSmart(protocolName: protocolName, isUSB4Tunnel: isUSB4Tunnel)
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
        let normalized = MountWatchFormatters.extractWholeDiskBSDName(from: wholeDiskBSDName)
        let trimmedCustom = customPath?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                if let nativeReport = IOKitSmartReader.readSmartHealth(forWholeDiskBSDName: normalized) {
                    continuation.resume(returning: .report(nativeReport))
                    return
                }

                guard let executablePath = Self.detectExecutablePath(customPath: customPath) else {
                    if !trimmedCustom.isEmpty {
                        continuation.resume(returning: .unsupported(L10n.text("Custom smartctl binary not found or not executable at: \(trimmedCustom)")))
                    } else {
                        continuation.resume(returning: .notInstalled)
                    }
                    return
                }

                let devicePath = "/dev/\(normalized)"
                let probeArguments: [[String]] = [
                    ["-j", "-a", devicePath],
                    ["-j", "-a", "-d", "sat", devicePath],
                    ["-j", "-a", "-d", "sntjmicron", devicePath],
                    ["-j", "-a", "-d", "sntrealtek", devicePath],
                    ["-j", "-a", "-d", "sntasmedia", devicePath],
                ]

                for args in probeArguments {
                    let result = Self.runSmartCtl(executablePath: executablePath, arguments: args)
                    if let data = result.data,
                       let report = SmartCtlParser.parse(jsonData: data, wholeDiskBSDName: normalized) {
                        continuation.resume(returning: .report(report))
                        return
                    }
                    if result.timedOut {
                        continuation.resume(returning: .unsupported(L10n.text("S.M.A.R.T. query timed out — this USB bridge may be unresponsive.")))
                        return
                    }
                }

                continuation.resume(returning: .unsupported(L10n.text("S.M.A.R.T. not available through this enclosure (macOS blocks SAT pass-through on most USB bridges).")))
            }
        }
    }

    private static func runSmartCtl(executablePath: String, arguments: [String]) -> (data: Data?, timedOut: Bool) {
        guard let result = SubprocessRunner.run(
            executableURL: URL(fileURLWithPath: executablePath),
            arguments: arguments,
            timeoutSeconds: 6.0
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
