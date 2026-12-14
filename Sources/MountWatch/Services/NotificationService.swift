import AppKit
import Foundation
import MountWatchCore
@preconcurrency import UserNotifications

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

        Task {
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
        }
    }

    func handle(_ event: CheckEvent, preferences: NotificationPreferences) {
        guard preferences.enabled, let center else { return }

        let content = UNMutableNotificationContent()
        content.sound = preferences.playSound ? .default : nil

        switch event {
        case .started(let session):
            guard preferences.onCheckStarted else { return }
            content.title = "Checking \(session.displayVolumeName)"
            content.body = "macOS is running \(session.process.executableName) (\(session.filesystemLabel)) on /dev/\(session.partitionBSDName). Do not unplug the drive."

        case .healthDegraded(let session, _):
            guard preferences.onHealthWarning else { return }
            content.title = "Drive Attention: \(session.displayVolumeName)"
            content.body = "\(session.health.headline) — \(session.health.detail)"

        case .completed(let record):
            let duration = MountWatchFormatters.formatElapsed(record.durationSeconds)
            let readStr = MountWatchFormatters.formatBytes(record.totalBytesRead)

            switch record.outcome {
            case .mounted(let url):
                guard preferences.onMountedCleanly else { return }
                content.title = "\(record.volumeName) Mounted"
                content.body = "\(record.filesystem) check finished in \(duration) (\(readStr) scanned). Safe to use."
                content.categoryIdentifier = Self.mountedCategoryID
                content.userInfo = ["volumePath": url.path]

            case .interrupted:
                guard preferences.onHealthWarning else { return }
                content.title = "\(record.volumeName) Disconnected"
                content.body = "The drive was disconnected before \(record.filesystem) check completed."

            case .failedToMount:
                guard preferences.onFailedToMount else { return }
                content.title = "\(record.volumeName) Did Not Mount"
                content.body = "Check finished after \(duration), but the volume has not mounted. Open MountWatch for safe read-only recovery options."

            case .unexpectedDisconnect:
                guard preferences.onUnexpectedDisconnect else { return }
                content.title = "\(record.volumeName) Disconnected Unexpectedly"
                content.body = "Reconnecting this \(record.filesystem) drive will likely trigger a background fsck check."
            }
        }

        let request = UNNotificationRequest(
            identifier: "mountwatch-\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        center.add(request)
    }

    func sendTestNotification(playSound: Bool) {
        guard let center else { return }
        let content = UNMutableNotificationContent()
        content.title = "MountWatch Notifications Active"
        content.body = "This is how MountWatch alerts you when a background filesystem check starts or finishes."
        content.sound = playSound ? .default : nil

        let request = UNNotificationRequest(
            identifier: "mountwatch-test-\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        center.add(request)
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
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
