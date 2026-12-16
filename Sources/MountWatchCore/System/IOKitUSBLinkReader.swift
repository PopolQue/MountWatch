import Foundation
import IOKit

public enum USBLinkParser {
    public static func parseXHCISpeed(_ code: Int) -> (label: String, isDegradedUSB2: Bool)? {
        switch code {
        case 1:
            return ("12 Mbps", true)
        case 2:
            return ("1.5 Mbps", true)
        case 3:
            return ("480 Mbps", true)
        case 4:
            return ("5 Gbps", false)
        case 5:
            return ("10 Gbps", false)
        case 6:
            return ("20 Gbps", false)
        default:
            return nil
        }
    }

    public static func parseLegacySpeed(_ code: Int) -> (label: String, isDegradedUSB2: Bool)? {
        switch code {
        case 0:
            return ("1.5 Mbps", true)
        case 1:
            return ("12 Mbps", true)
        case 2:
            return ("480 Mbps", true)
        case 3:
            return ("5 Gbps", false)
        case 4:
            return ("10 Gbps", false)
        case 5:
            return ("20 Gbps", false)
        default:
            return nil
        }
    }

    private static let usb3ProductMarkers = [
        "3.0", "3.1", "3.2", "usb3", "usb 3", "gen1", "gen2", "gen 1", "gen 2", "usb4", "superspeed"
    ]

    public static func detectUSB3Capability(
        bcdUSB: Int?,
        negotiatedIsSuperSpeed: Bool,
        usbDeviceSignature: Data?,
        productName: String?,
        hasUASInterface: Bool = false,
        knownUSB3Keys: Set<String> = [],
        candidateKeys: [String] = []
    ) -> Bool {
        if negotiatedIsSuperSpeed {
            return true
        }
        if let bcdUSB, bcdUSB >= 0x0300 {
            return true
        }
        if candidateKeys.contains(where: { !$0.isEmpty && knownUSB3Keys.contains($0) }) {
            return true
        }
        if let bcdUSB, bcdUSB >= 0x0210 {
            if hasUASInterface {
                return true
            }
            if let sig = usbDeviceSignature, containsUASMassStorageSignature(sig) {
                return true
            }
            if let productName {
                let lower = productName.lowercased()
                if usb3ProductMarkers.contains(where: { lower.contains($0) }) {
                    return true
                }
            }
        }
        return false
    }

    private static func containsUASMassStorageSignature(_ data: Data) -> Bool {
        let bytes = [UInt8](data)
        guard bytes.count >= 3 else { return false }
        for i in 0...(bytes.count - 3) {
            // bInterfaceClass = 0x08 (Mass Storage), bInterfaceSubClass = 0x06 (SCSI), bInterfaceProtocol = 0x62 (98 = UAS)
            if bytes[i] == 0x08 && bytes[i + 1] == 0x06 && bytes[i + 2] == 0x62 {
                return true
            }
        }
        return false
    }
}

public enum PCIeThunderboltLinkParser: Sendable {
    public static func parsePCIeLink(
        speedCode: Int?,
        width: Int?,
        maxSpeedCode: Int?,
        maxWidth: Int?,
        isTunneled: Bool
    ) -> (speedLabel: String, pcieLabel: String, isDegraded: Bool)? {
        guard let speedCode, speedCode >= 1 else { return nil }
        let lanes = max(1, width ?? 1)
        let perLaneGbps: Double
        switch speedCode {
        case 1:
            perLaneGbps = 2.0
        case 2:
            perLaneGbps = 4.0
        case 3:
            perLaneGbps = 8.0
        case 4:
            perLaneGbps = 16.0
        case 5:
            perLaneGbps = 32.0
        default:
            perLaneGbps = Double(speedCode) * 8.0
        }

        let pcieLabel = "PCIe Gen\(speedCode) ×\(lanes)"
        let rawTotalGbps = perLaneGbps * Double(lanes)
        let speedLabel: String
        if isTunneled && speedCode == 3 && lanes == 4 {
            speedLabel = "40 Gbps"
        } else if rawTotalGbps >= 1.0 && abs(rawTotalGbps.rounded() - rawTotalGbps) < 0.01 {
            speedLabel = "\(Int(rawTotalGbps.rounded())) Gbps"
        } else {
            speedLabel = String(format: "%.1f Gbps", rawTotalGbps)
        }

        let widthDegraded = (maxWidth != nil && lanes < (maxWidth ?? lanes))
        let speedDegraded = (maxSpeedCode != nil && speedCode < (maxSpeedCode ?? speedCode))
        return (speedLabel, pcieLabel, widthDegraded || speedDegraded)
    }

