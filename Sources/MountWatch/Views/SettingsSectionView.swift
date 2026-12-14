import MountWatchCore
import SwiftUI

struct SettingsSectionView: View {
    @Bindable var store: MountWatchStore
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Prevent idle sleep during checks", isOn: $store.preventSleepWhileChecking)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Toggle("Send macOS notifications", isOn: $store.notificationsEnabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Toggle("Show live MB/s in menu bar", isOn: $store.showSpeedInMenuBar)
                    .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 2) {
                    Toggle(
                        "Launch at Login",
                        isOn: Binding(
                            get: { store.launchAtLogin },
                            set: { store.toggleLaunchAtLogin($0) }
                        )
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)

                    if let note = store.loginItemNote {
                        Text(note)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .font(.caption)
            .toggleStyle(.switch)
            .controlSize(.small)

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Demo / Simulation Mode")
                        .font(.caption.weight(.semibold))
                    Spacer()
                    if store.isSimulationActive {
                        Button("Stop") {
                            store.stopSimulation()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }

                Text("Preview UI states & notifications without a dirty drive.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                HStack(spacing: 6) {
                    ForEach(SimulationScenario.allCases) { scenario in
                        Button {
                            store.startSimulation(scenario)
                        } label: {
                            Text(shortLabel(for: scenario))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }
            }
            Divider()

            Button {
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
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(.quaternary.opacity(0.3))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
        )
    }

    private func shortLabel(for scenario: SimulationScenario) -> String {
        switch scenario {
        case .healthyExFAT:
            return "Healthy"
        case .hardwareErrors:
            return "Read Errors"
        case .stalledIO:
            return "Stalled"
        }
    }
}
