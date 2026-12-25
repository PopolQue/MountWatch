import AppKit
import MountWatchCore
import Observation
import SwiftUI

@MainActor
final class StatusBarController: NSObject, NSPopoverDelegate {
    private let store: MountWatchStore
    private var statusItem: NSStatusItem?
    private let popover = NSPopover()
    private var settingsWindow: NSWindow?
    private var pulseTimer: Timer?
    private var pulseDimmed = false
    private var isStopped = false

    init(store: MountWatchStore) {
        self.store = store
        super.init()
    }

    func start() {
        isStopped = false

        let hosting = NSHostingController(
            rootView: PopoverRootView(
                store: store,
                onOpenSettings: { [weak self] in
                    self?.openSettingsWindow()
                }
            )
        )
        hosting.sizingOptions = [.preferredContentSize, .intrinsicContentSize]

        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        popover.contentViewController = hosting

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.target = self
            button.action = #selector(togglePopover(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        statusItem = item

        observeStore()
    }

    func stop() {
        isStopped = true
        pulseTimer?.invalidate()
        pulseTimer = nil
        if popover.isShown {
            popover.performClose(nil)
        }
        if let statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
            self.statusItem = nil
        }
    }

    private func observeStore() {
        guard !isStopped else { return }
        withObservationTracking {
            _ = store.menuBarSymbolName
            _ = store.menuBarText
            _ = store.menuBarAccessibilityLabel
            _ = store.activeSessions.isEmpty
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.observeStore()
            }
        }
        updateStatusButton()
    }

    private func updateStatusButton() {
        guard let button = statusItem?.button else { return }

        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
        let image = NSImage(systemSymbolName: store.menuBarSymbolName, accessibilityDescription: store.menuBarAccessibilityLabel)?
            .withSymbolConfiguration(config)
        image?.isTemplate = true
        button.image = image
        button.setAccessibilityLabel(store.menuBarAccessibilityLabel)
        button.toolTip = store.menuBarAccessibilityLabel

        if let text = store.menuBarText, !text.isEmpty {
            button.imagePosition = .imageLeading
            let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
            button.attributedTitle = NSAttributedString(
                string: " \(text)",
                attributes: [.font: font]
            )
        } else {
            button.title = ""
            button.imagePosition = .imageOnly
        }

        let shouldPulse = !store.activeSessions.isEmpty && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if shouldPulse {
            if pulseTimer == nil {
                pulseDimmed = false
                pulseTimer = Timer.scheduledTimer(withTimeInterval: 0.9, repeats: true) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        self?.tickPulse()
                    }
                }
            }
        } else {
            pulseTimer?.invalidate()
            pulseTimer = nil
            pulseDimmed = false
            button.alphaValue = 1.0
        }
    }

    private func tickPulse() {
        guard let button = statusItem?.button else { return }
        pulseDimmed.toggle()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.45
            button.animator().alphaValue = pulseDimmed ? 0.45 : 1.0
        }
    }

    @objc private func togglePopover(_ sender: Any?) {
        if let event = NSApp.currentEvent,
           event.type == .rightMouseUp || (event.type == .leftMouseUp && event.modifierFlags.contains(.control)) {
            showStatusMenu()
            return
        }

        if popover.isShown {
            popover.performClose(sender)
            return
        }
        showPopover()
    }

    func togglePopoverFromHotkey() {
        if popover.isShown {
            popover.performClose(nil)
        } else {
            showPopover()
        }
    }

    func showPopover() {
        guard !isStopped,
              let button = statusItem?.button,
              button.window != nil else {
            return
        }
        store.popoverScreenVisibleHeight = button.window?.screen?.visibleFrame.height
        NSApp.activate()
        if !popover.isShown {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
        popover.contentViewController?.view.window?.makeKey()
    }

    func buildDockMenu() -> NSMenu {
        let menu = NSMenu()
        let openItem = NSMenuItem(title: L10n.text("Open MountWatch"), action: #selector(openPopoverMenuAction(_:)), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)

        if !store.mountedExternalVolumes.isEmpty {
            menu.addItem(.separator())
            let ejectAllTitle = store.isEjectingAll ? L10n.text("Ejecting All External Drives…") : L10n.text("Eject All External Drives")
            let ejectAllItem = NSMenuItem(title: ejectAllTitle, action: #selector(ejectAllMenuAction(_:)), keyEquivalent: "")
            ejectAllItem.target = self
            ejectAllItem.isEnabled = !store.isEjectingAll
            menu.addItem(ejectAllItem)
        }

        menu.addItem(.separator())
        let settingsItem = NSMenuItem(title: L10n.tr("app.settings", default: "Settings…"), action: #selector(settingsMenuAction(_:)), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)
        return menu
    }

    private func showStatusMenu() {
        if popover.isShown {
            popover.performClose(nil)
        }
        guard let button = statusItem?.button else { return }

        let menu = NSMenu()
        let mountedVolumes = store.mountedExternalVolumes
        if !mountedVolumes.isEmpty {
            let ejectAllTitle = store.isEjectingAll ? L10n.text("Ejecting All External Drives…") : L10n.text("Eject All External Drives")
            let ejectAllItem = NSMenuItem(title: ejectAllTitle, action: #selector(ejectAllMenuAction(_:)), keyEquivalent: "")
            ejectAllItem.target = self
            ejectAllItem.isEnabled = !store.isEjectingAll
            menu.addItem(ejectAllItem)

            for volume in mountedVolumes {
                let item = NSMenuItem(
                    title: L10n.text("Eject \(store.displayName(for: volume))"),
                    action: #selector(ejectSingleVolumeMenuAction(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = volume
                item.isEnabled = !store.ejectingVolumeIDs.contains(volume.bsdName)
                menu.addItem(item)
            }
            menu.addItem(.separator())
        }

        let refreshItem = NSMenuItem(title: L10n.text("Refresh Now"), action: #selector(refreshMenuAction(_:)), keyEquivalent: "r")
        refreshItem.target = self
        menu.addItem(refreshItem)

        let diagItem = NSMenuItem(title: L10n.text("Copy Full Diagnostic Report"), action: #selector(copyDiagnosticMenuAction(_:)), keyEquivalent: "")
        diagItem.target = self
        menu.addItem(diagItem)

        let settingsItem = NSMenuItem(title: L10n.tr("app.settings", default: "Settings…"), action: #selector(settingsMenuAction(_:)), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: L10n.text("Quit MountWatch"), action: #selector(quitMenuAction(_:)), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
    }

    @objc private func openPopoverMenuAction(_ sender: Any?) {
        showPopover()
    }

    @objc private func ejectAllMenuAction(_ sender: Any?) {
        store.ejectAllExternalDrives()
    }

    @objc private func ejectSingleVolumeMenuAction(_ sender: NSMenuItem) {
        guard let volume = sender.representedObject as? DiskVolumeInfo else { return }
        store.eject(volume)
    }

    @objc private func refreshMenuAction(_ sender: Any?) {
        store.refreshNow()
    }

    @objc private func copyDiagnosticMenuAction(_ sender: Any?) {
        store.copyFullDiagnosticReport()
    }

    func popoverWillShow(_ notification: Notification) {
        store.isPopoverOpen = true
    }

    func popoverDidClose(_ notification: Notification) {
        store.isPopoverOpen = false
    }

    @objc private func settingsMenuAction(_ sender: Any?) {
        openSettingsWindow()
    }

    @objc private func quitMenuAction(_ sender: Any?) {
        store.quit()
    }

    func openSettingsWindow(pane: String? = nil) {
        if let pane {
            store.requestedSettingsPane = pane
        }
        if popover.isShown {
            popover.performClose(nil)
        }

        if settingsWindow == nil {
            let hosting = NSHostingController(rootView: SettingsWindowView(store: store))
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 740, height: 560),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.title = L10n.text("MountWatch Settings")
            window.titlebarAppearsTransparent = true
            window.toolbarStyle = .unified
            window.minSize = NSSize(width: 680, height: 480)
            window.maxSize = NSSize(width: 960, height: 860)
            window.isReleasedWhenClosed = false
            window.contentViewController = hosting
            window.setFrameAutosaveName("MountWatchSettingsWindowV2")
            if !window.setFrameUsingName("MountWatchSettingsWindowV2") {
                window.center()
            }
            settingsWindow = window
        }

        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}
