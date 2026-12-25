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
            return L10n.text("Live Speed (MB/s)")
        case .eta:
            return L10n.text("Estimated Time Left")
        case .elapsed:
            return L10n.text("Elapsed Time")
        case .iconOnly:
            return L10n.text("Icon Only")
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
    public var onSmartAlert: Bool
    public var onHealthFinding: Bool

    public init(
        enabled: Bool = true,
        playSound: Bool = true,
        onCheckStarted: Bool = true,
        onMountedCleanly: Bool = true,
        onHealthWarning: Bool = true,
        onUnexpectedDisconnect: Bool = true,
        onFailedToMount: Bool = true,
        onSmartAlert: Bool = true,
        onHealthFinding: Bool = true
    ) {
        self.enabled = enabled
        self.playSound = playSound
        self.onCheckStarted = onCheckStarted
        self.onMountedCleanly = onMountedCleanly
        self.onHealthWarning = onHealthWarning
        self.onUnexpectedDisconnect = onUnexpectedDisconnect
        self.onFailedToMount = onFailedToMount
        self.onSmartAlert = onSmartAlert
        self.onHealthFinding = onHealthFinding
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = NotificationPreferences()
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? d.enabled
        self.playSound = try c.decodeIfPresent(Bool.self, forKey: .playSound) ?? d.playSound
        self.onCheckStarted = try c.decodeIfPresent(Bool.self, forKey: .onCheckStarted) ?? d.onCheckStarted
        self.onMountedCleanly = try c.decodeIfPresent(Bool.self, forKey: .onMountedCleanly) ?? d.onMountedCleanly
        self.onHealthWarning = try c.decodeIfPresent(Bool.self, forKey: .onHealthWarning) ?? d.onHealthWarning
        self.onUnexpectedDisconnect = try c.decodeIfPresent(Bool.self, forKey: .onUnexpectedDisconnect) ?? d.onUnexpectedDisconnect
        self.onFailedToMount = try c.decodeIfPresent(Bool.self, forKey: .onFailedToMount) ?? d.onFailedToMount
        self.onSmartAlert = try c.decodeIfPresent(Bool.self, forKey: .onSmartAlert) ?? d.onSmartAlert
        self.onHealthFinding = try c.decodeIfPresent(Bool.self, forKey: .onHealthFinding) ?? d.onHealthFinding
    }
}

public struct GlobalHotkey: Codable, Sendable, Equatable, Hashable {
    public static let cmdModifier: UInt32 = 0x0100
    public static let shiftModifier: UInt32 = 0x0200
    public static let optionModifier: UInt32 = 0x0800
    public static let controlModifier: UInt32 = 0x1000

    public static let togglePopoverDefault = GlobalHotkey(keyCode: 46, modifiers: controlModifier | optionModifier) // ⌃⌥M
    public static let togglePopoverAlt = GlobalHotkey(keyCode: 46, modifiers: cmdModifier | shiftModifier) // ⌘⇧M
    public static let ejectAllDefault = GlobalHotkey(keyCode: 14, modifiers: controlModifier | optionModifier) // ⌃⌥E
    public static let ejectAllAlt = GlobalHotkey(keyCode: 14, modifiers: cmdModifier | shiftModifier) // ⌘⇧E

    public let keyCode: UInt32
    public let modifiers: UInt32

    public init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    public var displayString: String {
        var result = ""
        if (modifiers & Self.controlModifier) != 0 { result += "⌃" }
        if (modifiers & Self.optionModifier) != 0 { result += "⌥" }
        if (modifiers & Self.shiftModifier) != 0 { result += "⇧" }
        if (modifiers & Self.cmdModifier) != 0 { result += "⌘" }
        return result + Self.keyLabel(for: keyCode)
    }

    public static func isValid(keyCode: UInt32, modifiers: UInt32) -> Bool {
        let requiredMask = cmdModifier | controlModifier | optionModifier
        guard (modifiers & requiredMask) != 0 else {
            return false
        }
        return keyCode <= 127
    }

    public static func keyLabel(for keyCode: UInt32) -> String {
        let map: [UInt32: String] = [
            0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X",
            8: "C", 9: "V", 11: "B", 12: "Q", 13: "W", 14: "E", 15: "R",
            16: "Y", 17: "T", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6",
            23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8", 29: "0",
            30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P", 36: "↩",
            37: "L", 38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",",
            44: "/", 45: "N", 46: "M", 47: ".", 48: "⇥", 49: L10n.text("Space"),
            50: "`", 51: "⌫", 53: "⎋",
            96: "F5", 97: "F6", 98: "F7", 99: "F3", 100: "F8", 101: "F9",
            103: "F11", 109: "F10", 111: "F12", 118: "F4", 120: "F2", 122: "F1",
            123: "←", 124: "→", 125: "↓", 126: "↑",
        ]
        return map[keyCode] ?? "Key\(keyCode)"
    }
}

