import Foundation

public enum FsckMode: String, Sendable, Equatable {
    case autoRepair
    case verifyOnly
    case unknown

    public var displayLabel: String {
        switch self {
        case .autoRepair:
            return L10n.text("Auto-Repair")
        case .verifyOnly:
            return L10n.text("Verify Only")
        case .unknown:
            return L10n.text("Check")
        }
    }
}

public struct FsckProcessInfo: Identifiable, Sendable, Equatable {
    public var id: Int32 { pid }
    public let pid: Int32
    public let ppid: Int32
    public let executableName: String
    public let filesystemDisplayName: String
    public let mode: FsckMode
    public let targetPartitionBSDName: String?
    public let wholeDiskBSDName: String?
    public let cpuPercent: Double
    public let elapsedSeconds: TimeInterval
    public let processState: String
    public let rawCommand: String
    public let isSystemTriggered: Bool

    public init(
        pid: Int32,
        ppid: Int32,
        executableName: String,
        filesystemDisplayName: String,
        mode: FsckMode,
        targetPartitionBSDName: String?,
        wholeDiskBSDName: String?,
        cpuPercent: Double,
        elapsedSeconds: TimeInterval,
        processState: String,
        rawCommand: String,
        isSystemTriggered: Bool
    ) {
        self.pid = pid
        self.ppid = ppid
        self.executableName = executableName
        self.filesystemDisplayName = filesystemDisplayName
        self.mode = mode
        self.targetPartitionBSDName = targetPartitionBSDName
        self.wholeDiskBSDName = wholeDiskBSDName
        self.cpuPercent = cpuPercent
        self.elapsedSeconds = elapsedSeconds
        self.processState = processState
        self.rawCommand = rawCommand
        self.isSystemTriggered = isSystemTriggered
    }
}

public struct DiskVolumeInfo: Identifiable, Sendable, Equatable {
    public var id: String { bsdName }
    public let bsdName: String
    public let wholeDiskBSDName: String
    public let volumeName: String?
    public let deviceVendor: String?
    public let deviceModel: String?
    public let mediaSizeBytes: UInt64
    public let filesystemKind: String?
    public let volumePath: URL?
    public let volumeUUID: String?
    public let isInternal: Bool
    public let isMountable: Bool
    public let isWholeDisk: Bool
    public let isWritable: Bool
    public let protocolName: String?
    public let isBrowsable: Bool
    public let mediaContent: String?
    public let isLeaf: Bool
    public let isEncrypted: Bool
    /// Live lock state of an encrypted volume; nil when macOS does not report one.
    public let reportedLockState: Bool?
    public let volumeTotalBytes: UInt64?
    public let volumeFreeBytes: UInt64?

    public init(
        bsdName: String,
        wholeDiskBSDName: String,
        volumeName: String?,
        deviceVendor: String?,
        deviceModel: String?,
        mediaSizeBytes: UInt64,
        filesystemKind: String?,
        volumePath: URL?,
        volumeUUID: String?,
        isInternal: Bool,
        isMountable: Bool,
        isWholeDisk: Bool,
        isWritable: Bool,
        protocolName: String? = nil,
        isBrowsable: Bool = true,
        mediaContent: String? = nil,
        isLeaf: Bool = true,
        isEncrypted: Bool = false,
        reportedLockState: Bool? = nil,
        volumeTotalBytes: UInt64? = nil,
        volumeFreeBytes: UInt64? = nil
    ) {
        self.bsdName = bsdName
        self.wholeDiskBSDName = wholeDiskBSDName
        self.volumeName = volumeName
        self.deviceVendor = deviceVendor
        self.deviceModel = deviceModel
        self.mediaSizeBytes = mediaSizeBytes
        self.filesystemKind = filesystemKind
        self.volumePath = volumePath
        self.volumeUUID = volumeUUID
        self.isInternal = isInternal
        self.isMountable = isMountable
        self.isWholeDisk = isWholeDisk
        self.isWritable = isWritable
        self.protocolName = protocolName
        self.isBrowsable = isBrowsable
        self.mediaContent = mediaContent
        self.isLeaf = isLeaf
        self.isEncrypted = isEncrypted
        self.reportedLockState = reportedLockState
        self.volumeTotalBytes = volumeTotalBytes
        self.volumeFreeBytes = volumeFreeBytes
    }

    public func withCapacity(totalBytes: UInt64?, freeBytes: UInt64?) -> DiskVolumeInfo {
        copy(reportedLockState: reportedLockState, totalBytes: totalBytes, freeBytes: freeBytes)
    }

    public func withLockState(_ lockState: Bool?) -> DiskVolumeInfo {
        copy(reportedLockState: lockState, totalBytes: volumeTotalBytes, freeBytes: volumeFreeBytes)
    }

    /// Needs a passphrase before it can mount. Encrypted volumes with an unknown state count as locked.
    public var isLocked: Bool {
        isEncrypted && !isMounted && (reportedLockState ?? true)
    }

    private func copy(reportedLockState: Bool?, totalBytes: UInt64?, freeBytes: UInt64?) -> DiskVolumeInfo {
        DiskVolumeInfo(
            bsdName: bsdName,
            wholeDiskBSDName: wholeDiskBSDName,
            volumeName: volumeName,
            deviceVendor: deviceVendor,
            deviceModel: deviceModel,
            mediaSizeBytes: mediaSizeBytes,
            filesystemKind: filesystemKind,
            volumePath: volumePath,
            volumeUUID: volumeUUID,
            isInternal: isInternal,
            isMountable: isMountable,
            isWholeDisk: isWholeDisk,
            isWritable: isWritable,
            protocolName: protocolName,
            isBrowsable: isBrowsable,
            mediaContent: mediaContent,
            isLeaf: isLeaf,
            isEncrypted: isEncrypted,
            reportedLockState: reportedLockState,
            volumeTotalBytes: totalBytes,
            volumeFreeBytes: freeBytes
        )
    }

    public var volumeUsedBytes: UInt64? {
        guard let total = volumeTotalBytes, let free = volumeFreeBytes, total >= free else {
            return nil
        }
        return total - free
    }

    public var freeSpaceFraction: Double? {
        guard let free = volumeFreeBytes, let total = volumeTotalBytes, total > 0 else {
            return nil
        }
        return min(1.0, max(0.0, Double(free) / Double(total)))
    }

    public var isLowFreeSpace: Bool {
        guard let fraction = freeSpaceFraction, let total = volumeTotalBytes else {
            return false
        }
        return total >= 1_000_000_000 && fraction < 0.05
    }

