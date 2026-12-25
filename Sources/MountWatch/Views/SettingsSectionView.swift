import MountWatchCore
import SwiftUI

struct SettingsSectionView: View {
    @Bindable var store: MountWatchStore

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            toggleRow(L10n.text("Prevent sleep while checking"), isOn: $store.preventSleepWhileChecking)
            toggleRow(L10n.text("Notify when check finishes"), isOn: $store.notificationsEnabled)
            toggleRow(L10n.text("Show live speed in menu bar"), isOn: $store.showSpeedInMenuBar)
            toggleRow(
                L10n.text("Launch at Login"),
                isOn: Binding(
                    get: { store.launchAtLogin },
                    set: { store.toggleLaunchAtLogin($0) }
                )
            )
            toggleRow(L10n.text("Show icon in Dock"), isOn: $store.settings.showInDock)

            HStack {
                Text(L10n.text("Sleep-Guard"))
                    .font(.caption)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Picker("", selection: $store.settings.sleepGuardMode) {
                    ForEach(SleepGuardMode.allCases) { mode in
                        Text(mode.displayLabel).tag(mode)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .controlSize(.small)
                .accessibilityLabel(L10n.text("Sleep-Guard mode"))
            }

            if let note = store.loginItemNote {
                Text(note)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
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
