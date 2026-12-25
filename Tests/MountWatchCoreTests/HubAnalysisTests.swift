import Foundation
import Testing
@testable import MountWatchCore

private final class HubTestScanner: ProcessScanning, @unchecked Sendable {
    var processes: [FsckProcessInfo] = []
    func scanFsckProcesses() -> [FsckProcessInfo] { processes }
}

private final class HubTestCatalog: DiskCatalogProviding, @unchecked Sendable {
    var volumes: [DiskVolumeInfo] = []
    func currentVolumes() -> [DiskVolumeInfo] { volumes }
    func volume(forBSDName bsdName: String) -> DiskVolumeInfo? {
        volumes.first { $0.bsdName == bsdName }
    }
    func start(onChange: @escaping @Sendable () -> Void) {}
    func stop() {}
}

private final class HubTestStatsReader: DiskStatsReading, @unchecked Sendable {
    func readStats(forWholeDiskBSDName wholeDiskBSDName: String, at timestamp: Date) -> IOBlockStorageStats? {
        nil
    }
}

private final class HubTestSleepPreventer: SleepPreventing, @unchecked Sendable {
    var isAssertionActive: Bool = false
    func setActive(_ active: Bool, reason: String) {
        isAssertionActive = active
    }
}

private final class HubTestLinkReader: USBLinkReading, @unchecked Sendable {
    var links: [String: DiskLinkInfo] = [:]
    func readLinkInfo(forWholeDiskBSDName wholeDiskBSDName: String, protocolHint: String?) -> DiskLinkInfo? {
        links[wholeDiskBSDName]
    }
}

private final class HubTestHubReader: USBHubReading, @unchecked Sendable {
    var reports: [USBHubReport] = []
    func analyzeHubs(
        forExternalVolumes volumes: [DiskVolumeInfo],
        activeFsckWholeDisks: Set<String>
    ) -> [USBHubReport] {
        reports
    }
}

@Suite("USB Hub Analysis")
struct HubAnalysisTests {
    @Test("Dual-path USB-C hub fixture aggregates power, excludes empty ports, and avoids false multi-drive caution at 44% load")
    func dualPathUSBCHubFixture() {
        let ssDrive = USBHubDeviceNode(
            id: "0x02200000",
            name: "SanDisk 3.2Gen1",
            vendorName: "USB",
            vendorID: 0x0781,
            productID: 0x55A9,
            speedLabel: "5 Gbps",
            isDegradedUSB2: false,
            portNumber: 2,
            allocatedMilliAmps: 896,
            portLimitMilliAmps: 3000,
            isStorageDrive: true,
            wholeDiskBSDName: "disk4",
            volumeDisplayName: "SanDisk 3.2Gen1",
            portFaults: USBPortFaultStats(connectCount: 4)
        )

        let cruzer = USBHubDeviceNode(
            id: "0x02130000",
            name: "Cruzer Blade",
            vendorName: "SanDisk",
            vendorID: 0x0781,
            productID: 0x5567,
            speedLabel: "480 Mbps",
            isDegradedUSB2: true,
            portNumber: 3,
            allocatedMilliAmps: 224,
            portLimitMilliAmps: 500,
            isStorageDrive: true,
            wholeDiskBSDName: "disk5",
            volumeDisplayName: "Cruzer Blade",
            portFaults: USBPortFaultStats(connectCount: 1)
        )

        let billboard = USBHubDeviceNode(
            id: "0x02120000",
            name: "USB BillBoard",
            vendorName: "GsCooLink",
            vendorID: 0x3679,
            productID: 0x0000,
            speedLabel: "12 Mbps",
            isDegradedUSB2: true,
            portNumber: 2,
            allocatedMilliAmps: 100,
            portLimitMilliAmps: 500,
            isBillboard: true,
            portFaults: USBPortFaultStats(connectCount: 1)
        )

        let usb2Hub = USBHubDeviceNode(
            id: "0x02100000",
            name: "USB2.0 HUB",
            vendorID: 0x1A40,
            productID: 0x0101,
            speedLabel: "480 Mbps",
            isDegradedUSB2: true,
            portNumber: 1,
            allocatedMilliAmps: 100,
            portLimitMilliAmps: 3000,
            isHub: true,
            hubPortCount: 4,
            occupiedPortCount: 2,
            portFaults: USBPortFaultStats(connectCount: 2),
            children: [billboard, cruzer]
        )

        let snapshot = USBHubSnapshot(
            id: "usbc-port-3",
            displayName: "GsCooLink USB-C Hub",
            macPortLabel: "Port-USB-C@3",
            usbCPortNumber: 3,
            powerMode: .busPoweredNoPD,
            portCurrentLimitMilliAmps: 3000,
            displayPortCapable: true,
            displayPortActive: false,
            plugEventCount: 8,
            controllerOvercurrentCount: 0,
            rootNodes: [usb2Hub, ssDrive],
            hasActiveFsckOnHub: false
        )

        let report = HubHealthEvaluator.evaluate(snapshot)
        #expect(report.totalAllocatedMilliAmps == 1320)
        #expect(report.attachedWholeDiskBSDNames == ["disk5", "disk4"])
        #expect(report.maxHubDepth == 1)
        #expect(report.totalFaults.totalFaults == 0)
        #expect(report.overallSeverity == .caution)

        let codes = Set(report.findings.map(\.code))
        #expect(!codes.contains("bus_powered_multi_drive"))
        #expect(!codes.contains("power_budget_high"))
        #expect(codes.contains("usb2_hub_bottleneck"))

        let bottleneck = report.findings.first { $0.code == "usb2_hub_bottleneck" }
        #expect(bottleneck?.detail.contains("5+ Gbps USB 3 port") == true)
        #expect(report.diagnosticText.contains("1,320 / 3,000 mA"))
    }

    @Test("Overcurrent and bus faults aggregate without double-counting and mark report critical")
    func overcurrentAndBusFaultsAreCritical() {
        let drive = USBHubDeviceNode(
            id: "0x02130000",
            name: "Rugged USB-C",
            speedLabel: "480 Mbps",
            isDegradedUSB2: true,
            portNumber: 1,
            allocatedMilliAmps: 450,
            portLimitMilliAmps: 500,
            isStorageDrive: true,
            wholeDiskBSDName: "disk4",
            portFaults: USBPortFaultStats(
                overcurrentCount: 1,
                enumerationFailureCount: 2,
                addressFailureCount: 0,
                eof2ViolationCount: 1,
                linkErrorCount: 3,
                connectCount: 4
            )
        )

        let hub = USBHubDeviceNode(
            id: "0x02100000",
            name: "USB2.0 HUB",
            speedLabel: "480 Mbps",
            isDegradedUSB2: true,
            allocatedMilliAmps: 100,
            portLimitMilliAmps: 3000,
            isHub: true,
            children: [drive]
        )

        let snapshot = USBHubSnapshot(
            id: "usbc-port-3",
            displayName: "USB-C Hub",
            macPortLabel: "Port-USB-C@3",
            usbCPortNumber: 3,
            powerMode: .busPoweredNoPD,
            portCurrentLimitMilliAmps: 3000,
            controllerOvercurrentCount: 1,
            rootNodes: [hub]
        )

        let report = HubHealthEvaluator.evaluate(snapshot)
        #expect(report.overallSeverity == .critical)
        // max(portOvercurrent=1, controllerOvercurrent=1) avoids double-counting
        #expect(report.totalFaults.overcurrentCount == 1)
        #expect(report.totalFaults.linkErrorCount == 3)
        #expect(report.totalFaults.enumerationFailureCount == 2)
        #expect(report.totalFaults.eof2ViolationCount == 1)
        #expect(report.statusBadgeLabel == "Bus Faults")

        let codes = Set(report.findings.map(\.code))
        #expect(codes.contains("overcurrent"))
        #expect(codes.contains("bus_faults"))
        #expect(report.findings.first { $0.code == "bus_faults" }?.detail.contains("overcurrent") == false)
        #expect(codes.contains("power_budget_high"))
    }

