import Foundation

public enum FsckMode: String, Sendable, Equatable {
    case autoRepair
    case verifyOnly
    case unknown

    public var displayLabel: String {
        switch self {
        case .autoRepair:
            return "Auto-Repair"
        case .verifyOnly:
            return "Verify Only"
        case .unknown:
            return "Check"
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
        isLeaf: Bool = true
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
        return "External Disk (\(wholeDiskBSDName))"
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
        portFaultCount: Int = 0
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
    }

    public var badgeText: String {
        var parts: [String] = []
        if isUSB4Tunnel {
            parts.append("USB4 Tunnel")
        } else if let usbSpeedLabel {
            if isDegradedUSB2 {
                parts.append("USB 2.0 (\(usbSpeedLabel))")
            } else {
                parts.append("USB 3 (\(usbSpeedLabel))")
            }
        } else if let protocolName, !protocolName.isEmpty {
            parts.append(protocolName)
        }
        if let mA = busCurrentMilliAmps, mA > 0 {
            parts.append("\(mA) mA")
        }
        if hubDepth >= 2 {
            parts.append("via \(hubDepth) Hubs")
        } else if hubDepth == 1 || hubName != nil {
            parts.append("via Hub")
        }
        return parts.isEmpty ? "External" : parts.joined(separator: " · ")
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
            components.append("\(portFaultCount) bus \(portFaultCount == 1 ? "fault" : "faults")")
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
            return "Hardware Healthy"
        case .verifyingMetadata:
            return "Verifying Metadata"
        case .stalled(let seconds):
            return "No I/O Activity (\(seconds)s)"
        case .retrying(let readRetries, let writeRetries):
            let total = readRetries + writeRetries
            return "Drive Retrying (\(total) \(total == 1 ? "retry" : "retries"))"
        case .hardwareErrors(let readErrors, let writeErrors):
            let total = readErrors + writeErrors
            return "Hardware I/O Errors (\(total))"
        }
    }

    public var detail: String {
        switch self {
        case .healthy:
            return "0 read/write errors · 0 retries"
        case .verifyingMetadata:
            return "fsck is actively processing directory/bitmap tables in memory"
        case .stalled:
            return "No disk reads or writes recently; check USB-C cable or wait a moment"
        case .retrying(let readRetries, let writeRetries):
            return "Read retries: \(readRetries) · Write retries: \(writeRetries)"
        case .hardwareErrors(let readErrors, let writeErrors):
            return "Read errors: \(readErrors) · Write errors: \(writeErrors) — back up data once mounted"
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
    public let isSimulated: Bool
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
        isSimulated: Bool = false,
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
        self.isSimulated = isSimulated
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
    public let isSimulated: Bool
    public let volumeKey: String?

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
        isSimulated: Bool = false,
        volumeKey: String? = nil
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
        self.isSimulated = isSimulated
        self.volumeKey = volumeKey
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

public struct EjectBlocker: Identifiable, Sendable, Equatable {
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

public struct SmartHealthReport: Sendable, Equatable {
    public let wholeDiskBSDName: String
    public let passed: Bool?
    public let temperatureCelsius: Int?
    public let powerOnHours: Int?
    public let reallocatedSectors: Int?
    public let pendingSectors: Int?
    public let modelName: String?
    public let summary: String

    public init(
        wholeDiskBSDName: String,
        passed: Bool?,
        temperatureCelsius: Int?,
        powerOnHours: Int?,
        reallocatedSectors: Int?,
        pendingSectors: Int?,
        modelName: String?,
        summary: String
    ) {
        self.wholeDiskBSDName = wholeDiskBSDName
        self.passed = passed
        self.temperatureCelsius = temperatureCelsius
        self.powerOnHours = powerOnHours
        self.reallocatedSectors = reallocatedSectors
        self.pendingSectors = pendingSectors
        self.modelName = modelName
        self.summary = summary
    }
}

public enum CheckEvent: Sendable, Equatable {
    case started(ActiveCheckSession)
    case healthDegraded(ActiveCheckSession, previous: DriveHealthStatus)
    case completed(CompletedCheckRecord)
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
            return String(format: "%.2f GB/s", clamped / 1_000_000_000)
        } else if clamped >= 1_000_000 {
            return String(format: "%.1f MB/s", clamped / 1_000_000)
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
                ? "Volume is in use by the processes below."
                : "Volume is busy — likely in use by Finder, Spotlight, or a macOS background service. Close open files or wait a moment, then retry."
        }
        if domain == NSOSStatusErrorDomain {
            switch code {
            case -35:
                return "Volume is no longer mounted."
            case -43:
                return "Volume path could not be found — it may have already been disconnected."
            case -128:
                return "Eject was canceled."
            case -5000:
                return "Permission denied while ejecting this volume."
            default:
                break
            }
        }
        if domain == NSPOSIXErrorDomain && (code == 1 || code == 13) {
            return "Permission denied while ejecting this volume."
        }
        return conciseError(from: fallbackDescription)
    }
}
