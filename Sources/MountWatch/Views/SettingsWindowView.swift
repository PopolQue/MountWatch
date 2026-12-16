import AppKit
import MountWatchCore
import SwiftUI

private enum SettingsPane: String, CaseIterable, Identifiable {
    case general
    case monitoring
    case notifications
    case drives

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general:
            return "General"
        case .monitoring:
            return "Monitoring"
        case .notifications:
            return "Notifications"
        case .drives:
            return "Drives & Tools"
        }
    }

    var systemImage: String {
        switch self {
        case .general:
            return "gearshape"
        case .monitoring:
            return "waveform.path.ecg"
        case .notifications:
            return "bell.badge"
        case .drives:
            return "externaldrive.badge.gearshape"
        }
    }
}

struct SettingsWindowView: View {
    @Bindable var store: MountWatchStore
    @State private var selectedPane: SettingsPane = .general
    @State private var newIgnoredVolume = ""
    @State private var showResetConfirmation = false
    @State private var expandedRepairHistoryKeys: Set<String> = []

    var body: some View {
        HStack(spacing: 0) {
            sidebarView
                .frame(width: 168)
                .frame(maxHeight: .infinity)
                .background(Color(nsColor: .windowBackgroundColor).opacity(0.65))

            Divider()

            detailPane
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 660, height: 500)
        .onAppear {
            store.refreshNotificationPermissionStatus()
            store.refreshLoginItemStatus()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            store.refreshNotificationPermissionStatus()
            store.refreshLoginItemStatus()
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

    private var sidebarView: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 9) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 28, height: 28)

                VStack(alignment: .leading, spacing: 1) {
                    Text("MountWatch")
                        .font(.callout.weight(.semibold))
                    Text("v\(appVersion)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 14)
            .padding(.bottom, 8)

            ForEach(SettingsPane.allCases) { pane in
                let isSelected = selectedPane == pane
                Button {
                    selectedPane = pane
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: pane.systemImage)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(isSelected ? Color.white : Color.accentColor)
                            .frame(width: 18)

                        Text(pane.title)
                            .font(.callout.weight(isSelected ? .medium : .regular))
                            .foregroundStyle(isSelected ? Color.white : Color.primary)

                        Spacer()

                        if pane == .notifications && store.notificationPermissionStatus == .denied {
                            Circle()
                                .fill(isSelected ? Color.white : Color.orange)
                                .frame(width: 6, height: 6)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(isSelected ? Color.accentColor : Color.clear)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 8)
            }

            Spacer()
        }
    }

    @ViewBuilder
    private var detailPane: some View {
        switch selectedPane {
        case .general:
            generalTab
        case .monitoring:
            monitoringTab
        case .notifications:
            notificationsTab
        case .drives:
            drivesAndToolsTab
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

                Toggle("Show MountWatch icon in Dock", isOn: $store.settings.showInDock)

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
                Picker("On Mac Sleep", selection: $store.settings.sleepGuardMode) {
                    ForEach(SleepGuardMode.allCases) { mode in
                        Text(mode.displayLabel).tag(mode)
                    }
                }

                Toggle("Auto-remount still-connected drives on wake", isOn: $store.settings.sleepGuardAutoRemountOnWake)
                    .disabled(store.settings.sleepGuardMode == .off)
            } header: {
                Text("Sleep-Guard")
            } footer: {
                Text("Cleanly unmounts eligible external drives before macOS sleeps (skipping any active fsck repairs) so unplugging while asleep never causes improper-eject corruption.")
            }

            Section {
                Picker("Toggle MountWatch Popover", selection: $store.settings.togglePopoverHotkey) {
                    Text("Off").tag(GlobalHotkey?.none)
                    Text(GlobalHotkey.togglePopoverDefault.displayString).tag(GlobalHotkey?.some(.togglePopoverDefault))
                    Text(GlobalHotkey.togglePopoverAlt.displayString).tag(GlobalHotkey?.some(.togglePopoverAlt))
                }

                Picker("Eject All External Drives", selection: $store.settings.ejectAllHotkey) {
                    Text("Off").tag(GlobalHotkey?.none)
                    Text(GlobalHotkey.ejectAllDefault.displayString).tag(GlobalHotkey?.some(.ejectAllDefault))
                    Text(GlobalHotkey.ejectAllAlt.displayString).tag(GlobalHotkey?.some(.ejectAllAlt))
                }
            } header: {
                Text("Keyboard Shortcuts")
            } footer: {
                Text("Global shortcuts work from any app without requiring macOS Accessibility permissions.")
            }

            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        Image(nsImage: NSApp.applicationIconImage)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 36, height: 36)

