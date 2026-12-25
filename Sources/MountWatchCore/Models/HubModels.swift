import Foundation

public struct USBPortFaultStats: Sendable, Equatable {
    public let overcurrentCount: Int
    public let enumerationFailureCount: Int
    public let addressFailureCount: Int
    public let eof2ViolationCount: Int
    public let linkErrorCount: Int
    public let connectCount: Int

    public static let zero = USBPortFaultStats()

    public init(
        overcurrentCount: Int = 0,
        enumerationFailureCount: Int = 0,
        addressFailureCount: Int = 0,
        eof2ViolationCount: Int = 0,
        linkErrorCount: Int = 0,
        connectCount: Int = 0
    ) {
        self.overcurrentCount = overcurrentCount
        self.enumerationFailureCount = enumerationFailureCount
        self.addressFailureCount = addressFailureCount
        self.eof2ViolationCount = eof2ViolationCount
        self.linkErrorCount = linkErrorCount
        self.connectCount = connectCount
    }

    public var totalFaults: Int {
        overcurrentCount + enumerationFailureCount + addressFailureCount + eof2ViolationCount + linkErrorCount
    }

    public static func + (lhs: USBPortFaultStats, rhs: USBPortFaultStats) -> USBPortFaultStats {
        USBPortFaultStats(
            overcurrentCount: lhs.overcurrentCount + rhs.overcurrentCount,
            enumerationFailureCount: lhs.enumerationFailureCount + rhs.enumerationFailureCount,
            addressFailureCount: lhs.addressFailureCount + rhs.addressFailureCount,
            eof2ViolationCount: lhs.eof2ViolationCount + rhs.eof2ViolationCount,
            linkErrorCount: lhs.linkErrorCount + rhs.linkErrorCount,
            connectCount: lhs.connectCount + rhs.connectCount
        )
    }

    /// The faults added on top of `baseline`. `connectCount` is not a fault and stays as it is.
    public func faults(since baseline: USBPortFaultStats) -> USBPortFaultStats {
        USBPortFaultStats(
            overcurrentCount: max(0, overcurrentCount - baseline.overcurrentCount),
            enumerationFailureCount: max(0, enumerationFailureCount - baseline.enumerationFailureCount),
            addressFailureCount: max(0, addressFailureCount - baseline.addressFailureCount),
            eof2ViolationCount: max(0, eof2ViolationCount - baseline.eof2ViolationCount),
            linkErrorCount: max(0, linkErrorCount - baseline.linkErrorCount),
            connectCount: connectCount
        )
    }

    func withOvercurrentCount(_ count: Int) -> USBPortFaultStats {
        USBPortFaultStats(
            overcurrentCount: count,
            enumerationFailureCount: enumerationFailureCount,
            addressFailureCount: addressFailureCount,
            eof2ViolationCount: eof2ViolationCount,
            linkErrorCount: linkErrorCount,
            connectCount: connectCount
        )
    }

    public var compactSummary: String {
        guard totalFaults > 0 else { return L10n.text("0 bus faults") }
        var parts: [String] = []
        if overcurrentCount > 0 {
            parts.append(L10n.text("\(overcurrentCount) overcurrent"))
        }
        if linkErrorCount > 0 {
            parts.append(L10n.text("\(linkErrorCount) link \(linkErrorCount == 1 ? L10n.text("error") : L10n.text("errors"))"))
        }
        if enumerationFailureCount > 0 {
            parts.append(L10n.text("\(enumerationFailureCount) enum \(enumerationFailureCount == 1 ? L10n.text("fail") : L10n.text("fails"))"))
        }
        if addressFailureCount > 0 {
            parts.append(L10n.text("\(addressFailureCount) addr \(addressFailureCount == 1 ? L10n.text("fail") : L10n.text("fails"))"))
        }
        if eof2ViolationCount > 0 {
            parts.append("\(eof2ViolationCount) EOF2")
        }
        return parts.joined(separator: " · ")
    }
}

