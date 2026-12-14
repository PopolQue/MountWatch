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
            return fallbackLink(wholeDiskBSDName: normalized, protocolHint: protocolHint)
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
