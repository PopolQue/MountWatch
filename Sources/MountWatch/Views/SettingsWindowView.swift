import MountWatchCore
import SwiftUI

struct SettingsWindowView: View {
    @Bindable var store: MountWatchStore
    @State private var newIgnoredVolume = ""
    @State private var showResetConfirmation = false
    @State private var showDemoMode = false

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
        .frame(width: 560, height: 480)
        .onAppear {
            if store.revealDemoSectionInSettings || store.isSimulationActive {
                showDemoMode = true
                store.revealDemoSectionInSettings = false
            }
        }
        .onChange(of: store.revealDemoSectionInSettings) { _, shouldReveal in
            if shouldReveal {
                showDemoMode = true
                store.revealDemoSectionInSettings = false
            }
        }
        .alert("Reset All Settings?", isPresented: $showResetConfirmation) {
            Button("Reset to Defaults", role: .destructive) {
                store.resetSettingsToDefaults()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This restores all MountWatch preferences to their default values. Your check history and learned drive baselines will be kept.")
        }
    }

    private var generalTab: some View {
        Form {
            Section {
                Toggle(
                    "Launch MountWatch at Login",
                    isOn: Binding(
                        get: { store.launchAtLogin },
                        set: { store.toggleLaunchAtLogin($0) }
                    )
                )

                Picker("Menu Bar Readout", selection: $store.settings.menuBarReadoutMode) {
                    ForEach(MenuBarReadoutMode.allCases) { mode in
                        Text(mode.displayLabel).tag(mode)
                    }
                }
            } header: {
                Text("Startup & Menu Bar")
            } footer: {
                if let note = store.loginItemNote {
                    Text(note)
                }
            }

            Section("Behavior") {
                Toggle("Prevent idle sleep during active checks", isOn: $store.settings.preventSleepWhileChecking)
                Toggle("Auto-open Finder when a checked volume mounts", isOn: $store.settings.autoOpenFinderOnMount)
                Toggle("Show \"eject safely\" badge on exFAT / FAT32 volumes", isOn: $store.settings.showNonJournaledReminder)
            }

            Section {
                DisclosureGroup("Developer & Demo Mode", isExpanded: $showDemoMode) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            ForEach(SimulationScenario.allCases) { scenario in
                                Button(shortDemoLabel(for: scenario)) {
                                    store.startSimulation(scenario)
                                }
                            }
                            Spacer()
                            if store.isSimulationActive {
                                Button("Stop Demo") {
                                    store.stopSimulation()
                                }
                            }
                        }

                        Text("Preview active check cards, health warnings, and notifications without a dirty drive.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, 4)
                }
            }

            Section {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("MountWatch v\(appVersion)")
                            .font(.callout.weight(.medium))
                        Text("MIT License · Zero-sudo DiskArbitration + IOKit")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let repoURL = URL(string: "https://github.com/PopolQue/MountWatch") {
                        Link("GitHub", destination: repoURL)
                    }
                    Button("Reset Defaults…", role: .destructive) {
                        showResetConfirmation = true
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

            Section {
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
            } header: {
                Text("Stall Detection")
            } footer: {
                Text("Flags a check as stalled (or metadata-verifying if CPU is active) after this many seconds with zero disk I/O.")
            }

            Section {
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
            } header: {
                Text("Completion Detection")
            } footer: {
                Text("Waits this long after fsck exits before reporting that a volume finished without mounting.")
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
            customNamesSection

            Section {
                Toggle("Show mounted .dmg Disk Images", isOn: $store.settings.includeMountedDiskImages)

                HStack {
                    TextField("Ignore volume name, UUID, or BSD name", text: $newIgnoredVolume)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(addIgnored)
                    Button("Add", action: addIgnored)
                        .disabled(newIgnoredVolume.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                let quickIgnoreCandidates = store.mountedExternalVolumes.filter {
                    !store.settings.isVolumeIgnored($0)
                }
                if !quickIgnoreCandidates.isEmpty {
                    HStack(spacing: 6) {
                        Text("Connected:")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        ForEach(quickIgnoreCandidates.prefix(3)) { volume in
                            Button("+ Ignore \(volume.displayName)") {
                                store.addIgnoredVolume(volume.displayName)
                            }
                            .controlSize(.small)
                        }
                    }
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
            } header: {
                Text("Volume Filters")
            } footer: {
                Text("macOS hidden system mounts and CoreSimulator runtime images are always excluded.")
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
                HStack {
                    TextField("Custom smartctl path (blank = auto-detect)", text: $store.settings.customSmartCtlPath)
                        .textFieldStyle(.roundedBorder)
                    Button("Browse…") {
                        store.browseForSmartCtlPath()
                    }
                }

                if let resolved = store.resolvedSmartCtlPath() {
                    Label("Detected: \(resolved)", systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                } else {
                    HStack {
                        Label("smartctl not found", systemImage: "info.circle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        let brewID = "settings-brew-smart"
                        Button(store.copiedFeedbackID == brewID ? "Copied" : "Copy brew install smartmontools") {
                            store.copyToClipboard("brew install smartmontools", feedbackID: brewID)
                        }
                        .controlSize(.small)
                    }
                }

                Picker("History Retention", selection: $store.settings.historyRetentionLimit) {
                    Text("25 checks").tag(25)
                    Text("50 checks (Default)").tag(50)
                    Text("100 checks").tag(100)
                    Text("200 checks").tag(200)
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

    private var customNamesSection: some View {
        let connectedHubKeys = Set(store.hubReports.map(\.effectiveHardwareKey))
        let connectedVolumes = store.externalVolumes.filter { !$0.isWholeDisk && !$0.isNonMountableContainerOrScheme }
        let connectedDriveKeys = Set(connectedVolumes.map { store.driveAliasKey(for: $0) })

        let disconnectedHubAliases = store.settings.customHubNames
            .filter { !connectedHubKeys.contains($0.key) }
            .sorted { $0.value.localizedCaseInsensitiveCompare($1.value) == .orderedAscending }
        let disconnectedDriveAliases = store.settings.customDriveNames
            .filter { !connectedDriveKeys.contains($0.key) }
            .sorted { $0.value.localizedCaseInsensitiveCompare($1.value) == .orderedAscending }

        let hasAnyAliases = !store.settings.customHubNames.isEmpty || !store.settings.customDriveNames.isEmpty

        return Section {
            if store.hubReports.isEmpty && connectedVolumes.isEmpty && !hasAnyAliases {
                Text("Right-click any hub or drive in the popover to assign a local nickname, or connect a drive here.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            ForEach(store.hubReports) { report in
                let key = report.effectiveHardwareKey
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(report.displayName)
                            .font(.callout.weight(.medium))
                        Text(report.macPortLabel ?? "USB Hub")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    TextField(
                        "Custom hub name",
                        text: Binding(
                            get: { store.customAlias(for: report) ?? "" },
                            set: { store.setCustomHubName($0, forHardwareKey: key) }
                        )
                    )
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 190)

                    if store.customAlias(for: report) != nil {
                        Button("Reset") {
                            store.removeCustomHubName(forHardwareKey: key)
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }

            ForEach(connectedVolumes) { volume in
                let key = store.driveAliasKey(for: volume)
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(volume.displayName)
                            .font(.callout.weight(.medium))
                        Text("/dev/\(volume.bsdName) · \((volume.filesystemKind ?? "disk").uppercased())")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    TextField(
                        "Custom drive name",
                        text: Binding(
                            get: { store.customAlias(for: volume) ?? "" },
                            set: { store.setCustomDriveName($0, forVolumeKey: key) }
                        )
                    )
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 190)

                    if store.customAlias(for: volume) != nil {
                        Button("Reset") {
                            store.removeCustomDriveName(forVolumeKey: key)
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }

            ForEach(disconnectedHubAliases, id: \.key) { entry in
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(entry.value)
                            .font(.callout.weight(.medium))
                        Text("Saved Hub · \(entry.key)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Reset") {
                        store.removeCustomHubName(forHardwareKey: entry.key)
                    }
                    .buttonStyle(.borderless)
                }
            }

            ForEach(disconnectedDriveAliases, id: \.key) { entry in
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(entry.value)
                            .font(.callout.weight(.medium))
                        Text("Saved Drive · \(entry.key)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Reset") {
                        store.removeCustomDriveName(forVolumeKey: entry.key)
                    }
                    .buttonStyle(.borderless)
                }
            }

            if hasAnyAliases {
                HStack {
                    Spacer()
                    Button("Clear All Custom Names", role: .destructive) {
                        store.clearAllCustomNames()
                    }
                }
            }
        } header: {
            Text("Custom Names")
        } footer: {
            Text("Local display nicknames only — MountWatch never modifies disk labels or firmware.")
        }
    }

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.2.0"
    }

    private func shortDemoLabel(for scenario: SimulationScenario) -> String {
        switch scenario {
        case .healthyExFAT:
            return "Healthy"
        case .hardwareErrors:
            return "Read Errors"
        case .stalledIO:
            return "Stalled"
        }
    }

    private func addIgnored() {
        let trimmed = newIgnoredVolume.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        store.addIgnoredVolume(trimmed)
        newIgnoredVolume = ""
    }
}