    @Test("Fault counters from before watching are history, new ones are current for a day")
    func faultTrackerSplitsCurrentFromEarlier() {
        let tracker = USBFaultTracker()
        let start = Date(timeIntervalSince1970: 1_000_000)
        let old = USBPortFaultStats(overcurrentCount: 1, enumerationFailureCount: 5, connectCount: 78)
        tracker.startWatching(portID: 1, stats: old, now: start)

        var result = tracker.split(portID: 1, stats: old, now: start.addingTimeInterval(5))
        #expect(result.current.totalFaults == 0)
        #expect(result.earlier.overcurrentCount == 1)
        #expect(result.earlier.enumerationFailureCount == 5)

        let new = USBPortFaultStats(overcurrentCount: 2, enumerationFailureCount: 5, connectCount: 79)
        let faultDate = start.addingTimeInterval(3 * 86_400)
        result = tracker.split(portID: 1, stats: new, now: faultDate)
        #expect(result.current.overcurrentCount == 1)
        #expect(result.current.enumerationFailureCount == 0)
        #expect(result.earlier.totalFaults == 6)

        result = tracker.split(portID: 1, stats: new, now: faultDate.addingTimeInterval(86_399))
        #expect(result.current.overcurrentCount == 1)
        result = tracker.split(portID: 1, stats: new, now: faultDate.addingTimeInterval(86_400))
        #expect(result.current.totalFaults == 0)
        #expect(result.earlier.totalFaults == 7)

        // A hub plugged in later brings new ports, and a counter that restarts is counted from zero.
        #expect(tracker.split(portID: 2, stats: USBPortFaultStats(linkErrorCount: 3), now: start).current.linkErrorCount == 3)
        result = tracker.split(portID: 1, stats: USBPortFaultStats(linkErrorCount: 1), now: faultDate.addingTimeInterval(90_000))
        #expect(result.current.linkErrorCount == 1)
        #expect(result.earlier.totalFaults == 0)
    }

    @Test("Earlier faults are a note without a warning, and an overcurrent is reported once")
    func earlierFaultsDoNotWarn() {
        let drive = USBHubDeviceNode(
            id: "0x01", name: "SSD", speedLabel: "5 Gbps", portNumber: 1, allocatedMilliAmps: 100,
            portLimitMilliAmps: 3000, isStorageDrive: true, wholeDiskBSDName: "disk4"
        )
        func report(current: Int, earlier: USBPortFaultStats) -> USBHubReport {
            HubHealthEvaluator.evaluate(USBHubSnapshot(
                id: "usbc-port-1", displayName: "Hub", macPortLabel: "Port-USB-C@1", powerMode: .busPoweredNoPD,
                portCurrentLimitMilliAmps: 3000, controllerOvercurrentCount: current, earlierFaults: earlier, rootNodes: [drive]
            ))
        }

        let old = report(current: 0, earlier: USBPortFaultStats(overcurrentCount: 1, enumerationFailureCount: 5))
        #expect(old.overallSeverity == .ok)
        #expect(old.powerBudgetSeverity == .ok)
        #expect(old.findings.isEmpty)
        #expect(old.diagnosticText.contains("Earlier since the Mac started: 1 overcurrent · 5 enum fails"))

        let new = report(current: 1, earlier: .zero)
        #expect(new.overallSeverity == .critical)
        #expect(new.findings.map(\.code) == ["overcurrent"])
        #expect(new.earlierFaultsNote == nil)
    }

    @Test("Root lane heading names the USB generation of the drive next to a hub", arguments: [
        ("480 Mbps", "USB 2.0 Root (480 Mbps)"),
        ("5 Gbps", "USB 3 Root (5 Gbps)"),
    ])
    func rootLaneNamesUSBGeneration(speed: String, heading: String) {
        let drive = USBHubDeviceNode(
            id: "0x01", name: "Stick", speedLabel: speed, isDegradedUSB2: speed == "480 Mbps",
            isStorageDrive: true, wholeDiskBSDName: "disk4"
        )
        let hub = USBHubDeviceNode(id: "0x02", name: "USB2.0 HUB", speedLabel: "480 Mbps", isDegradedUSB2: true, isHub: true)
        let report = HubHealthEvaluator.evaluate(USBHubSnapshot(
            id: "usbc-port-1", displayName: "Hub", powerMode: .busPoweredNoPD, rootNodes: [drive, hub]
        ))
        let tree = StorageTopologyTreeBuilder.buildTree(
            hubReports: [report], externalVolumes: [], diskStats: [:], diskLinks: [:], activeSessions: []
        )
        let headings = tree.flatMap(\.children).flatMap(\.children).compactMap { node -> String? in
            if case .usbRootLane(let label, _) = node.kind { return label }
            return nil
        }
        #expect(headings == [heading])
    }

    @Test("Link badge names the USB generation by its speed")
    func badgeNamesUSBGeneration() {
        func badge(_ speed: String) -> String {
            DiskLinkInfo(
                wholeDiskBSDName: "disk4", protocolName: "USB", usbSpeedLabel: speed,
                isDegradedUSB2: false, isUSB4Tunnel: false, busCurrentMilliAmps: nil
            ).badgeText
        }
        #expect(badge("480 Mbps") == "USB 2.0 (480 Mbps)")
        #expect(badge("5 Gbps") == "USB 3 (5 Gbps)")
    }

    @Test("USB-C PD active hub with two 5 Gbps drives stays healthy")
    func usbCPDActiveHubAvoidsBusPoweredContention() {
        let drive1 = USBHubDeviceNode(
            id: "0x02210000",
            name: "SSD A",
            speedLabel: "5 Gbps",
            allocatedMilliAmps: 896,
            portLimitMilliAmps: 900,
            isStorageDrive: true,
            wholeDiskBSDName: "disk4"
        )
        let drive2 = USBHubDeviceNode(
            id: "0x02220000",
            name: "SSD B",
            speedLabel: "10 Gbps",
            allocatedMilliAmps: 896,
            portLimitMilliAmps: 900,
            isStorageDrive: true,
            wholeDiskBSDName: "disk5"
        )
        let hub = USBHubDeviceNode(
            id: "0x02200000",
            name: "CalDigit TS4 Hub",
            speedLabel: "10 Gbps",
            allocatedMilliAmps: 0,
            portLimitMilliAmps: 3000,
            isHub: true,
            children: [drive1, drive2]
        )

        let snapshot = USBHubSnapshot(
            id: "usbc-port-2",
            displayName: "CalDigit TS4 Hub",
            macPortLabel: "Port-USB-C@2",
            usbCPortNumber: 2,
            powerMode: .usbCPDActive,
            portCurrentLimitMilliAmps: 3000,
            rootNodes: [hub]
        )

        let report = HubHealthEvaluator.evaluate(snapshot)
        #expect(report.overallSeverity == .ok)
        #expect(report.findings.isEmpty)
        #expect(report.statusBadgeLabel == "Healthy")
    }

    @Test("Daisy-chained hub and active fsck on shared hub emit dedicated warnings")
    func daisyChainedHubAndActiveFsckWarning() {
        let drive = USBHubDeviceNode(
            id: "0x02131000",
            name: "Archive HDD",
            speedLabel: "5 Gbps",
            allocatedMilliAmps: 500,
            portLimitMilliAmps: 900,
            isStorageDrive: true,
            wholeDiskBSDName: "disk4"
        )
        let drive2 = USBHubDeviceNode(
            id: "0x02140000",
            name: "Thumb Drive",
            speedLabel: "5 Gbps",
            allocatedMilliAmps: 200,
            portLimitMilliAmps: 900,
            isStorageDrive: true,
            wholeDiskBSDName: "disk5"
        )
        let innerHub = USBHubDeviceNode(
            id: "0x02130000",
            name: "Desk Hub",
            speedLabel: "5 Gbps",
            allocatedMilliAmps: 100,
            isHub: true,
            children: [drive]
        )
        let outerHub = USBHubDeviceNode(
            id: "0x02100000",
            name: "Travel Dock",
            speedLabel: "5 Gbps",
            allocatedMilliAmps: 100,
            isHub: true,
            children: [innerHub, drive2]
        )

        let snapshot = USBHubSnapshot(
            id: "usbc-port-3",
            displayName: "Travel Dock",
            macPortLabel: "Port-USB-C@3",
            powerMode: .selfPowered,
            rootNodes: [outerHub],
            hasActiveFsckOnHub: true
        )

        let report = HubHealthEvaluator.evaluate(snapshot)
        #expect(report.maxHubDepth == 2)
        let codes = Set(report.findings.map(\.code))
        #expect(codes.contains("daisy_chained"))
        #expect(codes.contains("active_fsck_shared_hub"))
    }

