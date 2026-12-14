import Foundation

public enum USBVendorCatalog: Sendable {
    private static let knownVendors: [Int: String] = [
        0x3679: "GsCooLink",
        0x1A40: "Terminus",
        0x0BDA: "Realtek",
        0x2109: "VIA Labs",
        0x05E3: "Genesys Logic",
        0x174C: "ASMedia",
        0x0451: "Texas Instruments",
        0x0424: "Microchip",
        0x291A: "Anker",
        0x2188: "CalDigit",
        0x05AC: "Apple",
        0x0B95: "ASIX",
        0x04B4: "Cypress / Infineon",
        0x1D6B: "Linux Foundation",
        0x0781: "SanDisk",
        0x059F: "LaCie",
        0x0BC2: "Seagate",
        0x1058: "Western Digital",
        0x04E8: "Samsung",
    ]

    public static func vendorName(for vendorID: Int) -> String? {
        knownVendors[vendorID]
    }
}

public struct USBHubSnapshot: Sendable, Equatable {
    public let id: String
    public let hardwareKey: String?
    public let displayName: String
    public let macPortLabel: String?
    public let usbCPortNumber: Int?
    public let powerMode: USBHubPowerMode
    public let portCurrentLimitMilliAmps: Int?
    public let displayPortCapable: Bool
    public let displayPortActive: Bool
    public let plugEventCount: Int?
    public let controllerOvercurrentCount: Int
    public let rootNodes: [USBHubDeviceNode]
    public let hasActiveFsckOnHub: Bool

    public init(
        id: String,
        hardwareKey: String? = nil,
        displayName: String,
        macPortLabel: String? = nil,
        usbCPortNumber: Int? = nil,
        powerMode: USBHubPowerMode,
        portCurrentLimitMilliAmps: Int? = nil,
        displayPortCapable: Bool = false,
        displayPortActive: Bool = false,
        plugEventCount: Int? = nil,
        controllerOvercurrentCount: Int = 0,
        rootNodes: [USBHubDeviceNode],
        hasActiveFsckOnHub: Bool = false
    ) {
        self.id = id
        self.hardwareKey = hardwareKey
        self.displayName = displayName
        self.macPortLabel = macPortLabel
        self.usbCPortNumber = usbCPortNumber
        self.powerMode = powerMode
        self.portCurrentLimitMilliAmps = portCurrentLimitMilliAmps
        self.displayPortCapable = displayPortCapable
        self.displayPortActive = displayPortActive
        self.plugEventCount = plugEventCount
        self.controllerOvercurrentCount = controllerOvercurrentCount
        self.rootNodes = rootNodes
        self.hasActiveFsckOnHub = hasActiveFsckOnHub
    }
}

public enum HubHealthEvaluator: Sendable {
    private struct WalkAccumulator {
        var totalAllocatedMilliAmps = 0
        var portFaultsSum = USBPortFaultStats.zero
        var maxHubDepth = 0
        var attachedDisks: [String] = []
        var seenDisks: Set<String> = []
        var usb2HubStorageDrives: [(driveName: String, hubName: String)] = []
        var hasSuperSpeedPortOnSameHub = false
        var portLimitStrainedDrives: [(driveName: String, alloc: Int, limit: Int)] = []
    }

