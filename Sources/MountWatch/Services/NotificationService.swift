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

@MainActor
final class NotificationService: NSObject, UNUserNotificationCenterDelegate {
    nonisolated private static let mountedCategoryID = "MOUNTWATCH_MOUNTED"
    nonisolated private static let openActionID = "OPEN_IN_FINDER"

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
            title: "Open in Finder",
            options: [.foreground]
        )
        let mountedCategory = UNNotificationCategory(
            identifier: Self.mountedCategoryID,
            actions: [openAction],
            intentIdentifiers: [],
            options: []
        )
        center.setNotificationCategories([mountedCategory])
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
            content.title = "Checking \(session.displayVolumeName)"
            content.body = "macOS is running \(session.process.executableName) (\(session.filesystemLabel)) on /dev/\(session.partitionBSDName). Do not unplug the drive."

        case .healthDegraded(let session, _):
            guard preferences.onHealthWarning else { return }
            identifier = "mountwatch-check-\(session.partitionBSDName)"
            content.title = "Drive Attention: \(session.displayVolumeName)"
            content.body = "\(session.health.headline) — \(session.health.detail)"

        case .completed(let record):
            let duration = MountWatchFormatters.formatElapsed(record.durationSeconds)
            let readStr = MountWatchFormatters.formatBytes(record.totalBytesRead)

            switch record.outcome {
            case .mounted(let url):
                guard preferences.onMountedCleanly else { return }
                identifier = "mountwatch-check-\(record.bsdName)"
                content.title = "\(record.volumeName) Mounted"
                content.body = "\(record.filesystem) check finished in \(duration) (\(readStr) scanned). Safe to use."
                content.categoryIdentifier = Self.mountedCategoryID
                content.userInfo = ["volumePath": url.path]

            case .interrupted:
                guard preferences.onHealthWarning else { return }
                identifier = "mountwatch-check-\(record.bsdName)"
                content.title = "\(record.volumeName) Disconnected"
                content.body = "The drive was disconnected before \(record.filesystem) check completed."

            case .failedToMount:
                guard preferences.onFailedToMount else { return }
                identifier = "mountwatch-check-\(record.bsdName)"
                content.title = "\(record.volumeName) Did Not Mount"
                content.body = "Check finished after \(duration), but the volume has not mounted. Open MountWatch for safe read-only recovery options."

            case .unexpectedDisconnect:
                guard preferences.onUnexpectedDisconnect else { return }
                identifier = "mountwatch-disconnect-\(record.bsdName)"
                content.title = "\(record.volumeName) Disconnected Unexpectedly"
                content.body = "Reconnecting this \(record.filesystem) drive will likely trigger a background fsck check."
            }

        case .mountedDriveErrorsDetected(let event):
            guard preferences.onHealthWarning else { return }
            identifier = "mountwatch-ioerr-\(event.wholeDiskBSDName)"
            content.title = "Hardware I/O Errors: \(event.displayName)"
            content.body = "\(event.readErrors) read / \(event.writeErrors) write errors on /dev/\(event.wholeDiskBSDName). Back up data and check cable or enclosure."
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
        content.title = "Sleep-Guard Could Not Unmount"
        let list = failedNames.joined(separator: ", ")
        content.body = "Busy before sleep: \(list). Close open files or eject manually before unplugging."
        content.sound = preferences.playSound ? .default : nil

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

    func sendTestNotification(playSound: Bool) async -> (status: NotificationPermissionStatus, delivered: Bool) {
        guard let center else { return (.unavailable, false) }
        let granted = await requestAuthorizationIfNeeded()
        let status = await currentAuthorizationStatus()
        guard granted else { return (status, false) }

        let content = UNMutableNotificationContent()
        content.title = "MountWatch Notifications Active"
        content.body = "This is how MountWatch alerts you when a background filesystem check starts or finishes."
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
        let path = response.notification.request.content.userInfo["volumePath"] as? String
        if response.actionIdentifier == Self.openActionID || response.actionIdentifier == UNNotificationDefaultActionIdentifier,
           let path {
            Task { @MainActor in
                NSWorkspace.shared.open(URL(fileURLWithPath: path))
            }
        }
        completionHandler()
    }
}
