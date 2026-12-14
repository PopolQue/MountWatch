import Foundation

public enum MenuBarReadoutMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case speed
    case eta
    case elapsed
    case iconOnly

    public var id: String { rawValue }

    public var displayLabel: String {
        switch self {
        case .speed:
            return "Live Speed (MB/s)"
        case .eta:
            return "Estimated Time Left"
        case .elapsed:
            return "Elapsed Time"
        case .iconOnly:
            return "Icon Only"
        }
    }
}

public struct NotificationPreferences: Codable, Sendable, Equatable {
    public var enabled: Bool
    public var playSound: Bool
    public var onCheckStarted: Bool
    public var onMountedCleanly: Bool
    public var onHealthWarning: Bool
    public var onUnexpectedDisconnect: Bool
    public var onFailedToMount: Bool

    public init(
        enabled: Bool = true,
        playSound: Bool = true,
        onCheckStarted: Bool = true,
        onMountedCleanly: Bool = true,
        onHealthWarning: Bool = true,
        onUnexpectedDisconnect: Bool = true,
        onFailedToMount: Bool = true
    ) {
        self.enabled = enabled
        self.playSound = playSound
        self.onCheckStarted = onCheckStarted
        self.onMountedCleanly = onMountedCleanly
        self.onHealthWarning = onHealthWarning
        self.onUnexpectedDisconnect = onUnexpectedDisconnect
        self.onFailedToMount = onFailedToMount
    }
}

public struct MountWatchSettings: Codable, Sendable, Equatable {
    public var preventSleepWhileChecking: Bool
    public var autoOpenFinderOnMount: Bool
    public var menuBarReadoutMode: MenuBarReadoutMode
    public var showNonJournaledReminder: Bool

    public var activePollIntervalSeconds: Double
    public var idlePollIntervalSeconds: Double
    public var stallThresholdSeconds: Double
    public var completionGracePeriodSeconds: Double
    public var systemLogLookbackMinutes: Int
    public var historyRetentionLimit: Int

    public var notifications: NotificationPreferences

    public var includeMountedDiskImages: Bool
    public var ignoredVolumeIdentifiers: [String]
    public var customSmartCtlPath: String
    public var customHubNames: [String: String]
    public var customDriveNames: [String: String]
    public var knownUSB3DriveKeys: [String]

    public static let defaultValue = MountWatchSettings()

    public init(
        preventSleepWhileChecking: Bool = true,
        autoOpenFinderOnMount: Bool = false,
        menuBarReadoutMode: MenuBarReadoutMode = .speed,
        showNonJournaledReminder: Bool = true,
        activePollIntervalSeconds: Double = 1.0,
        idlePollIntervalSeconds: Double = 5.0,
        stallThresholdSeconds: Double = 45.0,
        completionGracePeriodSeconds: Double = 5.0,
        systemLogLookbackMinutes: Int = 10,
        historyRetentionLimit: Int = 50,
        notifications: NotificationPreferences = .init(),
        includeMountedDiskImages: Bool = false,
        ignoredVolumeIdentifiers: [String] = [],
        customSmartCtlPath: String = "",
        customHubNames: [String: String] = [:],
        customDriveNames: [String: String] = [:],
        knownUSB3DriveKeys: [String] = []
    ) {
        self.preventSleepWhileChecking = preventSleepWhileChecking
        self.autoOpenFinderOnMount = autoOpenFinderOnMount
        self.menuBarReadoutMode = menuBarReadoutMode
        self.showNonJournaledReminder = showNonJournaledReminder
        self.activePollIntervalSeconds = activePollIntervalSeconds
        self.idlePollIntervalSeconds = idlePollIntervalSeconds
        self.stallThresholdSeconds = stallThresholdSeconds
        self.completionGracePeriodSeconds = completionGracePeriodSeconds
        self.systemLogLookbackMinutes = systemLogLookbackMinutes
        self.historyRetentionLimit = historyRetentionLimit
        self.notifications = notifications
        self.includeMountedDiskImages = includeMountedDiskImages
        self.ignoredVolumeIdentifiers = ignoredVolumeIdentifiers
        self.customSmartCtlPath = customSmartCtlPath
        self.customHubNames = customHubNames
        self.customDriveNames = customDriveNames
        self.knownUSB3DriveKeys = knownUSB3DriveKeys
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = MountWatchSettings.defaultValue
        self.preventSleepWhileChecking = try c.decodeIfPresent(Bool.self, forKey: .preventSleepWhileChecking) ?? d.preventSleepWhileChecking
        self.autoOpenFinderOnMount = try c.decodeIfPresent(Bool.self, forKey: .autoOpenFinderOnMount) ?? d.autoOpenFinderOnMount
        self.menuBarReadoutMode = try c.decodeIfPresent(MenuBarReadoutMode.self, forKey: .menuBarReadoutMode) ?? d.menuBarReadoutMode
        self.showNonJournaledReminder = try c.decodeIfPresent(Bool.self, forKey: .showNonJournaledReminder) ?? d.showNonJournaledReminder
        self.activePollIntervalSeconds = try c.decodeIfPresent(Double.self, forKey: .activePollIntervalSeconds) ?? d.activePollIntervalSeconds
        self.idlePollIntervalSeconds = try c.decodeIfPresent(Double.self, forKey: .idlePollIntervalSeconds) ?? d.idlePollIntervalSeconds
        self.stallThresholdSeconds = try c.decodeIfPresent(Double.self, forKey: .stallThresholdSeconds) ?? d.stallThresholdSeconds
        self.completionGracePeriodSeconds = try c.decodeIfPresent(Double.self, forKey: .completionGracePeriodSeconds) ?? d.completionGracePeriodSeconds
        self.systemLogLookbackMinutes = try c.decodeIfPresent(Int.self, forKey: .systemLogLookbackMinutes) ?? d.systemLogLookbackMinutes
        self.historyRetentionLimit = try c.decodeIfPresent(Int.self, forKey: .historyRetentionLimit) ?? d.historyRetentionLimit
        self.notifications = try c.decodeIfPresent(NotificationPreferences.self, forKey: .notifications) ?? d.notifications
        self.includeMountedDiskImages = try c.decodeIfPresent(Bool.self, forKey: .includeMountedDiskImages) ?? d.includeMountedDiskImages
        self.ignoredVolumeIdentifiers = try c.decodeIfPresent([String].self, forKey: .ignoredVolumeIdentifiers) ?? d.ignoredVolumeIdentifiers
        self.customSmartCtlPath = try c.decodeIfPresent(String.self, forKey: .customSmartCtlPath) ?? d.customSmartCtlPath
        self.customHubNames = try c.decodeIfPresent([String: String].self, forKey: .customHubNames) ?? [:]
        self.customDriveNames = try c.decodeIfPresent([String: String].self, forKey: .customDriveNames) ?? [:]
        self.knownUSB3DriveKeys = try c.decodeIfPresent([String].self, forKey: .knownUSB3DriveKeys) ?? []
    }

