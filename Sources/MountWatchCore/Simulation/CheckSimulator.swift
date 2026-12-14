import Foundation

public enum SimulationScenario: String, CaseIterable, Identifiable, Sendable {
    case healthyExFAT = "Healthy exFAT Scan"
    case hardwareErrors = "Hardware Read Errors"
    case stalledIO = "Stalled Scan"

    public var id: String { rawValue }
}

public final class CheckSimulator: @unchecked Sendable {
    public private(set) var isRunning = false
    public private(set) var scenario: SimulationScenario = .healthyExFAT

    private var tickCount = 0
    private var startedAt = Date()
    private var lastIOActivityAt = Date()
    private var bytesRead: UInt64 = 12_400_000_000
    private var bytesWritten: UInt64 = 131_072
    private var readOps: UInt64 = 98_200
    private var writeOps: UInt64 = 1
    private var readErrors: UInt64 = 0
    private var readRetries: UInt64 = 0
    private var history: [ThroughputSample] = []
    private var currentSession: ActiveCheckSession?

    public init() {}

    public func start(scenario: SimulationScenario, now: Date = Date()) -> (session: ActiveCheckSession, event: CheckEvent) {
        self.isRunning = true
        self.scenario = scenario
        self.tickCount = 0
        self.startedAt = now
        self.lastIOActivityAt = now
        self.bytesRead = 12_400_000_000
        self.bytesWritten = 131_072
        self.readOps = 98_200
        self.writeOps = 1
        self.readErrors = 0
        self.readRetries = 0
        self.history = []

        let session = buildSession(now: now)
        self.currentSession = session
        return (session, .started(session))
    }

    public func step(now: Date = Date()) -> (session: ActiveCheckSession, events: [CheckEvent])? {
        guard isRunning else { return nil }
        let previousHealth = currentSession?.health ?? .healthy
        tickCount += 1

        let session = buildSession(now: now)
        currentSession = session

        var events: [CheckEvent] = []
        if session.health.severity > previousHealth.severity {
            events.append(.healthDegraded(session, previous: previousHealth))
        }
        return (session, events)
    }

    public func finish(with outcome: CheckOutcome, now: Date = Date()) -> (record: CompletedCheckRecord, event: CheckEvent)? {
        guard let session = currentSession else { return nil }
        isRunning = false
        currentSession = nil

        let record = CompletedCheckRecord(
            volumeName: session.displayVolumeName,
            bsdName: session.partitionBSDName,
            filesystem: session.filesystemLabel,
            startedAt: session.detectedAt,
            finishedAt: now,
            durationSeconds: max(session.process.elapsedSeconds, now.timeIntervalSince(session.detectedAt)),
            outcome: outcome,
            totalBytesRead: session.latestStats?.bytesRead ?? bytesRead,
            totalBytesWritten: session.latestStats?.bytesWritten ?? bytesWritten,
            readErrors: session.latestStats?.readErrors ?? readErrors,
            writeErrors: 0,
            readRetries: session.latestStats?.readRetries ?? readRetries,
            isSimulated: true
        )
        return (record, .completed(record))
    }

    public func stop() {
        isRunning = false
        currentSession = nil
    }

