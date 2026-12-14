import AppKit
import SwiftUI

@MainActor
final class MountWatchAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        MountWatchStore.shared.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        MountWatchStore.shared.stop()
    }
}

@main
struct MountWatchApp: App {
    @NSApplicationDelegateAdaptor(MountWatchAppDelegate.self) private var appDelegate
    @State private var store = MountWatchStore.shared

    var body: some Scene {
        MenuBarExtra {
            PopoverRootView(store: store)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: store.menuBarSymbolName)
                    .symbolEffect(.pulse, isActive: !store.activeSessions.isEmpty)
                if let text = store.menuBarText {
                    Text(text)
                        .font(.system(.caption, design: .default).monospacedDigit())
                }
            }
        }
        .menuBarExtraStyle(.window)

        Window("MountWatch Settings", id: "settings") {
            SettingsWindowView(store: store)
        }
        .windowResizability(.contentSize)
    }
}
