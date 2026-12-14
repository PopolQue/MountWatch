import AppKit
import MountWatchCore
import SwiftUI

struct SettingsSectionView: View {
    @Bindable var store: MountWatchStore
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            toggleRow("Prevent sleep while checking", isOn: $store.preventSleepWhileChecking)
            toggleRow("Notify when check finishes", isOn: $store.notificationsEnabled)
            toggleRow("Show live speed in menu bar", isOn: $store.showSpeedInMenuBar)
            toggleRow(
                "Launch at Login",
                isOn: Binding(
                    get: { store.launchAtLogin },
                    set: { store.toggleLaunchAtLogin($0) }
                )
            )

            if let note = store.loginItemNote {
                Text(note)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()

            Button {
                if NSEvent.modifierFlags.contains(.option) {
                    store.revealDemoSectionInSettings = true
                }
                openWindow(id: "settings")
                NSApplication.shared.activate()
            } label: {
                HStack {
                    Label("Advanced Settings…", systemImage: "gearshape")
                    Spacer()
                    Text("⌘,")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.top, 2)
    }

    private func toggleRow(_ title: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Text(title)
                .font(.caption)
                .lineLimit(1)
            Spacer(minLength: 8)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
    }
}