    public var displayName: String {
        if let volumeName, !volumeName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return volumeName
        }
        if let model = deviceModel, !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return model
        }
        return bsdName
    }

    public var hardwareSubtitle: String {
        let parts = [deviceVendor, deviceModel]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        var seen = Set<String>()
        let unique = parts.filter { seen.insert($0.lowercased()).inserted }
        if !unique.isEmpty {
            return unique.joined(separator: " ")
        }
        return L10n.text("External Disk (\(wholeDiskBSDName))")
    }

    public var isMounted: Bool {
        volumePath != nil
    }

    private static let nonMountableMediaContents: Set<String> = [
        "guid_partition_scheme",
        "fdisk_partition_scheme",
        "apple_partition_scheme",
        "apple_partition_map",
        "apple_apfs",
        "7c3457ef-0000-11aa-aa11-00306543ecac",
        "ef57347c-0000-11aa-aa11-00306543ecac",
        "c12a7328-f81f-11d2-ba4b-00a0c93ec93b",
        "efi",
        "e3c9e316-0b5c-4db8-817d-f92df00215ae",
        "apple_boot",
        "426f6f74-0000-11aa-aa11-00306543ecac",
        "52637672-7900-11aa-aa11-00306543ecac",
        "69646961-6700-11aa-aa11-00306543ecac",
    ]

    public var isNonMountableContainerOrScheme: Bool {
        if !isLeaf || (isWholeDisk && !isMountable) {
            return true
        }
        if let content = mediaContent?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           Self.nonMountableMediaContents.contains(content) {
            return true
        }
        return false
    }

    public var isExternalUnmountedPartition: Bool {
        !isInternal && !isWholeDisk && !isNonMountableContainerOrScheme && isLeaf && isMountable && !isMounted
    }

    public var isNonJournaled: Bool {
        let lower = (filesystemKind ?? "").lowercased()
        return lower == "exfat" || lower == "msdos" || lower == "fat32" || lower == "fat16"
    }

    public var isVirtualDiskImage: Bool {
        (deviceModel ?? "").localizedCaseInsensitiveContains("disk image")
            || (protocolName ?? "").localizedCaseInsensitiveContains("disk image")
    }

    public var isSystemHiddenMount: Bool {
        guard let path = volumePath?.standardizedFileURL.path else {
            return false
        }
        if !isBrowsable || path == "/" {
            return true
        }
        return path.hasPrefix("/System/")
            || path.hasPrefix("/Library/Developer/")
            || path.hasPrefix("/private/")
            || path.hasPrefix("/dev/")
    }

    public var isUserExternalVolume: Bool {
        !isInternal && !isVirtualDiskImage && !isSystemHiddenMount && !isNonMountableContainerOrScheme
    }
}

public struct DiskLinkInfo: Sendable, Equatable {
    public let wholeDiskBSDName: String
    public let protocolName: String?
    public let usbSpeedLabel: String?
    public let isDegradedUSB2: Bool
    public let isUSB4Tunnel: Bool
    public let busCurrentMilliAmps: Int?
    public let hubName: String?
    public let hubDepth: Int
    public let macPortLabel: String?
    public let portCurrentLimitMilliAmps: Int?
    public let portFaultCount: Int
    public let pcieLinkLabel: String?
    public let isThunderbolt: Bool
    public let downgradedFromPeakLabel: String?

    public init(
        wholeDiskBSDName: String,
        protocolName: String?,
        usbSpeedLabel: String?,
        isDegradedUSB2: Bool,
        isUSB4Tunnel: Bool,
        busCurrentMilliAmps: Int?,
        hubName: String? = nil,
        hubDepth: Int = 0,
        macPortLabel: String? = nil,
        portCurrentLimitMilliAmps: Int? = nil,
        portFaultCount: Int = 0,
        pcieLinkLabel: String? = nil,
        isThunderbolt: Bool = false,
        downgradedFromPeakLabel: String? = nil
    ) {
        self.wholeDiskBSDName = wholeDiskBSDName
        self.protocolName = protocolName
        self.usbSpeedLabel = usbSpeedLabel
        self.isDegradedUSB2 = isDegradedUSB2
        self.isUSB4Tunnel = isUSB4Tunnel
        self.busCurrentMilliAmps = busCurrentMilliAmps
        self.hubName = hubName
        self.hubDepth = hubDepth
        self.macPortLabel = macPortLabel
        self.portCurrentLimitMilliAmps = portCurrentLimitMilliAmps
        self.portFaultCount = portFaultCount
        self.pcieLinkLabel = pcieLinkLabel
        self.isThunderbolt = isThunderbolt
        self.downgradedFromPeakLabel = downgradedFromPeakLabel
    }

    public func withDowngradedFromPeak(_ peakLabel: String?) -> DiskLinkInfo {
        DiskLinkInfo(
            wholeDiskBSDName: wholeDiskBSDName,
            protocolName: protocolName,
            usbSpeedLabel: usbSpeedLabel,
            isDegradedUSB2: isDegradedUSB2,
            isUSB4Tunnel: isUSB4Tunnel,
            busCurrentMilliAmps: busCurrentMilliAmps,
            hubName: hubName,
            hubDepth: hubDepth,
            macPortLabel: macPortLabel,
            portCurrentLimitMilliAmps: portCurrentLimitMilliAmps,
            portFaultCount: portFaultCount,
            pcieLinkLabel: pcieLinkLabel,
            isThunderbolt: isThunderbolt,
            downgradedFromPeakLabel: peakLabel
        )
    }

    public var badgeText: String {
        var parts: [String] = []
        if isUSB4Tunnel {
            parts.append(L10n.text("USB4 Tunnel"))
        } else if isThunderbolt {
            parts.append(usbSpeedLabel.map { "Thunderbolt (\($0))" } ?? "Thunderbolt")
        } else if let usbSpeedLabel {
            if isDegradedUSB2 || !usbSpeedLabel.contains("Gbps") {
                parts.append("USB 2.0 (\(usbSpeedLabel))")
            } else {
                parts.append("USB 3 (\(usbSpeedLabel))")
            }
        } else if let pcieLinkLabel, !pcieLinkLabel.isEmpty {
            parts.append(pcieLinkLabel)
        } else if let protocolName, !protocolName.isEmpty {
            parts.append(protocolName)
        }
        if isThunderbolt || isUSB4Tunnel, let pcieLinkLabel, !pcieLinkLabel.isEmpty {
            parts.append(pcieLinkLabel)
        }
        if let mA = busCurrentMilliAmps, mA > 0 {
            parts.append("\(mA) mA")
        }
        if hubDepth >= 2 {
            parts.append(L10n.text("via \(hubDepth) Hubs"))
        } else if hubDepth == 1 || hubName != nil {
            parts.append(L10n.text("via Hub"))
        }
        return parts.isEmpty ? L10n.text("External") : parts.joined(separator: " · ")
    }

    public var hubTooltip: String? {
        var components: [String] = []
        if let macPortLabel, !macPortLabel.isEmpty {
            components.append(macPortLabel)
        }
        if let hubName, !hubName.isEmpty {
            components.append(hubName)
        }
        if portFaultCount > 0 {
            components.append(L10n.text("\(portFaultCount) bus \(portFaultCount == 1 ? L10n.text("fault") : L10n.text("faults"))"))
        }
        return components.isEmpty ? nil : components.joined(separator: " → ")
    }
}

public struct VolumeCheckBaseline: Codable, Sendable, Equatable {
    public let volumeKey: String
    public let volumeName: String
    public let lastBytesScanned: UInt64
    public let lastDurationSeconds: TimeInterval
    public let checkCount: Int
    public let totalHistoricalErrors: UInt64
    public let totalHistoricalRetries: UInt64
    public let lastCheckedAt: Date

    public init(
        volumeKey: String,
        volumeName: String,
        lastBytesScanned: UInt64,
        lastDurationSeconds: TimeInterval,
        checkCount: Int,
        totalHistoricalErrors: UInt64,
        totalHistoricalRetries: UInt64,
        lastCheckedAt: Date
    ) {
        self.volumeKey = volumeKey
        self.volumeName = volumeName
        self.lastBytesScanned = lastBytesScanned
        self.lastDurationSeconds = lastDurationSeconds
        self.checkCount = checkCount
        self.totalHistoricalErrors = totalHistoricalErrors
        self.totalHistoricalRetries = totalHistoricalRetries
        self.lastCheckedAt = lastCheckedAt
    }
}

public struct EstimatedProgress: Sendable, Equatable {
    public let fraction: Double
    public let expectedTotalBytes: UInt64
    public let estimatedRemainingSeconds: TimeInterval?
    public let basedOnCheckCount: Int

    public init(
        fraction: Double,
        expectedTotalBytes: UInt64,
        estimatedRemainingSeconds: TimeInterval?,
        basedOnCheckCount: Int
    ) {
        self.fraction = min(0.99, max(0.0, fraction))
        self.expectedTotalBytes = expectedTotalBytes
        self.estimatedRemainingSeconds = estimatedRemainingSeconds
        self.basedOnCheckCount = basedOnCheckCount
    }
}

