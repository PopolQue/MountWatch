import Foundation
import MountWatchIOKitSmart

public enum IOKitSmartCapability: Sendable, Equatable {
    case none
    case nvme
    case ata
}

public enum IOKitSmartParser {
    public static func parseNVMeData(
        _ data: Data,
        wholeDiskBSDName: String,
        modelName: String? = nil
    ) -> SmartHealthReport? {
        guard data.count >= 192 else { return nil }

        let criticalWarning = data[0]
        let tempKelvin = Int(data[1]) | (Int(data[2]) << 8)
        let temperatureCelsius: Int? = (tempKelvin >= 223 && tempKelvin <= 423) ? (tempKelvin - 273) : nil

        let availableSpare = Int(data[3])
        let availableSpareThreshold = Int(data[4])
        let percentageUsed = Int(data[5])

        let dataUnitsRead = readUInt128Low(data, offset: 32)
        let dataUnitsWritten = readUInt128Low(data, offset: 48)
        let powerCycles = readUInt128Low(data, offset: 112)
        let powerOnHours = readUInt128Low(data, offset: 128)
        let unsafeShutdowns = readUInt128Low(data, offset: 144)
        let mediaErrors = readUInt128Low(data, offset: 160)

        let bytesRead = multiplyDataUnits(dataUnitsRead)
        let bytesWritten = multiplyDataUnits(dataUnitsWritten)
        let passed = (criticalWarning == 0)

        var attributes: [SmartAttribute] = []
        if let temperatureCelsius {
            let sev: SmartHealthStatus = temperatureCelsius >= 75 ? .failing : (temperatureCelsius >= 65 ? .warning : .healthy)
            attributes.append(SmartAttribute(
                id: 1,
                name: L10n.text("Composite Temperature"),
                rawValue: UInt64(max(0, temperatureCelsius)),
                formattedValue: "\(temperatureCelsius)°C",
                severity: sev
            ))
        }
        let wearSev: SmartHealthStatus = percentageUsed >= 98 ? .failing : (percentageUsed >= 85 ? .warning : .healthy)
        attributes.append(SmartAttribute(
            id: 2,
            name: L10n.text("SSD Life Used"),
            rawValue: UInt64(percentageUsed),
            formattedValue: L10n.text("\(percentageUsed)% (\(max(0, 100 - percentageUsed))% left)"),
            severity: wearSev
        ))
        let spareSev: SmartHealthStatus = availableSpare <= availableSpareThreshold ? .failing : .healthy
        attributes.append(SmartAttribute(
            id: 3,
            name: L10n.text("Available Spare"),
            rawValue: UInt64(availableSpare),
            formattedValue: L10n.text("\(availableSpare)% (min \(availableSpareThreshold)%)"),
            severity: spareSev
        ))
        attributes.append(SmartAttribute(
            id: 4,
            name: L10n.text("Data Written"),
            rawValue: bytesWritten,
            formattedValue: MountWatchFormatters.formatBytes(bytesWritten)
        ))
        attributes.append(SmartAttribute(
            id: 5,
            name: L10n.text("Data Read"),
            rawValue: bytesRead,
            formattedValue: MountWatchFormatters.formatBytes(bytesRead)
        ))
        attributes.append(SmartAttribute(
            id: 6,
            name: L10n.text("Power-On Hours"),
            rawValue: powerOnHours,
            formattedValue: "\(powerOnHours)h"
        ))
        attributes.append(SmartAttribute(
            id: 7,
            name: L10n.text("Power Cycles"),
            rawValue: powerCycles,
            formattedValue: "\(powerCycles)"
        ))
        attributes.append(SmartAttribute(
            id: 8,
            name: L10n.text("Unsafe Shutdowns"),
            rawValue: unsafeShutdowns,
            formattedValue: "\(unsafeShutdowns)"
        ))
        attributes.append(SmartAttribute(
            id: 9,
            name: L10n.text("Media Errors"),
            rawValue: mediaErrors,
            formattedValue: "\(mediaErrors)",
            severity: mediaErrors > 0 ? .failing : .healthy
        ))

        var summaryParts: [String] = [passed ? "PASSED" : "FAILED"]
        if let temperatureCelsius {
            summaryParts.append("\(temperatureCelsius)°C")
        }
        summaryParts.append("\(max(0, 100 - percentageUsed))% life")
        summaryParts.append("\(MountWatchFormatters.formatBytes(bytesWritten)) written")
        summaryParts.append("\(powerOnHours)h")
        if mediaErrors > 0 {
            summaryParts.append("\(mediaErrors) media err")
        }

        let cleanModel = modelName?.trimmingCharacters(in: .whitespacesAndNewlines)
        return SmartHealthReport(
            wholeDiskBSDName: wholeDiskBSDName,
            passed: passed,
            temperatureCelsius: temperatureCelsius,
            powerOnHours: Int(min(powerOnHours, UInt64(Int.max))),
            reallocatedSectors: Int(min(mediaErrors, UInt64(Int.max))),
            pendingSectors: nil,
            modelName: cleanModel?.isEmpty == true ? nil : cleanModel,
            summary: summaryParts.joined(separator: " · "),
            source: .iokitNVMe,
            driveKind: .nvme,
            percentageUsed: percentageUsed,
            availableSparePercent: availableSpare,
            availableSpareThresholdPercent: availableSpareThreshold,
            dataUnitsReadBytes: bytesRead,
            dataUnitsWrittenBytes: bytesWritten,
            unsafeShutdowns: unsafeShutdowns,
            powerCycles: powerCycles,
            mediaErrors: mediaErrors,
            criticalWarningFlags: criticalWarning,
            keyAttributes: attributes
        )
    }