    public static func evaluate(_ snapshot: USBHubSnapshot) -> USBHubReport {
        var acc = WalkAccumulator()
        for node in snapshot.rootNodes {
            walk(node, hubDepth: 0, usb2HubAncestorName: nil, acc: &acc)
        }

        let mergedOvercurrent = max(acc.portFaultsSum.overcurrentCount, snapshot.controllerOvercurrentCount)
        let totalFaults = USBPortFaultStats(
            overcurrentCount: mergedOvercurrent,
            enumerationFailureCount: acc.portFaultsSum.enumerationFailureCount,
            addressFailureCount: acc.portFaultsSum.addressFailureCount,
            eof2ViolationCount: acc.portFaultsSum.eof2ViolationCount,
            linkErrorCount: acc.portFaultsSum.linkErrorCount,
            connectCount: acc.portFaultsSum.connectCount
        )

        var findings: [USBHubFinding] = []
        let hubContext = snapshot.macPortLabel ?? snapshot.displayName

        if totalFaults.overcurrentCount > 0 {
            findings.append(
                USBHubFinding(
                    code: "overcurrent",
                    severity: .critical,
                    title: "USB Overcurrent Detected (\(totalFaults.overcurrentCount))",
                    detail: "Power draw exceeded the port limit on \(hubContext). Unplug one drive or supply external USB-C PD power to prevent disconnects."
                )
            )
        }

        let severeFaultCount = totalFaults.linkErrorCount + totalFaults.enumerationFailureCount + totalFaults.addressFailureCount
        if severeFaultCount > 0 || totalFaults.eof2ViolationCount > 0 {
            findings.append(
                USBHubFinding(
                    code: "bus_faults",
                    severity: severeFaultCount > 0 ? .critical : .caution,
                    title: "USB Bus Faults Recorded",
                    detail: "\(totalFaults.compactSummary) on \(hubContext). If drives disconnect or stall, try a shorter USB-C cable or plug directly into your Mac."
                )
            )
        }

        if snapshot.hasActiveFsckOnHub && acc.attachedDisks.count >= 2 {
            findings.append(
                USBHubFinding(
                    code: "active_fsck_shared_hub",
                    severity: .caution,
                    title: "Active Repair Shares This Hub",
                    detail: "Do not unplug this hub while a filesystem check is running — \(acc.attachedDisks.count) drives share \(hubContext)."
                )
            )
        }

        if acc.maxHubDepth >= 2 {
            findings.append(
                USBHubFinding(
                    code: "daisy_chained",
                    severity: .caution,
                    title: "Daisy-Chained Hubs (\(acc.maxHubDepth) Hops)",
                    detail: "A storage drive is behind \(acc.maxHubDepth) chained USB hubs, increasing voltage drop and mid-repair disconnect risk."
                )
            )
        }

        if snapshot.powerMode.isBusPowered && acc.attachedDisks.count >= 2 {
            let pdAdvice = snapshot.powerMode == .busPoweredNoPD
                ? " Plug a charger into the hub's USB-C PD port or move one drive directly to your Mac."
                : " Consider moving one drive directly to your Mac."
            findings.append(
                USBHubFinding(
                    code: "bus_powered_multi_drive",
                    severity: .caution,
                    title: "Bus-Powered Multi-Drive Load",
                    detail: "\(acc.attachedDisks.count) storage drives share bus-powered \(hubContext) (\(acc.totalAllocatedMilliAmps) mA allocated).\(pdAdvice)"
                )
            )
        }

        let highTotalDraw: Bool = {
            guard snapshot.powerMode.isBusPowered,
                  let limit = snapshot.portCurrentLimitMilliAmps,
                  limit > 0 else { return false }
            return Double(acc.totalAllocatedMilliAmps) / Double(limit) >= 0.75
        }()

        if highTotalDraw || !acc.portLimitStrainedDrives.isEmpty {
            let detail: String
            if let strained = acc.portLimitStrainedDrives.first {
                detail = "\(strained.driveName) is allocated \(strained.alloc) / \(strained.limit) mA on a hub port, leaving minimal headroom."
            } else if let limit = snapshot.portCurrentLimitMilliAmps {
                detail = "Total bus allocation is \(acc.totalAllocatedMilliAmps) / \(limit) mA on \(hubContext)."
            } else {
                detail = "High bus power allocation (\(acc.totalAllocatedMilliAmps) mA) on \(hubContext)."
            }
            findings.append(
                USBHubFinding(
                    code: "power_budget_high",
                    severity: .caution,
                    title: "Near Port Power Limit",
                    detail: detail
                )
            )
        }

        if let firstUSB2Drive = acc.usb2HubStorageDrives.first {
            let driveList = acc.usb2HubStorageDrives.map(\.driveName).joined(separator: ", ")
            let ssHint = acc.hasSuperSpeedPortOnSameHub
                ? " This same physical hub also provides a 5+ Gbps USB 3 port — move high-speed drives there or directly to your Mac for faster scans."
                : " Connect directly to a Mac USB-C/USB 3 port for full speed."
            findings.append(
                USBHubFinding(
                    code: "usb2_hub_bottleneck",
                    severity: .caution,
                    title: "USB 2.0 Hub Bottleneck (480 Mbps)",
                    detail: "\(driveList) \(acc.usb2HubStorageDrives.count == 1 ? "is" : "are") running behind \(firstUSB2Drive.hubName) at 480 Mbps.\(ssHint)"
                )
            )
        }

        if snapshot.displayPortActive {
            findings.append(
                USBHubFinding(
                    code: "dp_alt_mode_active",
                    severity: .ok,
                    title: "DisplayPort Alt-Mode Active",
                    detail: "External video output on \(hubContext) is sharing USB-C cable bandwidth and power."
                )
            )
        }

        let overallSeverity = findings.map(\.severity).max() ?? .ok

        return USBHubReport(
            id: snapshot.id,
            hardwareKey: snapshot.hardwareKey,
            displayName: snapshot.displayName,
            macPortLabel: snapshot.macPortLabel,
            usbCPortNumber: snapshot.usbCPortNumber,
            powerMode: snapshot.powerMode,
            totalAllocatedMilliAmps: acc.totalAllocatedMilliAmps,
            portCurrentLimitMilliAmps: snapshot.portCurrentLimitMilliAmps,
            maxHubDepth: acc.maxHubDepth,
            displayPortCapable: snapshot.displayPortCapable,
            displayPortActive: snapshot.displayPortActive,
            plugEventCount: snapshot.plugEventCount,
            totalFaults: totalFaults,
            attachedWholeDiskBSDNames: acc.attachedDisks,
            hasActiveFsckOnHub: snapshot.hasActiveFsckOnHub,
            rootNodes: snapshot.rootNodes,
            findings: findings,
            overallSeverity: overallSeverity
        )
    }