    @Test("CheckCoordinator passes hubReports and enriches DiskLinkInfo")
    func coordinatorIntegrationAndLinkEnrichment() {
        let scanner = HubTestScanner()
        let catalog = HubTestCatalog()
        let stats = HubTestStatsReader()
        let sleep = HubTestSleepPreventer()
        let linkReader = HubTestLinkReader()
        let hubReader = HubTestHubReader()

        catalog.volumes = [
            DiskVolumeInfo(
                bsdName: "disk4s1",
                wholeDiskBSDName: "disk4",
                volumeName: "Cruzer Blade",
                deviceVendor: "SanDisk",
                deviceModel: "Cruzer Blade",
                mediaSizeBytes: 32_000_000_000,
                filesystemKind: "exfat",
                volumePath: URL(fileURLWithPath: "/Volumes/Cruzer Blade"),
                volumeUUID: nil,
                isInternal: false,
                isMountable: true,
                isWholeDisk: false,
                isWritable: true,
                protocolName: "USB",
                isBrowsable: true
            )
        ]

        linkReader.links["disk4"] = DiskLinkInfo(
            wholeDiskBSDName: "disk4",
            protocolName: "USB",
            usbSpeedLabel: "480 Mbps",
            isDegradedUSB2: true,
            isUSB4Tunnel: false,
            busCurrentMilliAmps: 224
        )

        let cruzerNode = USBHubDeviceNode(
            id: "0x02130000",
            name: "Cruzer Blade",
            speedLabel: "480 Mbps",
            isDegradedUSB2: true,
            allocatedMilliAmps: 224,
            portLimitMilliAmps: 500,
            isStorageDrive: true,
            wholeDiskBSDName: "disk4",
            volumeDisplayName: "Cruzer Blade"
        )
        let hubNode = USBHubDeviceNode(
            id: "0x02100000",
            name: "USB2.0 HUB",
            speedLabel: "480 Mbps",
            isDegradedUSB2: true,
            allocatedMilliAmps: 100,
            isHub: true,
            children: [cruzerNode]
        )
        hubReader.reports = [
            HubHealthEvaluator.evaluate(
                USBHubSnapshot(
                    id: "usbc-port-3",
                    displayName: "GsCooLink USB-C Hub",
                    macPortLabel: "Port-USB-C@3",
                    usbCPortNumber: 3,
                    powerMode: .busPoweredNoPD,
                    portCurrentLimitMilliAmps: 3000,
                    rootNodes: [hubNode]
                )
            )
        ]

        let coordinator = CheckCoordinator(
            processScanner: scanner,
            diskCatalog: catalog,
            statsReader: stats,
            sleepPreventer: sleep,
            usbLinkReader: linkReader,
            hubReader: hubReader
        )

        let tick = coordinator.tick()
        #expect(tick.hubReports.count == 1)
        let enriched = tick.externalDiskLinks["disk4"]
        #expect(enriched?.hubName == "USB2.0 HUB")
        #expect(enriched?.hubDepth == 1)
        #expect(enriched?.macPortLabel == "Port-USB-C@3")
        #expect(enriched?.badgeText.contains("via Hub") == true)
    }

    @Test("Unified topology tree matches dual-path GsCooLink hub layout")
    func unifiedTreeMatchesDualPathGsCooLinkLayout() {
        let ssDriveNode = USBHubDeviceNode(
            id: "0x02200000",
            name: "SanDisk 3.2Gen1",
            speedLabel: "5 Gbps",
            isDegradedUSB2: false,
            portNumber: 2,
            allocatedMilliAmps: 896,
            portLimitMilliAmps: 3000,
            isStorageDrive: true,
            wholeDiskBSDName: "disk4",
            volumeDisplayName: "USBDRIVE"
        )
        let cruzerNode = USBHubDeviceNode(
            id: "0x02130000",
            name: "Cruzer Blade",
            speedLabel: "480 Mbps",
            isDegradedUSB2: true,
            portNumber: 3,
            allocatedMilliAmps: 224,
            portLimitMilliAmps: 500,
            isStorageDrive: true,
            wholeDiskBSDName: "disk9",
            volumeDisplayName: "USB128"
        )
        let billboard = USBHubDeviceNode(
            id: "0x02120000",
            name: "USB BillBoard",
            speedLabel: "12 Mbps",
            isDegradedUSB2: true,
            portNumber: 2,
            allocatedMilliAmps: 100,
            portLimitMilliAmps: 500,
            isBillboard: true
        )
        let usb2Hub = USBHubDeviceNode(
            id: "0x02100000",
            name: "USB2.0 HUB",
            speedLabel: "480 Mbps",
            isDegradedUSB2: true,
            portNumber: 1,
            allocatedMilliAmps: 100,
            portLimitMilliAmps: 3000,
            isHub: true,
            hubPortCount: 4,
            occupiedPortCount: 2,
            children: [billboard, cruzerNode]
        )

        let report = HubHealthEvaluator.evaluate(
            USBHubSnapshot(
                id: "usbc-port-3",
                displayName: "GsCooLink USB-C Hub",
                macPortLabel: "Port-USB-C@3",
                usbCPortNumber: 3,
                powerMode: .busPoweredNoPD,
                portCurrentLimitMilliAmps: 3000,
                rootNodes: [usb2Hub, ssDriveNode]
            )
        )

        let vol4 = DiskVolumeInfo(
            bsdName: "disk4s1",
            wholeDiskBSDName: "disk4",
            volumeName: "USBDRIVE",
            deviceVendor: "USB",
            deviceModel: "SanDisk 3.2Gen1",
            mediaSizeBytes: 123_050_000_000,
            filesystemKind: "hfs",
            volumePath: URL(fileURLWithPath: "/Volumes/USBDRIVE"),
            volumeUUID: nil,
            isInternal: false,
            isMountable: true,
            isWholeDisk: false,
            isWritable: true,
            protocolName: "USB"
        )
        let vol9 = DiskVolumeInfo(
            bsdName: "disk9s1",
            wholeDiskBSDName: "disk9",
            volumeName: "USB128",
            deviceVendor: "SanDisk",
            deviceModel: "Cruzer Blade",
            mediaSizeBytes: 125_460_000_000,
            filesystemKind: "hfs",
            volumePath: URL(fileURLWithPath: "/Volumes/USB128"),
            volumeUUID: nil,
            isInternal: false,
            isMountable: true,
            isWholeDisk: false,
            isWritable: true,
            protocolName: "USB"
        )

        let tree = StorageTopologyTreeBuilder.buildTree(
            hubReports: [report],
            externalVolumes: [vol4, vol9],
            diskStats: [:],
            diskLinks: [:],
            activeSessions: []
        )

        #expect(tree.count == 1)
        let macNode = tree[0]
        if case .macPort(let label, let total, let limit) = macNode.kind {
            #expect(label == "Port-USB-C@3 (Mac)")
            #expect(total == 1320)
            #expect(limit == 3000)
        } else {
            Issue.record("Expected macPort root node")
        }

        #expect(macNode.children.count == 1)
        let enclosure = macNode.children[0]
        #expect(enclosure.children.count == 2)

        let lane = enclosure.children[0]
        if case .usbRootLane(let laneLabel, _) = lane.kind {
            #expect(laneLabel == "USB 3 Root (5 Gbps)")
        } else {
            Issue.record("Expected usbRootLane")
        }
        #expect(lane.pipeStyle == .highSpeed)
        #expect(lane.children.count == 1)
        #expect(lane.children[0].pipeStyle == .highSpeed)

        let subHub = enclosure.children[1]
        if case .subHub(let name, _, let occ, let totalPorts, let isBottleneck, _) = subHub.kind {
            #expect(name == "USB2.0 HUB")
            #expect(occ == 2)
            #expect(totalPorts == 4)
            #expect(isBottleneck == true)
        } else {
            Issue.record("Expected subHub")
        }
        #expect(subHub.pipeStyle == .bottleneck)
        #expect(subHub.children.count == 3)
        #expect(subHub.children[0].pipeStyle == .muted) // USB BillBoard
        #expect(subHub.children[1].pipeStyle == .bottleneck) // disk9
        if case .openPorts(let openCount, let speedLabel, let isSuperSpeed) = subHub.children[2].kind {
            #expect(openCount == 2)
            #expect(speedLabel == "480 Mbps")
            #expect(isSuperSpeed == false)
        } else {
            Issue.record("Expected openPorts leaf")
        }
    }

