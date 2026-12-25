import Foundation
import IOKit

public protocol USBHubReading: Sendable {
    func analyzeHubs(
        forExternalVolumes volumes: [DiskVolumeInfo],
        activeFsckWholeDisks: Set<String>
    ) -> [USBHubReport]

    func analyzeHubs(
        forExternalVolumes volumes: [DiskVolumeInfo],
        activeFsckWholeDisks: Set<String>,
        knownUSB3DriveKeys: Set<String>
    ) -> [USBHubReport]
}

public extension USBHubReading {
    func analyzeHubs(
        forExternalVolumes volumes: [DiskVolumeInfo],
        activeFsckWholeDisks: Set<String>,
        knownUSB3DriveKeys: Set<String>
    ) -> [USBHubReport] {
        analyzeHubs(forExternalVolumes: volumes, activeFsckWholeDisks: activeFsckWholeDisks)
    }
}

public final class IOKitUSBHubReader: USBHubReading {
    private struct ExternalDiskAttachment {
        let wholeDiskBSDName: String
        let displayName: String?
        let isRotational: Bool
        let usbDeviceLocationID: UInt64
        let usbCPortNumber: Int?
        let topHubLocationID: UInt64?
        let topHubContainerID: String?
        let controllerRegistryID: UInt64?
        let rootPortRegistryID: UInt64?
    }

    private struct GroupBucket {
        let id: String
        let usbCPortNumber: Int?
        let controllerEntry: io_registry_entry_t?
        var rootPortEntries: [UInt64: io_registry_entry_t] = [:]
        var diskBSDNames: Set<String> = []
    }

    private struct USBCControllerMetadata {
        let portDescription: String?
        let overcurrentCount: Int
        let earlierOvercurrentCount: Int
        let plugEventCount: Int?
        let displayPortCapable: Bool
        let displayPortActive: Bool
        let powerInActive: Bool?
        let ccVendorID: Int?
        let ccProductID: Int?
    }

    private let faultTracker = USBFaultTracker()

    public init() {
        markExistingFaultsAsEarlier()
    }

    public func analyzeHubs(
        forExternalVolumes volumes: [DiskVolumeInfo],
        activeFsckWholeDisks: Set<String>
    ) -> [USBHubReport] {
        analyzeHubs(
            forExternalVolumes: volumes,
            activeFsckWholeDisks: activeFsckWholeDisks,
            knownUSB3DriveKeys: []
        )
    }