public enum SleepGuardMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case off
    case allExternal
    case selectedDrives

    public var id: String { rawValue }

    public var displayLabel: String {
        switch self {
        case .off:
            return L10n.text("Off")
        case .allExternal:
            return L10n.text("All External Drives")
        case .selectedDrives:
            return L10n.text("Selected Drives Only")
        }
    }
}

public struct MountWatchSettings: Codable, Sendable, Equatable {
    public var preventSleepWhileChecking: Bool
    public var autoOpenFinderOnMount: Bool
    public var showInDock: Bool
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
    public var sleepGuardMode: SleepGuardMode
    public var sleepGuardAutoRemountOnWake: Bool
    public var sleepGuardVolumeKeys: [String]
    public var sleepGuardExcludedVolumeKeys: [String]
    public var togglePopoverHotkey: GlobalHotkey?
    public var ejectAllHotkey: GlobalHotkey?
    public var enableBackgroundSmartMonitoring: Bool
    public var smartPollIntervalMinutes: Int
    public var smartTempWarningCelsiusNVMe: Int
    public var smartTempWarningCelsiusHDD: Int
    public var monitorInternalSystemSSDInBackground: Bool
    public var checkForUpdatesAutomatically: Bool
    /// Drives whose files are checked on a schedule.
    public var integrityCheckDriveKeys: [String]
    public var integrityCheckIntervalDays: Int
    /// The address itself is a secret and lives in the keychain.
    public var remoteAlertsEnabled: Bool
    public var remoteAlertService: RemoteAlertService

    public static let defaultValue = MountWatchSettings()

    public init(
        preventSleepWhileChecking: Bool = true,
        autoOpenFinderOnMount: Bool = false,
        showInDock: Bool = false,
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
        knownUSB3DriveKeys: [String] = [],
        sleepGuardMode: SleepGuardMode = .off,
        sleepGuardAutoRemountOnWake: Bool = true,
        sleepGuardVolumeKeys: [String] = [],
        sleepGuardExcludedVolumeKeys: [String] = [],
        togglePopoverHotkey: GlobalHotkey? = nil,
        ejectAllHotkey: GlobalHotkey? = nil,
        enableBackgroundSmartMonitoring: Bool = true,
        smartPollIntervalMinutes: Int = 30,
        smartTempWarningCelsiusNVMe: Int = 75,
        smartTempWarningCelsiusHDD: Int = 55,
        monitorInternalSystemSSDInBackground: Bool = true,
        checkForUpdatesAutomatically: Bool = false,
        integrityCheckDriveKeys: [String] = [],
        integrityCheckIntervalDays: Int = 30,
        remoteAlertsEnabled: Bool = false,
        remoteAlertService: RemoteAlertService = .ntfy
    ) {
        self.preventSleepWhileChecking = preventSleepWhileChecking
        self.autoOpenFinderOnMount = autoOpenFinderOnMount
        self.showInDock = showInDock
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
        self.sleepGuardMode = sleepGuardMode
        self.sleepGuardAutoRemountOnWake = sleepGuardAutoRemountOnWake
        self.sleepGuardVolumeKeys = sleepGuardVolumeKeys
        self.sleepGuardExcludedVolumeKeys = sleepGuardExcludedVolumeKeys
        self.togglePopoverHotkey = togglePopoverHotkey
        self.ejectAllHotkey = ejectAllHotkey
        self.enableBackgroundSmartMonitoring = enableBackgroundSmartMonitoring
        self.smartPollIntervalMinutes = smartPollIntervalMinutes
        self.smartTempWarningCelsiusNVMe = smartTempWarningCelsiusNVMe
        self.smartTempWarningCelsiusHDD = smartTempWarningCelsiusHDD
        self.monitorInternalSystemSSDInBackground = monitorInternalSystemSSDInBackground
        self.checkForUpdatesAutomatically = checkForUpdatesAutomatically
        self.integrityCheckDriveKeys = integrityCheckDriveKeys
        self.integrityCheckIntervalDays = integrityCheckIntervalDays
        self.remoteAlertsEnabled = remoteAlertsEnabled
        self.remoteAlertService = remoteAlertService
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = MountWatchSettings.defaultValue
        self.preventSleepWhileChecking = try c.decodeIfPresent(Bool.self, forKey: .preventSleepWhileChecking) ?? d.preventSleepWhileChecking
        self.autoOpenFinderOnMount = try c.decodeIfPresent(Bool.self, forKey: .autoOpenFinderOnMount) ?? d.autoOpenFinderOnMount
        self.showInDock = try c.decodeIfPresent(Bool.self, forKey: .showInDock) ?? d.showInDock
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
        self.sleepGuardMode = try c.decodeIfPresent(SleepGuardMode.self, forKey: .sleepGuardMode) ?? d.sleepGuardMode
        self.sleepGuardAutoRemountOnWake = try c.decodeIfPresent(Bool.self, forKey: .sleepGuardAutoRemountOnWake) ?? d.sleepGuardAutoRemountOnWake
        self.sleepGuardVolumeKeys = try c.decodeIfPresent([String].self, forKey: .sleepGuardVolumeKeys) ?? d.sleepGuardVolumeKeys
        self.sleepGuardExcludedVolumeKeys = try c.decodeIfPresent([String].self, forKey: .sleepGuardExcludedVolumeKeys) ?? d.sleepGuardExcludedVolumeKeys
        self.togglePopoverHotkey = try c.decodeIfPresent(GlobalHotkey.self, forKey: .togglePopoverHotkey)
        self.ejectAllHotkey = try c.decodeIfPresent(GlobalHotkey.self, forKey: .ejectAllHotkey)
        self.enableBackgroundSmartMonitoring = try c.decodeIfPresent(Bool.self, forKey: .enableBackgroundSmartMonitoring) ?? d.enableBackgroundSmartMonitoring
        self.smartPollIntervalMinutes = try c.decodeIfPresent(Int.self, forKey: .smartPollIntervalMinutes) ?? d.smartPollIntervalMinutes
        self.smartTempWarningCelsiusNVMe = try c.decodeIfPresent(Int.self, forKey: .smartTempWarningCelsiusNVMe) ?? d.smartTempWarningCelsiusNVMe
        self.smartTempWarningCelsiusHDD = try c.decodeIfPresent(Int.self, forKey: .smartTempWarningCelsiusHDD) ?? d.smartTempWarningCelsiusHDD
        self.monitorInternalSystemSSDInBackground = try c.decodeIfPresent(Bool.self, forKey: .monitorInternalSystemSSDInBackground) ?? d.monitorInternalSystemSSDInBackground
        self.checkForUpdatesAutomatically = try c.decodeIfPresent(Bool.self, forKey: .checkForUpdatesAutomatically) ?? d.checkForUpdatesAutomatically
        self.integrityCheckDriveKeys = try c.decodeIfPresent([String].self, forKey: .integrityCheckDriveKeys) ?? d.integrityCheckDriveKeys
        self.integrityCheckIntervalDays = try c.decodeIfPresent(Int.self, forKey: .integrityCheckIntervalDays) ?? d.integrityCheckIntervalDays
        self.remoteAlertsEnabled = try c.decodeIfPresent(Bool.self, forKey: .remoteAlertsEnabled) ?? d.remoteAlertsEnabled
        self.remoteAlertService = try c.decodeIfPresent(RemoteAlertService.self, forKey: .remoteAlertService) ?? d.remoteAlertService
    }

