import AppKit
import MountWatchCore
import SwiftUI

private enum SettingsPane: String, CaseIterable, Identifiable {
    case general
    case monitoring
    case sleepGuard
    case driveHealth
    case smartHealth
    case notifications
    case drivesData

    var id: Self { self }

    var title: String {
        switch self {
        case .general:
            return L10n.tr("settings.pane.general", default: "General")
        case .monitoring:
            return L10n.tr("settings.pane.monitoring", default: "Monitoring")
        case .sleepGuard:
            return L10n.tr("settings.pane.sleep_guard", default: "Sleep-Guard")
        case .driveHealth:
            return L10n.tr("settings.pane.drive_health", default: "Drive Health")
        case .smartHealth:
            return L10n.tr("settings.pane.smart_health", default: "S.M.A.R.T. & Health")
        case .notifications:
            return L10n.tr("settings.pane.notifications", default: "Notifications")
        case .drivesData:
            return L10n.tr("settings.pane.drives_data", default: "Drives & Data")
        }
    }

    var subtitle: String {
        switch self {
        case .general:
            return "Startup behavior, menu bar readout, global shortcuts, and updates."
        case .monitoring:
            return "Polling cadence, stall thresholds, mount grace period, and log window."
        case .sleepGuard:
            return "Automatically unmount drives before Mac sleep and remount on wake."
        case .driveHealth:
            return "One verdict per drive, history, file checks, and drive tests."
        case .smartHealth:
            return "Native IOKit NVMe & ATA diagnostics, temperature alerts, and drive ledger."
        case .notifications:
            return "macOS alert permissions, sound, and event triggers."
        case .drivesData:
            return "Custom hub & drive nicknames, filters, and diagnostic exports."
        }
    }

    var systemImage: String {
        switch self {
        case .general:
            return "gearshape.fill"
        case .monitoring:
            return "waveform.path.ecg"
        case .sleepGuard:
            return "moon.zzz.fill"
        case .driveHealth:
            return "stethoscope"
        case .smartHealth:
            return "heart.text.square.fill"
        case .notifications:
            return "bell.badge.fill"
        case .drivesData:
            return "externaldrive.fill"
        }
    }

    var tintColor: Color {
        switch self {
        case .general:
            return Color(nsColor: .systemGray)
        case .monitoring:
            return .blue
        case .sleepGuard:
            return .indigo
        case .driveHealth:
            return .green
        case .smartHealth:
            return .teal
        case .notifications:
            return .red
        case .drivesData:
            return .orange
        }
    }
}

private struct SettingsSearchItem: Identifiable {
    let id: String
    let title: String
    let keywords: String
    let pane: SettingsPane

    var subtitle: String { pane.title }

    static let catalog: [SettingsSearchItem] = [
        SettingsSearchItem(id: "login", title: "Launch at Login", keywords: "startup autostart boot login", pane: .general),
        SettingsSearchItem(id: "dock", title: "Dock Icon", keywords: "dock icon visibility", pane: .general),
        SettingsSearchItem(id: "menubar", title: "Menu Bar Readout", keywords: "speed eta elapsed icon only", pane: .general),
        SettingsSearchItem(id: "hotkeys", title: "Keyboard Shortcuts", keywords: "hotkey shortcut popover eject all", pane: .general),
        SettingsSearchItem(id: "updates", title: "Check for Updates", keywords: "version release brew about automatic", pane: .general),
        SettingsSearchItem(id: "polling", title: "Polling Intervals", keywords: "active idle interval seconds", pane: .monitoring),
        SettingsSearchItem(id: "stall", title: "Stall & Completion Grace", keywords: "stall timeout grace period", pane: .monitoring),
        SettingsSearchItem(id: "logs", title: "System Log Lookback", keywords: "log diskarbitrationd minutes", pane: .monitoring),
        SettingsSearchItem(id: "sleepguard", title: "Sleep-Guard Mode & Wake Remount", keywords: "sleep wake unmount remount battery lid", pane: .sleepGuard),
        SettingsSearchItem(id: "verdict", title: "Drive Verdicts & Forecasts", keywords: "health latency response time wear history chart replace", pane: .driveHealth),
        SettingsSearchItem(id: "filecheck", title: "File Checks", keywords: "integrity checksum corruption bit rot verify schedule", pane: .driveHealth),
        SettingsSearchItem(id: "drivetest", title: "Drive Test", keywords: "speed benchmark fake capacity counterfeit", pane: .driveHealth),
        SettingsSearchItem(id: "remotealerts", title: "Remote Alerts", keywords: "webhook ntfy slack discord phone push", pane: .notifications),
        SettingsSearchItem(id: "smartpoll", title: "Background S.M.A.R.T. Monitoring", keywords: "smart nvme ata temperature wear tbw iokit", pane: .smartHealth),
        SettingsSearchItem(id: "smartctl", title: "Optional smartctl Path", keywords: "smartmontools usb bridge path", pane: .smartHealth),
        SettingsSearchItem(id: "internalssd", title: "Internal Mac SSD", keywords: "disk0 internal apple ssd wear background", pane: .smartHealth),
        SettingsSearchItem(id: "ledger", title: "Drive Reliability & Repair History", keywords: "ledger fsck repair trend baseline smart history", pane: .smartHealth),
        SettingsSearchItem(id: "notifperm", title: "Notification Permissions & Alerts", keywords: "permission alert sound temperature overheating", pane: .notifications),
        SettingsSearchItem(id: "aliases", title: "Custom Hub & Drive Names", keywords: "rename nickname alias hub", pane: .drivesData),
        SettingsSearchItem(id: "filters", title: "Volume Filters & .dmg", keywords: "ignore dmg virtual disk filter", pane: .drivesData),
        SettingsSearchItem(id: "cli", title: "Command-Line Tool (mountwatch)", keywords: "cli path terminal symlink install", pane: .drivesData),
        SettingsSearchItem(id: "export", title: "History & Diagnostic Report", keywords: "history json export diagnostic markdown check log", pane: .drivesData),
    ]
}