public struct IOBlockStorageStats: Sendable, Equatable {
    public let wholeDiskBSDName: String
    public let bytesRead: UInt64
    public let bytesWritten: UInt64
    public let readOperations: UInt64
    public let writeOperations: UInt64
    public let readErrors: UInt64
    public let writeErrors: UInt64
    public let readRetries: UInt64
    public let writeRetries: UInt64
    /// Cumulative time spent on reads and writes, for average latency.
    public let readTimeNanoseconds: UInt64
    public let writeTimeNanoseconds: UInt64
    public let sampledAt: Date

    public init(
        wholeDiskBSDName: String,
        bytesRead: UInt64,
        bytesWritten: UInt64,
        readOperations: UInt64,
        writeOperations: UInt64,
        readErrors: UInt64,
        writeErrors: UInt64,
        readRetries: UInt64,
        writeRetries: UInt64,
        readTimeNanoseconds: UInt64 = 0,
        writeTimeNanoseconds: UInt64 = 0,
        sampledAt: Date
    ) {
        self.wholeDiskBSDName = wholeDiskBSDName
        self.bytesRead = bytesRead
        self.bytesWritten = bytesWritten
        self.readOperations = readOperations
        self.writeOperations = writeOperations
        self.readErrors = readErrors
        self.writeErrors = writeErrors
        self.readRetries = readRetries
        self.writeRetries = writeRetries
        self.readTimeNanoseconds = readTimeNanoseconds
        self.writeTimeNanoseconds = writeTimeNanoseconds
        self.sampledAt = sampledAt
    }

    public var totalErrors: UInt64 {
        readErrors + writeErrors
    }

    public var totalRetries: UInt64 {
        readRetries + writeRetries
    }
}

public enum DriveHealthStatus: Sendable, Equatable {
    public enum Severity: Int, Comparable, Sendable {
        case ok = 0
        case caution = 1
        case critical = 2

        public static func < (lhs: Severity, rhs: Severity) -> Bool {
            lhs.rawValue < rhs.rawValue
        }
    }

    case healthy
    case verifyingMetadata
    case stalled(seconds: Int)
    case retrying(readRetries: UInt64, writeRetries: UInt64)
    case hardwareErrors(readErrors: UInt64, writeErrors: UInt64)

    public var severity: Severity {
        switch self {
        case .healthy, .verifyingMetadata:
            return .ok
        case .stalled, .retrying:
            return .caution
        case .hardwareErrors:
            return .critical
        }
    }

    public var headline: String {
        switch self {
        case .healthy:
            return L10n.text("Hardware Healthy")
        case .verifyingMetadata:
            return L10n.text("Verifying Metadata")
        case .stalled(let seconds):
            return L10n.text("No I/O Activity (\(seconds)s)")
        case .retrying(let readRetries, let writeRetries):
            let total = readRetries + writeRetries
            return L10n.text("Drive Retrying (\(total) \(total == 1 ? L10n.text("retry") : L10n.text("retries")))")
        case .hardwareErrors(let readErrors, let writeErrors):
            let total = readErrors + writeErrors
            return L10n.text("Hardware I/O Errors (\(total))")
        }
    }

    public var detail: String {
        switch self {
        case .healthy:
            return L10n.text("0 read/write errors · 0 retries")
        case .verifyingMetadata:
            return L10n.text("fsck is actively processing directory/bitmap tables in memory")
        case .stalled:
            return L10n.text("No disk reads or writes recently; check USB-C cable or wait a moment")
        case .retrying(let readRetries, let writeRetries):
            return L10n.text("Read retries: \(readRetries) · Write retries: \(writeRetries)")
        case .hardwareErrors(let readErrors, let writeErrors):
            return L10n.text("Read errors: \(readErrors) · Write errors: \(writeErrors) — back up data once mounted")
        }
    }
}

public struct ThroughputSample: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let timestamp: Date
    public let readBytesPerSecond: Double
    public let writeBytesPerSecond: Double

    public init(
        id: UUID = UUID(),
        timestamp: Date,
        readBytesPerSecond: Double,
        writeBytesPerSecond: Double
    ) {
        self.id = id
        self.timestamp = timestamp
        self.readBytesPerSecond = readBytesPerSecond
        self.writeBytesPerSecond = writeBytesPerSecond
    }

    public var totalBytesPerSecond: Double {
        readBytesPerSecond + writeBytesPerSecond
    }
}

public struct ActiveCheckSession: Identifiable, Sendable, Equatable {
    public var id: String {
        "\(process.pid)-\(process.targetPartitionBSDName ?? "unknown")"
    }

    public let process: FsckProcessInfo
    public let volume: DiskVolumeInfo?
    public let detectedAt: Date
    public let latestStats: IOBlockStorageStats?
    public let readBytesPerSecond: Double
    public let writeBytesPerSecond: Double
    public let iops: Double
    public let throughputHistory: [ThroughputSample]
    public let health: DriveHealthStatus
    public let lastIOActivityAt: Date
    public let linkInfo: DiskLinkInfo?
    public let estimatedProgress: EstimatedProgress?

    public init(
        process: FsckProcessInfo,
        volume: DiskVolumeInfo?,
        detectedAt: Date,
        latestStats: IOBlockStorageStats?,
        readBytesPerSecond: Double,
        writeBytesPerSecond: Double,
        iops: Double,
        throughputHistory: [ThroughputSample],
        health: DriveHealthStatus,
        lastIOActivityAt: Date,
        linkInfo: DiskLinkInfo? = nil,
        estimatedProgress: EstimatedProgress? = nil
    ) {
        self.process = process
        self.volume = volume
        self.detectedAt = detectedAt
        self.latestStats = latestStats
        self.readBytesPerSecond = readBytesPerSecond
        self.writeBytesPerSecond = writeBytesPerSecond
        self.iops = iops
        self.throughputHistory = throughputHistory
        self.health = health
        self.lastIOActivityAt = lastIOActivityAt
        self.linkInfo = linkInfo
        self.estimatedProgress = estimatedProgress
    }

    public var displayVolumeName: String {
        if let volume {
            return volume.displayName
        }
        return partitionBSDName
    }

    public var filesystemLabel: String {
        if let kind = volume?.filesystemKind, !kind.isEmpty {
            return kind.uppercased() == "EXFAT" ? "exFAT" : kind.uppercased()
        }
        return process.filesystemDisplayName
    }

    public var partitionBSDName: String {
        process.targetPartitionBSDName ?? volume?.bsdName ?? "unknown"
    }

    public var wholeDiskBSDName: String {
        process.wholeDiskBSDName
            ?? volume?.wholeDiskBSDName
            ?? MountWatchFormatters.extractWholeDiskBSDName(from: partitionBSDName)
    }

    public var bytesScanned: UInt64 {
        latestStats?.bytesRead ?? 0
    }

    public var bytesWritten: UInt64 {
        latestStats?.bytesWritten ?? 0
    }

    public var readOnlyMountCommand: String {
        "diskutil mount readOnly /dev/\(partitionBSDName)"
    }

    public var diagnosticSummary: String {
        L10n.inEnglish { englishDiagnosticSummary }
    }

