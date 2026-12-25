import Foundation
import MountWatchCore
import ServiceManagement

@MainActor
final class LoginItemService {
    var isAvailable: Bool {
        Bundle.main.bundleURL.pathExtension == "app" &&
        Bundle.main.bundleIdentifier != nil
    }

    var isEnabled: Bool {
        guard isAvailable else { return false }
        return SMAppService.mainApp.status == .enabled
    }

    var statusMessage: String? {
        guard isAvailable else {
            return L10n.text("Requires MountWatch.app bundle")
        }
        if SMAppService.mainApp.status == .requiresApproval {
            return L10n.text("Approve in System Settings → General → Login Items")
        }
        return nil
    }

    func setEnabled(_ enabled: Bool) -> String? {
        guard isAvailable else {
            return L10n.text("Launch at Login requires running from MountWatch.app")
        }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            return statusMessage
        } catch {
            return error.localizedDescription
        }
    }
}