public enum USBHubPowerMode: String, Sendable, Equatable {
    case usbCPDActive
    case busPoweredNoPD
    case selfPowered
    case busPowered
    case unknown

    public var shortLabel: String {
        switch self {
        case .usbCPDActive:
            return "USB-C PD"
        case .busPoweredNoPD, .busPowered:
            return L10n.text("Bus-Powered")
        case .selfPowered:
            return L10n.text("Self-Powered")
        case .unknown:
            return L10n.text("Power Unknown")
        }
    }

    public var detailLabel: String {
        switch self {
        case .usbCPDActive:
            return L10n.text("USB-C PD Active (External Power)")
        case .busPoweredNoPD:
            return L10n.text("Bus-Powered (No USB-C PD)")
        case .selfPowered:
            return L10n.text("Self-Powered")
        case .busPowered:
            return L10n.text("Bus-Powered")
        case .unknown:
            return L10n.text("Power Source Unknown")
        }
    }

    public var isBusPowered: Bool {
        self == .busPoweredNoPD || self == .busPowered
    }
}

public struct USBHubDeviceNode: Identifiable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let vendorName: String?
    public let vendorID: Int?
    public let productID: Int?
    public let speedLabel: String?
    public let isDegradedUSB2: Bool
    public let bcdUSB: Int?
    public let usbSerialNumber: String?
    public let isUSB3Capable: Bool
    public let isSuperSpeedSlot: Bool
    public let portNumber: Int?
    public let allocatedMilliAmps: Int?
    public let portLimitMilliAmps: Int?
    public let isHub: Bool
    public let isBillboard: Bool
    public let isStorageDrive: Bool
    public let isRotational: Bool
    public let wholeDiskBSDName: String?
    public let volumeDisplayName: String?
    public let hubPortCount: Int?
    public let occupiedPortCount: Int?
    public let portFaults: USBPortFaultStats
    public let children: [USBHubDeviceNode]

    public init(
        id: String,
        name: String,
        vendorName: String? = nil,
        vendorID: Int? = nil,
        productID: Int? = nil,
        speedLabel: String? = nil,
        isDegradedUSB2: Bool = false,
        bcdUSB: Int? = nil,
        usbSerialNumber: String? = nil,
        isUSB3Capable: Bool = false,
        isSuperSpeedSlot: Bool = false,
        portNumber: Int? = nil,
        allocatedMilliAmps: Int? = nil,
        portLimitMilliAmps: Int? = nil,
        isHub: Bool = false,
        isBillboard: Bool = false,
        isStorageDrive: Bool = false,
        isRotational: Bool = false,
        wholeDiskBSDName: String? = nil,
        volumeDisplayName: String? = nil,
        hubPortCount: Int? = nil,
        occupiedPortCount: Int? = nil,
        portFaults: USBPortFaultStats = .zero,
        children: [USBHubDeviceNode] = []
    ) {
        self.id = id
        self.name = name
        self.vendorName = vendorName
        self.vendorID = vendorID
        self.productID = productID
        self.speedLabel = speedLabel
        self.isDegradedUSB2 = isDegradedUSB2
        self.bcdUSB = bcdUSB
        self.usbSerialNumber = usbSerialNumber
        self.isUSB3Capable = isUSB3Capable
        self.isSuperSpeedSlot = isSuperSpeedSlot
        self.portNumber = portNumber
        self.allocatedMilliAmps = allocatedMilliAmps
        self.portLimitMilliAmps = portLimitMilliAmps
        self.isHub = isHub
        self.isBillboard = isBillboard
        self.isStorageDrive = isStorageDrive
        self.isRotational = isRotational
        self.wholeDiskBSDName = wholeDiskBSDName
        self.volumeDisplayName = volumeDisplayName
        self.hubPortCount = hubPortCount
        self.occupiedPortCount = occupiedPortCount
        self.portFaults = portFaults
        self.children = children
    }

    /// True when the USB device descriptor reports USB 2.x or older (`bcdUSB < 0x0300`),
    /// meaning 480 Mbps is the drive's native hardware ceiling rather than a hub bottleneck.
    public var isNativeUSB2Only: Bool {
        if isUSB3Capable { return false }
        guard let bcdUSB else { return false }
        return bcdUSB < 0x0300
    }

    /// True when a USB 3.x-capable drive is currently capped at a USB 2.0 or slower link.
    public var isThrottledUSB3: Bool {
        if isUSB3Capable || bcdUSB == nil || (bcdUSB ?? 0) >= 0x0300 {
            return isDegradedUSB2
        }
        return false
    }

    public func containsRotationalDisk(_ wholeDiskBSDName: String) -> Bool {
        let normalized = MountWatchFormatters.extractWholeDiskBSDName(from: wholeDiskBSDName)
        if isStorageDrive && isRotational {
            if let bsd = wholeDiskBSDNamePropertyMatches(normalized), bsd {
                return true
            }
        }
        return children.contains { $0.containsRotationalDisk(normalized) }
    }

    private func wholeDiskBSDNamePropertyMatches(_ normalizedTarget: String) -> Bool? {
        guard let bsd = wholeDiskBSDName else { return nil }
        return MountWatchFormatters.extractWholeDiskBSDName(from: bsd) == normalizedTarget
    }

    public func withSuperSpeedSlot(_ inSlot: Bool, children updatedChildren: [USBHubDeviceNode]) -> USBHubDeviceNode {
        USBHubDeviceNode(
            id: id,
            name: name,
            vendorName: vendorName,
            vendorID: vendorID,
            productID: productID,
            speedLabel: speedLabel,
            isDegradedUSB2: isDegradedUSB2,
            bcdUSB: bcdUSB,
            usbSerialNumber: usbSerialNumber,
            isUSB3Capable: isUSB3Capable,
            isSuperSpeedSlot: inSlot,
            portNumber: portNumber,
            allocatedMilliAmps: allocatedMilliAmps,
            portLimitMilliAmps: portLimitMilliAmps,
            isHub: isHub,
            isBillboard: isBillboard,
            isStorageDrive: isStorageDrive,
            isRotational: isRotational,
            wholeDiskBSDName: wholeDiskBSDName,
            volumeDisplayName: volumeDisplayName,
            hubPortCount: hubPortCount,
            occupiedPortCount: occupiedPortCount,
            portFaults: portFaults,
            children: updatedChildren
        )
    }
}