    private var englishDiagnosticSummary: String {
        let sizeStr = volume.map { MountWatchFormatters.formatBytes($0.mediaSizeBytes) } ?? "Unknown size"
        let statsLine: String
        if let latestStats {
            statsLine = "Read: \(MountWatchFormatters.formatBytes(latestStats.bytesRead)) (\(latestStats.readOperations) ops) | Write: \(MountWatchFormatters.formatBytes(latestStats.bytesWritten)) (\(latestStats.writeOperations) ops) | Errors(R/W): \(latestStats.readErrors)/\(latestStats.writeErrors) | Retries(R/W): \(latestStats.readRetries)/\(latestStats.writeRetries)"
        } else {
            statsLine = "IOKit statistics unavailable"
        }

        let linkLine: String
        if let linkInfo {
            let hubContext = linkInfo.hubTooltip.map { " [\($0)]" } ?? ""
            linkLine = "\nLink: \(linkInfo.badgeText)\(hubContext)"
        } else {
            linkLine = ""
        }

        return """
        MountWatch Diagnostic Summary
        Volume: \(displayVolumeName) (/dev/\(partitionBSDName), whole disk \(wholeDiskBSDName))
        Filesystem: \(filesystemLabel) | Capacity: \(sizeStr)\(linkLine)
        Process: \(process.executableName) (PID \(process.pid), \(process.mode.displayLabel), CPU \(String(format: "%.1f%%", process.cpuPercent)), elapsed \(MountWatchFormatters.formatElapsed(process.elapsedSeconds)))
        Command: \(process.rawCommand)
        Throughput: \(MountWatchFormatters.formatSpeed(readBytesPerSecond)) read, \(MountWatchFormatters.formatSpeed(writeBytesPerSecond)) write (\(Int(iops.rounded())) IOPS)
        Health: \(health.headline) — \(health.detail)
        IOKit: \(statsLine)
        """
    }
}

public enum CheckOutcome: Codable, Sendable, Equatable {
    case mounted(URL)
    case interrupted
    case failedToMount
    case unexpectedDisconnect
}

public struct CompletedCheckRecord: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public let volumeName: String
    public let bsdName: String
    public let filesystem: String
    public let startedAt: Date
    public let finishedAt: Date
    public let durationSeconds: TimeInterval
    public let outcome: CheckOutcome
    public let totalBytesRead: UInt64
    public let totalBytesWritten: UInt64
    public let readErrors: UInt64
    public let writeErrors: UInt64
    public let readRetries: UInt64
    public let volumeKey: String?
    public let volumeUsedBytes: UInt64?

    public init(
        id: UUID = UUID(),
        volumeName: String,
        bsdName: String,
        filesystem: String,
        startedAt: Date,
        finishedAt: Date,
        durationSeconds: TimeInterval,
        outcome: CheckOutcome,
        totalBytesRead: UInt64,
        totalBytesWritten: UInt64,
        readErrors: UInt64,
        writeErrors: UInt64,
        readRetries: UInt64,
        volumeKey: String? = nil,
        volumeUsedBytes: UInt64? = nil
    ) {
        self.id = id
        self.volumeName = volumeName
        self.bsdName = bsdName
        self.filesystem = filesystem
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.durationSeconds = durationSeconds
        self.outcome = outcome
        self.totalBytesRead = totalBytesRead
        self.totalBytesWritten = totalBytesWritten
        self.readErrors = readErrors
        self.writeErrors = writeErrors
        self.readRetries = readRetries
        self.volumeKey = volumeKey
        self.volumeUsedBytes = volumeUsedBytes
    }
}

public struct SystemLogEntry: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let timestamp: String
    public let level: String
    public let process: String
    public let message: String

    public init(
        id: UUID = UUID(),
        timestamp: String,
        level: String,
        process: String,
        message: String
    ) {
        self.id = id
        self.timestamp = timestamp
        self.level = level
        self.process = process
        self.message = message
    }
}

public struct EjectBlocker: Identifiable, Codable, Sendable, Equatable {
    public var id: Int32 { pid }
    public let pid: Int32
    public let processName: String
    public let openPaths: [String]

    public init(pid: Int32, processName: String, openPaths: [String]) {
        self.pid = pid
        self.processName = processName
        self.openPaths = openPaths
    }
}

public enum SmartDataSource: String, Codable, Sendable, Equatable {
    case iokitNVMe
    case iokitATA
    case smartctl

    public var displayLabel: String {
        switch self {
        case .iokitNVMe:
            return "IOKit NVMe"
        case .iokitATA:
            return "IOKit ATA"
        case .smartctl:
            return "smartctl"
        }
    }
}

public enum SmartDriveKind: String, Codable, Sendable, Equatable {
    case nvme
    case ata
    case unknown
}

public enum SmartHealthStatus: String, Codable, Sendable, Equatable {
    case healthy
    case warning
    case failing

    public var label: String {
        switch self {
        case .healthy:
            return L10n.text("Healthy")
        case .warning:
            return L10n.text("Warning")
        case .failing:
            return L10n.text("Failing")
        }
    }
}

public struct SmartAttribute: Codable, Sendable, Equatable, Identifiable {
    public let id: Int
    public let name: String
    public let rawValue: UInt64
    public let formattedValue: String
    public let current: Int?
    public let worst: Int?
    public let threshold: Int?
    public let severity: SmartHealthStatus

    public init(
        id: Int,
        name: String,
        rawValue: UInt64,
        formattedValue: String,
        current: Int? = nil,
        worst: Int? = nil,
        threshold: Int? = nil,
        severity: SmartHealthStatus = .healthy
    ) {
        self.id = id
        self.name = name
        self.rawValue = rawValue
        self.formattedValue = formattedValue
        self.current = current
        self.worst = worst
        self.threshold = threshold
        self.severity = severity
    }
}

public struct SmartHealthReport: Codable, Sendable, Equatable {
    public let wholeDiskBSDName: String
    public let passed: Bool?
    public let temperatureCelsius: Int?
    public let powerOnHours: Int?
    public let reallocatedSectors: Int?
    public let pendingSectors: Int?
    public let modelName: String?
    public let summary: String

    public let source: SmartDataSource
    public let driveKind: SmartDriveKind
    public let percentageUsed: Int?
    public let availableSparePercent: Int?
    public let availableSpareThresholdPercent: Int?
    public let dataUnitsReadBytes: UInt64?
    public let dataUnitsWrittenBytes: UInt64?
    public let unsafeShutdowns: UInt64?
    public let powerCycles: UInt64?
    public let mediaErrors: UInt64?
    public let criticalWarningFlags: UInt8?
    public let uncorrectableSectors: Int?
    public let crcErrorCount: Int?
    public let commandTimeouts: Int?
    public let keyAttributes: [SmartAttribute]

    public init(
        wholeDiskBSDName: String,
        passed: Bool?,
        temperatureCelsius: Int?,
        powerOnHours: Int?,
        reallocatedSectors: Int?,
        pendingSectors: Int?,
        modelName: String?,
        summary: String,
        source: SmartDataSource = .smartctl,
        driveKind: SmartDriveKind = .unknown,
        percentageUsed: Int? = nil,
        availableSparePercent: Int? = nil,
        availableSpareThresholdPercent: Int? = nil,
        dataUnitsReadBytes: UInt64? = nil,
        dataUnitsWrittenBytes: UInt64? = nil,
        unsafeShutdowns: UInt64? = nil,
        powerCycles: UInt64? = nil,
        mediaErrors: UInt64? = nil,
        criticalWarningFlags: UInt8? = nil,
        uncorrectableSectors: Int? = nil,
        crcErrorCount: Int? = nil,
        commandTimeouts: Int? = nil,
        keyAttributes: [SmartAttribute] = []
    ) {
        self.wholeDiskBSDName = wholeDiskBSDName
        self.passed = passed
        self.temperatureCelsius = temperatureCelsius
        self.powerOnHours = powerOnHours
        self.reallocatedSectors = reallocatedSectors
        self.pendingSectors = pendingSectors
        self.modelName = modelName
        self.summary = summary
        self.source = source
        self.driveKind = driveKind
        self.percentageUsed = percentageUsed
        self.availableSparePercent = availableSparePercent
        self.availableSpareThresholdPercent = availableSpareThresholdPercent
        self.dataUnitsReadBytes = dataUnitsReadBytes
        self.dataUnitsWrittenBytes = dataUnitsWrittenBytes
        self.unsafeShutdowns = unsafeShutdowns
        self.powerCycles = powerCycles
        self.mediaErrors = mediaErrors
        self.criticalWarningFlags = criticalWarningFlags
        self.uncorrectableSectors = uncorrectableSectors
        self.crcErrorCount = crcErrorCount
        self.commandTimeouts = commandTimeouts
        self.keyAttributes = keyAttributes
    }