    public func sanitized() -> MountWatchSettings {
        var copy = self
        copy.activePollIntervalSeconds = min(5.0, max(0.5, activePollIntervalSeconds))
        copy.idlePollIntervalSeconds = min(30.0, max(1.0, idlePollIntervalSeconds))
        copy.stallThresholdSeconds = min(300.0, max(15.0, stallThresholdSeconds))
        copy.completionGracePeriodSeconds = min(30.0, max(2.0, completionGracePeriodSeconds))
        copy.systemLogLookbackMinutes = min(120, max(1, systemLogLookbackMinutes))
        copy.historyRetentionLimit = min(200, max(10, historyRetentionLimit))
        copy.integrityCheckIntervalDays = min(365, max(1, integrityCheckIntervalDays))
        copy.integrityCheckDriveKeys = Self.deduplicateTrimmed(integrityCheckDriveKeys)
        copy.smartPollIntervalMinutes = min(240, max(5, smartPollIntervalMinutes))
        copy.smartTempWarningCelsiusNVMe = min(95, max(50, smartTempWarningCelsiusNVMe))
        copy.smartTempWarningCelsiusHDD = min(75, max(40, smartTempWarningCelsiusHDD))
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
        copy.knownUSB3DriveKeys = Self.deduplicateTrimmed(knownUSB3DriveKeys)
        copy.sleepGuardVolumeKeys = Self.deduplicateTrimmed(sleepGuardVolumeKeys)
        copy.sleepGuardExcludedVolumeKeys = Self.deduplicateTrimmed(sleepGuardExcludedVolumeKeys)
        return copy
    }

    public func shouldUnmountOnSleep(volumeKey: String) -> Bool {
        switch sleepGuardMode {
        case .off:
            return false
        case .allExternal:
            return !sleepGuardExcludedVolumeKeys.contains(volumeKey)
        case .selectedDrives:
            return sleepGuardVolumeKeys.contains(volumeKey)
        }
    }

    private static func deduplicateTrimmed(_ items: [String]) -> [String] {
        var seen = Set<String>()
        return items
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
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
