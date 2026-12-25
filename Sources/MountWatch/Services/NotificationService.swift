import AppKit
import Foundation
import MountWatchCore
@preconcurrency import UserNotifications

enum NotificationPermissionStatus: Equatable, Sendable {
    case unknown
    case notDetermined
    case authorized
    case provisional
    case denied
    case unavailable
}

enum NotificationAction: Sendable {
    case openInFinder(URL)
    case openPopover
    case openSettings(pane: String)
    case openLogs(partitionBSDName: String, wholeDiskBSDName: String)
    case copyDiagnostics
}

@MainActor
final class NotificationService: NSObject, UNUserNotificationCenterDelegate {
    nonisolated private static let mountedCategoryID = "MOUNTWATCH_MOUNTED"
    nonisolated private static let checkIssueCategoryID = "MOUNTWATCH_CHECK_ISSUE"
    nonisolated private static let smartAlertCategoryID = "MOUNTWATCH_SMART_ALERT"
    nonisolated private static let sleepGuardCategoryID = "MOUNTWATCH_SLEEPGUARD"

    nonisolated private static let openActionID = "OPEN_IN_FINDER"
    nonisolated private static let openMountWatchActionID = "OPEN_MOUNTWATCH"
    nonisolated private static let inspectLogsActionID = "INSPECT_LOGS"
    nonisolated private static let copyDiagnosticsActionID = "COPY_DIAGNOSTICS"
    nonisolated private static let openSmartSettingsActionID = "OPEN_SMART_SETTINGS"
    nonisolated private static let openSleepGuardSettingsActionID = "OPEN_SLEEPGUARD_SETTINGS"

    var onAction: (@MainActor (NotificationAction) -> Void)?

    private let isBundledApp: Bool
    private var center: UNUserNotificationCenter? {
        guard isBundledApp else { return nil }
        return UNUserNotificationCenter.current()
    }

    override init() {
        self.isBundledApp =
            Bundle.main.bundleURL.pathExtension == "app" &&
            Bundle.main.bundleIdentifier != nil
        super.init()
    }

    var isAvailable: Bool {
        isBundledApp
    }

    func configure() {
        guard let center else { return }
        center.delegate = self

        let openAction = UNNotificationAction(
            identifier: Self.openActionID,
            title: L10n.tr("notification.action.open_finder", default: "Open in Finder"),
            options: [.foreground]
        )
        let mountedCategory = UNNotificationCategory(
            identifier: Self.mountedCategoryID,
            actions: [openAction],
            intentIdentifiers: [],
            options: []
        )

        let openMountWatchAction = UNNotificationAction(
            identifier: Self.openMountWatchActionID,
            title: L10n.tr("notification.action.open_mountwatch", default: "Open MountWatch"),
            options: [.foreground]
        )
        let inspectLogsAction = UNNotificationAction(
            identifier: Self.inspectLogsActionID,
            title: L10n.tr("notification.action.inspect_logs", default: "Inspect Logs"),
            options: [.foreground]
        )
        let copyDiagnosticsAction = UNNotificationAction(
            identifier: Self.copyDiagnosticsActionID,
            title: L10n.tr("notification.action.copy_diagnostics", default: "Copy Diagnostics"),
            options: []
        )
        let checkIssueCategory = UNNotificationCategory(
            identifier: Self.checkIssueCategoryID,
            actions: [openMountWatchAction, inspectLogsAction, copyDiagnosticsAction],
            intentIdentifiers: [],
            options: []
        )

        let openSmartAction = UNNotificationAction(
            identifier: Self.openSmartSettingsActionID,
            title: L10n.tr("notification.action.open_smart_settings", default: "S.M.A.R.T. Settings"),
            options: [.foreground]
        )
        let smartAlertCategory = UNNotificationCategory(
            identifier: Self.smartAlertCategoryID,
            actions: [openSmartAction, copyDiagnosticsAction],
            intentIdentifiers: [],
            options: []
        )

        let openSleepGuardAction = UNNotificationAction(
            identifier: Self.openSleepGuardSettingsActionID,
            title: L10n.tr("notification.action.open_sleepguard_settings", default: "Sleep-Guard Settings"),
            options: [.foreground]
        )
        let sleepGuardCategory = UNNotificationCategory(
            identifier: Self.sleepGuardCategoryID,
            actions: [openSleepGuardAction, openMountWatchAction],
            intentIdentifiers: [],
            options: []
        )

        center.setNotificationCategories([
            mountedCategory,
            checkIssueCategory,
            smartAlertCategory,
            sleepGuardCategory,
        ])
    }