    public var lifeRemainingPercent: Int? {
        percentageUsed.map { max(0, 100 - $0) }
    }

    public var totalMediaOrSectorErrors: UInt64 {
        switch driveKind {
        case .nvme:
            return mediaErrors ?? UInt64(max(0, reallocatedSectors ?? 0))
        case .ata, .unknown:
            let realloc = UInt64(max(0, reallocatedSectors ?? 0))
            let pending = UInt64(max(0, pendingSectors ?? 0))
            let uncorr = UInt64(max(0, uncorrectableSectors ?? 0))
            return max(mediaErrors ?? 0, realloc + pending + uncorr)
        }
    }

    public var criticalWarningDescriptions: [String] {
        guard let flags = criticalWarningFlags, flags != 0 else { return [] }
        var result: [String] = []
        if (flags & 0x01) != 0 { result.append(L10n.text("Available spare below threshold")) }
        if (flags & 0x02) != 0 { result.append(L10n.text("Temperature threshold exceeded")) }
        if (flags & 0x04) != 0 { result.append(L10n.text("NVM subsystem reliability degraded")) }
        if (flags & 0x08) != 0 { result.append(L10n.text("Media placed in read-only mode")) }
        if (flags & 0x10) != 0 { result.append(L10n.text("Volatile memory backup device failed")) }
        if result.isEmpty { result.append(L10n.text("Critical warning flag 0x\(String(flags, radix: 16))")) }
        return result
    }

    public var isSpareLow: Bool {
        guard let spare = availableSparePercent, let thresh = availableSpareThresholdPercent else {
            return false
        }
        return spare <= thresh
    }

    /// Used when no user-configured limit is available.
    public static let defaultTemperatureWarningCelsius = 65

    public var overallHealth: SmartHealthStatus {
        health(temperatureWarningCelsius: Self.defaultTemperatureWarningCelsius)
    }

    public func health(temperatureWarningCelsius limit: Int) -> SmartHealthStatus {
        if passed == false
            || (criticalWarningFlags ?? 0) != 0
            || (percentageUsed ?? 0) >= 98
            || (uncorrectableSectors ?? 0) > 0
            || (pendingSectors ?? 0) > 0
            || (mediaErrors ?? 0) > 0
            || isSpareLow {
            return .failing
        }
        if (reallocatedSectors ?? 0) > 0
            || (percentageUsed ?? 0) >= 85
            || (crcErrorCount ?? 0) >= 5
            || (temperatureCelsius ?? 0) >= limit {
            return .warning
        }
        return .healthy
    }

    public var healthAlerts: [String] {
        healthAlerts(temperatureWarningCelsius: Self.defaultTemperatureWarningCelsius)
    }

    /// `summary` in the app's language. The stored one stays English for reports and the command-line tool.
    public var localizedSummary: String {
        var parts: [String] = []
        if let passed { parts.append(passed ? L10n.text("PASSED") : L10n.text("FAILED")) }
        if let temperatureCelsius { parts.append("\(temperatureCelsius)°C") }
        if let lifeRemainingPercent { parts.append(L10n.text("\(lifeRemainingPercent)% life")) }
        if let powerOnHours { parts.append("\(powerOnHours)h") }
        if let reallocatedSectors, reallocatedSectors > 0 { parts.append(L10n.text("\(reallocatedSectors) reallocated")) }
        if let pendingSectors, pendingSectors > 0 { parts.append(L10n.text("\(pendingSectors) pending")) }
        if let mediaErrors, mediaErrors > 0 { parts.append(L10n.text("\(mediaErrors) media err")) }
        if let crcErrorCount, crcErrorCount > 0 { parts.append(L10n.text("\(crcErrorCount) CRC err")) }
        return parts.isEmpty ? L10n.text("S.M.A.R.T. data available") : parts.joined(separator: " · ")
    }

    public func healthAlerts(temperatureWarningCelsius limit: Int) -> [String] {
        var alerts = criticalWarningDescriptions
        if passed == false && alerts.isEmpty {
            alerts.append(L10n.text("Drive reported S.M.A.R.T. health failure"))
        }
        if let used = percentageUsed, used >= 85 {
            alerts.append(L10n.text("SSD wear at \(used)% (\(max(0, 100 - used))% life remaining)"))
        }
        if let uncorr = uncorrectableSectors, uncorr > 0 {
            alerts.append(L10n.text("\(uncorr) uncorrectable \(uncorr == 1 ? L10n.text("sector") : L10n.text("sectors")) detected"))
        }
        if let pending = pendingSectors, pending > 0 {
            alerts.append(L10n.text("\(pending) pending \(pending == 1 ? L10n.text("sector") : L10n.text("sectors")) awaiting reallocation"))
        }
        if let realloc = reallocatedSectors, realloc > 0, driveKind != .nvme {
            alerts.append(L10n.text("\(realloc) reallocated \(realloc == 1 ? L10n.text("sector") : L10n.text("sectors"))"))
        }
        if let media = mediaErrors, media > 0 {
            alerts.append(L10n.text("\(media) NVMe media/integrity \(media == 1 ? L10n.text("error") : L10n.text("errors"))"))
        }
        if let crc = crcErrorCount, crc >= 5 {
            alerts.append(L10n.text("\(crc) UDMA CRC errors — inspect cable or enclosure"))
        }
        if let temp = temperatureCelsius, temp >= limit {
            alerts.append(L10n.text("Elevated drive temperature (\(temp)°C)"))
        }
        return alerts
    }
}

public struct DriveSmartSnapshot: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public let recordedAt: Date
    public let temperatureCelsius: Int?
    public let percentageUsed: Int?
    public let mediaOrSectorErrors: UInt64
    public let crcErrors: Int?
    public let passed: Bool?

    public init(
        id: UUID = UUID(),
        recordedAt: Date,
        temperatureCelsius: Int?,
        percentageUsed: Int?,
        mediaOrSectorErrors: UInt64,
        crcErrors: Int?,
        passed: Bool?
    ) {
        self.id = id
        self.recordedAt = recordedAt
        self.temperatureCelsius = temperatureCelsius
        self.percentageUsed = percentageUsed
        self.mediaOrSectorErrors = mediaOrSectorErrors
        self.crcErrors = crcErrors
        self.passed = passed
    }
}

public struct DiskLiveActivity: Sendable, Equatable {
    public let wholeDiskBSDName: String
    public let readBytesPerSecond: Double
    public let writeBytesPerSecond: Double
    public let iops: Double
    public let deltaReadErrors: UInt64
    public let deltaWriteErrors: UInt64
    public let deltaReadRetries: UInt64
    public let deltaWriteRetries: UInt64
    public let sampledAt: Date

    public init(
        wholeDiskBSDName: String,
        readBytesPerSecond: Double,
        writeBytesPerSecond: Double,
        iops: Double,
        deltaReadErrors: UInt64 = 0,
        deltaWriteErrors: UInt64 = 0,
        deltaReadRetries: UInt64 = 0,
        deltaWriteRetries: UInt64 = 0,
        sampledAt: Date = Date()
    ) {
        self.wholeDiskBSDName = wholeDiskBSDName
        self.readBytesPerSecond = readBytesPerSecond
        self.writeBytesPerSecond = writeBytesPerSecond
        self.iops = iops
        self.deltaReadErrors = deltaReadErrors
        self.deltaWriteErrors = deltaWriteErrors
        self.deltaReadRetries = deltaReadRetries
        self.deltaWriteRetries = deltaWriteRetries
        self.sampledAt = sampledAt
    }

    public var totalBytesPerSecond: Double {
        readBytesPerSecond + writeBytesPerSecond
    }

