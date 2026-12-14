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
    @Test("Dual-path USB-C hub fixture aggregates power, excludes empty ports, and flags bus-powered + USB 2.0 bottleneck")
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
        #expect(codes.contains("bus_powered_multi_drive"))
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
        #expect(codes.contains("power_budget_high"))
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
}