    func requestAuthorizationInContext() {
        Task { [weak self] in
            _ = await self?.requestAuthorizationIfNeeded()
        }
    }

    func currentAuthorizationStatus() async -> NotificationPermissionStatus {
        guard let center else { return .unavailable }
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined:
            return .notDetermined
        case .authorized:
            return .authorized
        case .provisional:
            return .provisional
        case .denied:
            return .denied
        @unknown default:
            return .unknown
        }
    }

    func requestAuthorization() async -> NotificationPermissionStatus {
        _ = await requestAuthorizationIfNeeded()
        return await currentAuthorizationStatus()
    }

    func openSystemNotificationSettings() {
        let bundleID = Bundle.main.bundleIdentifier ?? "io.github.popolque.MountWatch"
        let specificURL = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(bundleID)")
        let fallbackURL = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")
        if let specificURL, NSWorkspace.shared.open(specificURL) {
            return
        }
        if let fallbackURL {
            NSWorkspace.shared.open(fallbackURL)
        }
    }

    private func requestAuthorizationIfNeeded() async -> Bool {
        guard let center else { return false }
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional:
            return true
        case .notDetermined:
            do {
                let granted = try await center.requestAuthorization(options: [.alert, .sound])
                MountWatchLog.notifications.info("Notification authorization result: \(granted)")
                return granted
            } catch {
                MountWatchLog.notifications.error("Notification authorization failed: \(error.localizedDescription, privacy: .public)")
                return false
            }
        case .denied:
            return false
        @unknown default:
            return false
        }
    }

    func handle(_ event: CheckEvent, preferences: NotificationPreferences) {
        guard preferences.enabled, let center else { return }

        let content = UNMutableNotificationContent()
        content.sound = preferences.playSound ? .default : nil
        let identifier: String

        switch event {
        case .started(let session):
            guard preferences.onCheckStarted else { return }
            identifier = "mountwatch-check-\(session.partitionBSDName)"
            content.title = L10n.text("Checking \(session.displayVolumeName)")
            content.body = L10n.text("macOS is running \(session.process.executableName) (\(session.filesystemLabel)) on /dev/\(session.partitionBSDName). Do not unplug the drive.")
            content.categoryIdentifier = Self.checkIssueCategoryID
            content.userInfo = [
                "partitionBSDName": session.partitionBSDName,
                "wholeDiskBSDName": session.wholeDiskBSDName,
            ]

        case .healthDegraded(let session, _):
            guard preferences.onHealthWarning else { return }
            identifier = "mountwatch-check-\(session.partitionBSDName)"
            content.title = L10n.text("Drive Attention: \(session.displayVolumeName)")
            content.body = "\(session.health.headline) — \(session.health.detail)"
            content.categoryIdentifier = Self.checkIssueCategoryID
            content.userInfo = [
                "partitionBSDName": session.partitionBSDName,
                "wholeDiskBSDName": session.wholeDiskBSDName,
            ]

        case .completed(let record):
            let duration = MountWatchFormatters.formatElapsed(record.durationSeconds)
            let readStr = MountWatchFormatters.formatBytes(record.totalBytesRead)
            let whole = MountWatchFormatters.extractWholeDiskBSDName(from: record.bsdName)

            switch record.outcome {
            case .mounted(let url):
                guard preferences.onMountedCleanly else { return }
                identifier = "mountwatch-check-\(record.bsdName)"
                content.title = L10n.text("\(record.volumeName) Mounted")
                content.body = L10n.text("\(record.filesystem) check finished in \(duration) (\(readStr) scanned). Safe to use.")
                content.categoryIdentifier = Self.mountedCategoryID
                content.userInfo = ["volumePath": url.path]

            case .interrupted:
                guard preferences.onHealthWarning else { return }
                identifier = "mountwatch-check-\(record.bsdName)"
                content.title = L10n.text("\(record.volumeName) Disconnected")
                content.body = L10n.text("The drive was disconnected before \(record.filesystem) check completed.")
                content.categoryIdentifier = Self.checkIssueCategoryID
                content.userInfo = [
                    "partitionBSDName": record.bsdName,
                    "wholeDiskBSDName": whole,
                ]

            case .failedToMount:
                guard preferences.onFailedToMount else { return }
                identifier = "mountwatch-check-\(record.bsdName)"
                content.title = L10n.text("\(record.volumeName) Did Not Mount")
                content.body = L10n.text("Check finished after \(duration), but the volume has not mounted. Open MountWatch for safe read-only recovery options.")
                content.categoryIdentifier = Self.checkIssueCategoryID
                content.userInfo = [
                    "partitionBSDName": record.bsdName,
                    "wholeDiskBSDName": whole,
                ]

            case .unexpectedDisconnect:
                guard preferences.onUnexpectedDisconnect else { return }
                identifier = "mountwatch-disconnect-\(record.bsdName)"
                content.title = L10n.text("\(record.volumeName) Disconnected Unexpectedly")
                content.body = L10n.text("Reconnecting this \(record.filesystem) drive will likely trigger a background fsck check.")
                content.categoryIdentifier = Self.checkIssueCategoryID
                content.userInfo = [
                    "partitionBSDName": record.bsdName,
                    "wholeDiskBSDName": whole,
                ]
            }

        case .mountedDriveErrorsDetected(let event):
            guard preferences.onHealthWarning else { return }
            identifier = "mountwatch-ioerr-\(event.wholeDiskBSDName)"
            content.title = L10n.text("Hardware I/O Errors: \(event.displayName)")
            content.body = L10n.text("\(event.readErrors) read / \(event.writeErrors) write errors on /dev/\(event.wholeDiskBSDName). Back up data and check cable or enclosure.")
            content.categoryIdentifier = Self.checkIssueCategoryID
            content.userInfo = [
                "partitionBSDName": event.wholeDiskBSDName,
                "wholeDiskBSDName": event.wholeDiskBSDName,
            ]
        }

        let request = UNNotificationRequest(
            identifier: identifier,
            content: content,
            trigger: nil
        )
        Task { [weak self] in
            guard let self, await self.requestAuthorizationIfNeeded() else { return }
            do {
                try await center.add(request)
            } catch {
                MountWatchLog.notifications.error("Failed delivering notification \(identifier, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    func notifySleepGuardFailure(failedNames: [String], preferences: NotificationPreferences) {
        guard !failedNames.isEmpty, preferences.enabled, preferences.onHealthWarning, let center else { return }

        let content = UNMutableNotificationContent()
        content.title = L10n.text("Sleep-Guard Could Not Unmount")
        let list = failedNames.joined(separator: ", ")
        content.body = L10n.text("Busy before sleep: \(list). Close open files or eject manually before unplugging.")
        content.sound = preferences.playSound ? .default : nil
        content.categoryIdentifier = Self.sleepGuardCategoryID
        content.userInfo = ["settingsPane": "sleepGuard"]

        let request = UNNotificationRequest(
            identifier: "mountwatch-sleepguard-failed",
            content: content,
            trigger: nil
        )
        Task { [weak self] in
            guard let self, await self.requestAuthorizationIfNeeded() else { return }
            do {
                try await center.add(request)
            } catch {
                MountWatchLog.notifications.error("Failed delivering Sleep-Guard notification: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    func notifySmartAlert(
        volumeName: String,
        wholeDiskBSDName: String,
        alert: SmartAlert,
        preferences: NotificationPreferences
    ) {
        guard preferences.enabled, preferences.onSmartAlert, let center else { return }

        let content = UNMutableNotificationContent()
        content.title = "\(volumeName): \(alert.title)"
        content.body = alert.body
        content.sound = preferences.playSound ? .default : nil
        content.categoryIdentifier = Self.smartAlertCategoryID
        content.userInfo = [
            "wholeDiskBSDName": wholeDiskBSDName,
            "settingsPane": "smartHealth",
        ]

        let identifier = "mountwatch-smart-\(wholeDiskBSDName)-\(alert.kind.rawValue)"
        let request = UNNotificationRequest(
            identifier: identifier,
            content: content,
            trigger: nil
        )
        Task { [weak self] in
            guard let self, await self.requestAuthorizationIfNeeded() else { return }
            do {
                try await center.add(request)
            } catch {
                MountWatchLog.notifications.error("Failed delivering SMART alert \(identifier, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Announces long-term problems. Heat, S.M.A.R.T., I/O errors, and disconnects have their own notifications.
    func notifyFindings(_ findings: [DriveFinding], driveName: String, preferences: NotificationPreferences) {
        let uncovered = findings.filter {
            switch $0.kind {
            case .smartFailure, .smartWarning, .heat, .ioErrors, .disconnects, .failedMounts: return false
            case .slowResponses, .slowRepairs, .wearOut, .unreadableFiles, .corruptedFiles, .unstableReads, .failedTest: return true
            }
        }
        guard !uncovered.isEmpty, preferences.enabled, preferences.onHealthFinding, let center else { return }

        let content = UNMutableNotificationContent()
        content.title = "\(driveName): \(uncovered.map(\.level).max()?.label ?? "")"
        content.body = uncovered.map(\.text).joined(separator: "\n")
        content.sound = preferences.playSound ? .default : nil
        content.categoryIdentifier = Self.checkIssueCategoryID

        let request = UNNotificationRequest(identifier: "mountwatch-health-\(driveName)", content: content, trigger: nil)
        Task { [weak self] in
            guard let self, await self.requestAuthorizationIfNeeded() else { return }
            do {
                try await center.add(request)
            } catch {
                MountWatchLog.notifications.error("Failed delivering health notification: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    func sendTestNotification(playSound: Bool) async -> (status: NotificationPermissionStatus, delivered: Bool) {
        guard let center else { return (.unavailable, false) }
        let granted = await requestAuthorizationIfNeeded()
        let status = await currentAuthorizationStatus()
        guard granted else { return (status, false) }

        let content = UNMutableNotificationContent()
        content.title = L10n.text("MountWatch Notifications Active")
        content.body = L10n.text("This is how MountWatch alerts you when a background filesystem check starts or finishes.")
        content.sound = playSound ? .default : nil

        let request = UNNotificationRequest(
            identifier: "mountwatch-test-\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        do {
            try await center.add(request)
            return (status, true)
        } catch {
            MountWatchLog.notifications.error("Failed delivering test notification: \(error.localizedDescription, privacy: .public)")
            return (status, false)
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let userInfo = response.notification.request.content.userInfo
        let path = userInfo["volumePath"] as? String
        let partitionBSD = userInfo["partitionBSDName"] as? String
        let wholeDiskBSD = userInfo["wholeDiskBSDName"] as? String
        let settingsPane = userInfo["settingsPane"] as? String
        let categoryID = response.notification.request.content.categoryIdentifier
        let actionID = response.actionIdentifier

        Task { @MainActor in
            switch actionID {
            case Self.openActionID:
                if let path {
                    let url = URL(fileURLWithPath: path)
                    NSWorkspace.shared.open(url)
                    self.onAction?(.openInFinder(url))
                }
            case Self.inspectLogsActionID:
                if let partitionBSD, let wholeDiskBSD {
                    self.onAction?(.openLogs(partitionBSDName: partitionBSD, wholeDiskBSDName: wholeDiskBSD))
                } else {
                    self.onAction?(.openPopover)
                }
            case Self.copyDiagnosticsActionID:
                self.onAction?(.copyDiagnostics)
            case Self.openSmartSettingsActionID:
                self.onAction?(.openSettings(pane: "smartHealth"))
            case Self.openSleepGuardSettingsActionID:
                self.onAction?(.openSettings(pane: "sleepGuard"))
            case Self.openMountWatchActionID:
                self.onAction?(.openPopover)
            case UNNotificationDefaultActionIdentifier:
                if let path {
                    let url = URL(fileURLWithPath: path)
                    NSWorkspace.shared.open(url)
                    self.onAction?(.openInFinder(url))
                } else if categoryID == Self.smartAlertCategoryID || categoryID == Self.sleepGuardCategoryID,
                          let settingsPane {
                    self.onAction?(.openSettings(pane: settingsPane))
                } else {
                    self.onAction?(.openPopover)
                }
            default:
                break
            }
        }
        completionHandler()
    }
}