                        VStack(alignment: .leading, spacing: 2) {
                            Text("MountWatch v\(appVersion) (\(appBuild))")
                                .font(.callout.weight(.medium))
                            Text("MIT License · Zero-sudo DiskArbitration + IOKit")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button {
                            store.checkForUpdates()
                        } label: {
                            if store.isCheckingForUpdates {
                                ProgressView().controlSize(.small)
                            } else {
                                Text("Check for Updates…")
                            }
                        }
                        .controlSize(.small)
                        .disabled(store.isCheckingForUpdates)

                        if let repoURL = URL(string: "https://github.com/PopolQue/MountWatch") {
                            Link("GitHub", destination: repoURL)
                                .controlSize(.small)
                        }
                        Button("Reset Defaults…", role: .destructive) {
                            showResetConfirmation = true
                        }
                        .controlSize(.small)
                    }

                    if let updateResult = store.updateCheckResult {
                        updateStatusBanner(for: updateResult)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var monitoringTab: some View {
        Form {
            Section {
                Picker("Active Check Poll Interval", selection: $store.settings.activePollIntervalSeconds) {
                    Text("0.5 seconds (Fast)").tag(0.5)
                    Text("1.0 second (Default)").tag(1.0)
                    Text("2.0 seconds").tag(2.0)
                    Text("3.0 seconds").tag(3.0)
                }

                Picker("Idle Poll Interval", selection: $store.settings.idlePollIntervalSeconds) {
                    Text("2 seconds").tag(2.0)
                    Text("3 seconds").tag(3.0)
                    Text("5 seconds (Default)").tag(5.0)
                    Text("10 seconds").tag(10.0)
                    Text("15 seconds").tag(15.0)
                }
            } header: {
                Text("Polling Intervals")
            } footer: {
                Text("DiskArbitration events wake MountWatch immediately when drives attach or mount, even with slower idle polling.")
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
            Section("macOS Permission") {
                notificationPermissionRow
            }

            Section {
                Toggle("Enable macOS notifications", isOn: $store.settings.notifications.enabled)
                Toggle("Play notification sound", isOn: $store.settings.notifications.playSound)
                    .disabled(!store.settings.notifications.enabled)
            }
            .disabled(store.notificationPermissionStatus == .denied)

            Section("Notify Me When") {
                Toggle("Background fsck check starts", isOn: $store.settings.notifications.onCheckStarted)
                Toggle("Volume mounts cleanly", isOn: $store.settings.notifications.onMountedCleanly)
                Toggle("Drive reports retries, errors, or stalls", isOn: $store.settings.notifications.onHealthWarning)
                Toggle("Mounted drive disconnects unexpectedly", isOn: $store.settings.notifications.onUnexpectedDisconnect)
                Toggle("Check finishes without mounting", isOn: $store.settings.notifications.onFailedToMount)
            }
            .disabled(!store.settings.notifications.enabled || store.notificationPermissionStatus == .denied)

            Section {
                HStack(spacing: 10) {
                    Button("Send Test Notification") {
                        store.sendTestNotification()
                    }
                    .disabled(!store.isNotificationsAvailable || store.notificationPermissionStatus == .denied)

                    if store.testNotificationSentFeedback {
                        Label("Sent", systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                    }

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

    @ViewBuilder
    private var notificationPermissionRow: some View {
        switch store.notificationPermissionStatus {
        case .authorized, .provisional:
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text("Notifications Allowed")
                    .font(.callout.weight(.medium))
                Spacer()
                Button("System Settings…") {
                    store.openSystemNotificationSettings()
                }
                .controlSize(.small)
            }

        case .notDetermined, .unknown:
            HStack(spacing: 10) {
                Image(systemName: "bell.badge")
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Permission Required")
                        .font(.callout.weight(.medium))
                    Text("Allow MountWatch to alert you when background fsck checks run.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Allow Notifications") {
                    store.requestNotificationPermission()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }

        case .denied:
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Notifications Disabled in macOS")
                        .font(.callout.weight(.medium))
                    Text("Turn on Allow Notifications for MountWatch in System Settings.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Open Notification Settings…") {
                    store.openSystemNotificationSettings()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }

        case .unavailable:
            Label("Run MountWatch.app to enable macOS notifications.", systemImage: "info.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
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
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            Text("Connected:")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            ForEach(quickIgnoreCandidates.prefix(4)) { volume in
                                Button("+ Ignore \(volume.displayName)") {
                                    store.addIgnoredVolume(volume.displayName)
                                }
                                .controlSize(.small)
                                .lineLimit(1)
                            }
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

            Section("Drive Reliability & Baselines") {
                let allKeys = Array(Set(store.volumeBaselines.keys).union(store.driveLedgers.keys)).sorted { lhs, rhs in
                    let leftName = store.driveLedgers[lhs]?.volumeName ?? store.volumeBaselines[lhs]?.volumeName ?? lhs
                    let rightName = store.driveLedgers[rhs]?.volumeName ?? store.volumeBaselines[rhs]?.volumeName ?? rhs
                    return leftName.localizedCaseInsensitiveCompare(rightName) == .orderedAscending
                }

                if allKeys.isEmpty {
                    Text("No drive reliability data or learned baselines yet. MountWatch records behavioral metrics automatically as external drives connect and mount.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(allKeys, id: \.self) { key in
                        let ledger = store.driveLedgers[key]
                        let baseline = store.volumeBaselines[key]
                        let name = ledger?.volumeName ?? baseline?.volumeName ?? key

                        VStack(alignment: .leading, spacing: 6) {
                            HStack(alignment: .center, spacing: 8) {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(name)
                                            .font(.callout.weight(.medium))
                                        if let ledger, ledger.tier != .ok {
                                            let color: Color = ledger.tier == .atRisk ? .red : .orange
                                            Text(ledger.tier.label)
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(color)
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 1)
                                                .background(Capsule().fill(color.opacity(0.14)))
                                        }
                                    }

                                    if let ledger {
                                        Text(ledger.summaryLine)
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                    if let baseline {
                                        Text("ETA baseline: \(MountWatchFormatters.formatBytes(baseline.lastBytesScanned)) · \(baseline.checkCount) \(baseline.checkCount == 1 ? "check" : "checks")")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                                Spacer()
                                Button("Reset") {
                                    store.removeBaseline(forVolumeKey: key)
                                    store.removeDriveLedger(forVolumeKey: key)
                                    expandedRepairHistoryKeys.remove(key)
                                }
                                .buttonStyle(.borderless)
                            }

                            if let ledger, !ledger.repairHistory.isEmpty {
                                DisclosureGroup(
                                    isExpanded: Binding(
                                        get: { expandedRepairHistoryKeys.contains(key) },
                                        set: { isExpanded in
                                            if isExpanded {
                                                expandedRepairHistoryKeys.insert(key)
                                            } else {
                                                expandedRepairHistoryKeys.remove(key)
                                            }
                                        }
                                    )
                                ) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        ForEach(ledger.repairHistory.reversed()) { sample in
                                            HStack(spacing: 8) {
                                                Text(sample.completedAt.formatted(date: .abbreviated, time: .shortened))
                                                    .foregroundStyle(.secondary)
                                                Text(MountWatchFormatters.formatElapsed(sample.durationSeconds))
                                                    .fontWeight(.medium)
                                                if sample.bytesScanned > 0 {
                                                    let speed = sample.averageBytesPerSecond > 0
                                                        ? " (\(MountWatchFormatters.formatSpeed(sample.averageBytesPerSecond)))"
                                                        : ""
                                                    Text("\(MountWatchFormatters.formatBytes(sample.bytesScanned))\(speed)")
                                                        .foregroundStyle(.secondary)
                                                }
                                                if sample.totalErrors > 0 {
                                                    Text("\(sample.totalErrors) err")
                                                        .foregroundStyle(.red)
                                                }
                                                Spacer()
                                                Text(repairOutcomeLabel(sample.outcome))
                                                    .foregroundStyle(.tertiary)
                                            }
                                            .font(.caption2.monospacedDigit())
                                        }
                                    }
                                    .padding(.top, 4)
                                } label: {
                                    Text("Repair History (\(ledger.repairHistory.count))")
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }

                    HStack {
                        Spacer()
                        Button("Clear All Drive History", role: .destructive) {
                            store.clearAllBaselines()
                        }
                    }
                }
            }

            if store.settings.sleepGuardMode != .off {
                let connectedPartitions = store.externalVolumes.filter { !$0.isWholeDisk && !$0.isNonMountableContainerOrScheme && !$0.isVirtualDiskImage }
                if !connectedPartitions.isEmpty {
                    Section("Sleep-Guard Drives") {
                        ForEach(connectedPartitions) { volume in
                            let key = store.driveAliasKey(for: volume)
                            Toggle(
                                isOn: Binding(
                                    get: { store.isSleepGuardEnabled(forVolumeKey: key) },
                                    set: { _ in store.toggleSleepGuard(forVolumeKey: key) }
                                )
                            ) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(store.displayName(for: volume))
                                        .font(.callout.weight(.medium))
                                    Text("/dev/\(volume.bsdName) · \((volume.filesystemKind ?? "disk").uppercased())")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }

            Section {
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
                    Button(store.copiedFeedbackID == "full-diagnostic-report" ? "Copied Report" : "Copy Full Diagnostic Report") {
                        store.copyFullDiagnosticReport()
                    }
                    .help("Copies a Markdown summary for bug reports (includes volume names, hardware models, and recent disk logs)")
                }
            } header: {
                Text("S.M.A.R.T. & History Data")
            } footer: {
                Text("Inline SMART appears on native Thunderbolt, USB4, NVMe, PCIe, and SATA transports. USB enclosures can still be probed via right-click.")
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

    @ViewBuilder
    private func updateStatusBanner(for result: UpdateCheckResult) -> some View {
        switch result {
        case .upToDate(let current):
            Label("MountWatch v\(current) is up to date.", systemImage: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.green)

        case .updateAvailable(let latest, let releaseURL, _):
            HStack(spacing: 8) {
                Label("MountWatch v\(latest) is available", systemImage: "arrow.down.circle.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.accentColor)
                Spacer()
                Link("Open Release", destination: releaseURL)
                    .controlSize(.small)
                let brewID = "update-brew-upgrade"
                Button(store.copiedFeedbackID == brewID ? "Copied" : "Copy brew upgrade") {
                    store.copyToClipboard("brew upgrade --cask mountwatch", feedbackID: brewID)
                }
                .controlSize(.small)
            }

        case .failed(let message):
            Label("Update check failed: \(message)", systemImage: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(.orange)
        }
    }

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? MountWatchVersion.fallback
    }

    private var appBuild: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
    }

    private func addIgnored() {
        let trimmed = newIgnoredVolume.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        store.addIgnoredVolume(trimmed)
        newIgnoredVolume = ""
    }

    private func repairOutcomeLabel(_ outcome: CheckOutcome) -> String {
        switch outcome {
        case .mounted:
            return "Mounted"
        case .failedToMount:
            return "Mount Failed"
        case .interrupted:
            return "Interrupted"
        case .unexpectedDisconnect:
            return "Disconnected"
        }
    }
}