private struct SettingsIconBadge: View {
    let systemImage: String
    let color: Color
    let size: CGFloat

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [color.opacity(0.92), color],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            Image(systemName: systemImage)
                .font(.system(size: size * 0.54, weight: .semibold))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .shadow(color: color.opacity(0.22), radius: 1, y: 0.5)
    }
}

struct SettingsWindowView: View {
    @Bindable var store: MountWatchStore
    @State private var selectedPane: SettingsPane? = .general
    @State private var searchQuery = ""
    @State private var newIgnoredVolume = ""
    @State private var showResetConfirmation = false
    @State private var expandedRepairHistoryKeys: Set<String> = []
    @State private var expandedSmartHistoryKeys: Set<String> = []
    @State private var historySearchQuery = ""

    private var activePane: SettingsPane {
        selectedPane ?? .general
    }

    private var searchResults: [SettingsSearchItem] {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let query = trimmed.lowercased()
        return SettingsSearchItem.catalog.filter { item in
            item.title.lowercased().contains(query)
                || item.subtitle.lowercased().contains(query)
                || item.keywords.lowercased().contains(query)
        }
    }

    var body: some View {
        NavigationSplitView {
            sidebarContent
                .navigationSplitViewColumnWidth(min: 205, ideal: 215, max: 235)
                .toolbar(removing: .sidebarToggle)
        } detail: {
            detailPane
                .navigationTitle(activePane.title)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 680, minHeight: 480)
        .onAppear {
            store.refreshNotificationPermissionStatus()
            store.refreshLoginItemStatus()
            applyRequestedPaneIfNeeded()
        }
        .onChange(of: store.requestedSettingsPane) { _, _ in
            applyRequestedPaneIfNeeded()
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

    private var sidebarContent: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 30, height: 30)

                VStack(alignment: .leading, spacing: 1) {
                    Text("MountWatch")
                        .font(.callout.weight(.semibold))
                    Text("v\(appVersion)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)
            .padding(.bottom, 10)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("Search", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(.callout)
                if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(.quaternary.opacity(0.6))
            )
            .padding(.horizontal, 12)
            .padding(.bottom, 8)

            if !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                List {
                    if searchResults.isEmpty {
                        Text("No matching settings")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(searchResults) { item in
                            Button {
                                selectedPane = item.pane
                                searchQuery = ""
                            } label: {
                                HStack(spacing: 8) {
                                    SettingsIconBadge(
                                        systemImage: item.pane.systemImage,
                                        color: item.pane.tintColor,
                                        size: 20
                                    )
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(item.title)
                                            .font(.callout)
                                            .foregroundStyle(.primary)
                                        Text(item.subtitle)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .listStyle(.sidebar)
            } else {
                List(SettingsPane.allCases, selection: $selectedPane) { pane in
                    HStack(spacing: 9) {
                        SettingsIconBadge(
                            systemImage: pane.systemImage,
                            color: pane.tintColor,
                            size: 20
                        )
                        Text(pane.title)
                            .font(.callout)
                        Spacer()
                        if pane == .notifications && store.notificationPermissionStatus == .denied {
                            Circle()
                                .fill(Color.orange)
                                .frame(width: 6, height: 6)
                        }
                    }
                    .tag(pane)
                }
                .listStyle(.sidebar)
            }
        }
    }

    @ViewBuilder
    private var detailPane: some View {
        switch activePane {
        case .general:
            generalTab
        case .monitoring:
            monitoringTab
        case .sleepGuard:
            sleepGuardTab
        case .driveHealth:
            DriveHealthSettingsView(store: store) { paneHeader(for: .driveHealth) }
        case .smartHealth:
            smartHealthTab
        case .notifications:
            notificationsTab
        case .drivesData:
            drivesDataTab
        }
    }

    private func paneHeader(for pane: SettingsPane) -> some View {
        Section {
            HStack(spacing: 12) {
                SettingsIconBadge(
                    systemImage: pane.systemImage,
                    color: pane.tintColor,
                    size: 34
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(pane.title)
                        .font(.headline)
                    Text(pane.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.vertical, 2)
        }
    }

    private var generalTab: some View {
        Form {
            paneHeader(for: .general)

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
                HotkeyRecorderView(
                    title: "Toggle MountWatch Popover",
                    hotkey: $store.settings.togglePopoverHotkey,
                    presets: [.togglePopoverDefault, .togglePopoverAlt],
                    errorMessage: store.toggleHotkeyError
                )

                HotkeyRecorderView(
                    title: "Eject All External Drives",
                    hotkey: $store.settings.ejectAllHotkey,
                    presets: [.ejectAllDefault, .ejectAllAlt],
                    errorMessage: store.ejectAllHotkeyError
                )
            } header: {
                Text("Keyboard Shortcuts")
            } footer: {
                Text("Global shortcuts work from any app without requiring macOS Accessibility permissions.")
            }

            Section {
                Toggle("Automatically check for updates (GitHub Releases)", isOn: $store.settings.checkForUpdatesAutomatically)
            } header: {
                Text("Updates")
            } footer: {
                Text("Off by default. When enabled, MountWatch checks GitHub Releases at most once every 24 hours without sending telemetry.")
            }

            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        Image(nsImage: NSApp.applicationIconImage)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 34, height: 34)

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
            paneHeader(for: .monitoring)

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

    private var sleepGuardTab: some View {
        Form {
            paneHeader(for: .sleepGuard)

            Section {
                Picker("On Mac Sleep", selection: $store.settings.sleepGuardMode) {
                    ForEach(SleepGuardMode.allCases) { mode in
                        Text(mode.displayLabel).tag(mode)
                    }
                }

                Toggle("Auto-remount still-connected drives on wake", isOn: $store.settings.sleepGuardAutoRemountOnWake)
                    .disabled(store.settings.sleepGuardMode == .off)
            } header: {
                Text("Sleep & Wake Behavior")
            } footer: {
                Text("Cleanly unmounts eligible external drives before macOS sleeps (skipping any active fsck repairs) so unplugging while asleep never causes improper-eject corruption.")
            }

            if store.settings.sleepGuardMode != .off {
                let connectedPartitions = store.externalVolumes.filter {
                    !$0.isWholeDisk && !$0.isNonMountableContainerOrScheme && !$0.isVirtualDiskImage
                }
                Section("Connected External Drives") {
                    if connectedPartitions.isEmpty {
                        Text("Connect an external drive to configure per-drive Sleep-Guard overrides.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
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
        }
        .formStyle(.grouped)
    }

    private var smartHealthTab: some View {
        Form {
            paneHeader(for: .smartHealth)

            Section {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundStyle(.green)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Built-in IOKit NVMe & ATA S.M.A.R.T.")
                            .font(.callout.weight(.medium))
                        Text("Ready out of the box on Thunderbolt, USB4, PCIe, and SATA (no sudo or dependencies).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Toggle("Monitor native S.M.A.R.T. drives in background", isOn: $store.settings.enableBackgroundSmartMonitoring)
                Toggle("Include internal Mac SSD in background checks", isOn: $store.settings.monitorInternalSystemSSDInBackground)
                    .disabled(!store.settings.enableBackgroundSmartMonitoring)

                Picker("Background Check Interval", selection: $store.settings.smartPollIntervalMinutes) {
                    Text("15 minutes").tag(15)
                    Text("30 minutes (Default)").tag(30)
                    Text("60 minutes").tag(60)
                    Text("120 minutes").tag(120)
                }
                .disabled(!store.settings.enableBackgroundSmartMonitoring)

                Stepper(
                    value: $store.settings.smartTempWarningCelsiusNVMe,
                    in: 50...95,
                    step: 5
                ) {
                    HStack {
                        Text("NVMe / SSD Temperature Warning")
                        Spacer()
                        Text("\(store.settings.smartTempWarningCelsiusNVMe)°C")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }

                Stepper(
                    value: $store.settings.smartTempWarningCelsiusHDD,
                    in: 40...75,
                    step: 5
                ) {
                    HStack {
                        Text("HDD Temperature Warning")
                        Spacer()
                        Text("\(store.settings.smartTempWarningCelsiusHDD)°C")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Native S.M.A.R.T. Monitoring")
            } footer: {
                Text("Background polling skips drives with active fsck checks and never wakes unsupported USB bridges.")
            }

            Section {
                let internalDisk = IOKitSmartReader.detectInternalSystemDiskBSDName() ?? "disk0"
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Internal Mac SSD (/dev/\(internalDisk))")
                            .font(.callout.weight(.medium))
                        Text("Read-only NVMe wear, TBW, unsafe shutdowns, and temperature check.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        store.inspectInternalSystemSSD()
                    } label: {
                        if store.isLoadingInternalSmart {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("Inspect Internal SSD")
                        }
                    }
                    .disabled(store.isLoadingInternalSmart)
                }

                if let internalResult = store.internalSystemSmartResult {
                    SmartResultBannerView(
                        store: store,
                        wholeDiskBSDName: internalDisk,
                        result: internalResult,
                        onRefresh: { store.inspectInternalSystemSSD() },
                        onDismiss: { store.internalSystemSmartResult = nil }
                    )
                }
            } header: {
                Text("System SSD (Read-Only)")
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
                    Label("Detected smartctl: \(resolved)", systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                } else {
                    HStack {
                        Label("smartctl not installed (optional for USB bridges)", systemImage: "info.circle")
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
            } header: {
                Text("Optional USB-Bridge Fallback (smartmontools)")
            } footer: {
                Text("macOS blocks SAT pass-through on most standard USB enclosures; installing smartctl adds probing for JMicron, Realtek, and ASMedia bridges.")
            }

            driveReliabilityLedgerSection
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private var driveReliabilityLedgerSection: some View {
        Section("Drive Reliability & Repair History") {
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
                            Button(L10n.tr("action.reset", default: "Reset")) {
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
                                                let usedNote = sample.volumeUsedBytes.flatMap { $0 > 0 ? " · \(MountWatchFormatters.formatBytes($0)) used" : nil } ?? ""
                                                Text("\(MountWatchFormatters.formatBytes(sample.bytesScanned))\(speed)\(usedNote)")
                                                    .foregroundStyle(.secondary)
                                            } else if let used = sample.volumeUsedBytes, used > 0 {
                                                Text("\(MountWatchFormatters.formatBytes(used)) used")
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

                        if let ledger, !ledger.smartSnapshots.isEmpty {
                            DisclosureGroup(
                                isExpanded: Binding(
                                    get: { expandedSmartHistoryKeys.contains(key) },
                                    set: { isExpanded in
                                        if isExpanded {
                                            expandedSmartHistoryKeys.insert(key)
                                        } else {
                                            expandedSmartHistoryKeys.remove(key)
                                        }
                                    }
                                )
                            ) {
                                VStack(alignment: .leading, spacing: 4) {
                                    ForEach(ledger.smartSnapshots.reversed()) { snap in
                                        HStack(spacing: 8) {
                                            Text(snap.recordedAt.formatted(date: .abbreviated, time: .shortened))
                                                .foregroundStyle(.secondary)
                                            if let temp = snap.temperatureCelsius {
                                                Text("\(temp)°C")
                                                    .fontWeight(.medium)
                                                    .foregroundStyle(temp >= 70 ? .red : (temp >= 55 ? .orange : .primary))
                                            }
                                            if let wear = snap.percentageUsed {
                                                Text("\(max(0, 100 - wear))% life")
                                                    .foregroundStyle(.secondary)
                                            }
                                            if snap.mediaOrSectorErrors > 0 {
                                                Text("\(snap.mediaOrSectorErrors) err")
                                                    .foregroundStyle(.red)
                                            }
                                            if let crc = snap.crcErrors, crc > 0 {
                                                Text("\(crc) CRC")
                                                    .foregroundStyle(.orange)
                                            }
                                            Spacer()
                                            if let passed = snap.passed {
                                                Text(passed ? "PASSED" : "FAILED")
                                                    .foregroundStyle(passed ? Color.green : Color.red)
                                            }
                                        }
                                        .font(.caption2.monospacedDigit())
                                    }
                                }
                                .padding(.top, 4)
                            } label: {
                                Text("S.M.A.R.T. History (\(ledger.smartSnapshots.count))")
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
    }

    private var notificationsTab: some View {
        Form {
            paneHeader(for: .notifications)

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
                Toggle("S.M.A.R.T. health, wear, or temperature alert", isOn: $store.settings.notifications.onSmartAlert)
                Toggle("Drive slows down, wears out, or damages files", isOn: $store.settings.notifications.onHealthFinding)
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

            RemoteAlertsSection(store: store)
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
                    Text("Allow MountWatch to alert you when background fsck checks or S.M.A.R.T. warnings occur.")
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

    private var drivesDataTab: some View {
        Form {
            paneHeader(for: .drivesData)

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

            Section("Command-Line Tool (mountwatch)") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        if let path = store.installedCLIPath {
                            Label("Installed at \(path)", systemImage: "checkmark.circle.fill")
                                .font(.callout)
                                .foregroundStyle(.green)
                        } else {
                            Text("Not installed on PATH")
                                .font(.callout.weight(.medium))
                            Text("Install symlink to /usr/local/bin/mountwatch for terminal scripting.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button(store.installedCLIPath == nil ? "Install to /usr/local/bin" : "Reinstall Symlink") {
                        store.installCLIToPath()
                    }
                }
                if let feedback = store.cliInstallFeedback {
                    Text(feedback)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Check History (\(store.recentHistory.count))") {
                if store.recentHistory.isEmpty {
                    Text("No completed filesystem checks recorded yet.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    TextField("Filter by volume name, filesystem, or device…", text: $historySearchQuery)
                        .textFieldStyle(.roundedBorder)

                    let query = historySearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    let filtered = store.recentHistory.filter { record in
                        guard !query.isEmpty else { return true }
                        return record.volumeName.lowercased().contains(query)
                            || record.filesystem.lowercased().contains(query)
                            || record.bsdName.lowercased().contains(query)
                    }

                    ForEach(filtered.prefix(50)) { record in
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(record.volumeName)
                                        .font(.callout.weight(.medium))
                                    Text("(\(record.filesystem) · /dev/\(record.bsdName))")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                Text("\(repairOutcomeLabel(record.outcome)) · \(MountWatchFormatters.formatElapsed(record.durationSeconds)) · \(MountWatchFormatters.formatBytes(record.totalBytesRead)) read · R:\(record.readErrors)/W:\(record.writeErrors) err")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(record.finishedAt.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                            if case .mounted(let url) = record.outcome {
                                Button(L10n.tr("action.open", default: "Open")) {
                                    store.openInFinder(url)
                                }
                                .controlSize(.small)
                            }
                        }
                    }

                    HStack {
                        Spacer()
                        Button("Clear History", role: .destructive) {
                            store.clearHistory()
                        }
                    }
                }
            }

            Section("History & Diagnostics") {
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
                    .help("Copies a Markdown summary for bug reports (includes volume names, hardware models, S.M.A.R.T. metrics, and recent disk logs)")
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
                        Button(L10n.tr("action.reset", default: "Reset")) {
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
                        Button(L10n.tr("action.reset", default: "Reset")) {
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
                    Button(L10n.tr("action.reset", default: "Reset")) {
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
                    Button(L10n.tr("action.reset", default: "Reset")) {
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

        case .updateAvailable(let latest, let releaseURL, _, let assetDownloadURL):
            HStack(spacing: 8) {
                Label("MountWatch v\(latest) is available", systemImage: "arrow.down.circle.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.accentColor)
                Spacer()
                if let assetDownloadURL {
                    Link("Download", destination: assetDownloadURL)
                        .controlSize(.small)
                }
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

    private func applyRequestedPaneIfNeeded() {
        guard let raw = store.requestedSettingsPane?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !raw.isEmpty else {
            return
        }
        switch raw {
        case "general":
            selectedPane = .general
        case "monitoring":
            selectedPane = .monitoring
        case "sleepguard", "sleep-guard":
            selectedPane = .sleepGuard
        case "drivehealth", "health":
            selectedPane = .driveHealth
        case "smarthealth", "smart":
            selectedPane = .smartHealth
        case "notifications":
            selectedPane = .notifications
        case "drivesdata", "drives":
            selectedPane = .drivesData
        default:
            break
        }
        store.requestedSettingsPane = nil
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