    private static func walk(
        _ node: USBHubDeviceNode,
        hubDepth: Int,
        usb2HubAncestorName: String?,
        acc: inout WalkAccumulator
    ) {
        acc.totalAllocatedMilliAmps += max(0, node.allocatedMilliAmps ?? 0)
        acc.portFaultsSum = acc.portFaultsSum + node.portFaults

        if let speed = node.speedLabel,
           !node.isDegradedUSB2,
           speed.contains("Gbps") {
            acc.hasSuperSpeedPortOnSameHub = true
        }

        if node.isStorageDrive {
            acc.maxHubDepth = max(acc.maxHubDepth, hubDepth)
            if let bsd = node.wholeDiskBSDName, acc.seenDisks.insert(bsd).inserted {
                acc.attachedDisks.append(bsd)
            }
            let driveLabel = node.volumeDisplayName ?? node.name
            if let usb2HubAncestorName, !node.isNativeUSB2Only {
                acc.usb2HubStorageDrives.append((driveLabel, usb2HubAncestorName))
            }
            if let alloc = node.allocatedMilliAmps,
               let limit = node.portLimitMilliAmps,
               limit > 0,
               limit <= 500,
               Double(alloc) / Double(limit) >= 0.85 {
                acc.portLimitStrainedDrives.append((driveLabel, alloc, limit))
            }
        }

        let nextDepth = node.isHub ? hubDepth + 1 : hubDepth
        let nextUSB2HubName = (node.isHub && node.isDegradedUSB2) ? node.name : usb2HubAncestorName
        for child in node.children {
            walk(child, hubDepth: nextDepth, usb2HubAncestorName: nextUSB2HubName, acc: &acc)
        }
    }
}
