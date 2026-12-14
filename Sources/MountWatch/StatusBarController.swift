import AppKit
import Observation
import SwiftUI

@MainActor
final class StatusBarController: NSObject {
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
        if popover.isShown {
            popover.performClose(sender)
            return
        }
        guard let button = statusItem?.button else { return }
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    func openSettingsWindow() {
        if popover.isShown {
            popover.performClose(nil)
        }

        if settingsWindow == nil {
            let hosting = NSHostingController(rootView: SettingsWindowView(store: store))
            hosting.sizingOptions = [.preferredContentSize, .intrinsicContentSize]
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 660, height: 500),
                styleMask: [.titled, .closable, .miniaturizable],
                backing: .buffered,
                defer: false
            )
            window.title = "MountWatch Settings"
            window.titlebarAppearsTransparent = false
            window.isReleasedWhenClosed = false
            window.contentViewController = hosting
            window.center()
            settingsWindow = window
        }

        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}
