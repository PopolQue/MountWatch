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
    public let earlierFaults: USBPortFaultStats
    public let superSpeedPortIndices: [Int]
    public let idleSuperSpeedPortCount: Int
    public let superSpeedRootSpeedLabel: String?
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
        earlierFaults: USBPortFaultStats = .zero,
        superSpeedPortIndices: [Int] = [],
        idleSuperSpeedPortCount: Int = 0,
        superSpeedRootSpeedLabel: String? = nil,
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
        self.earlierFaults = earlierFaults
        self.superSpeedPortIndices = superSpeedPortIndices
        self.idleSuperSpeedPortCount = idleSuperSpeedPortCount
        self.superSpeedRootSpeedLabel = superSpeedRootSpeedLabel
        self.rootNodes = rootNodes
        self.hasActiveFsckOnHub = hasActiveFsckOnHub
    }
}

public enum HubHealthEvaluator: Sendable {
    private struct ThrottledUSB3Drive {
        let name: String
        let portNumber: Int?
        let inSuperSpeedSlot: Bool
        let hubName: String?
    }

    private struct CompanionUSB2Occupant {
        let name: String
        let portNumber: Int
        let isStorageDrive: Bool
    }

    private struct WalkAccumulator {
        var totalAllocatedMilliAmps = 0
        var portFaultsSum = USBPortFaultStats.zero
        var maxHubDepth = 0
        var attachedDisks: [String] = []
        var seenDisks: Set<String> = []
        var rotationalDriveCount = 0
        var highDrawDriveCount = 0
        var throttledUSB3Drives: [ThrottledUSB3Drive] = []
        var hasSuperSpeedPortOnSameHub = false
        var activeSuperSpeedPortNumbers: Set<Int> = []
        var companionUSB2Occupants: [CompanionUSB2Occupant] = []
        var allOccupiedUSB2HubPortNumbers: Set<Int> = []
        var portLimitStrainedDrives: [(driveName: String, alloc: Int, limit: Int)] = []
    }

    public static func evaluate(_ snapshot: USBHubSnapshot) -> USBHubReport {
        let report = evaluateInCurrentLanguage(snapshot)
        guard L10n.languageCode != "en" else { return report }
        return report.withEnglishFindings(L10n.inEnglish { evaluateInCurrentLanguage(snapshot).findings })
    }