    public static func parseATAData(
        _ data: Data,
        thresholds: Data?,
        exceededCondition: Bool,
        wholeDiskBSDName: String,
        modelName: String? = nil
    ) -> SmartHealthReport? {
        guard data.count >= 362 else { return nil }

        var thresholdMap: [Int: Int] = [:]
        if let thresholds, thresholds.count >= 362 {
            for slot in 0..<30 {
                let offset = 2 + slot * 12
                let attrID = Int(thresholds[offset])
                guard attrID != 0 else { continue }
                thresholdMap[attrID] = Int(thresholds[offset + 1])
            }
        }

        var reallocated: Int?
        var powerOnHours: Int?
        var powerCycles: UInt64?
        var uncorrectable: Int?
        var commandTimeouts: Int?
        var temperatureCelsius: Int?
        var pending: Int?
        var offlineUncorrectable: Int?
        var crcErrors: Int?
        var percentageUsed: Int?
        var anyThresholdBreached = false
        var keyAttributes: [SmartAttribute] = []

        for slot in 0..<30 {
            let offset = 2 + slot * 12
            let attrID = Int(data[offset])
            guard attrID != 0 else { continue }

            let current = Int(data[offset + 3])
            let worst = Int(data[offset + 4])
            let thresh = thresholdMap[attrID]

            var rawValue: UInt64 = 0
            for byteIndex in 0..<6 {
                rawValue |= UInt64(data[offset + 5 + byteIndex]) << (byteIndex * 8)
            }

            if let thresh, thresh > 0, current > 0, current <= thresh {
                anyThresholdBreached = true
            }

            switch attrID {
            case 5:
                let count = Int(min(rawValue & 0xFFFF_FFFF, UInt64(Int.max)))
                reallocated = count
                keyAttributes.append(SmartAttribute(
                    id: 5,
                    name: L10n.text("Reallocated Sectors"),
                    rawValue: rawValue,
                    formattedValue: "\(count)",
                    current: current,
                    worst: worst,
                    threshold: thresh,
                    severity: count > 0 ? .warning : .healthy
                ))
            case 9:
                let hours = Int(min(rawValue & 0xFFFF_FFFF, UInt64(Int.max)))
                powerOnHours = hours
                keyAttributes.append(SmartAttribute(
                    id: 9,
                    name: L10n.text("Power-On Hours"),
                    rawValue: rawValue,
                    formattedValue: "\(hours)h",
                    current: current,
                    worst: worst,
                    threshold: thresh
                ))
            case 12:
                let cycles = rawValue & 0xFFFF_FFFF
                powerCycles = cycles
                keyAttributes.append(SmartAttribute(
                    id: 12,
                    name: L10n.text("Power Cycles"),
                    rawValue: rawValue,
                    formattedValue: "\(cycles)",
                    current: current,
                    worst: worst,
                    threshold: thresh
                ))
            case 187:
                let count = Int(min(rawValue & 0xFFFF_FFFF, UInt64(Int.max)))
                uncorrectable = max(uncorrectable ?? 0, count)
                keyAttributes.append(SmartAttribute(
                    id: 187,
                    name: L10n.text("Reported Uncorrectable"),
                    rawValue: rawValue,
                    formattedValue: "\(count)",
                    current: current,
                    worst: worst,
                    threshold: thresh,
                    severity: count > 0 ? .failing : .healthy
                ))
            case 188:
                let count = Int(min(rawValue & 0xFFFF, UInt64(Int.max)))
                commandTimeouts = count
                if count > 0 {
                    keyAttributes.append(SmartAttribute(
                        id: 188,
                        name: L10n.text("Command Timeouts"),
                        rawValue: rawValue,
                        formattedValue: "\(count)",
                        current: current,
                        worst: worst,
                        threshold: thresh,
                        severity: .warning
                    ))
                }
            case 190, 194:
                let candidateTemp = Int(rawValue & 0xFF)
                if (0...110).contains(candidateTemp) {
                    if attrID == 194 || temperatureCelsius == nil {
                        temperatureCelsius = candidateTemp
                    }
                    if attrID == 194 {
                        keyAttributes.append(SmartAttribute(
                            id: 194,
                            name: L10n.text("Temperature"),
                            rawValue: rawValue,
                            formattedValue: "\(candidateTemp)°C",
                            current: current,
                            worst: worst,
                            threshold: thresh,
                            severity: candidateTemp >= 60 ? .warning : .healthy
                        ))
                    }
                }
            case 197:
                let count = Int(min(rawValue & 0xFFFF_FFFF, UInt64(Int.max)))
                pending = count
                keyAttributes.append(SmartAttribute(
                    id: 197,
                    name: L10n.text("Current Pending Sectors"),
                    rawValue: rawValue,
                    formattedValue: "\(count)",
                    current: current,
                    worst: worst,
                    threshold: thresh,
                    severity: count > 0 ? .failing : .healthy
                ))
            case 198:
                let count = Int(min(rawValue & 0xFFFF_FFFF, UInt64(Int.max)))
                offlineUncorrectable = count
                keyAttributes.append(SmartAttribute(
                    id: 198,
                    name: L10n.text("Offline Uncorrectable"),
                    rawValue: rawValue,
                    formattedValue: "\(count)",
                    current: current,
                    worst: worst,
                    threshold: thresh,
                    severity: count > 0 ? .failing : .healthy
                ))
            case 199:
                let count = Int(min(rawValue & 0xFFFF_FFFF, UInt64(Int.max)))
                crcErrors = count
                keyAttributes.append(SmartAttribute(
                    id: 199,
                    name: L10n.text("UDMA CRC Errors"),
                    rawValue: rawValue,
                    formattedValue: "\(count)",
                    current: current,
                    worst: worst,
                    threshold: thresh,
                    severity: count >= 5 ? .warning : .healthy
                ))
            case 231, 233:
                if percentageUsed == nil, (0...100).contains(current) {
                    let used = max(0, min(100, 100 - current))
                    percentageUsed = used
                    keyAttributes.append(SmartAttribute(
                        id: attrID,
                        name: L10n.text("SSD Life Left"),
                        rawValue: rawValue,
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

        let totalUncorrectable: Int? = {
            if let uncorrectable, let offlineUncorrectable {
                return max(uncorrectable, offlineUncorrectable)
            }
            return uncorrectable ?? offlineUncorrectable
        }()

        if keyAttributes.isEmpty && temperatureCelsius == nil && powerOnHours == nil {
            return nil
        }

        let passed = !exceededCondition && !anyThresholdBreached
        var summaryParts: [String] = [passed ? "PASSED" : "FAILED"]
        if let temperatureCelsius {
            summaryParts.append("\(temperatureCelsius)°C")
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

        let cleanModel = modelName?.trimmingCharacters(in: .whitespacesAndNewlines)
        return SmartHealthReport(
            wholeDiskBSDName: wholeDiskBSDName,
            passed: passed,
            temperatureCelsius: temperatureCelsius,
            powerOnHours: powerOnHours,
            reallocatedSectors: reallocated,
            pendingSectors: pending,
            modelName: cleanModel?.isEmpty == true ? nil : cleanModel,
            summary: summaryParts.joined(separator: " · "),
            source: .iokitATA,
            driveKind: .ata,
            percentageUsed: percentageUsed,
            powerCycles: powerCycles,
            uncorrectableSectors: totalUncorrectable,
            crcErrorCount: crcErrors,
            commandTimeouts: commandTimeouts,
            keyAttributes: keyAttributes
        )
    }

    private static func readUInt128Low(_ data: Data, offset: Int) -> UInt64 {
        guard offset + 16 <= data.count else { return 0 }
        var high: UInt64 = 0
        for idx in 0..<8 {
            high |= UInt64(data[offset + 8 + idx]) << (idx * 8)
        }
        if high > 0 {
            return UInt64.max
        }
        var low: UInt64 = 0
        for idx in 0..<8 {
            low |= UInt64(data[offset + idx]) << (idx * 8)
        }
        return low
    }

    private static func multiplyDataUnits(_ units: UInt64) -> UInt64 {
        let (product, overflow) = units.multipliedReportingOverflow(by: 512_000)
        return overflow ? UInt64.max : product
    }
}

public enum IOKitSmartReader {
    public static func capability(forWholeDiskBSDName wholeDiskBSDName: String) -> IOKitSmartCapability {
        let normalized = MountWatchFormatters.extractWholeDiskBSDName(from: wholeDiskBSDName)
        guard !normalized.isEmpty else { return .none }
        let cap = normalized.withCString { mw_iokit_smart_capability($0) }
        switch cap {
        case MW_SMART_CAPABILITY_NVME:
            return .nvme
        case MW_SMART_CAPABILITY_ATA:
            return .ata
        default:
            return .none
        }
    }

    public static func readSmartHealth(forWholeDiskBSDName wholeDiskBSDName: String) -> SmartHealthReport? {
        let normalized = MountWatchFormatters.extractWholeDiskBSDName(from: wholeDiskBSDName)
        guard !normalized.isEmpty else { return nil }

        let capability = capability(forWholeDiskBSDName: normalized)
        switch capability {
        case .nvme:
            return readNVMe(bsdName: normalized)
        case .ata:
            return readATA(bsdName: normalized)
        case .none:
            return nil
        }
    }

    public static func detectInternalSystemDiskBSDName() -> String? {
        for candidate in ["disk0", "disk1"] {
            if capability(forWholeDiskBSDName: candidate) != .none {
                return candidate
            }
        }
        return nil
    }

    public static func isRotational(forWholeDiskBSDName wholeDiskBSDName: String) -> Bool {
        let normalized = MountWatchFormatters.extractWholeDiskBSDName(from: wholeDiskBSDName)
        guard !normalized.isEmpty,
              let matching = IOBSDNameMatching(kIOMainPortDefault, 0, normalized) else {
            return false
        }
        let mediaService = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard mediaService != IO_OBJECT_NULL else {
            return false
        }

        var current: io_object_t = mediaService
        for _ in 0..<16 {
            if let characteristics = IORegistryEntryCreateCFProperty(
                current,
                "Device Characteristics" as CFString,
                kCFAllocatorDefault,
                0
            )?.takeRetainedValue() as? [String: Any],
               (characteristics["Medium Type"] as? String) == "Rotational" {
                IOObjectRelease(current)
                return true
            }

            var parent: io_registry_entry_t = IO_OBJECT_NULL
            let status = IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent)
            IOObjectRelease(current)
            guard status == KERN_SUCCESS, parent != IO_OBJECT_NULL else {
                return false
            }
            current = parent
        }
        IOObjectRelease(current)
        return false
    }

    private static func readNVMe(bsdName: String) -> SmartHealthReport? {
        var rawBuffer = [UInt8](repeating: 0, count: 512)
        var modelBuffer = [CChar](repeating: 0, count: 128)
        let status = bsdName.withCString { cName in
            rawBuffer.withUnsafeMutableBufferPointer { rawPtr in
                modelBuffer.withUnsafeMutableBufferPointer { modelPtr in
                    mw_iokit_read_nvme_smart(
                        cName,
                        rawPtr.baseAddress,
                        modelPtr.baseAddress,
                        modelPtr.count
                    )
                }
            }
        }
        guard status == 0 else { return nil }
        let model = decodeCString(modelBuffer)
        return IOKitSmartParser.parseNVMeData(
            Data(rawBuffer),
            wholeDiskBSDName: bsdName,
            modelName: model
        )
    }

    private static func readATA(bsdName: String) -> SmartHealthReport? {
        var rawBuffer = [UInt8](repeating: 0, count: 512)
        var thresholdsBuffer = [UInt8](repeating: 0, count: 512)
        var hasThresholds = false
        var exceededThreshold = false
        var modelBuffer = [CChar](repeating: 0, count: 128)

        let status = bsdName.withCString { cName in
            rawBuffer.withUnsafeMutableBufferPointer { rawPtr in
                thresholdsBuffer.withUnsafeMutableBufferPointer { threshPtr in
                    modelBuffer.withUnsafeMutableBufferPointer { modelPtr in
                        mw_iokit_read_ata_smart(
                            cName,
                            rawPtr.baseAddress,
                            threshPtr.baseAddress,
                            &hasThresholds,
                            &exceededThreshold,
                            modelPtr.baseAddress,
                            modelPtr.count
                        )
                    }
                }
            }
        }
        guard status == 0 else { return nil }
        let model = decodeCString(modelBuffer)
        return IOKitSmartParser.parseATAData(
            Data(rawBuffer),
            thresholds: hasThresholds ? Data(thresholdsBuffer) : nil,
            exceededCondition: exceededThreshold,
            wholeDiskBSDName: bsdName,
            modelName: model
        )
    }

    private static func decodeCString(_ buffer: [CChar]) -> String? {
        let trimmed = buffer.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }
        guard !trimmed.isEmpty, let str = String(bytes: trimmed, encoding: .utf8) else {
            return nil
        }
        let cleaned = str.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }
}