    public static func parseThunderboltSpeed(
        currentSpeedGbps: Int?,
        lanes: Int?,
        maxSpeedGbps: Int?
    ) -> (label: String, isDegraded: Bool)? {
        guard let currentSpeedGbps, currentSpeedGbps > 0 else { return nil }
        let laneCount = max(1, lanes ?? 1)
        let multiplied = currentSpeedGbps * laneCount
        let totalGbps: Int
        if let maxSpeedGbps, maxSpeedGbps > 0 {
            totalGbps = multiplied <= maxSpeedGbps ? multiplied : currentSpeedGbps
        } else {
            totalGbps = currentSpeedGbps <= 20 ? multiplied : currentSpeedGbps
        }
        let isDegraded = maxSpeedGbps.map { totalGbps < $0 } ?? false
        return ("\(totalGbps) Gbps", isDegraded)
    }
}

public protocol USBLinkReading: Sendable {
    func readLinkInfo(forWholeDiskBSDName wholeDiskBSDName: String, protocolHint: String?) -> DiskLinkInfo?
}

public final class IOKitUSBLinkReader: USBLinkReading {
    public init() {}

    public func readLinkInfo(
        forWholeDiskBSDName wholeDiskBSDName: String,
        protocolHint: String? = nil
    ) -> DiskLinkInfo? {
        let normalized = MountWatchFormatters.extractWholeDiskBSDName(from: wholeDiskBSDName)
        guard let matching = IOBSDNameMatching(kIOMainPortDefault, 0, normalized) else {
            return fallbackLink(wholeDiskBSDName: normalized, protocolHint: protocolHint)
        }

        let mediaService = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard mediaService != IO_OBJECT_NULL else {
            return fallbackLink(wholeDiskBSDName: normalized, protocolHint: protocolHint)
        }

        guard let usbDevice = findUSBHostDeviceParent(startingAt: mediaService) else {
            return readNonUSBLinkInfo(forWholeDiskBSDName: normalized, protocolHint: protocolHint)
                ?? fallbackLink(wholeDiskBSDName: normalized, protocolHint: protocolHint)
        }
        defer { IOObjectRelease(usbDevice) }

        let xhciSpeed = readIntProperty("USBSpeed", from: usbDevice)
        let legacySpeed = readIntProperty("Device Speed", from: usbDevice)
        let bcdUSB = readIntProperty("bcdUSB", from: usbDevice)
        let speedTuple = xhciSpeed.flatMap(USBLinkParser.parseXHCISpeed)
            ?? legacySpeed.flatMap(USBLinkParser.parseLegacySpeed)
        let signature = IORegistryEntryCreateCFProperty(
            usbDevice,
            "UsbDeviceSignature" as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() as? Data
        let productName = IORegistryEntryCreateCFProperty(
            usbDevice,
            "USB Product Name" as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() as? String
        let negotiatedIsSS = speedTuple.map { !$0.isDegradedUSB2 } ?? false
        let isUSB3Capable = USBLinkParser.detectUSB3Capability(
            bcdUSB: bcdUSB,
            negotiatedIsSuperSpeed: negotiatedIsSS,
            usbDeviceSignature: signature,
            productName: productName
        )
        let isDegradedUSB2 = (speedTuple?.isDegradedUSB2 ?? false) && isUSB3Capable

        let isUSB4Tunnel = readBoolProperty("UsbTunnel", from: usbDevice)
        var busCurrent = readIntProperty("kUSBWakePowerSupply", from: usbDevice)
            ?? readIntProperty("AAPL,current-available", from: usbDevice)
        var macPortLabel: String?
        var portCurrentLimit: Int?

        var parentPort: io_registry_entry_t = IO_OBJECT_NULL
        if IORegistryEntryGetParentEntry(usbDevice, kIOServicePlane, &parentPort) == KERN_SUCCESS,
           parentPort != IO_OBJECT_NULL {
            defer { IOObjectRelease(parentPort) }
            if busCurrent == nil {
                busCurrent = readIntProperty("kUSBBusCurrentAllocation", from: parentPort)
                    ?? readIntProperty("AAPL,current-available", from: parentPort)
            }
            portCurrentLimit = readIntProperty("kUSBWakePortCurrentLimit", from: parentPort)
            if let portNum = readUSBCPortNumber(from: parentPort) {
                macPortLabel = "Port-USB-C@\(portNum)"
            }
        }

        return DiskLinkInfo(
            wholeDiskBSDName: normalized,
            protocolName: protocolHint ?? "USB",
            usbSpeedLabel: speedTuple?.label,
            isDegradedUSB2: isDegradedUSB2,
            isUSB4Tunnel: isUSB4Tunnel,
            busCurrentMilliAmps: busCurrent,
            macPortLabel: macPortLabel,
            portCurrentLimitMilliAmps: portCurrentLimit
        )
    }

    private func readNonUSBLinkInfo(wholeDiskBSDName: String, protocolHint: String?) -> DiskLinkInfo? {
        readNonUSBLinkInfo(forWholeDiskBSDName: wholeDiskBSDName, protocolHint: protocolHint)
    }

    private func readNonUSBLinkInfo(forWholeDiskBSDName wholeDiskBSDName: String, protocolHint: String?) -> DiskLinkInfo? {
        guard let matching = IOBSDNameMatching(kIOMainPortDefault, 0, wholeDiskBSDName) else {
            return nil
        }
        let mediaService = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard mediaService != IO_OBJECT_NULL else {
            return nil
        }

        var current = mediaService
        var pcieEntry: io_object_t = IO_OBJECT_NULL
        var thunderboltEntry: io_object_t = IO_OBJECT_NULL
        var macPortLabel: String?

        defer {
            if current != IO_OBJECT_NULL { IOObjectRelease(current) }
            if pcieEntry != IO_OBJECT_NULL { IOObjectRelease(pcieEntry) }
            if thunderboltEntry != IO_OBJECT_NULL { IOObjectRelease(thunderboltEntry) }
        }

        for _ in 0..<24 {
            if pcieEntry == IO_OBJECT_NULL, IOObjectConformsTo(current, "IOPCIDevice") != 0 {
                IOObjectRetain(current)
                pcieEntry = current
            }
            if thunderboltEntry == IO_OBJECT_NULL,
               (IOObjectConformsTo(current, "IOThunderboltPort") != 0 || IOObjectConformsTo(current, "IOThunderboltSwitch") != 0) {
                IOObjectRetain(current)
                thunderboltEntry = current
            }
            if macPortLabel == nil, let portNum = readUSBCPortNumber(from: current) {
                macPortLabel = "Port-USB-C@\(portNum)"
            }

            var parent: io_registry_entry_t = IO_OBJECT_NULL
            let result = IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent)
            IOObjectRelease(current)
            current = parent
            guard result == KERN_SUCCESS, current != IO_OBJECT_NULL else {
                current = IO_OBJECT_NULL
                break
            }
        }

        var isThunderbolt = thunderboltEntry != IO_OBJECT_NULL
            || ((protocolHint ?? "").localizedCaseInsensitiveContains("thunderbolt"))
        var isUSB4Tunnel = false
        var speedLabel: String?
        var pcieLinkLabel: String?
        var isDegraded = false

        if pcieEntry != IO_OBJECT_NULL {
            let speedCode = readIntProperty("link-speed", from: pcieEntry)
                ?? readIntProperty("pcie-link-speed", from: pcieEntry)
            let width = readIntProperty("link-width", from: pcieEntry)
                ?? readIntProperty("pcie-link-width", from: pcieEntry)
            let maxSpeed = readIntProperty("maximum-link-speed", from: pcieEntry)
            let maxWidth = readIntProperty("maximum-link-width", from: pcieEntry)
            let tunneled = readBoolProperty("IOPCITunnelled", from: pcieEntry)
            if tunneled {
                isUSB4Tunnel = true
                isThunderbolt = true
            }
            if let parsed = PCIeThunderboltLinkParser.parsePCIeLink(
                speedCode: speedCode,
                width: width,
                maxSpeedCode: maxSpeed,
                maxWidth: maxWidth,
                isTunneled: tunneled
            ) {
                speedLabel = parsed.speedLabel
                pcieLinkLabel = parsed.pcieLabel
                isDegraded = parsed.isDegraded
            }
        }

        if thunderboltEntry != IO_OBJECT_NULL {
            let tbSpeed = readIntProperty("Current Link Speed", from: thunderboltEntry)
            let tbWidth = readIntProperty("Current Link Width", from: thunderboltEntry)
            let tbMax = readIntProperty("Max Link Speed", from: thunderboltEntry)
            if let parsedTB = PCIeThunderboltLinkParser.parseThunderboltSpeed(
                currentSpeedGbps: tbSpeed,
                lanes: tbWidth,
                maxSpeedGbps: tbMax
            ) {
                speedLabel = parsedTB.label
                isDegraded = isDegraded || parsedTB.isDegraded
            }
        }

        guard isThunderbolt || pcieLinkLabel != nil || speedLabel != nil else {
            return nil
        }

        return DiskLinkInfo(
            wholeDiskBSDName: wholeDiskBSDName,
            protocolName: protocolHint ?? (isThunderbolt ? "Thunderbolt" : "PCIe"),
            usbSpeedLabel: speedLabel,
            isDegradedUSB2: isDegraded,
            isUSB4Tunnel: isUSB4Tunnel,
            busCurrentMilliAmps: nil,
            macPortLabel: macPortLabel,
            pcieLinkLabel: pcieLinkLabel,
            isThunderbolt: isThunderbolt
        )
    }

    private func fallbackLink(wholeDiskBSDName: String, protocolHint: String?) -> DiskLinkInfo? {
        guard let protocolHint, !protocolHint.isEmpty else { return nil }
        return DiskLinkInfo(
            wholeDiskBSDName: wholeDiskBSDName,
            protocolName: protocolHint,
            usbSpeedLabel: nil,
            isDegradedUSB2: false,
            isUSB4Tunnel: false,
            busCurrentMilliAmps: nil
        )
    }

    private func findUSBHostDeviceParent(startingAt mediaService: io_object_t) -> io_object_t? {
        var current = mediaService

        for _ in 0..<16 {
            if IOObjectConformsTo(current, "IOUSBHostDevice") != 0 {
                return current
            }

            var parent: io_registry_entry_t = IO_OBJECT_NULL
            let result = IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent)
            IOObjectRelease(current)

            guard result == KERN_SUCCESS, parent != IO_OBJECT_NULL else {
                return nil
            }
            current = parent
        }

        IOObjectRelease(current)
        return nil
    }

    private func readIntProperty(_ key: String, from entry: io_registry_entry_t) -> Int? {
        guard let value = IORegistryEntryCreateCFProperty(
            entry,
            key as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() else {
            return nil
        }
        return (value as? NSNumber)?.intValue
    }

    private func readUSBCPortNumber(from entry: io_registry_entry_t) -> Int? {
        if let intVal = readIntProperty("UsbCPortNumber", from: entry) {
            return intVal
        }
        guard let data = IORegistryEntryCreateCFProperty(
            entry,
            "usb-c-port-number" as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() as? Data,
        data.count >= 4 else {
            return nil
        }
        let val = data.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self).littleEndian }
        return Int(val)
    }

    private func readBoolProperty(_ key: String, from entry: io_registry_entry_t) -> Bool {
        guard let value = IORegistryEntryCreateCFProperty(
            entry,
            key as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() else {
            return false
        }
        return (value as? NSNumber)?.boolValue ?? false
    }
}
