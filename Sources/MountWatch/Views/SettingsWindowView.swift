import MountWatchCore
import SwiftUI

struct SettingsWindowView: View {
    @Bindable var store: MountWatchStore
    @State private var newIgnoredVolume = ""

    var body: some View {
        TabView {
            generalTab
                .tabItem {
                    Label("General", systemImage: "gearshape")
                }

            monitoringTab
                .tabItem {
                    Label("Monitoring", systemImage: "waveform.path.ecg")
                }

            notificationsTab
                .tabItem {
                    Label("Notifications", systemImage: "bell.badge")
                }

            drivesAndToolsTab
                .tabItem {
                    Label("Drives & Tools", systemImage: "externaldrive.badge.gearshape")
                }
        }
        .frame(width: 540, height: 460)
    }

    private var generalTab: some View {
        Form {
            Section("Startup & Menu Bar") {
                Toggle(
                    "Launch MountWatch at Login",
                    isOn: Binding(
                        get: { store.launchAtLogin },
                        set: { store.toggleLaunchAtLogin($0) }
                    )
                )
                if let note = store.loginItemNote {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Picker("Menu Bar Readout", selection: $store.settings.menuBarReadoutMode) {
                    ForEach(MenuBarReadoutMode.allCases) { mode in
                        Text(mode.displayLabel).tag(mode)
                    }
                }
            }

            Section("Behavior") {
                Toggle("Prevent idle sleep during active checks", isOn: $store.settings.preventSleepWhileChecking)
                Toggle("Auto-open Finder when a checked volume mounts", isOn: $store.settings.autoOpenFinderOnMount)
                Toggle("Show \"eject safely\" badge on exFAT / FAT32 volumes", isOn: $store.settings.showNonJournaledReminder)
            }

            Section("Demo / Simulation") {
                HStack {
                    ForEach(SimulationScenario.allCases) { scenario in
                        Button(scenario.rawValue) {
                            store.startSimulation(scenario)
                        }
                    }
                    if store.isSimulationActive {
                        Button("Stop") {
                            store.stopSimulation()
                        }
                    }
                }
            }

            Section {
                HStack {
                    Spacer()
                    Button("Reset All Settings to Defaults", role: .destructive) {
                        store.resetSettingsToDefaults()
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var monitoringTab: some View {
        Form {
            Section("Polling Intervals") {
                Picker("Active Check Poll Interval", selection: $store.settings.activePollIntervalSeconds) {
                    Text("0.5 seconds (Fast)").tag(0.5)
                    Text("1.0 second (Default)").tag(1.0)
                    Text("2.0 seconds").tag(2.0)
                    Text("3.0 seconds").tag(3.0)
                }

                Picker("Idle Poll Interval", selection: $store.settings.idlePollIntervalSeconds) {
                    Text("2 seconds").tag(2.0)
                    Text("3 seconds (Default)").tag(3.0)
                    Text("5 seconds").tag(5.0)
                    Text("10 seconds").tag(10.0)
                    Text("15 seconds").tag(15.0)
                }
            }

            Section("Health & Completion Thresholds") {
                Stepper(
                    value: $store.settings.stallThresholdSeconds,
                    in: 15...300,
                    step: 15
                ) {
                    HStack {
                        Text("Stall Detection Timeout")
                        Spacer()
                        Text("\(Int(store.settings.stallThresholdSeconds))s")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
                Text("Flags a check as stalled (or metadata-verifying) after this many seconds with zero disk I/O.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Stepper(
                    value: $store.settings.completionGracePeriodSeconds,
                    in: 2...30,
                    step: 1
                ) {
                    HStack {
                        Text("Post-Check Mount Grace Period")
                        Spacer()
                        Text("\(Int(store.settings.completionGracePeriodSeconds))s")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
                Text("Waits this long after fsck exits before reporting that a volume failed to mount.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("System Logs") {
                Picker("System Log Lookback Window", selection: $store.settings.systemLogLookbackMinutes) {
                    Text("5 minutes").tag(5)
                    Text("10 minutes (Default)").tag(10)
                    Text("15 minutes").tag(15)
                    Text("30 minutes").tag(30)
                    Text("60 minutes").tag(60)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var notificationsTab: some View {
        Form {
            Section {
                Toggle("Enable macOS notifications", isOn: $store.settings.notifications.enabled)
                Toggle("Play notification sound", isOn: $store.settings.notifications.playSound)
                    .disabled(!store.settings.notifications.enabled)
            }

            Section("Notify Me When") {
                Toggle("Background fsck check starts", isOn: $store.settings.notifications.onCheckStarted)
                Toggle("Volume mounts cleanly", isOn: $store.settings.notifications.onMountedCleanly)
                Toggle("Drive reports retries, errors, or stalls", isOn: $store.settings.notifications.onHealthWarning)
                Toggle("Mounted drive disconnects unexpectedly", isOn: $store.settings.notifications.onUnexpectedDisconnect)
                Toggle("Check finishes without mounting", isOn: $store.settings.notifications.onFailedToMount)
            }
            .disabled(!store.settings.notifications.enabled)

            Section {
                HStack {
                    Button("Send Test Notification") {
                        store.sendTestNotification()
                    }
                    .disabled(!store.isNotificationsAvailable)

                    Spacer()

                    if !store.isNotificationsAvailable {
                        Text("Requires running from MountWatch.app")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var drivesAndToolsTab: some View {
        Form {
            Section("Volume Filters") {
                Toggle("Show mounted .dmg Disk Images", isOn: $store.settings.includeMountedDiskImages)
                Text("macOS hidden system mounts and CoreSimulator runtime images are always excluded.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack {
                    TextField("Ignore volume name, UUID, or BSD name (e.g. TimeMachine)", text: $newIgnoredVolume)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(addIgnored)
                    Button("Add", action: addIgnored)
                        .disabled(newIgnoredVolume.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if !store.settings.ignoredVolumeIdentifiers.isEmpty {
                    ForEach(store.settings.ignoredVolumeIdentifiers, id: \.self) { item in
                        HStack {
                            Text(item)
                                .font(.callout)
                            Spacer()
                            Button("Remove") {
                                store.removeIgnoredVolume(item)
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.red)
                        }
                    }
                }
            }

            Section("Learned ETA Baselines") {
                let baselines = store.volumeBaselines.values.sorted {
                    $0.volumeName.localizedCaseInsensitiveCompare($1.volumeName) == .orderedAscending
                }

                if baselines.isEmpty {
                    Text("No learned drive baselines yet. Baselines are recorded automatically when a checked drive mounts.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(baselines, id: \.volumeKey) { baseline in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(baseline.volumeName)
                                    .font(.callout.weight(.medium))
                                Text("\(MountWatchFormatters.formatBytes(baseline.lastBytesScanned)) · \(baseline.checkCount) \(baseline.checkCount == 1 ? "check" : "checks") · \(baseline.totalHistoricalErrors) errors · \(baseline.totalHistoricalRetries) retries")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Reset") {
                                store.removeBaseline(forVolumeKey: baseline.volumeKey)
                            }
                            .buttonStyle(.borderless)
                        }
                    }

                    HStack {
                        Spacer()
                        Button("Clear All Baselines", role: .destructive) {
                            store.clearAllBaselines()
                        }
                    }
                }
            }

            Section("S.M.A.R.T. & History Data") {
                TextField("Custom smartctl path (blank = auto-detect)", text: $store.settings.customSmartCtlPath)
                    .textFieldStyle(.roundedBorder)

                if let resolved = store.resolvedSmartCtlPath() {
                    Label("Detected: \(resolved)", systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                } else {
                    Label("smartctl not found (install via: brew install smartmontools)", systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                HStack {
                    Button("Reveal history.json") {
                        store.revealHistoryFile()
                    }
                    Button("Export History JSON…") {
                        store.exportHistoryJSON()
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func addIgnored() {
        let trimmed = newIgnoredVolume.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        store.addIgnoredVolume(trimmed)
        newIgnoredVolume = ""
    }
}
