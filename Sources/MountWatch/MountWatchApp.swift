import AppKit
import SwiftUI

@main
@MainActor
final class MountWatchAppDelegate: NSObject, NSApplicationDelegate {
    private var statusBarController: StatusBarController?

    static func main() {
        let app = NSApplication.shared
        let delegate = MountWatchAppDelegate()
        app.delegate = delegate
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let store = MountWatchStore.shared
        store.start()

        let controller = StatusBarController(store: store)
        controller.start()
        statusBarController = controller
    }

    func applicationWillTerminate(_ notification: Notification) {
        statusBarController?.stop()
        MountWatchStore.shared.stop()
    }
}