public struct USBHubFinding: Identifiable, Sendable, Equatable {
    public var id: String { code }
    public let code: String
    public let severity: DriveHealthStatus.Severity
    public let isOptimization: Bool
    public let title: String
    public let detail: String

    public init(
        code: String,
        severity: DriveHealthStatus.Severity,
        isOptimization: Bool = false,
        title: String,
        detail: String
    ) {
        self.code = code
        self.severity = severity
        self.isOptimization = isOptimization
        self.title = title
        self.detail = detail
    }
}

public struct USBHubReport: Identifiable, Sendable, Equatable {
    public let id: String
    public let hardwareKey: String?
    public let displayName: String
    public let macPortLabel: String?
    public let usbCPortNumber: Int?
    public let powerMode: USBHubPowerMode
    public let totalAllocatedMilliAmps: Int
    public let portCurrentLimitMilliAmps: Int?
    public let maxHubDepth: Int
    public let displayPortCapable: Bool
    public let displayPortActive: Bool
    public let plugEventCount: Int?
    /// Faults that are current; only these cause warnings.
    public let totalFaults: USBPortFaultStats
    /// Faults macOS counted earlier since the Mac started. Shown as a note, never as a warning.
    public let earlierFaults: USBPortFaultStats
    public let attachedWholeDiskBSDNames: [String]
    public let hasActiveFsckOnHub: Bool
    public let superSpeedPortIndices: [Int]
    public let idleSuperSpeedPortCount: Int
    public let superSpeedRootSpeedLabel: String?
    public let rootNodes: [USBHubDeviceNode]
    public let findings: [USBHubFinding]
    public let overallSeverity: DriveHealthStatus.Severity
    /// Set when the app runs in another language, because copied reports are always in English.
    private var englishFindings: [USBHubFinding]?