    @Test("Active fsck propagates pulsing pipe style from root to leaf without affecting sibling lane")
    func activeFsckTracesPulsingPipeFromRootToLeaf() {
        let ssDriveNode = USBHubDeviceNode(
            id: "0x02200000",
            name: "SanDisk 3.2Gen1",
            speedLabel: "5 Gbps",
            allocatedMilliAmps: 896,
            portLimitMilliAmps: 3000,
            isStorageDrive: true,
            wholeDiskBSDName: "disk4"
        )
        let cruzerNode = USBHubDeviceNode(
            id: "0x02130000",
            name: "Cruzer Blade",
            speedLabel: "480 Mbps",
            isDegradedUSB2: true,
            allocatedMilliAmps: 224,
            portLimitMilliAmps: 500,
            isStorageDrive: true,
            wholeDiskBSDName: "disk9"
        )
        let usb2Hub = USBHubDeviceNode(
            id: "0x02100000",
            name: "USB2.0 HUB",
            speedLabel: "480 Mbps",
            isDegradedUSB2: true,
            allocatedMilliAmps: 100,
            isHub: true,
            children: [cruzerNode]
        )

        let report = HubHealthEvaluator.evaluate(
            USBHubSnapshot(
                id: "usbc-port-3",
                displayName: "GsCooLink USB-C Hub",
                macPortLabel: "Port-USB-C@3",
                powerMode: .busPoweredNoPD,
                portCurrentLimitMilliAmps: 3000,
                rootNodes: [usb2Hub, ssDriveNode],
                hasActiveFsckOnHub: true
            )
        )

        let vol9 = DiskVolumeInfo(
            bsdName: "disk9s1",
            wholeDiskBSDName: "disk9",
            volumeName: "USB128",
            deviceVendor: "SanDisk",
            deviceModel: "Cruzer Blade",
            mediaSizeBytes: 125_460_000_000,
            filesystemKind: "exfat",
            volumePath: nil,
            volumeUUID: nil,
            isInternal: false,
            isMountable: true,
            isWholeDisk: false,
            isWritable: true,
            protocolName: "USB"
        )
        let session = ActiveCheckSession(
            process: FsckProcessInfo(
                pid: 8001,
                ppid: 1,
                executableName: "fsck_exfat",
                filesystemDisplayName: "exFAT",
                mode: .autoRepair,
                targetPartitionBSDName: "disk9s1",
                wholeDiskBSDName: "disk9",
                cpuPercent: 12.0,
                elapsedSeconds: 30,
                processState: "R",
                rawCommand: "fsck_exfat -y /dev/rdisk9s1",
                isSystemTriggered: true
            ),
            volume: vol9,
            detectedAt: Date(),
            latestStats: nil,
            readBytesPerSecond: 10_000_000,
            writeBytesPerSecond: 0,
            iops: 80,
            throughputHistory: [],
            health: .healthy,
            lastIOActivityAt: Date()
        )

        let tree = StorageTopologyTreeBuilder.buildTree(
            hubReports: [report],
            externalVolumes: [vol9],
            diskStats: [:],
            diskLinks: [:],
            activeSessions: [session]
        )

        let macNode = tree[0]
        let enclosure = macNode.children[0]
        let lane = enclosure.children[0]
        let subHub = enclosure.children[1]
        #expect(macNode.pipeStyle == .activeScan)
        #expect(enclosure.pipeStyle == .activeScan)
        #expect(subHub.pipeStyle == .activeScan)
        #expect(subHub.children[0].pipeStyle == .activeScan)
        #expect(lane.pipeStyle == .highSpeed)
    }

    @Test("Multi-volume APFS container nests volume leaves under physical disk")
    func multiVolumeAPFSContainerNestsVolumeLeavesUnderPhysicalDisk() {
        let mediaVol = DiskVolumeInfo(
            bsdName: "disk4s1",
            wholeDiskBSDName: "disk4",
            volumeName: "Media",
            deviceVendor: "Samsung",
            deviceModel: "T7",
            mediaSizeBytes: 1_000_000_000_000,
            filesystemKind: "apfs",
            volumePath: URL(fileURLWithPath: "/Volumes/Media"),
            volumeUUID: nil,
            isInternal: false,
            isMountable: true,
            isWholeDisk: false,
            isWritable: true,
            protocolName: "USB"
        )
        let backupVol = DiskVolumeInfo(
            bsdName: "disk4s2",
            wholeDiskBSDName: "disk4",
            volumeName: "Backup",
            deviceVendor: "Samsung",
            deviceModel: "T7",
            mediaSizeBytes: 1_000_000_000_000,
            filesystemKind: "apfs",
            volumePath: nil,
            volumeUUID: nil,
            isInternal: false,
            isMountable: true,
            isWholeDisk: false,
            isWritable: true,
            protocolName: "USB"
        )
        let backupSession = ActiveCheckSession(
            process: FsckProcessInfo(
                pid: 9001,
                ppid: 1,
                executableName: "fsck_apfs",
                filesystemDisplayName: "APFS",
                mode: .autoRepair,
                targetPartitionBSDName: "disk4s2",
                wholeDiskBSDName: "disk4",
                cpuPercent: 20.0,
                elapsedSeconds: 45,
                processState: "R",
                rawCommand: "fsck_apfs -y /dev/rdisk4s2",
                isSystemTriggered: true
            ),
            volume: backupVol,
            detectedAt: Date(),
            latestStats: nil,
            readBytesPerSecond: 40_000_000,
            writeBytesPerSecond: 0,
            iops: 300,
            throughputHistory: [],
            health: .healthy,
            lastIOActivityAt: Date()
        )

        let tree = StorageTopologyTreeBuilder.buildTree(
            hubReports: [],
            externalVolumes: [mediaVol, backupVol],
            diskStats: [:],
            diskLinks: [
                "disk4": DiskLinkInfo(
                    wholeDiskBSDName: "disk4",
                    protocolName: "USB",
                    usbSpeedLabel: "10 Gbps",
                    isDegradedUSB2: false,
                    isUSB4Tunnel: false,
                    busCurrentMilliAmps: 896,
                    macPortLabel: "Port-USB-C@1",
                    portCurrentLimitMilliAmps: 3000
                )
            ],
            activeSessions: [backupSession]
        )

        #expect(tree.count == 1)
        let macNode = tree[0]
        if case .macPort(let label, let total, let limit) = macNode.kind {
            #expect(label == "Port-USB-C@1 (Mac)")
            #expect(total == 896)
            #expect(limit == 3000)
        } else {
            Issue.record("Expected macPort node")
        }
        #expect(macNode.children.count == 1)
        let diskNode = macNode.children[0]
        #expect(diskNode.pipeStyle == .activeScan)
        #expect(diskNode.children.count == 2)
        #expect(diskNode.children[0].pipeStyle == .activeScan)
        #expect(diskNode.children[1].pipeStyle == .activeScan)
    }

    @Test("Direct-attached drive groups under its Mac port without a hub enclosure")
    func directAttachedDriveGroupsUnderMacPortWithoutHub() {
        let vol = DiskVolumeInfo(
            bsdName: "disk7s1",
            wholeDiskBSDName: "disk7",
            volumeName: "FastSSD",
            deviceVendor: "OWC",
            deviceModel: "Envoy",
            mediaSizeBytes: 500_000_000_000,
            filesystemKind: "apfs",
            volumePath: URL(fileURLWithPath: "/Volumes/FastSSD"),
            volumeUUID: nil,
            isInternal: false,
            isMountable: true,
            isWholeDisk: false,
            isWritable: true,
            protocolName: "USB"
        )

        let tree = StorageTopologyTreeBuilder.buildTree(
            hubReports: [],
            externalVolumes: [vol],
            diskStats: [:],
            diskLinks: [
                "disk7": DiskLinkInfo(
                    wholeDiskBSDName: "disk7",
                    protocolName: "USB",
                    usbSpeedLabel: "10 Gbps",
                    isDegradedUSB2: false,
                    isUSB4Tunnel: false,
                    busCurrentMilliAmps: 900,
                    macPortLabel: "Port-USB-C@2",
                    portCurrentLimitMilliAmps: 3000
                )
            ],
            activeSessions: []
        )

        #expect(tree.count == 1)
        #expect(tree[0].pipeStyle == .highSpeed)
        #expect(tree[0].children.count == 1)
        if case .physicalDisk(let bsd, let name, _, _, _, _, _, _, _, _, _, _, _, _) = tree[0].children[0].kind {
            #expect(bsd == "disk7")
            #expect(name == "FastSSD")
        } else {
            Issue.record("Expected direct physicalDisk child")
        }
    }