    public func sanitized() -> MountWatchSettings {
        var copy = self
        copy.activePollIntervalSeconds = min(5.0, max(0.5, activePollIntervalSeconds))
        copy.idlePollIntervalSeconds = min(30.0, max(1.0, idlePollIntervalSeconds))
        copy.stallThresholdSeconds = min(300.0, max(15.0, stallThresholdSeconds))
        copy.completionGracePeriodSeconds = min(30.0, max(2.0, completionGracePeriodSeconds))
        copy.systemLogLookbackMinutes = min(120, max(1, systemLogLookbackMinutes))
        copy.historyRetentionLimit = min(200, max(10, historyRetentionLimit))
        copy.customSmartCtlPath = customSmartCtlPath.trimmingCharacters(in: .whitespacesAndNewlines)

        var seen = Set<String>()
        var cleanedIgnored: [String] = []
        for raw in ignoredVolumeIdentifiers {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let key = trimmed.lowercased()
            if seen.insert(key).inserted {
                cleanedIgnored.append(trimmed)
            }
        }
        copy.ignoredVolumeIdentifiers = cleanedIgnored
        copy.customHubNames = Self.sanitizeAliasMap(customHubNames)
        copy.customDriveNames = Self.sanitizeAliasMap(customDriveNames)
        var seenUSB3 = Set<String>()
        copy.knownUSB3DriveKeys = knownUSB3DriveKeys
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seenUSB3.insert($0).inserted }
        return copy
    }

    public func resolvedHubName(hardwareKey: String, fallback: String) -> String {
        if let alias = customHubNames[hardwareKey], !alias.isEmpty {
            return alias
        }
        return fallback
    }

    public func resolvedDriveName(volumeKey: String, fallback: String) -> String {
        if let alias = customDriveNames[volumeKey], !alias.isEmpty {
            return alias
        }
        return fallback
    }

    private static func sanitizeAliasMap(_ map: [String: String]) -> [String: String] {
        var result: [String: String] = [:]
        for (rawKey, rawValue) in map {
            let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
            let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty, !value.isEmpty else { continue }
            result[key] = value
        }
        return result
    }

    public func isVolumeIgnored(_ volume: DiskVolumeInfo) -> Bool {
        guard !ignoredVolumeIdentifiers.isEmpty else { return false }
        let needles = Set(ignoredVolumeIdentifiers.map { $0.lowercased() })
        let candidates = [
            volume.displayName,
            volume.volumeName,
            volume.volumeUUID,
            volume.bsdName,
            volume.wholeDiskBSDName,
        ]
        .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        .filter { !$0.isEmpty }

        return candidates.contains { needles.contains($0) }
    }
}