    public func analyzeHubs(
        forExternalVolumes volumes: [DiskVolumeInfo],
        activeFsckWholeDisks: Set<String>,
        knownUSB3DriveKeys: Set<String>
    ) -> [USBHubReport] {
        let preferredVolumeByWholeDisk = buildPreferredVolumeMap(from: volumes)
        guard !preferredVolumeByWholeDisk.isEmpty else { return [] }

        var attachmentsByDisk: [String: ExternalDiskAttachment] = [:]
        var diskByLocationID: [UInt64: (wholeDiskBSDName: String, displayName: String?, volumeKey: String?, isRotational: Bool)] = [:]
        var groups: [String: GroupBucket] = [:]
        var retainedEntriesToRelease: [io_registry_entry_t] = []
        defer {
            for entry in retainedEntriesToRelease {
                IOObjectRelease(entry)
            }
        }

        for (wholeDisk, volume) in preferredVolumeByWholeDisk {
            guard let trace = traceUSBAttachment(
                wholeDiskBSDName: wholeDisk,
                volumeDisplayName: volume.volumeName,
                retainedPool: &retainedEntriesToRelease
            ) else {
                continue
            }

            attachmentsByDisk[wholeDisk] = trace.attachment
            let volKey = CheckHistoryKeys.volumeKey(for: volume, fallbackBSDName: wholeDisk)
            diskByLocationID[trace.attachment.usbDeviceLocationID] = (
                wholeDisk,
                volume.volumeName,
                volKey,
                trace.attachment.isRotational
            )

            let groupID = makeGroupID(for: trace.attachment)
            if groups[groupID] == nil {
                groups[groupID] = GroupBucket(
                    id: groupID,
                    usbCPortNumber: trace.attachment.usbCPortNumber,
                    controllerEntry: trace.controllerEntry
                )
            }
            if let rootID = trace.attachment.rootPortRegistryID, let rootEntry = trace.rootPortEntry {
                groups[groupID]?.rootPortEntries[rootID] = rootEntry
            }
            groups[groupID]?.diskBSDNames.insert(wholeDisk)
        }

        guard !groups.isEmpty else { return [] }

        var reports: [USBHubReport] = []
        for group in groups.values {
            var rootPortsByID = group.rootPortEntries

            // On Apple Silicon, a single USB-C port has companion HS + SS root ports on the XHCI controller.
            if let portNum = group.usbCPortNumber, let controller = group.controllerEntry {
                let siblingPorts = findRootPorts(onController: controller, matchingUSBCPortNumber: portNum)
                for (regID, entry) in siblingPorts {
                    retainedEntriesToRelease.append(entry)
                    if rootPortsByID[regID] == nil {
                        rootPortsByID[regID] = entry
                    }
                }
            }

            let sortedRootPorts = rootPortsByID.values.sorted { lhs, rhs in
                let lLoc = readUInt64Property("locationID", from: lhs) ?? 0
                let rLoc = readUInt64Property("locationID", from: rhs) ?? 0
                return lLoc < rLoc
            }

            var visitedLocations: Set<UInt64> = []
            var earlierFaults = USBPortFaultStats.zero
            var rootNodes: [USBHubDeviceNode] = []
            var rootLimitMilliAmps: Int?
            var idleSuperSpeedPortCount = 0
            var activeSuperSpeedPortIndices: Set<Int> = []
            var superSpeedRootSpeedLabel: String?

            for portEntry in sortedRootPorts {
                if let limit = readIntProperty("kUSBWakePortCurrentLimit", from: portEntry), limit > 0 {
                    rootLimitMilliAmps = max(rootLimitMilliAmps ?? 0, limit)
                }
                let built = buildDeviceNodes(
                    fromPort: portEntry,
                    diskByLocationID: diskByLocationID,
                    knownUSB3DriveKeys: knownUSB3DriveKeys,
                    visitedLocations: &visitedLocations,
                    earlierFaults: &earlierFaults
                )
                if built.isEmpty && isSuperSpeedRootPort(portEntry) {
                    idleSuperSpeedPortCount += 1
                    if superSpeedRootSpeedLabel == nil {
                        superSpeedRootSpeedLabel = "5 Gbps"
                    }
                } else {
                    for node in built {
                        if node.isHub && !node.isDegradedUSB2 {
                            // SuperSpeed hub: every port 1...hubPortCount is a SuperSpeed slot.
                            if let count = node.hubPortCount, count > 0 {
                                for idx in 1...count {
                                    activeSuperSpeedPortIndices.insert(idx)
                                }
                            }
                            if let s = node.speedLabel {
                                superSpeedRootSpeedLabel = s
                            }
                        } else if !node.isHub && !node.isDegradedUSB2 && (node.speedLabel?.contains("Gbps") == true) {
                            // Direct SuperSpeed passthrough on a USB-C multiport hub.
                            if let s = node.speedLabel {
                                superSpeedRootSpeedLabel = s
                            }
                            activeSuperSpeedPortIndices.insert(1)
                        }
                    }
                }
                rootNodes.append(contentsOf: built)
            }

            guard !rootNodes.isEmpty else { continue }

            let usbcMeta = group.usbCPortNumber.flatMap { readUSBCControllerInfo(portNumber: $0) }
            let containsHub = containsAnyHub(in: rootNodes)
            let containsBillboard = containsAnyBillboard(in: rootNodes)
            let storageCount = countStorageDrives(in: rootNodes)
            let dpCapable = usbcMeta?.displayPortCapable ?? false

            // Only emit a hub report when there is an actual hub/dongle or multiple drives sharing a port.
            guard containsHub || containsBillboard || storageCount >= 2 || dpCapable else {
                continue
            }

            if idleSuperSpeedPortCount > 0 && activeSuperSpeedPortIndices.isEmpty {
                // Idle SuperSpeed companion port on a USB-C multiport hub maps to physical Port 1.
                for idx in 1...idleSuperSpeedPortCount {
                    activeSuperSpeedPortIndices.insert(idx)
                }
            }

            let macPortLabel = usbcMeta?.portDescription
                ?? group.usbCPortNumber.map { "Port-USB-C@\($0)" }

            let displayName = deriveHubDisplayName(
                rootNodes: rootNodes,
                usbcMeta: usbcMeta,
                macPortLabel: macPortLabel
            )

            let powerMode = derivePowerMode(rootNodes: rootNodes, usbcMeta: usbcMeta)
            let hasActiveFsckOnHub = !group.diskBSDNames.isDisjoint(with: activeFsckWholeDisks)

            let hardwareKey = deriveHardwareKey(
                rootNodes: rootNodes,
                usbcMeta: usbcMeta,
                fallbackID: group.id
            )

            let snapshot = USBHubSnapshot(
                id: group.id,
                hardwareKey: hardwareKey,
                displayName: displayName,
                macPortLabel: macPortLabel,
                usbCPortNumber: group.usbCPortNumber,
                powerMode: powerMode,
                portCurrentLimitMilliAmps: rootLimitMilliAmps,
                displayPortCapable: dpCapable,
                displayPortActive: usbcMeta?.displayPortActive ?? false,
                plugEventCount: usbcMeta?.plugEventCount,
                controllerOvercurrentCount: usbcMeta?.overcurrentCount ?? 0,
                earlierFaults: earlierFaults.withOvercurrentCount(
                    max(earlierFaults.overcurrentCount, usbcMeta?.earlierOvercurrentCount ?? 0)
                ),
                superSpeedPortIndices: activeSuperSpeedPortIndices.sorted(),
                idleSuperSpeedPortCount: idleSuperSpeedPortCount,
                superSpeedRootSpeedLabel: superSpeedRootSpeedLabel,
                rootNodes: rootNodes,
                hasActiveFsckOnHub: hasActiveFsckOnHub
            )

            reports.append(HubHealthEvaluator.evaluate(snapshot))
        }

        return reports.sorted {
            ($0.macPortLabel ?? $0.displayName) < ($1.macPortLabel ?? $1.displayName)
        }
    }