    @Test("APFS physical stores, containers, whole-disk schemes, and EFI partitions are filtered out")
    func apfsPhysicalStoresContainersAndVirtualSchemesAreFilteredOut() {
        let scanner = HubTestScanner()
        let catalog = HubTestCatalog()
        let stats = HubTestStatsReader()
        let sleep = HubTestSleepPreventer()

        let backingWhole = DiskVolumeInfo(
            bsdName: "disk5",
            wholeDiskBSDName: "disk5",
            volumeName: nil,
            deviceVendor: "Apple",
            deviceModel: "Disk Image",
            mediaSizeBytes: 9_120_000_000,
            filesystemKind: nil,
            volumePath: nil,
            volumeUUID: nil,
            isInternal: false,
            isMountable: false,
            isWholeDisk: true,
            isWritable: false,
            protocolName: "Disk Image",
            isBrowsable: false,
            mediaContent: "GUID_partition_scheme",
            isLeaf: false
        )
        let apfsPhysicalStore = DiskVolumeInfo(
            bsdName: "disk5s1",
            wholeDiskBSDName: "disk5",
            volumeName: nil,
            deviceVendor: "Apple",
            deviceModel: "Disk Image",
            mediaSizeBytes: 9_120_000_000,
            filesystemKind: nil,
            volumePath: nil,
            volumeUUID: nil,
            isInternal: false,
            isMountable: true,
            isWholeDisk: false,
            isWritable: false,
            protocolName: "Disk Image",
            isBrowsable: false,
            mediaContent: "7C3457EF-0000-11AA-AA11-00306543ECAC",
            isLeaf: false
        )
        let apfsContainer = DiskVolumeInfo(
            bsdName: "disk6",
            wholeDiskBSDName: "disk6",
            volumeName: nil,
            deviceVendor: "Apple",
            deviceModel: "Disk Image",
            mediaSizeBytes: 9_120_000_000,
            filesystemKind: nil,
            volumePath: nil,
            volumeUUID: nil,
            isInternal: false,
            isMountable: false,
            isWholeDisk: true,
            isWritable: false,
            protocolName: "Disk Image",
            isBrowsable: false,
            mediaContent: "EF57347C-0000-11AA-AA11-00306543ECAC",
            isLeaf: false
        )
        let simulatorVolume = DiskVolumeInfo(
            bsdName: "disk6s1",
            wholeDiskBSDName: "disk6",
            volumeName: "iOS 18.4 Simulator",
            deviceVendor: "Apple",
            deviceModel: "Disk Image",
            mediaSizeBytes: 8_800_000_000,
            filesystemKind: "apfs",
            volumePath: URL(fileURLWithPath: "/Library/Developer/CoreSimulator/Volumes/iOS_22E238"),
            volumeUUID: nil,
            isInternal: false,
            isMountable: true,
            isWholeDisk: false,
            isWritable: false,
            protocolName: "Disk Image",
            isBrowsable: true,
            mediaContent: "41504653-0000-11AA-AA11-00306543ECAC",
            isLeaf: true
        )
        let efiSlice = DiskVolumeInfo(
            bsdName: "disk4s1",
            wholeDiskBSDName: "disk4",
            volumeName: "EFI",
            deviceVendor: "SanDisk",
            deviceModel: "Extreme",
            mediaSizeBytes: 209_715_200,
            filesystemKind: "msdos",
            volumePath: nil,
            volumeUUID: nil,
            isInternal: false,
            isMountable: true,
            isWholeDisk: false,
            isWritable: true,
            protocolName: "USB",
            isBrowsable: false,
            mediaContent: "C12A7328-F81F-11D2-BA4B-00A0C93EC93B",
            isLeaf: true
        )

        #expect(backingWhole.isNonMountableContainerOrScheme == true)
        #expect(apfsPhysicalStore.isNonMountableContainerOrScheme == true)
        #expect(apfsContainer.isNonMountableContainerOrScheme == true)
        #expect(efiSlice.isNonMountableContainerOrScheme == true)

        catalog.volumes = [backingWhole, apfsPhysicalStore, apfsContainer, simulatorVolume, efiSlice]

        let coordinator = CheckCoordinator(
            processScanner: scanner,
            diskCatalog: catalog,
            statsReader: stats,
            sleepPreventer: sleep
        )
        var settings = MountWatchSettings.defaultValue
        settings.includeMountedDiskImages = true
        coordinator.applySettings(settings)

        let tick = coordinator.tick()
        #expect(tick.externalVolumes.isEmpty)

        let tree = StorageTopologyTreeBuilder.buildTree(
            hubReports: [],
            externalVolumes: [backingWhole, apfsPhysicalStore, apfsContainer, efiSlice],
            diskStats: [:],
            diskLinks: [:],
            activeSessions: []
        )
        #expect(tree.isEmpty)
    }

    @Test("Real dirty unmounted exFAT leaf remains visible and mountable read-only")
    func realDirtyUnmountedExFATLeafRemainsVisibleAndMountable() {
        let dirtyExFAT = DiskVolumeInfo(
            bsdName: "disk4s1",
            wholeDiskBSDName: "disk4",
            volumeName: "LaCie",
            deviceVendor: "LaCie",
            deviceModel: "Rugged USB-C",
            mediaSizeBytes: 2_000_000_000_000,
            filesystemKind: "exfat",
            volumePath: nil,
            volumeUUID: "1D82CE02-3E17-34F0-8FA3-48549D6A6E10",
            isInternal: false,
            isMountable: true,
            isWholeDisk: false,
            isWritable: true,
            protocolName: "USB",
            isBrowsable: true,
            mediaContent: "Windows_NTFS",
            isLeaf: true
        )

        #expect(dirtyExFAT.isNonMountableContainerOrScheme == false)
        #expect(dirtyExFAT.isExternalUnmountedPartition == true)

        let scanner = HubTestScanner()
        let catalog = HubTestCatalog()
        catalog.volumes = [dirtyExFAT]
        let coordinator = CheckCoordinator(
            processScanner: scanner,
            diskCatalog: catalog,
            statsReader: HubTestStatsReader(),
            sleepPreventer: HubTestSleepPreventer()
        )
        let tick = coordinator.tick()
        #expect(tick.externalVolumes.count == 1)
        #expect(tick.externalVolumes[0].bsdName == "disk4s1")
    }

    @Test("DiskUtilMessageFormatter strips verbose CLI hints from diskutil errors")
    func diskUtilMessageFormatterStripsVerboseCLITips() {
        let raw = """
        Volume on disk5 failed to mount
        If it has a partitioning scheme, use "diskutil mountDisk"
        See "diskutil apfs list" for APFS containers.
        """
        #expect(DiskUtilMessageFormatter.conciseError(from: raw) == "Volume on disk5 failed to mount")
    }