    private static func evaluateInCurrentLanguage(_ snapshot: USBHubSnapshot) -> USBHubReport {
        let superSpeedPortSet = Set(snapshot.superSpeedPortIndices)
        let annotatedRoots = snapshot.rootNodes.map {
            annotateSuperSpeedSlots($0, underUSB2Hub: false, superSpeedPortSet: superSpeedPortSet)
        }

        var acc = WalkAccumulator()
        if !superSpeedPortSet.isEmpty || snapshot.idleSuperSpeedPortCount > 0 {
            acc.hasSuperSpeedPortOnSameHub = true
        }
        for node in annotatedRoots {
            walk(
                node,
                hubDepth: 0,
                usb2HubAncestorName: nil,
                superSpeedPortSet: superSpeedPortSet,
                acc: &acc
            )
        }

        let totalFaults = acc.portFaultsSum.withOvercurrentCount(
            max(acc.portFaultsSum.overcurrentCount, snapshot.controllerOvercurrentCount)
        )

        var findings: [USBHubFinding] = []
        let hubContext = snapshot.macPortLabel ?? snapshot.displayName

        if totalFaults.overcurrentCount > 0 {
            findings.append(
                USBHubFinding(
                    code: "overcurrent",
                    severity: .critical,
                    title: L10n.text("USB Overcurrent Detected (\(totalFaults.overcurrentCount))"),
                    detail: L10n.text("Power draw exceeded the port limit on \(hubContext). Unplug one drive or supply external USB-C PD power to prevent disconnects.")
                )
            )
        }

        let severeFaultCount = totalFaults.linkErrorCount + totalFaults.enumerationFailureCount + totalFaults.addressFailureCount
        if severeFaultCount > 0 || totalFaults.eof2ViolationCount > 0 {
            findings.append(
                USBHubFinding(
                    code: "bus_faults",
                    severity: severeFaultCount > 0 ? .critical : .caution,
                    title: L10n.text("USB Bus Faults Recorded"),
                    detail: L10n.text("\(totalFaults.withOvercurrentCount(0).compactSummary) on \(hubContext). If drives disconnect or stall, try a shorter USB-C cable or plug directly into your Mac.")
                )
            )
        }

        if snapshot.hasActiveFsckOnHub && acc.attachedDisks.count >= 2 {
            findings.append(
                USBHubFinding(
                    code: "active_fsck_shared_hub",
                    severity: .caution,
                    title: L10n.text("Active Repair Shares This Hub"),
                    detail: L10n.text("Do not unplug this hub while a filesystem check is running — \(acc.attachedDisks.count) drives share \(hubContext).")
                )
            )
        }

        if acc.maxHubDepth >= 2 {
            findings.append(
                USBHubFinding(
                    code: "daisy_chained",
                    severity: .caution,
                    title: L10n.text("Daisy-Chained Hubs (\(acc.maxHubDepth) Hops)"),
                    detail: L10n.text("A storage drive is behind \(acc.maxHubDepth) chained USB hubs, increasing voltage drop and mid-repair disconnect risk.")
                )
            )
        }

        let busPowerUtilization: Double? = {
            guard snapshot.powerMode.isBusPowered,
                  let limit = snapshot.portCurrentLimitMilliAmps,
                  limit > 0 else { return nil }
            return Double(acc.totalAllocatedMilliAmps) / Double(limit)
        }()
        let pdAdvice = snapshot.powerMode == .busPoweredNoPD
            ? L10n.text(" Plug a charger into the hub's USB-C PD port or move one drive directly to your Mac.")
            : L10n.text(" Consider moving one drive directly to your Mac.")

        if let util = busPowerUtilization,
           util >= 0.90,
           let limit = snapshot.portCurrentLimitMilliAmps {
            let pct = Int((util * 100).rounded())
            findings.append(
                USBHubFinding(
                    code: "power_overload",
                    severity: .critical,
                    title: L10n.text("Bus Power Overload (\(pct)%)"),
                    detail: L10n.text("Total bus allocation is \(acc.totalAllocatedMilliAmps) / \(limit) mA on \(hubContext), leaving almost no headroom against disconnects.\(pdAdvice)")
                )
            )
        } else if (busPowerUtilization ?? 0) >= 0.70 || !acc.portLimitStrainedDrives.isEmpty {
            let title: String
            let detail: String
            if let util = busPowerUtilization,
               util >= 0.70,
               let limit = snapshot.portCurrentLimitMilliAmps {
                let pct = Int((util * 100).rounded())
                title = L10n.text("High Bus Power Load (\(pct)%)")
                detail = L10n.text("Total bus allocation is \(acc.totalAllocatedMilliAmps) / \(limit) mA on \(hubContext).\(pdAdvice)")
            } else if let strained = acc.portLimitStrainedDrives.first {
                title = L10n.text("Near Port Power Limit")
                detail = L10n.text("\(strained.driveName) is allocated \(strained.alloc) / \(strained.limit) mA on a hub port, leaving minimal headroom.")
            } else {
                title = L10n.text("Near Port Power Limit")
                detail = L10n.text("High bus power allocation (\(acc.totalAllocatedMilliAmps) mA) on \(hubContext).")
            }
            findings.append(
                USBHubFinding(
                    code: "power_budget_high",
                    severity: .caution,
                    title: title,
                    detail: detail
                )
            )
        }

        if snapshot.powerMode.isBusPowered && (acc.rotationalDriveCount >= 2 || acc.highDrawDriveCount >= 2) {
            let hardwareReason = acc.rotationalDriveCount >= 2
                ? L10n.text("\(acc.rotationalDriveCount) spinning drives")
                : L10n.text("\(acc.highDrawDriveCount) high-draw drives (>= 800 mA)")
            findings.append(
                USBHubFinding(
                    code: "bus_powered_multi_drive",
                    severity: .caution,
                    title: L10n.text("High Surge-Current Multi-Drive Load"),
                    detail: L10n.text("\(hardwareReason) share bus-powered \(hubContext) (\(acc.totalAllocatedMilliAmps) mA allocated), risking spin-up or write-spike brownouts.\(pdAdvice)")
                )
            )
        }

        var emittedSpecificOptimization = false
        let ssSpeed = snapshot.superSpeedRootSpeedLabel ?? "5 Gbps"

        if !acc.throttledUSB3Drives.isEmpty && !superSpeedPortSet.isEmpty {
            if let cabledDrive = acc.throttledUSB3Drives.first(where: \.inSuperSpeedSlot) {
                let portText = cabledDrive.portNumber.map { L10n.text(" (Port \($0))") } ?? ""
                findings.append(
                    USBHubFinding(
                        code: "cable_bottleneck",
                        severity: .caution,
                        isOptimization: false,
                        title: L10n.text("USB 3 Cable Bottleneck"),
                        detail: L10n.text("\(cabledDrive.name) is in a \(ssSpeed) port\(portText) but negotiated 480 Mbps — check or replace the USB cable.")
                    )
                )
                emittedSpecificOptimization = true
            } else if let throttled = acc.throttledUSB3Drives.first {
                let idleSSOccupants = acc.companionUSB2Occupants
                    .filter { !acc.activeSuperSpeedPortNumbers.contains($0.portNumber) }
                    .sorted { lhs, rhs in
                        if lhs.isStorageDrive != rhs.isStorageDrive {
                            return lhs.isStorageDrive && !rhs.isStorageDrive
                        }
                        return lhs.portNumber < rhs.portNumber
                    }

                let openSSPort = snapshot.superSpeedPortIndices.first {
                    !acc.activeSuperSpeedPortNumbers.contains($0) && !acc.allOccupiedUSB2HubPortNumbers.contains($0)
                }

                if let occupant = idleSSOccupants.first {
                    let drivePortText = throttled.portNumber.map { L10n.text(" (Port \($0))") } ?? ""
                    findings.append(
                        USBHubFinding(
                            code: "port_swap_available",
                            severity: .ok,
                            isOptimization: true,
                            title: L10n.text("Port Swap Available"),
                            detail: L10n.text("Swap \(throttled.name) and \(occupant.name). \(occupant.name) (USB 2.0 max) is occupying the hub's \(ssSpeed) port (Port \(occupant.portNumber)) while \(throttled.name) (USB 3) is capped at 480 Mbps\(drivePortText).")
                        )
                    )
                    emittedSpecificOptimization = true
                } else if let openSSPort {
                    findings.append(
                        USBHubFinding(
                            code: "open_superspeed_port",
                            severity: .ok,
                            isOptimization: true,
                            title: L10n.text("Open High-Speed Port"),
                            detail: L10n.text("Move \(throttled.name) to the open \(ssSpeed) port (Port \(openSSPort)) on \(snapshot.displayName) (currently capped at 480 Mbps).")
                        )
                    )
                    emittedSpecificOptimization = true
                }
            }
        }

        if !emittedSpecificOptimization, !acc.throttledUSB3Drives.isEmpty {
            let hubDrives = acc.throttledUSB3Drives.filter { $0.hubName != nil }
            if let firstUSB2Drive = hubDrives.first {
                let driveList = hubDrives.map(\.name).joined(separator: ", ")
                let ssHint = acc.hasSuperSpeedPortOnSameHub
                    ? L10n.text(" This same physical hub also provides a 5+ Gbps USB 3 port — move high-speed drives there or directly to your Mac for faster scans.")
                    : L10n.text(" Connect directly to a Mac USB-C/USB 3 port for full speed.")
                findings.append(
                    USBHubFinding(
                        code: "usb2_hub_bottleneck",
                        severity: .caution,
                        title: L10n.text("USB 2.0 Hub Bottleneck (480 Mbps)"),
                        detail: L10n.text("\(driveList) \(hubDrives.count == 1 ? L10n.text("is") : L10n.text("are")) running behind \(firstUSB2Drive.hubName ?? L10n.text("USB 2.0 Hub")) at 480 Mbps.\(ssHint)")
                    )
                )
            }
        }

        if snapshot.displayPortActive {
            findings.append(
                USBHubFinding(
                    code: "dp_alt_mode_active",
                    severity: .ok,
                    title: L10n.text("DisplayPort Alt-Mode Active"),
                    detail: L10n.text("External video output on \(hubContext) is sharing USB-C cable bandwidth and power.")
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
            earlierFaults: snapshot.earlierFaults,
            attachedWholeDiskBSDNames: acc.attachedDisks,
            hasActiveFsckOnHub: snapshot.hasActiveFsckOnHub,
            superSpeedPortIndices: snapshot.superSpeedPortIndices,
            idleSuperSpeedPortCount: snapshot.idleSuperSpeedPortCount,
            superSpeedRootSpeedLabel: snapshot.superSpeedRootSpeedLabel,
            rootNodes: annotatedRoots,
            findings: findings,
            overallSeverity: overallSeverity
        )
    }

    private static func annotateSuperSpeedSlots(
        _ node: USBHubDeviceNode,
        underUSB2Hub: Bool,
        superSpeedPortSet: Set<Int>
    ) -> USBHubDeviceNode {
        let childUnderUSB2Hub = underUSB2Hub || (node.isHub && node.isDegradedUSB2)
        let updatedChildren = node.children.map {
            annotateSuperSpeedSlots($0, underUSB2Hub: childUnderUSB2Hub, superSpeedPortSet: superSpeedPortSet)
        }
        let inSSSlot: Bool
        if let port = node.portNumber, superSpeedPortSet.contains(port) {
            inSSSlot = underUSB2Hub || (!node.isHub && !node.isDegradedUSB2)
        } else {
            inSSSlot = node.isSuperSpeedSlot
        }
        return node.withSuperSpeedSlot(inSSSlot, children: updatedChildren)
    }

    private static func walk(
        _ node: USBHubDeviceNode,
        hubDepth: Int,
        usb2HubAncestorName: String?,
        superSpeedPortSet: Set<Int>,
        acc: inout WalkAccumulator
    ) {
        acc.totalAllocatedMilliAmps += max(0, node.allocatedMilliAmps ?? 0)
        acc.portFaultsSum = acc.portFaultsSum + node.portFaults

        if let speed = node.speedLabel,
           !node.isDegradedUSB2,
           speed.contains("Gbps") {
            acc.hasSuperSpeedPortOnSameHub = true
            if !node.isHub, let port = node.portNumber {
                acc.activeSuperSpeedPortNumbers.insert(port)
            }
        }

        if usb2HubAncestorName != nil, let port = node.portNumber {
            acc.allOccupiedUSB2HubPortNumbers.insert(port)
            if superSpeedPortSet.contains(port),
               !node.isBillboard,
               !node.isHub,
               !node.isThrottledUSB3 {
                acc.companionUSB2Occupants.append(
                    CompanionUSB2Occupant(
                        name: node.volumeDisplayName ?? node.name,
                        portNumber: port,
                        isStorageDrive: node.isStorageDrive
                    )
                )
            }
        }

        if node.isStorageDrive {
            acc.maxHubDepth = max(acc.maxHubDepth, hubDepth)
            let isNewDisk: Bool
            if let bsd = node.wholeDiskBSDName {
                isNewDisk = acc.seenDisks.insert(bsd).inserted
                if isNewDisk {
                    acc.attachedDisks.append(bsd)
                }
            } else {
                isNewDisk = true
            }
            if isNewDisk {
                if node.isRotational {
                    acc.rotationalDriveCount += 1
                }
                if (node.allocatedMilliAmps ?? 0) >= 800 {
                    acc.highDrawDriveCount += 1
                }
            }
            let driveLabel = node.volumeDisplayName ?? node.name
            if node.isThrottledUSB3 {
                let inSS = node.portNumber.map { superSpeedPortSet.contains($0) } ?? false
                acc.throttledUSB3Drives.append(
                    ThrottledUSB3Drive(
                        name: driveLabel,
                        portNumber: node.portNumber,
                        inSuperSpeedSlot: inSS,
                        hubName: usb2HubAncestorName
                    )
                )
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
            walk(
                child,
                hubDepth: nextDepth,
                usb2HubAncestorName: nextUSB2HubName,
                superSpeedPortSet: superSpeedPortSet,
                acc: &acc
            )
        }
    }
}
