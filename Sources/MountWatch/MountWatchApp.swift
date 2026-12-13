import AppKit
import SwiftUI

@MainActor
final class MountWatchAppDelegate: NSObject, NSApplicationDelegate {
    var store: MountWatchStore?

    func applicationDidFinishLaunching(_ notification: Notification) {
        store?.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        store?.stop()
    }
}

@main
struct MountWatchApp: App {
    @NSApplicationDelegateAdaptor(MountWatchAppDelegate.self) private var appDelegate
    @State private var store: MountWatchStore

    init() {
        let initializedStore = MountWatchStore()
        _store = State(initialValue: initializedStore)
        appDelegate.store = initializedStore
    }

    var body: some Scene {
        MenuBarExtra {
            PopoverRootView(store: store)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: store.menuBarSymbolName)
                if let text = store.menuBarText {
                    Text(text)
                        .font(.system(.caption, design: .default).monospacedDigit())
                }
            }
        }
        .menuBarExtraStyle(.window)
    }
}
