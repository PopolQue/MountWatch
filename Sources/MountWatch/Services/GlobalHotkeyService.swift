import AppKit
import Carbon.HIToolbox
import Foundation
import MountWatchCore

struct HotkeyRegistrationStatus: Sendable, Equatable {
    let toggleError: String?
    let ejectAllError: String?
}

@MainActor
final class GlobalHotkeyService {
    private static let hotKeySignature: OSType = 0x4D57_484B // 'MWHK'
    private static let togglePopoverID: UInt32 = 1
    private static let ejectAllID: UInt32 = 2

    private var eventHandlerRef: EventHandlerRef?
    private var toggleHotKeyRef: EventHotKeyRef?
    private var ejectAllHotKeyRef: EventHotKeyRef?
    private var onTogglePopover: (@MainActor () -> Void)?
    private var onEjectAll: (@MainActor () -> Void)?

    init() {}

    @discardableResult
    func configure(
        togglePopover: GlobalHotkey?,
        ejectAll: GlobalHotkey?,
        onTogglePopover: @escaping @MainActor () -> Void,
        onEjectAll: @escaping @MainActor () -> Void
    ) -> HotkeyRegistrationStatus {
        self.onTogglePopover = onTogglePopover
        self.onEjectAll = onEjectAll

        installHandlerIfNeeded()
        unregisterHotKeys()

        var toggleError: String?
        var ejectAllError: String?

        if let togglePopover {
            var ref: EventHotKeyRef?
            let hotKeyID = EventHotKeyID(signature: Self.hotKeySignature, id: Self.togglePopoverID)
            let status = RegisterEventHotKey(
                togglePopover.keyCode,
                togglePopover.modifiers,
                hotKeyID,
                GetApplicationEventTarget(),
                0,
                &ref
            )
            if status == noErr {
                toggleHotKeyRef = ref
            } else {
                let message = L10n.text("Shortcut \(togglePopover.displayString) is already in use by macOS or another app (OSStatus \(status)).")
                toggleError = message
                MountWatchLog.app.warning("Failed to register toggle-popover hotkey (\(togglePopover.displayString, privacy: .public)): OSStatus \(status)")
            }
        }

        if let ejectAll {
            var ref: EventHotKeyRef?
            let hotKeyID = EventHotKeyID(signature: Self.hotKeySignature, id: Self.ejectAllID)
            let status = RegisterEventHotKey(
                ejectAll.keyCode,
                ejectAll.modifiers,
                hotKeyID,
                GetApplicationEventTarget(),
                0,
                &ref
            )
            if status == noErr {
                ejectAllHotKeyRef = ref
            } else {
                let message = L10n.text("Shortcut \(ejectAll.displayString) is already in use by macOS or another app (OSStatus \(status)).")
                ejectAllError = message
                MountWatchLog.app.warning("Failed to register eject-all hotkey (\(ejectAll.displayString, privacy: .public)): OSStatus \(status)")
            }
        }

        return HotkeyRegistrationStatus(toggleError: toggleError, ejectAllError: ejectAllError)
    }

    func stop() {
        unregisterHotKeys()
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
        onTogglePopover = nil
        onEjectAll = nil
    }

    private func installHandlerIfNeeded() {
        guard eventHandlerRef == nil else { return }
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let userData = Unmanaged.passUnretained(self).toOpaque()
        var handlerRef: EventHandlerRef?

        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let event, let userData else { return OSStatus(eventNotHandledErr) }
                var hotKeyID = EventHotKeyID()
                let err = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard err == noErr, hotKeyID.signature == GlobalHotkeyService.hotKeySignature else {
                    return OSStatus(eventNotHandledErr)
                }

                let service = Unmanaged<GlobalHotkeyService>.fromOpaque(userData).takeUnretainedValue()
                let id = hotKeyID.id
                Task { @MainActor in
                    service.handleHotKey(id: id)
                }
                return noErr
            },
            1,
            &eventSpec,
            userData,
            &handlerRef
        )

        if status == noErr {
            eventHandlerRef = handlerRef
        } else {
            MountWatchLog.app.error("InstallEventHandler failed for global hotkeys: OSStatus \(status)")
        }
    }

    private func unregisterHotKeys() {
        if let toggleHotKeyRef {
            UnregisterEventHotKey(toggleHotKeyRef)
            self.toggleHotKeyRef = nil
        }
        if let ejectAllHotKeyRef {
            UnregisterEventHotKey(ejectAllHotKeyRef)
            self.ejectAllHotKeyRef = nil
        }
    }

    private func handleHotKey(id: UInt32) {
        switch id {
        case Self.togglePopoverID:
            onTogglePopover?()
        case Self.ejectAllID:
            onEjectAll?()
        default:
            break
        }
    }
}