    public var isActivelyTransferring: Bool {
        totalBytesPerSecond >= 1_000_000
    }

    public var compactRateLabel: String {
        if readBytesPerSecond >= 500_000 && writeBytesPerSecond >= 500_000 {
            return "⇅ \(MountWatchFormatters.formatSpeed(totalBytesPerSecond))"
        }
        if writeBytesPerSecond > readBytesPerSecond {
            return "↑ \(MountWatchFormatters.formatSpeed(writeBytesPerSecond))"
        }
        return "↓ \(MountWatchFormatters.formatSpeed(readBytesPerSecond))"
    }
}

public enum DiskBackgroundActivityKind: String, Codable, Sendable, Equatable {
    case timeMachine
    case spotlightIndexing
    case encryptedLocked
}

public struct DiskBackgroundContext: Codable, Sendable, Equatable {
    public let kind: DiskBackgroundActivityKind
    public let detail: String?

    public init(kind: DiskBackgroundActivityKind, detail: String? = nil) {
        self.kind = kind
        self.detail = detail
    }

    public var badgeLabel: String {
        switch kind {
        case .timeMachine:
            if let detail, !detail.isEmpty {
                return L10n.text("Time Machine \(detail)")
            }
            return "Time Machine"
        case .spotlightIndexing:
            return L10n.text("Indexing")
        case .encryptedLocked:
            return L10n.text("Locked")
        }
    }
}

public struct MountedDriveErrorEvent: Sendable, Equatable {
    public let wholeDiskBSDName: String
    public let displayName: String
    public let volumeKey: String
    public let readErrors: UInt64
    public let writeErrors: UInt64
    public let deltaErrors: UInt64
    public let occurredAt: Date

    public init(
        wholeDiskBSDName: String,
        displayName: String,
        volumeKey: String,
        readErrors: UInt64,
        writeErrors: UInt64,
        deltaErrors: UInt64,
        occurredAt: Date = Date()
    ) {
        self.wholeDiskBSDName = wholeDiskBSDName
        self.displayName = displayName
        self.volumeKey = volumeKey
        self.readErrors = readErrors
        self.writeErrors = writeErrors
        self.deltaErrors = deltaErrors
        self.occurredAt = occurredAt
    }
}

public enum DriveReliabilityTier: Int, Comparable, Codable, Sendable {
    case ok = 0
    case watch = 1
    case atRisk = 2

    public static func < (lhs: DriveReliabilityTier, rhs: DriveReliabilityTier) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    public var label: String {
        switch self {
        case .ok:
            return L10n.text("Healthy")
        case .watch:
            return L10n.text("Watch")
        case .atRisk:
            return L10n.text("At Risk")
        }
    }
}

public struct DriveRepairSample: Codable, Sendable, Equatable, Identifiable {
    public static let minNormalizedBytesScanned: UInt64 = 10_000_000
    public static let minNormalizedUsedBytes: UInt64 = 100_000_000

    public let id: UUID
    public let completedAt: Date
    public let durationSeconds: TimeInterval
    public let bytesScanned: UInt64
    public let readErrors: UInt64
    public let writeErrors: UInt64
    public let retries: UInt64
    public let outcome: CheckOutcome
    public let volumeUsedBytes: UInt64?

    public init(
        id: UUID = UUID(),
        completedAt: Date,
        durationSeconds: TimeInterval,
        bytesScanned: UInt64 = 0,
        readErrors: UInt64 = 0,
        writeErrors: UInt64 = 0,
        retries: UInt64 = 0,
        outcome: CheckOutcome,
        volumeUsedBytes: UInt64? = nil
    ) {
        self.id = id
        self.completedAt = completedAt
        self.durationSeconds = durationSeconds
        self.bytesScanned = bytesScanned
        self.readErrors = readErrors
        self.writeErrors = writeErrors
        self.retries = retries
        self.outcome = outcome
        self.volumeUsedBytes = volumeUsedBytes
    }

    public var averageBytesPerSecond: Double {
        guard durationSeconds > 0, bytesScanned > 0 else { return 0 }
        return Double(bytesScanned) / durationSeconds
    }

    public var secondsPerGBScanned: Double? {
        guard durationSeconds > 0, bytesScanned >= Self.minNormalizedBytesScanned else { return nil }
        return durationSeconds / (Double(bytesScanned) / 1_000_000_000.0)
    }

    public var secondsPerGBUsed: Double? {
        guard durationSeconds > 0, let used = volumeUsedBytes, used >= Self.minNormalizedUsedBytes else { return nil }
        return durationSeconds / (Double(used) / 1_000_000_000.0)
    }

    public var totalErrors: UInt64 {
        readErrors + writeErrors
    }
}

public enum RepairTrendBasis: Sendable, Equatable {
    case bytesScanned(baselineBytesPerSecond: Double, latestBytesPerSecond: Double)
    case usedCapacity(baselineSecondsPerGB: Double, latestSecondsPerGB: Double)
    case rawDuration
}

public enum DriveRepairTrend: Sendable, Equatable {
    case insufficientData
    case stable
    case lengthening(
        ratio: Double,
        baselineSeconds: TimeInterval,
        latestSeconds: TimeInterval,
        throughputDropped: Bool,
        basis: RepairTrendBasis
    )

    public var isLengthening: Bool {
        if case .lengthening = self {
            return true
        }
        return false
    }
}

public struct DriveReliabilityLedger: Codable, Sendable, Equatable, Identifiable {
    public var id: String { volumeKey }
    public let volumeKey: String
    public var volumeName: String
    public var filesystem: String?
    public let firstSeenAt: Date
    public var lastSeenAt: Date
    public var dirtyMountCount: Int
    public var unexpectedDisconnectCount: Int
    public var failedMountCount: Int
    public var cumulativeReadErrors: UInt64
    public var cumulativeWriteErrors: UInt64
    public var cumulativeRetries: UInt64
    public var peakLinkSpeedLabel: String?
    public var peakLinkSpeedMbps: Int?
    public var lastSmartPassed: Bool?
    public var lastSmartTemperatureC: Int?
    public var lastSmartCheckedAt: Date?
    public var lastSmartWearPercent: Int?
    public var lastSmartTotalWrittenBytes: UInt64?
    public var lastSmartMediaErrors: UInt64?
    public var lastSmartCrcErrors: Int?
    public var peakSmartTemperatureC: Int?
    public var smartSnapshots: [DriveSmartSnapshot]
    public var lastErrorAt: Date?
    public var repairHistory: [DriveRepairSample]

    private enum CodingKeys: String, CodingKey {
        case volumeKey
        case volumeName
        case filesystem
        case firstSeenAt
        case lastSeenAt
        case dirtyMountCount
        case unexpectedDisconnectCount
        case failedMountCount
        case cumulativeReadErrors
        case cumulativeWriteErrors
        case cumulativeRetries
        case peakLinkSpeedLabel
        case peakLinkSpeedMbps
        case lastSmartPassed
        case lastSmartTemperatureC
        case lastSmartCheckedAt
        case lastSmartWearPercent
        case lastSmartTotalWrittenBytes
        case lastSmartMediaErrors
        case lastSmartCrcErrors
        case peakSmartTemperatureC
        case smartSnapshots
        case lastErrorAt
        case repairHistory
    }