    private func buildSession(now: Date) -> ActiveCheckSession {
        var readBps = 0.0
        var writeBps = 0.0
        var iops = 0.0
        var cpu = 4.2
        let health: DriveHealthStatus

        switch scenario {
        case .healthyExFAT:
            let wave = sin(Double(tickCount) * 0.55) * 2_400_000.0
            readBps = 18_200_000.0 + wave
            iops = readBps / 131_072.0
            bytesRead += UInt64(max(0, readBps))
            readOps += UInt64(max(1, iops.rounded()))
            lastIOActivityAt = now
            health = .healthy

        case .hardwareErrors:
            if tickCount < 2 {
                readBps = 14_500_000.0
                iops = 110
                bytesRead += UInt64(readBps)
                readOps += 110
                lastIOActivityAt = now
                health = .healthy
            } else if tickCount < 4 {
                readBps = 2_800_000.0
                iops = 24
                readRetries += 2
                bytesRead += UInt64(readBps)
                readOps += 24
                lastIOActivityAt = now
                health = .retrying(readRetries: readRetries, writeRetries: 0)
            } else {
                readBps = 420_000.0
                iops = 4
                readRetries += 1
                readErrors += 2
                bytesRead += UInt64(readBps)
                readOps += 4
                lastIOActivityAt = now
                health = .hardwareErrors(readErrors: readErrors, writeErrors: 0)
            }

        case .stalledIO:
            if tickCount < 2 {
                readBps = 15_000_000.0
                iops = 115
                bytesRead += UInt64(readBps)
                readOps += 115
                lastIOActivityAt = now
                health = .healthy
            } else {
                readBps = 0
                writeBps = 0
                iops = 0
                cpu = 0.4
                let stalledFor = max(48, tickCount * 15)
                health = .stalled(seconds: stalledFor)
            }
        }

        history.append(
            ThroughputSample(
                timestamp: now,
                readBytesPerSecond: readBps,
                writeBytesPerSecond: writeBps
            )
        )
        if history.count > 60 {
            history.removeFirst(history.count - 60)
        }

        let volume = DiskVolumeInfo(
            bsdName: "disk4s1",
            wholeDiskBSDName: "disk4",
            volumeName: "Portable 2TB",
            deviceVendor: "Generic",
            deviceModel: "USB-C Drive",
            mediaSizeBytes: 2_000_397_795_328,
            filesystemKind: "exfat",
            volumePath: nil,
            volumeUUID: "00000000-1111-2222-3333-444444444444",
            isInternal: false,
            isMountable: true,
            isWholeDisk: false,
            isWritable: true,
            protocolName: "USB"
        )

        let linkInfo = DiskLinkInfo(
            wholeDiskBSDName: "disk4",
            protocolName: "USB",
            usbSpeedLabel: scenario == .hardwareErrors ? "480 Mbps" : "5 Gbps",
            isDegradedUSB2: scenario == .hardwareErrors,
            isUSB4Tunnel: false,
            busCurrentMilliAmps: 896,
            hubName: "GsCooLink USB-C Hub",
            hubDepth: scenario == .stalledIO ? 2 : 1,
            macPortLabel: "Port-USB-C@3",
            portCurrentLimitMilliAmps: 3000,
            portFaultCount: scenario == .hardwareErrors ? 5 : (scenario == .stalledIO ? 1 : 0)
        )

        let simulatedBaseline = VolumeCheckBaseline(
            volumeKey: "00000000-1111-2222-3333-444444444444",
            volumeName: "Portable 2TB",
            lastBytesScanned: 25_900_000_000,
            lastDurationSeconds: 960,
            checkCount: 3,
            totalHistoricalErrors: 0,
            totalHistoricalRetries: 0,
            lastCheckedAt: now
        )

        let elapsed = 420.0 + TimeInterval(tickCount)
        let estimated = CheckHistoryKeys.estimateProgress(
            bytesScanned: bytesRead,
            elapsedSeconds: elapsed,
            readBytesPerSecond: readBps,
            baseline: simulatedBaseline
        )
        let process = FsckProcessInfo(
            pid: 99_410,
            ppid: 125,
            executableName: "fsck_exfat",
            filesystemDisplayName: "exFAT",
            mode: .autoRepair,
            targetPartitionBSDName: "disk4s1",
            wholeDiskBSDName: "disk4",
            cpuPercent: cpu,
            elapsedSeconds: elapsed,
            processState: "U",
            rawCommand: "/System/Library/Filesystems/exfat.fs/Contents/Resources/./fsck_exfat -y /dev/rdisk4s1",
            isSystemTriggered: true
        )

        let stats = IOBlockStorageStats(
            wholeDiskBSDName: "disk4",
            bytesRead: bytesRead,
            bytesWritten: bytesWritten,
            readOperations: readOps,
            writeOperations: writeOps,
            readErrors: readErrors,
            writeErrors: 0,
            readRetries: readRetries,
            writeRetries: 0,
            sampledAt: now
        )

        return ActiveCheckSession(
            process: process,
            volume: volume,
            detectedAt: startedAt,
            latestStats: stats,
            readBytesPerSecond: readBps,
            writeBytesPerSecond: writeBps,
            iops: iops,
            throughputHistory: history,
            health: health,
            lastIOActivityAt: lastIOActivityAt,
            isSimulated: true,
            linkInfo: linkInfo,
            estimatedProgress: estimated
        )
    }

