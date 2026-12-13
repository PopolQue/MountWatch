import MountWatchCore
import SwiftUI

struct SettingsSectionView: View {
    @Bindable var store: MountWatchStore

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("Prevent idle sleep during checks", isOn: $store.preventSleepWhileChecking)
                .font(.caption)
            Toggle("Send macOS notifications", isOn: $store.notificationsEnabled)
                .font(.caption)
            Toggle("Show live MB/s in menu bar", isOn: $store.showSpeedInMenuBar)
                .font(.caption)

            VStack(alignment: .leading, spacing: 2) {
                Toggle(
                    "Launch at Login",
                    isOn: Binding(
                        get: { store.launchAtLogin },
                        set: { store.toggleLaunchAtLogin($0) }
                    )
                )
                .font(.caption)

                if let note = store.loginItemNote {
                    Text(note)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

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
                        Button(shortLabel(for: scenario)) {
                            store.startSimulation(scenario)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(.quaternary.opacity(0.3))
        )
    }

    private func shortLabel(for scenario: SimulationScenario) -> String {
        switch scenario {
        case .healthyExFAT:
            return "Healthy Scan"
        case .hardwareErrors:
            return "Read Errors"
        case .stalledIO:
            return "Stalled"
        }
    }
}