    @Test("Native USB 2.0 drive (bcdUSB < 0x0300) does not trigger false USB 2.0 hub bottleneck")
    func nativeUSB2DriveDoesNotTriggerHubBottleneckWarning() {
        let ssDrive = USBHubDeviceNode(
            id: "0x02200000",
            name: "SanDisk 3.2Gen1",
            speedLabel: "5 Gbps",
            isDegradedUSB2: false,
            bcdUSB: 0x0320,
            portNumber: 2,
            allocatedMilliAmps: 896,
            portLimitMilliAmps: 3000,
            isStorageDrive: true,
            wholeDiskBSDName: "disk4",
            volumeDisplayName: "USBDRIVE"
        )
        let nativeUSB2Stick = USBHubDeviceNode(
            id: "0x02130000",
            name: "Cruzer Blade",
            speedLabel: "480 Mbps",
            isDegradedUSB2: true,
            bcdUSB: 0x0210,
            portNumber: 3,
            allocatedMilliAmps: 224,
            portLimitMilliAmps: 500,
            isStorageDrive: true,
            wholeDiskBSDName: "disk9",
            volumeDisplayName: "USB128"
        )
        let usb2Hub = USBHubDeviceNode(
            id: "0x02100000",
            name: "USB2.0 HUB",
            speedLabel: "480 Mbps",
            isDegradedUSB2: true,
            bcdUSB: 0x0200,
            portNumber: 1,
            allocatedMilliAmps: 100,
            portLimitMilliAmps: 3000,
            isHub: true,
            hubPortCount: 4,
            occupiedPortCount: 1,
            children: [nativeUSB2Stick]
        )

        let report = HubHealthEvaluator.evaluate(
            USBHubSnapshot(
                id: "usbc-port-3",
                displayName: "GsCooLink USB-C Hub",
                macPortLabel: "Port-USB-C@3",
                usbCPortNumber: 3,
                powerMode: .busPoweredNoPD,
                portCurrentLimitMilliAmps: 3000,
                rootNodes: [usb2Hub, ssDrive]
            )
        )

        let codes = Set(report.findings.map(\.code))
        #expect(!codes.contains("usb2_hub_bottleneck"))
        #expect(!codes.contains("bus_powered_multi_drive"))
        #expect(report.overallSeverity == .ok)
        #expect(report.findings.isEmpty)

        let tree = StorageTopologyTreeBuilder.buildTree(
            hubReports: [report],
            externalVolumes: [],
            diskStats: [:],
            diskLinks: [:],
            activeSessions: []
        )
        let subHub = tree[0].children[0].children[1]
        if case .subHub(_, _, _, _, let isBottleneck, _) = subHub.kind {
            #expect(isBottleneck == false)
        } else {
            Issue.record("Expected subHub")
        }
        #expect(subHub.children[0].pipeStyle == .highSpeed)
    }

    @Test("USB 3.x drive (bcdUSB >= 0x0300) behind USB 2.0 hub triggers bottleneck warning")
    func usb3DriveBehindUSB2HubTriggersBottleneckWarning() {
        let throttledUSB3Drive = USBHubDeviceNode(
            id: "0x02130000",
            name: "Portable SSD",
            speedLabel: "480 Mbps",
            isDegradedUSB2: true,
            bcdUSB: 0x0320,
            portNumber: 3,
            allocatedMilliAmps: 450,
            portLimitMilliAmps: 500,
            isStorageDrive: true,
            wholeDiskBSDName: "disk9",
            volumeDisplayName: "FastBackup"
        )
        let usb2Hub = USBHubDeviceNode(
            id: "0x02100000",
            name: "USB2.0 HUB",
            speedLabel: "480 Mbps",
            isDegradedUSB2: true,
            bcdUSB: 0x0200,
            portNumber: 1,
            allocatedMilliAmps: 100,
            portLimitMilliAmps: 3000,
            isHub: true,
            children: [throttledUSB3Drive]
        )

        let report = HubHealthEvaluator.evaluate(
            USBHubSnapshot(
                id: "usbc-port-3",
                displayName: "GsCooLink USB-C Hub",
                macPortLabel: "Port-USB-C@3",
                powerMode: .usbCPDActive,
                portCurrentLimitMilliAmps: 3000,
                rootNodes: [usb2Hub]
            )
        )

        let codes = Set(report.findings.map(\.code))
        #expect(codes.contains("usb2_hub_bottleneck"))

        let tree = StorageTopologyTreeBuilder.buildTree(
            hubReports: [report],
            externalVolumes: [],
            diskStats: [:],
            diskLinks: [:],
            activeSessions: []
        )
        let subHub = tree[0].children[0].children[0]
        if case .subHub(_, _, _, _, let isBottleneck, _) = subHub.kind {
            #expect(isBottleneck == true)
        } else {
            Issue.record("Expected subHub")
        }
        #expect(subHub.children[0].pipeStyle == .bottleneck)
    }

    @Test("USBHubReport preserves OEM name in diagnosticText when custom alias is set")
    func hubReportDiagnosticTextIncludesAliasAndOEM() {
        let report = HubHealthEvaluator.evaluate(
            USBHubSnapshot(
                id: "usbc-port-3",
                hardwareKey: "hub-cc-3679:0001-1a40:0101",
                displayName: "GsCooLink USB-C Hub",
                macPortLabel: "Port-USB-C@3",
                powerMode: .busPoweredNoPD,
                rootNodes: []
            )
        )

        #expect(report.effectiveHardwareKey == "hub-cc-3679:0001-1a40:0101")
        let aliasedText = report.diagnosticText(alias: "Hama USB-C Hub")
        #expect(aliasedText.contains("Hub: Hama USB-C Hub [OEM: GsCooLink USB-C Hub] (Port-USB-C@3)"))
        #expect(report.diagnosticText.contains("Hub: GsCooLink USB-C Hub (Port-USB-C@3)"))
    }

    @Test("USBLinkParser.detectUSB3Capability distinguishes swapped SanDisk 3.2Gen1 from Cruzer Blade")
    func usb3CapabilityDetectionDistinguishesSwappedSanDiskFromCruzerBlade() {
        // Exact live UsbDeviceSignature from SanDisk 3.2Gen1 running on USB 2.0 port (bcdUSB = 0x0210 = 528)
        let sanDiskUAS = Data([0x81, 0x07, 0xA9, 0x55, 0x00, 0x01, 0x08, 0x06, 0x50, 0x08, 0x06, 0x62])
        #expect(
            USBLinkParser.detectUSB3Capability(
                bcdUSB: 0x0210,
                negotiatedIsSuperSpeed: false,
                usbDeviceSignature: sanDiskUAS,
                productName: "SanDisk 3.2Gen1"
            ) == true
        )