    // MARK: - Preferred Volume Map

    private func buildPreferredVolumeMap(from volumes: [DiskVolumeInfo]) -> [String: DiskVolumeInfo] {
        var result: [String: DiskVolumeInfo] = [:]
        for volume in volumes where !volume.isInternal && !volume.isVirtualDiskImage {
            let whole = MountWatchFormatters.extractWholeDiskBSDName(from: volume.wholeDiskBSDName)
            guard !whole.isEmpty else { continue }
            if let existing = result[whole] {
                let existingHasName = !(existing.volumeName ?? "").isEmpty
                let newHasName = !(volume.volumeName ?? "").isEmpty
                if (!existingHasName && newHasName) || (existing.isWholeDisk && !volume.isWholeDisk) {
                    result[whole] = volume
                }
            } else {
                result[whole] = volume
            }
        }
        return result
    }

    // MARK: - Upstream Trace

    private func traceUSBAttachment(
        wholeDiskBSDName: String,
        volumeDisplayName: String?,
        retainedPool: inout [io_registry_entry_t]
    ) -> (attachment: ExternalDiskAttachment, rootPortEntry: io_registry_entry_t?, controllerEntry: io_registry_entry_t?)? {
        guard let matching = IOBSDNameMatching(kIOMainPortDefault, 0, wholeDiskBSDName) else {
            return nil
        }
        let mediaService = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard mediaService != IO_OBJECT_NULL else { return nil }

        var usbDeviceLocationID: UInt64?
        var topHubLocationID: UInt64?
        var topHubContainerID: String?
        var rootPortEntry: io_registry_entry_t?
        var rootPortRegistryID: UInt64?
        var usbCPortNumber: Int?
        var controllerEntry: io_registry_entry_t?
        var controllerRegistryID: UInt64?
        var isRotational = false

        var current = mediaService
        for _ in 0..<32 {
            if !isRotational && readIsRotationalMedium(from: current) {
                isRotational = true
            }
            if IOObjectConformsTo(current, "IOUSBHostDevice") != 0 {
                let locationID = readUInt64Property("locationID", from: current)
                let deviceClass = readIntProperty("bDeviceClass", from: current)
                if usbDeviceLocationID == nil {
                    usbDeviceLocationID = locationID
                } else if deviceClass == 9 {
                    topHubLocationID = locationID
                    topHubContainerID = readStringProperty("kUSBContainerID", from: current)
                }
            } else if isUSBPort(current) {
                if isUSBRootPort(current) || rootPortEntry == nil {
                    IOObjectRetain(current)
                    retainedPool.append(current)
                    rootPortEntry = current
                    rootPortRegistryID = registryEntryID(current)
                    if let portNum = readUSBCPortNumber(from: current) {
                        usbCPortNumber = portNum
                    }
                }
            } else if isUSBController(current) {
                IOObjectRetain(current)
                retainedPool.append(current)
                controllerEntry = current
                controllerRegistryID = registryEntryID(current)
                IOObjectRelease(current)
                break
            }

            var parent: io_registry_entry_t = IO_OBJECT_NULL
            let status = IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent)
            IOObjectRelease(current)
            guard status == KERN_SUCCESS, parent != IO_OBJECT_NULL else { break }
            current = parent
        }

        guard let deviceLoc = usbDeviceLocationID else {
            return nil
        }