    public init(
        volumeKey: String,
        volumeName: String,
        filesystem: String? = nil,
        firstSeenAt: Date,
        lastSeenAt: Date,
        dirtyMountCount: Int = 0,
        unexpectedDisconnectCount: Int = 0,
        failedMountCount: Int = 0,
        cumulativeReadErrors: UInt64 = 0,
        cumulativeWriteErrors: UInt64 = 0,
        cumulativeRetries: UInt64 = 0,
        peakLinkSpeedLabel: String? = nil,
        peakLinkSpeedMbps: Int? = nil,
        lastSmartPassed: Bool? = nil,
        lastSmartTemperatureC: Int? = nil,
        lastSmartCheckedAt: Date? = nil,
        lastSmartWearPercent: Int? = nil,
        lastSmartTotalWrittenBytes: UInt64? = nil,
        lastSmartMediaErrors: UInt64? = nil,
        lastSmartCrcErrors: Int? = nil,
        peakSmartTemperatureC: Int? = nil,
        smartSnapshots: [DriveSmartSnapshot] = [],
        lastErrorAt: Date? = nil,
        repairHistory: [DriveRepairSample] = []
    ) {
        self.volumeKey = volumeKey
        self.volumeName = volumeName
        self.filesystem = filesystem
        self.firstSeenAt = firstSeenAt
        self.lastSeenAt = lastSeenAt
        self.dirtyMountCount = dirtyMountCount
        self.unexpectedDisconnectCount = unexpectedDisconnectCount
        self.failedMountCount = failedMountCount
        self.cumulativeReadErrors = cumulativeReadErrors
        self.cumulativeWriteErrors = cumulativeWriteErrors
        self.cumulativeRetries = cumulativeRetries
        self.peakLinkSpeedLabel = peakLinkSpeedLabel
        self.peakLinkSpeedMbps = peakLinkSpeedMbps
        self.lastSmartPassed = lastSmartPassed
        self.lastSmartTemperatureC = lastSmartTemperatureC
        self.lastSmartCheckedAt = lastSmartCheckedAt
        self.lastSmartWearPercent = lastSmartWearPercent
        self.lastSmartTotalWrittenBytes = lastSmartTotalWrittenBytes
        self.lastSmartMediaErrors = lastSmartMediaErrors
        self.lastSmartCrcErrors = lastSmartCrcErrors
        self.peakSmartTemperatureC = peakSmartTemperatureC
        self.smartSnapshots = smartSnapshots
        self.lastErrorAt = lastErrorAt
        self.repairHistory = repairHistory
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        volumeKey = try container.decode(String.self, forKey: .volumeKey)
        volumeName = try container.decode(String.self, forKey: .volumeName)
        filesystem = try container.decodeIfPresent(String.self, forKey: .filesystem)
        firstSeenAt = try container.decode(Date.self, forKey: .firstSeenAt)
        lastSeenAt = try container.decode(Date.self, forKey: .lastSeenAt)
        dirtyMountCount = try container.decode(Int.self, forKey: .dirtyMountCount)
        unexpectedDisconnectCount = try container.decode(Int.self, forKey: .unexpectedDisconnectCount)
        failedMountCount = try container.decode(Int.self, forKey: .failedMountCount)
        cumulativeReadErrors = try container.decode(UInt64.self, forKey: .cumulativeReadErrors)
        cumulativeWriteErrors = try container.decode(UInt64.self, forKey: .cumulativeWriteErrors)
        cumulativeRetries = try container.decode(UInt64.self, forKey: .cumulativeRetries)
        peakLinkSpeedLabel = try container.decodeIfPresent(String.self, forKey: .peakLinkSpeedLabel)
        peakLinkSpeedMbps = try container.decodeIfPresent(Int.self, forKey: .peakLinkSpeedMbps)
        lastSmartPassed = try container.decodeIfPresent(Bool.self, forKey: .lastSmartPassed)
        lastSmartTemperatureC = try container.decodeIfPresent(Int.self, forKey: .lastSmartTemperatureC)
        lastSmartCheckedAt = try container.decodeIfPresent(Date.self, forKey: .lastSmartCheckedAt)
        lastSmartWearPercent = try container.decodeIfPresent(Int.self, forKey: .lastSmartWearPercent)
        lastSmartTotalWrittenBytes = try container.decodeIfPresent(UInt64.self, forKey: .lastSmartTotalWrittenBytes)
        lastSmartMediaErrors = try container.decodeIfPresent(UInt64.self, forKey: .lastSmartMediaErrors)
        lastSmartCrcErrors = try container.decodeIfPresent(Int.self, forKey: .lastSmartCrcErrors)
        peakSmartTemperatureC = try container.decodeIfPresent(Int.self, forKey: .peakSmartTemperatureC)
        smartSnapshots = try container.decodeIfPresent([DriveSmartSnapshot].self, forKey: .smartSnapshots) ?? []
        lastErrorAt = try container.decodeIfPresent(Date.self, forKey: .lastErrorAt)
        repairHistory = try container.decodeIfPresent([DriveRepairSample].self, forKey: .repairHistory) ?? []
    }

    public var totalCumulativeErrors: UInt64 {
        cumulativeReadErrors + cumulativeWriteErrors
    }

    public var meaningfulRepairSamples: [DriveRepairSample] {
        repairHistory
            .filter { $0.durationSeconds >= 3.0 && $0.outcome != .unexpectedDisconnect }
            .sorted { $0.completedAt < $1.completedAt }
    }

    public var repairTrend: DriveRepairTrend {
        let samples = meaningfulRepairSamples
        guard samples.count >= 3 else {
            return .insufficientData
        }

        let latest = samples[samples.count - 1]
        let previous = samples[samples.count - 2]
        let baselineSamples = Array(samples.dropLast(2).suffix(6))
        guard let baselineSeconds = Self.median(baselineSamples.map(\.durationSeconds)), baselineSeconds > 0 else {
            return .insufficientData
        }

        let latestRatio: Double
        let previousRatio: Double
        let excessSeconds: TimeInterval
        let throughputDropped: Bool
        let basis: RepairTrendBasis

        if let latestPerGB = latest.secondsPerGBScanned,
           let previousPerGB = previous.secondsPerGBScanned,
           let baselinePerGB = Self.median(baselineSamples.compactMap(\.secondsPerGBScanned)),
           baselinePerGB > 0 {
            latestRatio = latestPerGB / baselinePerGB
            previousRatio = previousPerGB / baselinePerGB
            let expectedLatestSeconds = baselinePerGB * (Double(latest.bytesScanned) / 1_000_000_000.0)
            excessSeconds = latest.durationSeconds - expectedLatestSeconds
            let baselineThroughput = Self.median(
                baselineSamples.compactMap { $0.secondsPerGBScanned != nil ? $0.averageBytesPerSecond : nil }
            ) ?? (1_000_000_000.0 / baselinePerGB)
            throughputDropped = latest.averageBytesPerSecond > 0
                && latest.averageBytesPerSecond <= baselineThroughput * 0.67
            basis = .bytesScanned(
                baselineBytesPerSecond: baselineThroughput,
                latestBytesPerSecond: latest.averageBytesPerSecond
            )
        } else if let latestPerUsedGB = latest.secondsPerGBUsed,
                  let previousPerUsedGB = previous.secondsPerGBUsed,
                  let baselinePerUsedGB = Self.median(baselineSamples.compactMap(\.secondsPerGBUsed)),
                  baselinePerUsedGB > 0,
                  let latestUsed = latest.volumeUsedBytes {
            latestRatio = latestPerUsedGB / baselinePerUsedGB
            previousRatio = previousPerUsedGB / baselinePerUsedGB
            let expectedLatestSeconds = baselinePerUsedGB * (Double(latestUsed) / 1_000_000_000.0)
            excessSeconds = latest.durationSeconds - expectedLatestSeconds
            throughputDropped = false
            basis = .usedCapacity(
                baselineSecondsPerGB: baselinePerUsedGB,
                latestSecondsPerGB: latestPerUsedGB
            )
        } else {
            latestRatio = latest.durationSeconds / baselineSeconds
            previousRatio = previous.durationSeconds / baselineSeconds
            excessSeconds = latest.durationSeconds - baselineSeconds
            throughputDropped = false
            basis = .rawDuration
        }

        guard latestRatio >= 1.5, previousRatio >= 1.2, excessSeconds >= 15.0 else {
            return .stable
        }

        return .lengthening(
            ratio: latestRatio,
            baselineSeconds: baselineSeconds,
            latestSeconds: latest.durationSeconds,
            throughputDropped: throughputDropped,
            basis: basis
        )
    }