        // Exact live UsbDeviceSignature from Cruzer Blade (bcdUSB = 0x0210 = 528, BOT protocol 08 06 50)
        let cruzerBOT = Data([0x81, 0x07, 0x67, 0x55, 0x00, 0x01, 0x08, 0x06, 0x50])
        #expect(
            USBLinkParser.detectUSB3Capability(
                bcdUSB: 0x0210,
                negotiatedIsSuperSpeed: false,
                usbDeviceSignature: cruzerBOT,
                productName: "Cruzer Blade"
            ) == false
        )

        // Learned drive key overrides even without UAS signature
        #expect(
            USBLinkParser.detectUSB3Capability(
                bcdUSB: 0x0210,
                negotiatedIsSuperSpeed: false,
                usbDeviceSignature: cruzerBOT,
                productName: "Portable Drive",
                knownUSB3Keys: ["SERIAL-999"],
                candidateKeys: ["SERIAL-999"]
            ) == true
        )
    }

    @Test("Port Swap optimization detected when USB 2.0 stick occupies 5 Gbps companion slot")
    func portSwapOptimizationDetectedWhenUSB2StickOccupiesSSPort() {
        let cruzerInSSSlot = USBHubDeviceNode(
            id: "0x02110000",
            name: "Cruzer Blade",
            speedLabel: "480 Mbps",
            isDegradedUSB2: true,
            bcdUSB: 0x0210,
            isUSB3Capable: false,
            portNumber: 1,
            allocatedMilliAmps: 224,
            portLimitMilliAmps: 500,
            isStorageDrive: true,
            wholeDiskBSDName: "disk9",
            volumeDisplayName: "USB128"
        )
        let sanDiskInUSB2Port = USBHubDeviceNode(
            id: "0x02130000",
            name: "SanDisk 3.2Gen1",
            speedLabel: "480 Mbps",
            isDegradedUSB2: true,
            bcdUSB: 0x0210,
            isUSB3Capable: true,
            portNumber: 3,
            allocatedMilliAmps: 224,
            portLimitMilliAmps: 500,
            isStorageDrive: true,
            wholeDiskBSDName: "disk4",
            volumeDisplayName: "USBDRIVE"
        )
        let usb2Hub = USBHubDeviceNode(
            id: "0x02100000",
            name: "USB2.0 HUB",
            speedLabel: "480 Mbps",
            isDegradedUSB2: true,
            bcdUSB: 0x0200,
            portNumber: 1,
            allocatedMilliAmps: 100,
            portLimitMilliAmps: 3000,
            isHub: true,
            hubPortCount: 4,
            occupiedPortCount: 2,
            children: [cruzerInSSSlot, sanDiskInUSB2Port]
        )

        let report = HubHealthEvaluator.evaluate(
            USBHubSnapshot(
                id: "usbc-port-3",
                displayName: "GsCooLink USB-C Hub",
                macPortLabel: "Port-USB-C@3",
                usbCPortNumber: 3,
                powerMode: .busPoweredNoPD,
                portCurrentLimitMilliAmps: 3000,
                superSpeedPortIndices: [1],
                idleSuperSpeedPortCount: 1,
                superSpeedRootSpeedLabel: "5 Gbps",
                rootNodes: [usb2Hub]
            )
        )

        let codes = Set(report.findings.map(\.code))
        #expect(codes.contains("port_swap_available"))
        #expect(!codes.contains("usb2_hub_bottleneck"))
        #expect(report.hasOptimizationHint == true)

        let swapFinding = report.findings.first { $0.code == "port_swap_available" }
        #expect(swapFinding?.isOptimization == true)
        #expect(swapFinding?.detail.contains("Swap USBDRIVE and USB128") == true)

        let tree = StorageTopologyTreeBuilder.buildTree(
            hubReports: [report],
            externalVolumes: [],
            diskStats: [:],
            diskLinks: [:],
            activeSessions: []
        )
        let enclosure = tree[0].children[0]
        #expect(enclosure.children.count == 2) // Idle USB 3 Root lane + USB2.0 HUB
        if case .usbRootLane(let laneLabel, _) = enclosure.children[0].kind {
            #expect(laneLabel.contains("0/1 ports"))
        } else {
            Issue.record("Expected idle USB 3 Root lane")
        }

        let subHub = enclosure.children[1]
        #expect(subHub.children[0].pipeStyle == .highSpeed) // USB128 (native USB 2.0 at max)
        #expect(subHub.children[1].pipeStyle == .bottleneck) // USBDRIVE (throttled USB 3)
    }

    @Test("Open High-Speed Port optimization detected when 5 Gbps slot is empty")
    func openSuperSpeedPortOptimizationDetectedWhenSSPortIsEmpty() {
        let sanDiskInUSB2Port = USBHubDeviceNode(
            id: "0x02130000",
            name: "SanDisk 3.2Gen1",
            speedLabel: "480 Mbps",
            isDegradedUSB2: true,
            bcdUSB: 0x0210,
            isUSB3Capable: true,
            portNumber: 3,
            allocatedMilliAmps: 224,
            portLimitMilliAmps: 500,
            isStorageDrive: true,
            wholeDiskBSDName: "disk4",
            volumeDisplayName: "USBDRIVE"
        )
        let usb2Hub = USBHubDeviceNode(
            id: "0x02100000",
            name: "USB2.0 HUB",
            speedLabel: "480 Mbps",
            isDegradedUSB2: true,
            bcdUSB: 0x0200,
            isHub: true,
            hubPortCount: 4,
            occupiedPortCount: 1,
            children: [sanDiskInUSB2Port]
        )

        let report = HubHealthEvaluator.evaluate(
            USBHubSnapshot(
                id: "usbc-port-3",
                displayName: "GsCooLink USB-C Hub",
                macPortLabel: "Port-USB-C@3",
                powerMode: .usbCPDActive,
                superSpeedPortIndices: [1],
                idleSuperSpeedPortCount: 1,
                superSpeedRootSpeedLabel: "5 Gbps",
                rootNodes: [usb2Hub]
            )
        )

        let codes = Set(report.findings.map(\.code))
        #expect(codes.contains("open_superspeed_port"))
        #expect(report.hasOptimizationHint == true)
    }

    @Test("Cable bottleneck detected when USB 3 drive negotiates 480 Mbps in a 5 Gbps slot")
    func cableBottleneckDetectedWhenUSB3DriveNegotiates480InSSPort() {
        let cabledUSB3 = USBHubDeviceNode(
            id: "0x02110000",
            name: "Portable SSD",
            speedLabel: "480 Mbps",
            isDegradedUSB2: true,
            bcdUSB: 0x0210,
            isUSB3Capable: true,
            portNumber: 1,
            allocatedMilliAmps: 450,
            portLimitMilliAmps: 500,
            isStorageDrive: true,
            wholeDiskBSDName: "disk4",
            volumeDisplayName: "FastSSD"
        )
        let usb2Hub = USBHubDeviceNode(
            id: "0x02100000",
            name: "USB2.0 HUB",
            speedLabel: "480 Mbps",
            isDegradedUSB2: true,
            bcdUSB: 0x0200,
            isHub: true,
            children: [cabledUSB3]
        )

        let report = HubHealthEvaluator.evaluate(
            USBHubSnapshot(
                id: "usbc-port-3",
                displayName: "GsCooLink USB-C Hub",
                macPortLabel: "Port-USB-C@3",
                powerMode: .usbCPDActive,
                superSpeedPortIndices: [1],
                idleSuperSpeedPortCount: 1,
                superSpeedRootSpeedLabel: "5 Gbps",
                rootNodes: [usb2Hub]
            )
        )

        let codes = Set(report.findings.map(\.code))
        #expect(codes.contains("cable_bottleneck"))
        #expect(report.overallSeverity == .caution)
    }

    @Test("Healthy two flash sticks below 70% bus power budget stay calm with zero power warnings")
    func healthyTwoFlashSticksBelow70PercentStayCalm() {
        let stick1 = USBHubDeviceNode(
            id: "0x02210000",
            name: "SanDisk 3.2Gen1",
            speedLabel: "5 Gbps",
            allocatedMilliAmps: 896,
            portLimitMilliAmps: 3000,
            isStorageDrive: true,
            isRotational: false,
            wholeDiskBSDName: "disk4"
        )
        let stick2 = USBHubDeviceNode(
            id: "0x02130000",
            name: "Cruzer Blade",
            speedLabel: "480 Mbps",
            isDegradedUSB2: true,
            bcdUSB: 0x0210,
            allocatedMilliAmps: 224,
            portLimitMilliAmps: 500,
            isStorageDrive: true,
            isRotational: false,
            wholeDiskBSDName: "disk9"
        )
        let billboard = USBHubDeviceNode(
            id: "0x02120000",
            name: "USB BillBoard",
            speedLabel: "12 Mbps",
            allocatedMilliAmps: 100,
            portLimitMilliAmps: 500,
            isBillboard: true
        )
        let usb2Hub = USBHubDeviceNode(
            id: "0x02100000",
            name: "USB2.0 HUB",
            speedLabel: "480 Mbps",
            isDegradedUSB2: true,
            bcdUSB: 0x0200,
            allocatedMilliAmps: 100,
            portLimitMilliAmps: 3000,
            isHub: true,
            children: [billboard, stick2]
        )

        let report = HubHealthEvaluator.evaluate(
            USBHubSnapshot(
                id: "usbc-port-3",
                displayName: "GsCooLink USB-C Hub",
                macPortLabel: "Port-USB-C@3",
                powerMode: .busPoweredNoPD,
                portCurrentLimitMilliAmps: 3000,
                rootNodes: [usb2Hub, stick1]
            )
        )

        #expect(report.totalAllocatedMilliAmps == 1320)
        #expect(report.overallSeverity == .ok)
        #expect(report.powerBudgetSeverity == .ok)
        #expect(report.findings.isEmpty)
        #expect(report.statusBadgeLabel == "Healthy")
    }

    @Test("Bus power utilization >= 70% triggers Caution without Overload")
    func highBusPowerUtilizationAt70PercentTriggersCaution() {
        let drive3A = USBHubDeviceNode(
            id: "0x02210000",
            name: "NVMe Enclosure",
            speedLabel: "10 Gbps",
            allocatedMilliAmps: 2100,
            portLimitMilliAmps: 3000,
            isStorageDrive: true,
            wholeDiskBSDName: "disk4"
        )
        let report3000 = HubHealthEvaluator.evaluate(
            USBHubSnapshot(
                id: "usbc-port-3",
                displayName: "USB-C Hub",
                macPortLabel: "Port-USB-C@3",
                powerMode: .busPoweredNoPD,
                portCurrentLimitMilliAmps: 3000,
                rootNodes: [drive3A]
            )
        )

        let codes3000 = Set(report3000.findings.map(\.code))
        #expect(report3000.overallSeverity == .caution)
        #expect(report3000.powerBudgetSeverity == .caution)
        #expect(codes3000.contains("power_budget_high"))
        #expect(!codes3000.contains("power_overload"))
        #expect(report3000.statusBadgeLabel == "Caution")

        let drive15A = USBHubDeviceNode(
            id: "0x02220000",
            name: "Portable SSD",
            speedLabel: "5 Gbps",
            allocatedMilliAmps: 1050,
            portLimitMilliAmps: 1500,
            isStorageDrive: true,
            wholeDiskBSDName: "disk5"
        )
        let report1500 = HubHealthEvaluator.evaluate(
            USBHubSnapshot(
                id: "usbc-port-1",
                displayName: "Travel Hub",
                macPortLabel: "Port-USB-C@1",
                powerMode: .busPowered,
                portCurrentLimitMilliAmps: 1500,
                rootNodes: [drive15A]
            )
        )

        let codes1500 = Set(report1500.findings.map(\.code))
        #expect(report1500.overallSeverity == .caution)
        #expect(report1500.powerBudgetSeverity == .caution)
        #expect(codes1500.contains("power_budget_high"))
        #expect(!codes1500.contains("power_overload"))
    }

    @Test("Two rotational HDDs or two high-draw drives (>= 800 mA) trigger surge caution even below 70% budget")
    func twoRotationalOrTwoHighDrawDrivesTriggerSurgeCautionBelow70Percent() {
        let hdd1 = USBHubDeviceNode(
            id: "0x02210000",
            name: "LaCie HDD 1",
            speedLabel: "5 Gbps",
            allocatedMilliAmps: 500,
            portLimitMilliAmps: 900,
            isStorageDrive: true,
            isRotational: true,
            wholeDiskBSDName: "disk4"
        )
        let hdd2 = USBHubDeviceNode(
            id: "0x02220000",
            name: "LaCie HDD 2",
            speedLabel: "5 Gbps",
            allocatedMilliAmps: 500,
            portLimitMilliAmps: 900,
            isStorageDrive: true,
            isRotational: true,
            wholeDiskBSDName: "disk5"
        )
        let hddReport = HubHealthEvaluator.evaluate(
            USBHubSnapshot(
                id: "usbc-port-3",
                displayName: "USB-C Hub",
                macPortLabel: "Port-USB-C@3",
                powerMode: .busPoweredNoPD,
                portCurrentLimitMilliAmps: 3000,
                rootNodes: [hdd1, hdd2]
            )
        )

        #expect(hddReport.overallSeverity == .caution)
        #expect(hddReport.powerBudgetSeverity == .ok)
        let hddFinding = hddReport.findings.first { $0.code == "bus_powered_multi_drive" }
        #expect(hddFinding != nil)
        #expect(hddFinding?.detail.contains("spinning drives") == true)

        let ssd1 = USBHubDeviceNode(
            id: "0x02230000",
            name: "NVMe A",
            speedLabel: "10 Gbps",
            allocatedMilliAmps: 896,
            portLimitMilliAmps: 900,
            isStorageDrive: true,
            isRotational: false,
            wholeDiskBSDName: "disk6"
        )
        let ssd2 = USBHubDeviceNode(
            id: "0x02240000",
            name: "NVMe B",
            speedLabel: "10 Gbps",
            allocatedMilliAmps: 896,
            portLimitMilliAmps: 900,
            isStorageDrive: true,
            isRotational: false,
            wholeDiskBSDName: "disk7"
        )
        let hubOverhead = USBHubDeviceNode(
            id: "0x02100000",
            name: "USB2.0 HUB",
            speedLabel: "480 Mbps",
            isDegradedUSB2: true,
            allocatedMilliAmps: 100,
            isHub: true
        )
        let highDrawReport = HubHealthEvaluator.evaluate(
            USBHubSnapshot(
                id: "usbc-port-3",
                displayName: "USB-C Hub",
                macPortLabel: "Port-USB-C@3",
                powerMode: .busPoweredNoPD,
                portCurrentLimitMilliAmps: 3000,
                rootNodes: [hubOverhead, ssd1, ssd2]
            )
        )

        #expect(highDrawReport.totalAllocatedMilliAmps == 1892) // 63% of 3000 mA
        #expect(highDrawReport.overallSeverity == .caution)
        #expect(highDrawReport.powerBudgetSeverity == .ok)
        let highDrawFinding = highDrawReport.findings.first { $0.code == "bus_powered_multi_drive" }
        #expect(highDrawFinding != nil)
        #expect(highDrawFinding?.detail.contains("high-draw drives") == true)
    }

    @Test("Bus power overload >= 90% triggers Critical Overload without bus faults")
    func busPowerOverloadAt90PercentTriggersCritical() {
        let drive1 = USBHubDeviceNode(
            id: "0x02210000",
            name: "NVMe A",
            speedLabel: "10 Gbps",
            allocatedMilliAmps: 1800,
            portLimitMilliAmps: 3000,
            isStorageDrive: true,
            wholeDiskBSDName: "disk4"
        )
        let drive2 = USBHubDeviceNode(
            id: "0x02220000",
            name: "NVMe B",
            speedLabel: "10 Gbps",
            allocatedMilliAmps: 900,
            portLimitMilliAmps: 3000,
            isStorageDrive: true,
            wholeDiskBSDName: "disk5"
        )
        let report = HubHealthEvaluator.evaluate(
            USBHubSnapshot(
                id: "usbc-port-3",
                displayName: "USB-C Hub",
                macPortLabel: "Port-USB-C@3",
                powerMode: .busPoweredNoPD,
                portCurrentLimitMilliAmps: 3000,
                rootNodes: [drive1, drive2]
            )
        )

        let codes = Set(report.findings.map(\.code))
        #expect(report.totalAllocatedMilliAmps == 2700)
        #expect(report.overallSeverity == .critical)
        #expect(report.powerBudgetSeverity == .critical)
        #expect(codes.contains("power_overload"))
        #expect(!codes.contains("power_budget_high"))
        #expect(report.statusBadgeLabel == "Overload")
    }

    @Test("DiskUtilMessageFormatter maps OSStatus -47 and common eject errors to readable guidance")
    func diskUtilMessageFormatterMapsEjectErrors() {
        let busyNoBlockers = DiskUtilMessageFormatter.friendlyEjectError(
            domain: NSOSStatusErrorDomain,
            code: -47,
            fallbackDescription: "The operation couldn't be completed. (OSStatus error -47.)",
            hasDetectedBlockers: false
        )
        #expect(busyNoBlockers.contains("Volume is busy"))
        #expect(busyNoBlockers.contains("Spotlight"))

        let busyWithBlockers = DiskUtilMessageFormatter.friendlyEjectError(
            domain: NSOSStatusErrorDomain,
            code: -47,
            fallbackDescription: "The operation couldn't be completed. (OSStatus error -47.)",
            hasDetectedBlockers: true
        )
        #expect(busyWithBlockers == "Volume is in use by the processes below.")

        let posixBusy = DiskUtilMessageFormatter.friendlyEjectError(
            domain: NSPOSIXErrorDomain,
            code: 16,
            fallbackDescription: "Resource busy",
            hasDetectedBlockers: false
        )
        #expect(posixBusy.contains("Volume is busy"))

        #expect(
            DiskUtilMessageFormatter.friendlyEjectError(
                domain: NSOSStatusErrorDomain,
                code: -35,
                fallbackDescription: "nsvErr",
                hasDetectedBlockers: false
            ) == "Volume is no longer mounted."
        )
        #expect(
            DiskUtilMessageFormatter.friendlyEjectError(
                domain: NSOSStatusErrorDomain,
                code: -43,
                fallbackDescription: "fnfErr",
                hasDetectedBlockers: false
            ).contains("could not be found")
        )
        #expect(
            DiskUtilMessageFormatter.friendlyEjectError(
                domain: NSOSStatusErrorDomain,
                code: -128,
                fallbackDescription: "userCanceledErr",
                hasDetectedBlockers: false
            ) == "Eject was canceled."
        )
        #expect(
            DiskUtilMessageFormatter.friendlyEjectError(
                domain: NSOSStatusErrorDomain,
                code: -5000,
                fallbackDescription: "afpAccessDenied",
                hasDetectedBlockers: false
            ).contains("Permission denied")
        )
        #expect(
            DiskUtilMessageFormatter.friendlyEjectError(
                domain: "CustomDomain",
                code: 999,
                fallbackDescription: "Custom failure message",
                hasDetectedBlockers: false
            ) == "Custom failure message"
        )
    }
}