        let attachment = ExternalDiskAttachment(
            wholeDiskBSDName: wholeDiskBSDName,
            displayName: volumeDisplayName,
            isRotational: isRotational,
            usbDeviceLocationID: deviceLoc,
            usbCPortNumber: usbCPortNumber,
            topHubLocationID: topHubLocationID,
            topHubContainerID: topHubContainerID,
            controllerRegistryID: controllerRegistryID,
            rootPortRegistryID: rootPortRegistryID
        )
        return (attachment, rootPortEntry, controllerEntry)
    }

    private func makeGroupID(for attachment: ExternalDiskAttachment) -> String {
        if let port = attachment.usbCPortNumber {
            return "usbc-port-\(port)"
        }
        if let containerID = attachment.topHubContainerID, !containerID.isEmpty {
            return "container-\(containerID)"
        }
        if let hubLoc = attachment.topHubLocationID {
            return String(format: "hub-0x%08llx", hubLoc)
        }
        let ctrl = attachment.controllerRegistryID ?? 0
        let rootPort = attachment.rootPortRegistryID ?? (attachment.usbDeviceLocationID >> 24)
        return "root-\(ctrl)-\(rootPort)"
    }

    private func findRootPorts(
        onController controller: io_registry_entry_t,
        matchingUSBCPortNumber targetPort: Int
    ) -> [(UInt64, io_registry_entry_t)] {
        var iter: io_iterator_t = IO_OBJECT_NULL
        guard IORegistryEntryGetChildIterator(controller, kIOServicePlane, &iter) == KERN_SUCCESS else {
            return []
        }
        defer { IOObjectRelease(iter) }

        var matches: [(UInt64, io_registry_entry_t)] = []
        while case let child = IOIteratorNext(iter), child != IO_OBJECT_NULL {
            if isUSBRootPort(child),
               readUSBCPortNumber(from: child) == targetPort,
               let regID = registryEntryID(child) {
                matches.append((regID, child))
            } else {
                IOObjectRelease(child)
            }
        }
        return matches
    }

    // MARK: - Subtree Traversal

    private func buildDeviceNodes(
        fromPort portEntry: io_registry_entry_t,
        diskByLocationID: [UInt64: (wholeDiskBSDName: String, displayName: String?, volumeKey: String?, isRotational: Bool)],
        knownUSB3DriveKeys: Set<String>,
        visitedLocations: inout Set<UInt64>,
        earlierFaults: inout USBPortFaultStats
    ) -> [USBHubDeviceNode] {
        let portNumber = readPortIndex(from: portEntry)
        let allocatedMilliAmps = readIntProperty("kUSBBusCurrentAllocation", from: portEntry)
        let portLimitMilliAmps = readIntProperty("kUSBWakePortCurrentLimit", from: portEntry)
        let attachedDevices = directChildUSBHostDevices(of: portEntry)
        defer {
            for dev in attachedDevices {
                IOObjectRelease(dev)
            }
        }

        // Empty port (no child IOUSBHostDevice): do not add its idle default current allocation.
        guard !attachedDevices.isEmpty else {
            return []
        }

        let (portFaults, earlierPortFaults) = splitPortFaultStats(from: portEntry)
        earlierFaults = earlierFaults + earlierPortFaults

        var nodes: [USBHubDeviceNode] = []
        for device in attachedDevices {
            let locationID = readUInt64Property("locationID", from: device) ?? 0
            if locationID != 0, !visitedLocations.insert(locationID).inserted {
                continue
            }

            let rawName = readStringProperty("USB Product Name", from: device)
                ?? readStringProperty("kUSBProductString", from: device)
                ?? "USB Device"
            let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
            let vendorID = readIntProperty("idVendor", from: device)
            let productID = readIntProperty("idProduct", from: device)
            let rawVendor = readStringProperty("USB Vendor Name", from: device)
                ?? readStringProperty("kUSBVendorString", from: device)
            let vendorName = rawVendor?.trimmingCharacters(in: .whitespacesAndNewlines)
                ?? vendorID.flatMap { USBVendorCatalog.vendorName(for: $0) }

            let xhciSpeed = readIntProperty("USBSpeed", from: device)
            let legacySpeed = readIntProperty("Device Speed", from: device)
            let bcdUSB = readIntProperty("bcdUSB", from: device)
            let usbSerial = (readStringProperty("kUSBSerialNumberString", from: device)
                ?? readStringProperty("USB Serial Number", from: device))?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let signature = readDataProperty("UsbDeviceSignature", from: device)
            let speedTuple = xhciSpeed.flatMap(USBLinkParser.parseXHCISpeed)
                ?? legacySpeed.flatMap(USBLinkParser.parseLegacySpeed)

            let deviceClass = readIntProperty("bDeviceClass", from: device) ?? 0
            let isHub = deviceClass == 9
            let isBillboard = deviceClass == 17 || (deviceClass == 239 && name.localizedCaseInsensitiveContains("billboard"))

            let diskMatch = locationID != 0 ? diskByLocationID[locationID] : nil
            let isStorageDrive = diskMatch != nil
            let negotiatedIsSS = speedTuple.map { !$0.isDegradedUSB2 } ?? false
            let candidateKeys = [usbSerial, diskMatch?.volumeKey].compactMap { $0 }
            let isUSB3Capable = USBLinkParser.detectUSB3Capability(
                bcdUSB: bcdUSB,
                negotiatedIsSuperSpeed: negotiatedIsSS,
                usbDeviceSignature: signature,
                productName: name,
                knownUSB3Keys: knownUSB3DriveKeys,
                candidateKeys: candidateKeys
            )

            var children: [USBHubDeviceNode] = []
            var hubPortCount: Int?
            var occupiedPortCount: Int?
            var extraEmptyPortFaults = USBPortFaultStats.zero

            if isHub {
                let childPorts = findHubDownstreamPorts(ofHubDevice: device)
                defer {
                    for p in childPorts {
                        IOObjectRelease(p)
                    }
                }
                hubPortCount = childPorts.count
                var occupied = 0
                for childPort in childPorts {
                    let childNodes = buildDeviceNodes(
                        fromPort: childPort,
                        diskByLocationID: diskByLocationID,
                        knownUSB3DriveKeys: knownUSB3DriveKeys,
                        visitedLocations: &visitedLocations,
                        earlierFaults: &earlierFaults
                    )
                    if !childNodes.isEmpty {
                        occupied += 1
                        children.append(contentsOf: childNodes)
                    } else {
                        let (emptyFaults, earlierEmptyFaults) = splitPortFaultStats(from: childPort)
                        if emptyFaults.totalFaults > 0 {
                            extraEmptyPortFaults = extraEmptyPortFaults + emptyFaults
                        }
                        earlierFaults = earlierFaults + earlierEmptyFaults
                    }
                }
                occupiedPortCount = occupied
            }

            let nodeID = locationID != 0 ? String(format: "0x%08llx", locationID) : UUID().uuidString
            let node = USBHubDeviceNode(
                id: nodeID,
                name: name.isEmpty ? "USB Device" : name,
                vendorName: (vendorName?.isEmpty == false) ? vendorName : nil,
                vendorID: vendorID,
                productID: productID,
                speedLabel: speedTuple?.label,
                isDegradedUSB2: speedTuple?.isDegradedUSB2 ?? false,
                bcdUSB: bcdUSB,
                usbSerialNumber: (usbSerial?.isEmpty == false) ? usbSerial : nil,
                isUSB3Capable: isUSB3Capable,
                portNumber: portNumber,
                allocatedMilliAmps: allocatedMilliAmps,
                portLimitMilliAmps: portLimitMilliAmps,
                isHub: isHub,
                isBillboard: isBillboard,
                isStorageDrive: isStorageDrive,
                isRotational: diskMatch?.isRotational ?? false,
                wholeDiskBSDName: diskMatch?.wholeDiskBSDName,
                volumeDisplayName: diskMatch?.displayName,
                hubPortCount: hubPortCount,
                occupiedPortCount: occupiedPortCount,
                portFaults: portFaults + extraEmptyPortFaults,
                children: children.sorted { ($0.portNumber ?? 0) < ($1.portNumber ?? 0) }
            )
            nodes.append(node)
        }
        return nodes
    }

    private func directChildUSBHostDevices(of portEntry: io_registry_entry_t) -> [io_registry_entry_t] {
        var iter: io_iterator_t = IO_OBJECT_NULL
        guard IORegistryEntryGetChildIterator(portEntry, kIOServicePlane, &iter) == KERN_SUCCESS else {
            return []
        }
        defer { IOObjectRelease(iter) }

        var devices: [io_registry_entry_t] = []
        while case let child = IOIteratorNext(iter), child != IO_OBJECT_NULL {
            if IOObjectConformsTo(child, "IOUSBHostDevice") != 0 {
                devices.append(child)
            } else {
                IOObjectRelease(child)
            }
        }
        return devices
    }

    private func findHubDownstreamPorts(ofHubDevice hubDevice: io_registry_entry_t) -> [io_registry_entry_t] {
        var iter: io_iterator_t = IO_OBJECT_NULL
        guard IORegistryEntryGetChildIterator(hubDevice, kIOServicePlane, &iter) == KERN_SUCCESS else {
            return []
        }
        defer { IOObjectRelease(iter) }

        var ports: [io_registry_entry_t] = []
        while case let child = IOIteratorNext(iter), child != IO_OBJECT_NULL {
            defer { IOObjectRelease(child) }
            if isUSBPort(child) {
                IOObjectRetain(child)
                ports.append(child)
                continue
            }

            // Typical path: IOUSBHostDevice -> AppleUSB20Hub / AppleUSB30Hub -> AppleUSB20HubPort / AppleUSB30HubPort
            var grandIter: io_iterator_t = IO_OBJECT_NULL
            guard IORegistryEntryGetChildIterator(child, kIOServicePlane, &grandIter) == KERN_SUCCESS else {
                continue
            }
            defer { IOObjectRelease(grandIter) }
            while case let grandChild = IOIteratorNext(grandIter), grandChild != IO_OBJECT_NULL {
                if isUSBPort(grandChild) {
                    ports.append(grandChild)
                } else {
                    IOObjectRelease(grandChild)
                }
            }
        }
        return ports
    }

    private func isSuperSpeedRootPort(_ entry: io_registry_entry_t) -> Bool {
        if IOObjectConformsTo(entry, "AppleUSB30XHCIPort") != 0
            || IOObjectConformsTo(entry, "AppleT8103USB40XHCITypeCPort") != 0 {
            return true
        }
        if let deviceTypeData = readDataProperty("device_type", from: entry),
           let typeStr = String(data: deviceTypeData, encoding: .utf8),
           typeStr.localizedCaseInsensitiveContains("port-ss") {
            return true
        }
        if let nameData = readDataProperty("name", from: entry),
           let nameStr = String(data: nameData, encoding: .utf8),
           nameStr.localizedCaseInsensitiveContains("port-ss") {
            return true
        }
        return false
    }

    private func isUSBPort(_ entry: io_registry_entry_t) -> Bool {
        IOObjectConformsTo(entry, "AppleUSBHostPort") != 0
            || IOObjectConformsTo(entry, "AppleUSBHubPort") != 0
            || IOObjectConformsTo(entry, "IOUSBHostPort") != 0
    }

    private func isUSBRootPort(_ entry: io_registry_entry_t) -> Bool {
        IOObjectConformsTo(entry, "AppleUSBHostPort") != 0
            || IOObjectConformsTo(entry, "IOUSBHostPort") != 0
    }

    private func isUSBController(_ entry: io_registry_entry_t) -> Bool {
        IOObjectConformsTo(entry, "AppleUSBHostController") != 0
            || IOObjectConformsTo(entry, "IOUSBHostController") != 0
    }

    // MARK: - Apple Silicon IOPort USB-C Metadata

    private func readUSBCControllerInfo(portNumber: Int) -> USBCControllerMetadata? {
        guard let matching = IOServiceMatching("IOPort") else { return nil }
        var iter: io_iterator_t = IO_OBJECT_NULL
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iter) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iter) }

        while case let ioPort = IOIteratorNext(iter), ioPort != IO_OBJECT_NULL {
            defer { IOObjectRelease(ioPort) }
            let portType = readIntProperty("PortType", from: ioPort)
            let num = readIntProperty("PortNumber", from: ioPort)
            // PortType == 2 corresponds to USB-C on Apple Silicon IOPort.
            guard portType == 2, num == portNumber else { continue }

            let portDesc = readStringProperty("PortDescription", from: ioPort)
            let overcurrent = splitFaults(readControllerFaultStats(from: ioPort), of: ioPort)
            let plugEvents = readIntProperty("Plug Event Count", from: ioPort)
            let provisioned = readStringArrayProperty("TransportsProvisioned", from: ioPort)
            let dpCapable = provisioned.contains("DisplayPort")

            var dpActive = false
            var powerInActive: Bool?
            var ccVendorID: Int?
            var ccProductID: Int?

            var childIter: io_iterator_t = IO_OBJECT_NULL
            if IORegistryEntryGetChildIterator(ioPort, kIOServicePlane, &childIter) == KERN_SUCCESS {
                defer { IOObjectRelease(childIter) }
                while case let child = IOIteratorNext(childIter), child != IO_OBJECT_NULL {
                    defer { IOObjectRelease(child) }
                    if IOObjectConformsTo(child, "IOPortFeaturePowerIn") != 0 {
                        powerInActive = readOptionalBoolProperty("Active", from: child)
                    } else if IOObjectConformsTo(child, "IOPortTransportStateDisplayPort") != 0 {
                        dpActive = readOptionalBoolProperty("Active", from: child) ?? false
                    } else if IOObjectConformsTo(child, "IOPortTransportStateCC") != 0 {
                        ccVendorID = readIntProperty("Vendor ID (SOP)", from: child)
                        ccProductID = readIntProperty("Product ID (SOP)", from: child)
                    }
                }
            }

            return USBCControllerMetadata(
                portDescription: portDesc,
                overcurrentCount: overcurrent.current.overcurrentCount,
                earlierOvercurrentCount: overcurrent.earlier.overcurrentCount,
                plugEventCount: plugEvents,
                displayPortCapable: dpCapable,
                displayPortActive: dpActive,
                powerInActive: powerInActive,
                ccVendorID: ccVendorID,
                ccProductID: ccProductID
            )
        }

        return nil
    }

    // MARK: - Naming & Power Classification

    private func deriveHardwareKey(
        rootNodes: [USBHubDeviceNode],
        usbcMeta: USBCControllerMetadata?,
        fallbackID: String
    ) -> String {
        let hubVIDPIDs = collectHubVIDPIDs(in: rootNodes).sorted()
        if let ccVID = usbcMeta?.ccVendorID {
            let ccPID = usbcMeta?.ccProductID ?? 0
            let ccPart = String(format: "%04x:%04x", ccVID, ccPID)
            if hubVIDPIDs.isEmpty {
                return "hub-cc-\(ccPart)"
            }
            return "hub-cc-\(ccPart)-\(hubVIDPIDs.joined(separator: "-"))"
        }
        if !hubVIDPIDs.isEmpty {
            return "hub-vid-\(hubVIDPIDs.joined(separator: "-"))"
        }
        return fallbackID
    }

    private func collectHubVIDPIDs(in nodes: [USBHubDeviceNode]) -> [String] {
        var pairs: [String] = []
        for node in nodes {
            if node.isHub || node.isBillboard, let vid = node.vendorID {
                let pid = node.productID ?? 0
                pairs.append(String(format: "%04x:%04x", vid, pid))
            }
            pairs.append(contentsOf: collectHubVIDPIDs(in: node.children))
        }
        return pairs
    }

    private func deriveHubDisplayName(
        rootNodes: [USBHubDeviceNode],
        usbcMeta: USBCControllerMetadata?,
        macPortLabel: String?
    ) -> String {
        if let ccVID = usbcMeta?.ccVendorID,
           let ccVendor = USBVendorCatalog.vendorName(for: ccVID) {
            return "\(ccVendor) USB-C Hub"
        }

        if let billboardVendor = findFirstBillboardVendor(in: rootNodes) {
            return "\(billboardVendor) USB-C Hub"
        }

        let hubNames = collectHubNames(in: rootNodes)
        if let specificHub = hubNames.first(where: { !isGenericHubName($0) }) {
            return specificHub
        }
        if let firstHub = hubNames.first {
            return firstHub
        }
        if let macPortLabel {
            return "Shared \(macPortLabel)"
        }
        return "USB Hub"
    }

    private func isGenericHubName(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower == "usb2.0 hub" || lower == "usb3.0 hub" || lower == "usb 2.0 hub" || lower == "usb 3.0 hub" || lower == "usb hub"
    }

    private func findFirstBillboardVendor(in nodes: [USBHubDeviceNode]) -> String? {
        for node in nodes {
            if node.isBillboard, let vendor = node.vendorName, !vendor.isEmpty {
                return vendor
            }
            if let childVendor = findFirstBillboardVendor(in: node.children) {
                return childVendor
            }
        }
        return nil
    }

    private func collectHubNames(in nodes: [USBHubDeviceNode]) -> [String] {
        var names: [String] = []
        for node in nodes {
            if node.isHub {
                names.append(node.name)
            }
            names.append(contentsOf: collectHubNames(in: node.children))
        }
        return names
    }

    private func derivePowerMode(
        rootNodes: [USBHubDeviceNode],
        usbcMeta: USBCControllerMetadata?
    ) -> USBHubPowerMode {
        if let powerIn = usbcMeta?.powerInActive {
            return powerIn ? .usbCPDActive : .busPoweredNoPD
        }

        let topLevelHubs = rootNodes.filter(\.isHub)
        if !topLevelHubs.isEmpty && topLevelHubs.allSatisfy({ ($0.allocatedMilliAmps ?? 0) == 0 }) {
            return .selfPowered
        }
        if rootNodes.contains(where: { ($0.allocatedMilliAmps ?? 0) > 0 }) {
            return .busPowered
        }
        return .unknown
    }

    // MARK: - Tree Predicates

    private func containsAnyHub(in nodes: [USBHubDeviceNode]) -> Bool {
        nodes.contains { $0.isHub || containsAnyHub(in: $0.children) }
    }

    private func containsAnyBillboard(in nodes: [USBHubDeviceNode]) -> Bool {
        nodes.contains { $0.isBillboard || containsAnyBillboard(in: $0.children) }
    }

    private func countStorageDrives(in nodes: [USBHubDeviceNode]) -> Int {
        nodes.reduce(0) { sum, node in
            sum + (node.isStorageDrive ? 1 : 0) + countStorageDrives(in: node.children)
        }
    }

    // MARK: - IOKit Property Helpers

    /// Ports that exist now keep faults from before MountWatch was watching.
    private func markExistingFaultsAsEarlier() {
        for className in ["AppleUSBHostPort", "AppleUSBHubPort", "IOUSBHostPort", "IOPort"] {
            var iter: io_iterator_t = IO_OBJECT_NULL
            guard let matching = IOServiceMatching(className),
                  IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iter) == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(iter) }
            while case let entry = IOIteratorNext(iter), entry != IO_OBJECT_NULL {
                defer { IOObjectRelease(entry) }
                guard let id = registryEntryID(entry) else { continue }
                let stats = className == "IOPort" ? readControllerFaultStats(from: entry) : readPortFaultStats(from: entry)
                faultTracker.startWatching(portID: id, stats: stats)
            }
        }
    }

    private func splitPortFaultStats(
        from portEntry: io_registry_entry_t
    ) -> (current: USBPortFaultStats, earlier: USBPortFaultStats) {
        splitFaults(readPortFaultStats(from: portEntry), of: portEntry)
    }

    private func splitFaults(
        _ stats: USBPortFaultStats,
        of entry: io_registry_entry_t
    ) -> (current: USBPortFaultStats, earlier: USBPortFaultStats) {
        guard let id = registryEntryID(entry) else { return (stats, .zero) }
        return faultTracker.split(portID: id, stats: stats)
    }

    private func readControllerFaultStats(from ioPort: io_registry_entry_t) -> USBPortFaultStats {
        USBPortFaultStats(overcurrentCount: readIntProperty("Overcurrent Count", from: ioPort) ?? 0)
    }

    private func readPortFaultStats(from portEntry: io_registry_entry_t) -> USBPortFaultStats {
        let linkErrors = readIntProperty("link-error-count", from: portEntry) ?? 0
        guard let rawStats = IORegistryEntryCreateCFProperty(
            portEntry,
            "port-statistics" as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() as? [String: Any] else {
            return USBPortFaultStats(linkErrorCount: linkErrors)
        }

        func stat(_ key: String) -> Int {
            (rawStats[key] as? NSNumber)?.intValue ?? 0
        }

        return USBPortFaultStats(
            overcurrentCount: stat("kPortStatOverCurrentCount"),
            enumerationFailureCount: stat("kPortStatEnumerationFailureCount"),
            addressFailureCount: stat("kPortStatAddressFailureCount"),
            eof2ViolationCount: stat("kPortStatEOF2ViolationCount"),
            linkErrorCount: linkErrors,
            connectCount: stat("kPortStatConnectCount")
        )
    }

    private func readUSBCPortNumber(from entry: io_registry_entry_t) -> Int? {
        if let intVal = readIntProperty("UsbCPortNumber", from: entry) {
            return intVal
        }
        return readLittleEndianUInt32DataProperty("usb-c-port-number", from: entry).map(Int.init)
    }

    private func readPortIndex(from entry: io_registry_entry_t) -> Int? {
        if let intVal = readIntProperty("port", from: entry) {
            return intVal
        }
        return readLittleEndianUInt32DataProperty("port", from: entry).map(Int.init)
    }

    private func readLittleEndianUInt32DataProperty(_ key: String, from entry: io_registry_entry_t) -> UInt32? {
        guard let data = IORegistryEntryCreateCFProperty(
            entry,
            key as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() as? Data,
        data.count >= 4 else {
            return nil
        }
        return data.withUnsafeBytes { raw in
            raw.loadUnaligned(as: UInt32.self).littleEndian
        }
    }

    private func registryEntryID(_ entry: io_registry_entry_t) -> UInt64? {
        var entryID: UInt64 = 0
        guard IORegistryEntryGetRegistryEntryID(entry, &entryID) == KERN_SUCCESS else {
            return nil
        }
        return entryID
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

    private func readUInt64Property(_ key: String, from entry: io_registry_entry_t) -> UInt64? {
        guard let value = IORegistryEntryCreateCFProperty(
            entry,
            key as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() else {
            return nil
        }
        return (value as? NSNumber)?.uint64Value
    }

    private func readStringProperty(_ key: String, from entry: io_registry_entry_t) -> String? {
        IORegistryEntryCreateCFProperty(
            entry,
            key as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() as? String
    }

    private func readDataProperty(_ key: String, from entry: io_registry_entry_t) -> Data? {
        IORegistryEntryCreateCFProperty(
            entry,
            key as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() as? Data
    }

    private func readStringArrayProperty(_ key: String, from entry: io_registry_entry_t) -> [String] {
        IORegistryEntryCreateCFProperty(
            entry,
            key as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() as? [String] ?? []
    }

    private func readIsRotationalMedium(from entry: io_registry_entry_t) -> Bool {
        guard let characteristics = IORegistryEntryCreateCFProperty(
            entry,
            "Device Characteristics" as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() as? [String: Any] else {
            return false
        }
        return (characteristics["Medium Type"] as? String) == "Rotational"
    }

    private func readOptionalBoolProperty(_ key: String, from entry: io_registry_entry_t) -> Bool? {
        guard let value = IORegistryEntryCreateCFProperty(
            entry,
            key as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() else {
            return nil
        }
        return (value as? NSNumber)?.boolValue
    }
}