    public var recentDurationProgression: String? {
        let samples = meaningfulRepairSamples
        guard !samples.isEmpty else { return nil }
        return samples.suffix(5)
            .map { MountWatchFormatters.formatElapsed($0.durationSeconds) }
            .joined(separator: " → ")
    }

    private static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        return sorted.count.isMultiple(of: 2)
            ? (sorted[mid - 1] + sorted[mid]) / 2.0
            : sorted[mid]
    }

    public var tier: DriveReliabilityTier {
        let isSevereSlowdown: Bool
        if case let .lengthening(ratio, _, _, _, _) = repairTrend, ratio >= 2.5 {
            isSevereSlowdown = true
        } else {
            isSevereSlowdown = false
        }

        if totalCumulativeErrors >= 5
            || lastSmartPassed == false
            || failedMountCount >= 2
            || isSevereSlowdown
            || (lastSmartWearPercent ?? 0) >= 95
            || (lastSmartMediaErrors ?? 0) >= 5 {
            return .atRisk
        }
        if totalCumulativeErrors >= 1
            || dirtyMountCount >= 3
            || unexpectedDisconnectCount >= 3
            || cumulativeRetries >= 5
            || repairTrend.isLengthening
            || (lastSmartWearPercent ?? 0) >= 85
            || (lastSmartMediaErrors ?? 0) >= 1
            || (lastSmartCrcErrors ?? 0) >= 5 {
            return .watch
        }
        return .ok
    }

    public var summaryLine: String {
        var parts: [String] = []
        if dirtyMountCount > 0 {
            parts.append(L10n.text("\(dirtyMountCount) dirty \(dirtyMountCount == 1 ? L10n.text("mount") : L10n.text("mounts"))"))
        }
        if unexpectedDisconnectCount > 0 {
            parts.append(L10n.text("\(unexpectedDisconnectCount) unexpected \(unexpectedDisconnectCount == 1 ? L10n.text("disconnect") : L10n.text("disconnects"))"))
        }
        if totalCumulativeErrors > 0 {
            parts.append(L10n.text("\(totalCumulativeErrors) I/O \(totalCumulativeErrors == 1 ? L10n.text("error") : L10n.text("errors"))"))
        } else if cumulativeRetries > 0 {
            parts.append("\(cumulativeRetries) \(cumulativeRetries == 1 ? L10n.text("retry") : L10n.text("retries"))")
        }
        if case let .lengthening(ratio, _, _, _, _) = repairTrend {
            parts.append(L10n.text("Repairs ↑ \(L10n.decimal(ratio))× slower"))
        }
        if let peakLinkSpeedLabel, !peakLinkSpeedLabel.isEmpty {
            parts.append(L10n.text("Peak \(peakLinkSpeedLabel)"))
        }
        if let lastSmartPassed {
            var smartPart = lastSmartPassed ? "SMART OK" : L10n.text("SMART Failed")
            if let wear = lastSmartWearPercent {
                smartPart += L10n.text(" · \(max(0, 100 - wear))% life")
            }
            parts.append(smartPart)
        }
        if let peakTemp = peakSmartTemperatureC {
            parts.append(L10n.text("Peak \(peakTemp)°C"))
        }
        return parts.isEmpty ? L10n.text("Clean behavioral history") : parts.joined(separator: " · ")
    }
}

public enum CheckEvent: Sendable, Equatable {
    case started(ActiveCheckSession)
    case healthDegraded(ActiveCheckSession, previous: DriveHealthStatus)
    case completed(CompletedCheckRecord)
    case mountedDriveErrorsDetected(MountedDriveErrorEvent)
}

public enum MountWatchFormatters {
    public static func formatBytes(_ bytes: UInt64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useBytes, .useKB, .useMB, .useGB, .useTB]
        formatter.countStyle = .decimal
        formatter.includesUnit = true
        formatter.isAdaptive = true
        return formatter.string(fromByteCount: Int64(min(bytes, UInt64(Int64.max))))
    }

    public static func formatSpeed(_ bytesPerSecond: Double) -> String {
        let clamped = max(0, bytesPerSecond)
        if clamped >= 1_000_000_000 {
            return "\(L10n.decimal(clamped / 1_000_000_000, digits: 2)) GB/s"
        } else if clamped >= 1_000_000 {
            return "\(L10n.decimal(clamped / 1_000_000)) MB/s"
        } else if clamped >= 1_000 {
            return String(format: "%.0f KB/s", clamped / 1_000)
        } else {
            return String(format: "%.0f B/s", clamped)
        }
    }

    public static func formatElapsed(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%dh %02dm %02ds", hours, minutes, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }

    public static func extractWholeDiskBSDName(from bsdName: String) -> String {
        let cleaned = bsdName
            .replacingOccurrences(of: "/dev/r", with: "")
            .replacingOccurrences(of: "/dev/", with: "")

        guard cleaned.hasPrefix("disk") else { return cleaned }
        let afterDisk = cleaned.dropFirst(4)
        let digits = afterDisk.prefix { $0.isNumber }
        guard !digits.isEmpty else { return cleaned }
        return "disk" + digits
    }

    public static func parseSpeedMbps(from label: String?) -> Int? {
        guard let label else { return nil }
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return nil }

        let numberToken = trimmed
            .components(separatedBy: CharacterSet(charactersIn: "0123456789.").inverted)
            .first(where: { !$0.isEmpty })
        guard let numberToken, let value = Double(numberToken), value > 0 else {
            return nil
        }

        if trimmed.contains("gbps") {
            return Int((value * 1000.0).rounded())
        }
        if trimmed.contains("mbps") {
            return Int(value.rounded())
        }
        if trimmed.contains("kbps") {
            return max(1, Int((value / 1000.0).rounded()))
        }
        return nil
    }
}

public enum DiskUtilMessageFormatter: Sendable {
    private static let ignoredHintPrefixes = [
        "see \"diskutil",
        "if it has a partitioning scheme",
        "use \"diskutil",
        "try \"diskutil",
        "you may want to",
        "note:",
    ]

    public static func conciseError(from raw: String) -> String {
        let lines = raw
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        let meaningful = lines.first { line in
            let lower = line.lowercased()
            return !ignoredHintPrefixes.contains { lower.hasPrefix($0) }
        } ?? lines.first ?? raw.trimmingCharacters(in: .whitespacesAndNewlines)

        let collapsed = meaningful
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")

        if collapsed.count > 180 {
            return String(collapsed.prefix(179)) + "…"
        }
        return collapsed
    }

    public static func friendlyEjectError(
        domain: String,
        code: Int,
        fallbackDescription: String,
        hasDetectedBlockers: Bool
    ) -> String {
        let isBusy = (domain == NSOSStatusErrorDomain && code == -47)
            || (domain == NSPOSIXErrorDomain && code == 16)
            || fallbackDescription.contains("OSStatus error -47")
        if isBusy {
            return hasDetectedBlockers
                ? L10n.text("Volume is in use by the processes below.")
                : L10n.text("Volume is busy — likely in use by Finder, Spotlight, or a macOS background service. Close open files or wait a moment, then retry.")
        }
        if domain == NSOSStatusErrorDomain {
            switch code {
            case -35:
                return L10n.text("Volume is no longer mounted.")
            case -43:
                return L10n.text("Volume path could not be found — it may have already been disconnected.")
            case -128:
                return L10n.text("Eject was canceled.")
            case -5000:
                return L10n.text("Permission denied while ejecting this volume.")
            default:
                break
            }
        }
        if domain == NSPOSIXErrorDomain && (code == 1 || code == 13) {
            return L10n.text("Permission denied while ejecting this volume.")
        }
        return conciseError(from: fallbackDescription)
    }
}
