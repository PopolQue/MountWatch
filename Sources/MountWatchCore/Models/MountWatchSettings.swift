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

    public static let defaultValue = MountWatchSettings()

    public init(
        preventSleepWhileChecking: Bool = true,
        autoOpenFinderOnMount: Bool = false,
        menuBarReadoutMode: MenuBarReadoutMode = .speed,
        showNonJournaledReminder: Bool = true,
        activePollIntervalSeconds: Double = 1.0,
        idlePollIntervalSeconds: Double = 3.0,
        stallThresholdSeconds: Double = 45.0,
        completionGracePeriodSeconds: Double = 5.0,
        systemLogLookbackMinutes: Int = 10,
        historyRetentionLimit: Int = 50,
        notifications: NotificationPreferences = .init(),
        includeMountedDiskImages: Bool = false,
        ignoredVolumeIdentifiers: [String] = [],
        customSmartCtlPath: String = ""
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
        return copy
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