    public init(
        id: String,
        hardwareKey: String? = nil,
        displayName: String,
        macPortLabel: String? = nil,
        usbCPortNumber: Int? = nil,
        powerMode: USBHubPowerMode,
        totalAllocatedMilliAmps: Int,
        portCurrentLimitMilliAmps: Int? = nil,
        maxHubDepth: Int,
        displayPortCapable: Bool = false,
        displayPortActive: Bool = false,
        plugEventCount: Int? = nil,
        totalFaults: USBPortFaultStats = .zero,
        earlierFaults: USBPortFaultStats = .zero,
        attachedWholeDiskBSDNames: [String] = [],
        hasActiveFsckOnHub: Bool = false,
        superSpeedPortIndices: [Int] = [],
        idleSuperSpeedPortCount: Int = 0,
        superSpeedRootSpeedLabel: String? = nil,
        rootNodes: [USBHubDeviceNode] = [],
        findings: [USBHubFinding] = [],
        overallSeverity: DriveHealthStatus.Severity = .ok
    ) {
        self.id = id
        self.hardwareKey = hardwareKey
        self.displayName = displayName
        self.macPortLabel = macPortLabel
        self.usbCPortNumber = usbCPortNumber
        self.powerMode = powerMode
        self.totalAllocatedMilliAmps = totalAllocatedMilliAmps
        self.portCurrentLimitMilliAmps = portCurrentLimitMilliAmps
        self.maxHubDepth = maxHubDepth
        self.displayPortCapable = displayPortCapable
        self.displayPortActive = displayPortActive
        self.plugEventCount = plugEventCount
        self.totalFaults = totalFaults
        self.earlierFaults = earlierFaults
        self.attachedWholeDiskBSDNames = attachedWholeDiskBSDNames
        self.hasActiveFsckOnHub = hasActiveFsckOnHub
        self.superSpeedPortIndices = superSpeedPortIndices
        self.idleSuperSpeedPortCount = idleSuperSpeedPortCount
        self.superSpeedRootSpeedLabel = superSpeedRootSpeedLabel
        self.rootNodes = rootNodes
        self.findings = findings
        self.overallSeverity = overallSeverity
    }

    func withEnglishFindings(_ findings: [USBHubFinding]) -> USBHubReport {
        var copy = self
        copy.englishFindings = findings
        return copy
    }

    public var earlierFaultsNote: String? {
        guard earlierFaults.totalFaults > 0 else { return nil }
        return L10n.text("Earlier since the Mac started: \(earlierFaults.compactSummary)")
    }

    public var hasOptimizationHint: Bool {
        findings.contains(where: \.isOptimization)
    }

    public func containsRotationalDisk(_ wholeDiskBSDName: String) -> Bool {
        let normalized = MountWatchFormatters.extractWholeDiskBSDName(from: wholeDiskBSDName)
        return rootNodes.contains { $0.containsRotationalDisk(normalized) }
    }

    public var effectiveHardwareKey: String {
        hardwareKey ?? id
    }

    public var powerUtilizationFraction: Double? {
        guard let limit = portCurrentLimitMilliAmps, limit > 0 else { return nil }
        return min(max(Double(totalAllocatedMilliAmps) / Double(limit), 0), 1)
    }

    public var powerSummaryText: String {
        let alloc = Self.formatMilliAmps(totalAllocatedMilliAmps)
        if let limit = portCurrentLimitMilliAmps, limit > 0 {
            return "\(alloc) / \(Self.formatMilliAmps(limit)) mA"
        }
        return "\(alloc) mA"
    }

    public var powerBudgetSeverity: DriveHealthStatus.Severity {
        if totalFaults.overcurrentCount > 0 {
            return .critical
        }
        guard powerMode.isBusPowered, let fraction = powerUtilizationFraction else {
            return .ok
        }
        if fraction >= 0.90 {
            return .critical
        }
        if fraction >= 0.70 {
            return .caution
        }
        return .ok
    }

