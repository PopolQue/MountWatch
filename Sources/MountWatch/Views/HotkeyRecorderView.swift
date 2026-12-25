import AppKit
import MountWatchCore
import SwiftUI

struct HotkeyRecorderView: View {
    let title: String
    @Binding var hotkey: GlobalHotkey?
    let presets: [GlobalHotkey]
    let errorMessage: String?

    @State private var isRecording = false
    @State private var hintMessage: String?
    @State private var eventMonitor: Any?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(title)
                Spacer()

                Button {
                    if isRecording {
                        stopRecording()
                    } else {
                        startRecording()
                    }
                } label: {
                    Text(buttonLabel)
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(isRecording ? Color.accentColor : (hotkey == nil ? .secondary : .primary))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(isRecording ? Color.accentColor.opacity(0.14) : Color(nsColor: .controlBackgroundColor))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(isRecording ? Color.accentColor : Color.primary.opacity(0.15), lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)

                if hotkey != nil {
                    Button {
                        stopRecording()
                        hotkey = nil
                        hintMessage = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(L10n.tr("settings.hotkey.clear", default: "Clear"))
                    .accessibilityLabel(L10n.text("Clear \(title)"))
                }

                Menu {
                    ForEach(presets, id: \.self) { preset in
                        Button(preset.displayString) {
                            stopRecording()
                            hotkey = preset
                            hintMessage = nil
                        }
                    }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.caption2)
                }
                .menuStyle(.borderlessButton)
                .frame(width: 18)
                .help(L10n.tr("settings.hotkey.presets", default: "Presets"))
            }

            if let hintMessage {
                Text(hintMessage)
                    .font(.caption2)
                    .foregroundStyle(.orange)
            } else if let errorMessage, !errorMessage.isEmpty {
                Text(errorMessage)
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }
        }
        .onDisappear {
            stopRecording()
        }
    }

    private var buttonLabel: String {
        if isRecording {
            return L10n.tr("settings.hotkey.recording", default: "Press shortcut (Esc to cancel)…")
        }
        if let hotkey {
            return hotkey.displayString
        }
        return L10n.tr("settings.hotkey.record", default: "Record Shortcut")
    }

    private func startRecording() {
        stopRecording()
        isRecording = true
        hintMessage = nil

        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { // Escape
                stopRecording()
                return nil
            }

            let modifiers = carbonModifiers(from: event.modifierFlags)
            let keyCode = UInt32(event.keyCode)
            if GlobalHotkey.isValid(keyCode: keyCode, modifiers: modifiers) {
                hotkey = GlobalHotkey(keyCode: keyCode, modifiers: modifiers)
                hintMessage = nil
                stopRecording()
            } else {
                hintMessage = L10n.text("Include ⌘, ⌃, or ⌥ with a key.")
            }
            return nil
        }
    }

    private func stopRecording() {
        isRecording = false
        if let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
            self.eventMonitor = nil
        }
    }

    private func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var result: UInt32 = 0
        if flags.contains(.command) { result |= GlobalHotkey.cmdModifier }
        if flags.contains(.shift) { result |= GlobalHotkey.shiftModifier }
        if flags.contains(.option) { result |= GlobalHotkey.optionModifier }
        if flags.contains(.control) { result |= GlobalHotkey.controlModifier }
        return result
    }
}
