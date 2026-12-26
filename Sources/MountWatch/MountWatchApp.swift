import AppKit
import MountWatchCore
import SwiftUI

@main
@MainActor
final class MountWatchAppDelegate: NSObject, NSApplicationDelegate {
    private static let reopenDistributedNotification = Notification.Name("io.github.popolque.MountWatch.reopen")

    private var statusBarController: StatusBarController?
    private let hotkeyService = GlobalHotkeyService()
    private var reopenObserver: NSObjectProtocol?
    private var isTerminating = false

    static func main() {
        AppLanguage.applyDefault()
        let app = NSApplication.shared
        let delegate = MountWatchAppDelegate()
        app.delegate = delegate
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if terminateIfAlreadyRunning() {
            return
        }

        configureMainMenu()

        let store = MountWatchStore.shared
        applyActivationPolicy(showInDock: store.settings.showInDock)
        store.start()

        let controller = StatusBarController(store: store)
        controller.start()
        statusBarController = controller

        store.onOpenPopoverRequested = { [weak self] in
            self?.statusBarController?.showPopover()
        }
        store.onOpenSettingsRequested = { [weak self] pane in
            self?.statusBarController?.openSettingsWindow(pane: pane)
        }

        observeDockVisibility()
        observeHotkeys()

        reopenObserver = DistributedNotificationCenter.default().addObserver(
            forName: Self.reopenDistributedNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let urlString = notification.userInfo?["url"] as? String
            Task { @MainActor [weak self] in
                if let urlString,
                   let url = URL(string: urlString),
                   let command = MountWatchURLCommand.parse(url) {
                    MountWatchStore.shared.handleURLCommand(command)
                } else {
                    self?.statusBarController?.showPopover()
                }
            }
        }

        if !wasLaunchedAsLoginItem() {
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, !self.isTerminating else { return }
                self.statusBarController?.showPopover()
            }
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            if let command = MountWatchURLCommand.parse(url) {
                MountWatchStore.shared.handleURLCommand(command)
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        statusBarController?.showPopover()
        return true
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        statusBarController?.buildDockMenu()
    }

    func applicationWillTerminate(_ notification: Notification) {
        isTerminating = true
        if let reopenObserver {
            DistributedNotificationCenter.default().removeObserver(reopenObserver)
            self.reopenObserver = nil
        }
        hotkeyService.stop()
        statusBarController?.stop()
        MountWatchStore.shared.stop()
    }

    private func observeDockVisibility() {
        guard !isTerminating else { return }
        let showInDock = withObservationTracking {
            MountWatchStore.shared.settings.showInDock
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.observeDockVisibility()
            }
        }
        applyActivationPolicy(showInDock: showInDock)
    }

    private func observeHotkeys() {
        guard !isTerminating else { return }
        let (toggleHotkey, ejectAllHotkey) = withObservationTracking {
            (MountWatchStore.shared.settings.togglePopoverHotkey, MountWatchStore.shared.settings.ejectAllHotkey)
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.observeHotkeys()
            }
        }
        let regStatus = hotkeyService.configure(
            togglePopover: toggleHotkey,
            ejectAll: ejectAllHotkey,
            onTogglePopover: { [weak self] in
                self?.statusBarController?.togglePopoverFromHotkey()
            },
            onEjectAll: {
                MountWatchStore.shared.ejectAllExternalDrives()
            }
        )
        MountWatchStore.shared.toggleHotkeyError = regStatus.toggleError
        MountWatchStore.shared.ejectAllHotkeyError = regStatus.ejectAllError
    }

    private func applyActivationPolicy(showInDock: Bool) {
        let target: NSApplication.ActivationPolicy = showInDock ? .regular : .accessory
        if NSApp.activationPolicy() != target {
            NSApp.setActivationPolicy(target)
            if showInDock {
                NSApp.activate()
            }
        }
    }

    private func wasLaunchedAsLoginItem() -> Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == 0x6f61_7070, // kAEOpenApplication ('oapp')
              let prop = event.paramDescriptor(forKeyword: 0x7072_6474) else { // keyAEPropData ('prdt')
            return false
        }
        // keyAELaunchedAsLogInItem ('lgit') / keyAELaunchedAsServiceItem ('svit')
        return prop.enumCodeValue == 0x6c67_6974 || prop.enumCodeValue == 0x7376_6974
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }

    @objc private func openSettingsMenuAction(_ sender: Any?) {
        statusBarController?.openSettingsWindow()
    }

    private func terminateIfAlreadyRunning() -> Bool {
        guard let bundleID = Bundle.main.bundleIdentifier else {
            return false
        }
        let currentPID = ProcessInfo.processInfo.processIdentifier
        let others = NSRunningApplication
            .runningApplications(withBundleIdentifier: bundleID)
            .filter { $0.processIdentifier != currentPID && !$0.isTerminated }
        guard let existing = others.first else {
            return false
        }
        MountWatchLog.app.info("Another MountWatch instance (PID \(existing.processIdentifier)) is already running; terminating duplicate")
        DistributedNotificationCenter.default().post(name: Self.reopenDistributedNotification, object: nil)
        existing.activate(options: [.activateAllWindows])
        NSApp.terminate(nil)
        return true
    }

    private func configureMainMenu() {
        let mainMenu = NSMenu()

        // App Menu
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: "MountWatch")
        appMenu.addItem(withTitle: L10n.text("About MountWatch"), action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())

        let settingsItem = NSMenuItem(title: L10n.tr("app.settings", default: "Settings…"), action: #selector(openSettingsMenuAction(_:)), keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(settingsItem)

        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: L10n.text("Hide MountWatch"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")

        let hideOthersItem = NSMenuItem(title: L10n.text("Hide Others"), action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthersItem.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(hideOthersItem)

        appMenu.addItem(withTitle: L10n.text("Show All"), action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: L10n.text("Quit MountWatch"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // Edit Menu (for TextField / rename / copy-paste inside Settings & Popover)
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: L10n.text("Edit"))
        editMenu.addItem(withTitle: L10n.text("Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = NSMenuItem(title: L10n.text("Redo"), action: Selector(("redo:")), keyEquivalent: "Z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redoItem)
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: L10n.text("Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: L10n.text("Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: L10n.text("Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: L10n.text("Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        // Window Menu
        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: L10n.text("Window"))
        windowMenu.addItem(withTitle: L10n.text("Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: L10n.text("Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
    }
}