    public static func simulatedLogs(for scenario: SimulationScenario) -> [SystemLogEntry] {
        var entries = [
            SystemLogEntry(
                timestamp: "09:31:52.779",
                level: "Df",
                process: "kernel",
                message: "enumerated 0x0000/0001/0001 (USB-C Drive) at \(scenario == .hardwareErrors ? "480 Mbps" : "5 Gbps")"
            ),
            SystemLogEntry(
                timestamp: "09:31:58.849",
                level: "Df",
                process: "diskarbitrationd",
                message: "probed disk, id = /dev/disk4s1, with exfat, ongoing."
            ),
            SystemLogEntry(
                timestamp: "09:31:58.893",
                level: "Df",
                process: "diskarbitrationd",
                message: "fsck status -56 /dev/rdisk4s1 (dirty bit set — auto-repair required)"
            ),
            SystemLogEntry(
                timestamp: "09:31:59.032",
                level: "Df",
                process: "diskarbitrationd",
                message: "repaired disk, id = /dev/disk4s1, ongoing."
            ),
        ]

        if scenario == .hardwareErrors {
            entries.append(
                SystemLogEntry(
                    timestamp: "09:32:14.112",
                    level: "E",
                    process: "kernel",
                    message: "disk4: I/O error on read (retries exceeded, check USB-C cable/enclosure)"
                )
            )
        } else if scenario == .stalledIO {
            entries.append(
                SystemLogEntry(
                    timestamp: "09:32:44.008",
                    level: "E",
                    process: "kernel",
                    message: "AppleUSBXHCIStream: abortGated device 1 (USB-C Drive) endpoint 0x81"
                )
            )
        }

        return entries
    }

    public func simulatedHubReports() -> [USBHubReport] {
        let faults: USBPortFaultStats
        let overcurrent: Int
        let depth2Children: [USBHubDeviceNode]?

        switch scenario {
        case .healthyExFAT:
            faults = USBPortFaultStats(connectCount: 1)
            overcurrent = 0
            depth2Children = nil
        case .hardwareErrors:
            faults = USBPortFaultStats(enumerationFailureCount: 2, linkErrorCount: 3, connectCount: 2)
            overcurrent = 0
            depth2Children = nil
        case .stalledIO:
            faults = USBPortFaultStats(overcurrentCount: 1, connectCount: 3)
            overcurrent = 1
            depth2Children = [
                USBHubDeviceNode(
                    id: "0x02131000",
                    name: "USB-C Drive",
                    speedLabel: "480 Mbps",
                    isDegradedUSB2: true,
                    portNumber: 1,
                    allocatedMilliAmps: 480,
                    portLimitMilliAmps: 500,
                    isStorageDrive: true,
                    wholeDiskBSDName: "disk4",
                    volumeDisplayName: "Portable 2TB",
                    portFaults: faults
                )
            ]
        }

        let ssDrive = USBHubDeviceNode(
            id: "0x02200000",
            name: "USB-C Drive",
            speedLabel: scenario == .hardwareErrors ? "480 Mbps" : "5 Gbps",
            isDegradedUSB2: scenario == .hardwareErrors,
            portNumber: 2,
            allocatedMilliAmps: 896,
            portLimitMilliAmps: 3000,
            isStorageDrive: scenario != .stalledIO,
            wholeDiskBSDName: scenario != .stalledIO ? "disk4" : nil,
            volumeDisplayName: scenario != .stalledIO ? "Portable 2TB" : nil,
            portFaults: scenario == .hardwareErrors ? faults : USBPortFaultStats(connectCount: 1)
        )

        let secondaryStorage = USBHubDeviceNode(
            id: "0x02130000",
            name: "Cruzer Blade",
            vendorName: "SanDisk",
            speedLabel: "480 Mbps",
            isDegradedUSB2: true,
            portNumber: 3,
            allocatedMilliAmps: 224,
            portLimitMilliAmps: 500,
            isHub: depth2Children != nil,
            isStorageDrive: depth2Children == nil,
            wholeDiskBSDName: depth2Children == nil ? "disk5" : nil,
            volumeDisplayName: depth2Children == nil ? "Backup Thumb" : nil,
            hubPortCount: depth2Children != nil ? 4 : nil,
            occupiedPortCount: depth2Children != nil ? 1 : nil,
            children: depth2Children ?? []
        )

        let billboard = USBHubDeviceNode(
            id: "0x02120000",
            name: "USB BillBoard",
            vendorName: "GsCooLink",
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
            children: [billboard, secondaryStorage]
        )

        let rootNodes = scenario == .stalledIO ? [usb2Hub] : [usb2Hub, ssDrive]
        let snapshot = USBHubSnapshot(
            id: "sim-usbc-port-3",
            displayName: "GsCooLink USB-C Hub",
            macPortLabel: "Port-USB-C@3",
            usbCPortNumber: 3,
            powerMode: .busPoweredNoPD,
            portCurrentLimitMilliAmps: 3000,
            displayPortCapable: true,
            displayPortActive: false,
            plugEventCount: 4,
            controllerOvercurrentCount: overcurrent,
            rootNodes: rootNodes,
            hasActiveFsckOnHub: true
        )
        return [HubHealthEvaluator.evaluate(snapshot)]
    }
}