    public var statusBadgeLabel: String {
        switch overallSeverity {
        case .ok:
            return L10n.text("Healthy")
        case .caution:
            return L10n.text("Caution")
        case .critical:
            let hasNonOvercurrentFault = (
                totalFaults.linkErrorCount
                    + totalFaults.enumerationFailureCount
                    + totalFaults.addressFailureCount
                    + totalFaults.eof2ViolationCount
            ) > 0
            if !hasNonOvercurrentFault && (totalFaults.overcurrentCount > 0 || findings.contains(where: { $0.code == "power_overload" })) {
                return L10n.text("Overload")
            }
            return L10n.text("Bus Faults")
        }
    }

    public var diagnosticText: String {
        diagnosticText(alias: nil)
    }

    public func diagnosticText(alias: String?) -> String {
        L10n.inEnglish { englishDiagnosticText(alias: alias) }
    }

    private func englishDiagnosticText(alias: String?) -> String {
        let findings = englishFindings ?? findings
        var lines: [String] = []
        lines.append("MountWatch USB Hub Report")
        let trimmedAlias = alias?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hubHeader: String
        if let trimmedAlias, !trimmedAlias.isEmpty, trimmedAlias != displayName {
            hubHeader = "\(trimmedAlias) [OEM: \(displayName)]"
        } else {
            hubHeader = displayName
        }
        lines.append("Hub: \(hubHeader)\(macPortLabel.map { " (\($0))" } ?? "")")
        lines.append("Power: \(powerMode.detailLabel) — \(powerSummaryText)")
        lines.append("Faults: \(totalFaults.compactSummary)")
        if let earlierFaultsNote {
            lines.append(earlierFaultsNote)
        }
        if displayPortCapable {
            lines.append("DisplayPort Alt-Mode: \(displayPortActive ? "Active" : "Capable (Inactive)")")
        }
        if !attachedWholeDiskBSDNames.isEmpty {
            lines.append("Storage Disks: \(attachedWholeDiskBSDNames.map { "/dev/\($0)" }.joined(separator: ", "))")
        }

        if !rootNodes.isEmpty {
            lines.append("")
            lines.append("Topology:")
            for node in rootNodes {
                appendNodeLines(node, indent: 1, to: &lines)
            }
        }

        if !findings.isEmpty {
            lines.append("")
            lines.append("Findings:")
            for finding in findings {
                lines.append("  [\(severityLabel(finding.severity))] \(finding.title): \(finding.detail)")
            }
        }

        return lines.joined(separator: "\n")
    }

    private func appendNodeLines(_ node: USBHubDeviceNode, indent: Int, to lines: inout [String]) {
        let prefix = String(repeating: "  ", count: indent) + "- "
        var details: [String] = []
        if let speed = node.speedLabel {
            details.append(speed)
        }
        if let alloc = node.allocatedMilliAmps {
            if let limit = node.portLimitMilliAmps, limit > 0 {
                details.append("\(alloc)/\(limit) mA")
            } else {
                details.append("\(alloc) mA")
            }
        }
        if let bsd = node.wholeDiskBSDName {
            details.append("/dev/\(bsd)")
        }
        if let port = node.portNumber {
            details.append("Port \(port)")
        }
        if node.portFaults.totalFaults > 0 {
            details.append(node.portFaults.compactSummary)
        }
        let label = node.volumeDisplayName ?? node.name
        let suffix = details.isEmpty ? "" : " (\(details.joined(separator: " · ")))"
        lines.append("\(prefix)\(label)\(suffix)")
        for child in node.children {
            appendNodeLines(child, indent: indent + 1, to: &lines)
        }
    }

    private func severityLabel(_ severity: DriveHealthStatus.Severity) -> String {
        switch severity {
        case .ok:
            return "INFO"
        case .caution:
            return "CAUTION"
        case .critical:
            return "CRITICAL"
        }
    }

    private static func formatMilliAmps(_ value: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.groupingSeparator = L10n.groupingSeparator
        return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }
}
