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
            return L10n.text("Startup behavior, menu bar readout, global shortcuts, and updates.")
        case .monitoring:
            return L10n.text("Polling cadence, stall thresholds, mount grace period, and log window.")
        case .sleepGuard:
            return L10n.text("Automatically unmount drives before Mac sleep and remount on wake.")
        case .driveHealth:
            return L10n.text("One verdict per drive, history, file checks, and drive tests.")
        case .smartHealth:
            return L10n.text("Native IOKit NVMe & ATA diagnostics, temperature alerts, and drive ledger.")
        case .notifications:
            return L10n.text("macOS alert permissions, sound, and event triggers.")
        case .drivesData:
            return L10n.text("Custom hub & drive nicknames, filters, and diagnostic exports.")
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
        SettingsSearchItem(id: "login", title: L10n.text("Launch at Login"), keywords: L10n.text("startup autostart boot login"), pane: .general),
        SettingsSearchItem(id: "language", title: L10n.text("Language"), keywords: L10n.text("english german deutsch sprache"), pane: .general),
        SettingsSearchItem(id: "dock", title: L10n.text("Dock Icon"), keywords: L10n.text("dock icon visibility"), pane: .general),
        SettingsSearchItem(id: "menubar", title: L10n.text("Menu Bar Readout"), keywords: L10n.text("speed eta elapsed icon only"), pane: .general),
        SettingsSearchItem(id: "hotkeys", title: L10n.text("Keyboard Shortcuts"), keywords: L10n.text("hotkey shortcut popover eject all"), pane: .general),
        SettingsSearchItem(id: "updates", title: L10n.text("Check for Updates"), keywords: L10n.text("version release brew about automatic"), pane: .general),
        SettingsSearchItem(id: "polling", title: L10n.text("Polling Intervals"), keywords: L10n.text("active idle interval seconds"), pane: .monitoring),
        SettingsSearchItem(id: "stall", title: L10n.text("Stall & Completion Grace"), keywords: L10n.text("stall timeout grace period"), pane: .monitoring),
        SettingsSearchItem(id: "logs", title: L10n.text("System Log Lookback"), keywords: L10n.text("log diskarbitrationd minutes"), pane: .monitoring),
        SettingsSearchItem(id: "sleepguard", title: L10n.text("Sleep-Guard Mode & Wake Remount"), keywords: L10n.text("sleep wake unmount remount battery lid"), pane: .sleepGuard),
        SettingsSearchItem(id: "verdict", title: L10n.text("Drive Verdicts & Forecasts"), keywords: L10n.text("health latency response time wear history chart replace"), pane: .driveHealth),
        SettingsSearchItem(id: "filecheck", title: L10n.text("File Checks"), keywords: L10n.text("integrity checksum corruption bit rot verify schedule"), pane: .driveHealth),
        SettingsSearchItem(id: "drivetest", title: L10n.text("Drive Test"), keywords: L10n.text("speed benchmark fake capacity counterfeit"), pane: .driveHealth),
        SettingsSearchItem(id: "remotealerts", title: L10n.text("Remote Alerts"), keywords: L10n.text("webhook ntfy slack discord phone push"), pane: .notifications),
        SettingsSearchItem(id: "smartpoll", title: L10n.text("Background S.M.A.R.T. Monitoring"), keywords: L10n.text("smart nvme ata temperature wear tbw iokit"), pane: .smartHealth),
        SettingsSearchItem(id: "smartctl", title: L10n.text("Optional smartctl Path"), keywords: L10n.text("smartmontools usb bridge path"), pane: .smartHealth),
        SettingsSearchItem(id: "internalssd", title: L10n.text("Internal Mac SSD"), keywords: L10n.text("disk0 internal apple ssd wear background"), pane: .smartHealth),
        SettingsSearchItem(id: "ledger", title: L10n.text("Drive Reliability & Repair History"), keywords: L10n.text("ledger fsck repair trend baseline smart history"), pane: .smartHealth),
        SettingsSearchItem(id: "notifperm", title: L10n.text("Notification Permissions & Alerts"), keywords: L10n.text("permission alert sound temperature overheating"), pane: .notifications),
        SettingsSearchItem(id: "aliases", title: L10n.text("Custom Hub & Drive Names"), keywords: L10n.text("rename nickname alias hub"), pane: .drivesData),
        SettingsSearchItem(id: "filters", title: L10n.text("Volume Filters & .dmg"), keywords: L10n.text("ignore dmg virtual disk filter"), pane: .drivesData),
        SettingsSearchItem(id: "cli", title: L10n.text("Command-Line Tool (mountwatch)"), keywords: L10n.text("cli path terminal symlink install"), pane: .drivesData),
        SettingsSearchItem(id: "export", title: L10n.text("History & Diagnostic Report"), keywords: L10n.text("history json export diagnostic markdown check log"), pane: .drivesData),
    ]
}

private struct LanguageSection: View {
    private static let languageAtLaunch = AppLanguage.selected
    @State private var language = AppLanguage.selected

    var body: some View {
        Section {
            Picker(L10n.text("Language"), selection: $language) {
                Text(verbatim: "English").tag(AppLanguage.english)
                Text(verbatim: "Deutsch").tag(AppLanguage.german)
                Text(L10n.text("System")).tag(AppLanguage.system)
            }
            .onChange(of: language) { AppLanguage.selected = language }

            if language != Self.languageAtLaunch {
                HStack {
                    Text(L10n.text("The language changes when MountWatch restarts."))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(L10n.text("Restart Now")) { AppLanguage.restartApp() }
                }
            }
        } footer: {
            Text(L10n.text("The command-line tool and copied diagnostic reports are always in English."))
        }
        // Read before anything changes it, so the hint compares with the language in use.
        .onAppear { _ = Self.languageAtLaunch }
    }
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
                .frame(minWidth: 205)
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
        .alert(L10n.text("Reset All Settings?"), isPresented: $showResetConfirmation) {
            Button(L10n.text("Reset to Defaults"), role: .destructive) {
                store.resetSettingsToDefaults()
            }
            Button(L10n.text("Cancel"), role: .cancel) {}
        } message: {
            Text(L10n.text("This restores all MountWatch preferences to their default values. Your check history and learned drive baselines will be kept."))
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
                TextField(L10n.text("Search"), text: $searchQuery)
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
                        Text(L10n.text("No matching settings"))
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

            LanguageSection()

            Section {
                Toggle(
                    L10n.text("Launch MountWatch at Login"),
                    isOn: Binding(
                        get: { store.launchAtLogin },
                        set: { store.toggleLaunchAtLogin($0) }
                    )
                )

                Toggle(L10n.text("Show MountWatch icon in Dock"), isOn: $store.settings.showInDock)

                Picker(L10n.text("Menu Bar Readout"), selection: $store.settings.menuBarReadoutMode) {
                    ForEach(MenuBarReadoutMode.allCases) { mode in
                        Text(mode.displayLabel).tag(mode)
                    }
                }
            } header: {
                Text(L10n.text("Startup & Menu Bar"))
            } footer: {
                if let note = store.loginItemNote {
                    Text(note)
                }
            }

            Section(L10n.text("Behavior")) {
                Toggle(L10n.text("Prevent idle sleep during active checks"), isOn: $store.settings.preventSleepWhileChecking)
                Toggle(L10n.text("Auto-open Finder when a checked volume mounts"), isOn: $store.settings.autoOpenFinderOnMount)
                Toggle(L10n.text("Show \"eject safely\" badge on exFAT / FAT32 volumes"), isOn: $store.settings.showNonJournaledReminder)
            }

            Section {
                HotkeyRecorderView(
                    title: L10n.text("Toggle MountWatch Popover"),
                    hotkey: $store.settings.togglePopoverHotkey,
                    presets: [.togglePopoverDefault, .togglePopoverAlt],
                    errorMessage: store.toggleHotkeyError
                )

                HotkeyRecorderView(
                    title: L10n.text("Eject All External Drives"),
                    hotkey: $store.settings.ejectAllHotkey,
                    presets: [.ejectAllDefault, .ejectAllAlt],
                    errorMessage: store.ejectAllHotkeyError
                )
            } header: {
                Text(L10n.text("Keyboard Shortcuts"))
            } footer: {
                Text(L10n.text("Global shortcuts work from any app without requiring macOS Accessibility permissions."))
            }

            Section {
                Toggle(L10n.text("Automatically check for updates (GitHub Releases)"), isOn: $store.settings.checkForUpdatesAutomatically)
            } header: {
                Text(L10n.text("Updates"))
            } footer: {
                Text(L10n.text("Off by default. When enabled, MountWatch checks GitHub Releases at most once every 24 hours without sending telemetry."))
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
                            Text(L10n.text("MIT License · Zero-sudo DiskArbitration + IOKit"))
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
                                Text(L10n.text("Check for Updates…"))
                            }
                        }
                        .controlSize(.small)
                        .disabled(store.isCheckingForUpdates)

                        if let repoURL = URL(string: "https://github.com/PopolQue/MountWatch") {
                            Link("GitHub", destination: repoURL)
                                .controlSize(.small)
                        }
                        Button(L10n.text("Reset Defaults…"), role: .destructive) {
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
                Picker(L10n.text("Active Check Poll Interval"), selection: $store.settings.activePollIntervalSeconds) {
                    Text(L10n.text("0.5 seconds (Fast)")).tag(0.5)
                    Text(L10n.text("1.0 second (Default)")).tag(1.0)
                    Text(L10n.text("2.0 seconds")).tag(2.0)
                    Text(L10n.text("3.0 seconds")).tag(3.0)
                }

                Picker(L10n.text("Idle Poll Interval"), selection: $store.settings.idlePollIntervalSeconds) {
                    Text(L10n.text("2 seconds")).tag(2.0)
                    Text(L10n.text("3 seconds")).tag(3.0)
                    Text(L10n.text("5 seconds (Default)")).tag(5.0)
                    Text(L10n.text("10 seconds")).tag(10.0)
                    Text(L10n.text("15 seconds")).tag(15.0)
                }
            } header: {
                Text(L10n.text("Polling Intervals"))
            } footer: {
                Text(L10n.text("DiskArbitration events wake MountWatch immediately when drives attach or mount, even with slower idle polling."))
            }

            Section {
                Stepper(
                    value: $store.settings.stallThresholdSeconds,
                    in: 15...300,
                    step: 15
                ) {
                    HStack {
                        Text(L10n.text("Stall Detection Timeout"))
                        Spacer()
                        Text("\(Int(store.settings.stallThresholdSeconds))s")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text(L10n.text("Stall Detection"))
            } footer: {
                Text(L10n.text("Flags a check as stalled (or metadata-verifying if CPU is active) after this many seconds with zero disk I/O."))
            }

            Section {
                Stepper(
                    value: $store.settings.completionGracePeriodSeconds,
                    in: 2...30,
                    step: 1
                ) {
                    HStack {
                        Text(L10n.text("Post-Check Mount Grace Period"))
                        Spacer()
                        Text("\(Int(store.settings.completionGracePeriodSeconds))s")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text(L10n.text("Completion Detection"))
            } footer: {
                Text(L10n.text("Waits this long after fsck exits before reporting that a volume finished without mounting."))
            }

            Section(L10n.text("System Logs")) {
                Picker(L10n.text("System Log Lookback Window"), selection: $store.settings.systemLogLookbackMinutes) {
                    Text(L10n.text("5 minutes")).tag(5)
                    Text(L10n.text("10 minutes (Default)")).tag(10)
                    Text(L10n.text("15 minutes")).tag(15)
                    Text(L10n.text("30 minutes")).tag(30)
                    Text(L10n.text("60 minutes")).tag(60)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var sleepGuardTab: some View {
        Form {
            paneHeader(for: .sleepGuard)

            Section {
                Picker(L10n.text("On Mac Sleep"), selection: $store.settings.sleepGuardMode) {
                    ForEach(SleepGuardMode.allCases) { mode in
                        Text(mode.displayLabel).tag(mode)
                    }
                }

                Toggle(L10n.text("Auto-remount still-connected drives on wake"), isOn: $store.settings.sleepGuardAutoRemountOnWake)
                    .disabled(store.settings.sleepGuardMode == .off)
            } header: {
                Text(L10n.text("Sleep & Wake Behavior"))
            } footer: {
                Text(L10n.text("Cleanly unmounts eligible external drives before macOS sleeps (skipping any active fsck repairs) so unplugging while asleep never causes improper-eject corruption."))
            }

            if store.settings.sleepGuardMode != .off {
                let connectedPartitions = store.externalVolumes.filter {
                    !$0.isWholeDisk && !$0.isNonMountableContainerOrScheme && !$0.isVirtualDiskImage
                }
                Section(L10n.text("Connected External Drives")) {
                    if connectedPartitions.isEmpty {
                        Text(L10n.text("Connect an external drive to configure per-drive Sleep-Guard overrides."))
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
                                    Text("/dev/\(volume.bsdName) · \((volume.filesystemKind ?? L10n.text("disk")).uppercased())")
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
                        Text(L10n.text("Built-in IOKit NVMe & ATA S.M.A.R.T."))
                            .font(.callout.weight(.medium))
                        Text(L10n.text("Ready out of the box on Thunderbolt, USB4, PCIe, and SATA (no sudo or dependencies)."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Toggle(L10n.text("Monitor native S.M.A.R.T. drives in background"), isOn: $store.settings.enableBackgroundSmartMonitoring)
                Toggle(L10n.text("Include internal Mac SSD in background checks"), isOn: $store.settings.monitorInternalSystemSSDInBackground)
                    .disabled(!store.settings.enableBackgroundSmartMonitoring)

                Picker(L10n.text("Background Check Interval"), selection: $store.settings.smartPollIntervalMinutes) {
                    Text(L10n.text("15 minutes")).tag(15)
                    Text(L10n.text("30 minutes (Default)")).tag(30)
                    Text(L10n.text("60 minutes")).tag(60)
                    Text(L10n.text("120 minutes")).tag(120)
                }
                .disabled(!store.settings.enableBackgroundSmartMonitoring)

                Stepper(
                    value: $store.settings.smartTempWarningCelsiusNVMe,
                    in: 50...95,
                    step: 5
                ) {
                    HStack {
                        Text(L10n.text("NVMe / SSD Temperature Warning"))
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
                        Text(L10n.text("HDD Temperature Warning"))
                        Spacer()
                        Text("\(store.settings.smartTempWarningCelsiusHDD)°C")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text(L10n.text("Native S.M.A.R.T. Monitoring"))
            } footer: {
                Text(L10n.text("Background polling skips drives with active fsck checks and never wakes unsupported USB bridges."))
            }

            Section {
                let internalDisk = IOKitSmartReader.detectInternalSystemDiskBSDName() ?? "disk0"
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.text("Internal Mac SSD (/dev/\(internalDisk))"))
                            .font(.callout.weight(.medium))
                        Text(L10n.text("Read-only NVMe wear, TBW, unsafe shutdowns, and temperature check."))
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
                            Text(L10n.text("Inspect Internal SSD"))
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
                Text(L10n.text("System SSD (Read-Only)"))
            }

            Section {
                HStack {
                    TextField(L10n.text("Custom smartctl path (blank = auto-detect)"), text: $store.settings.customSmartCtlPath)
                        .textFieldStyle(.roundedBorder)
                    Button(L10n.text("Browse…")) {
                        store.browseForSmartCtlPath()
                    }
                }

                if let resolved = store.resolvedSmartCtlPath() {
                    Label(L10n.text("Detected smartctl: \(resolved)"), systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                } else {
                    HStack {
                        Label(L10n.text("smartctl not installed (optional for USB bridges)"), systemImage: "info.circle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        let brewID = "settings-brew-smart"
                        Button(store.copiedFeedbackID == brewID ? L10n.text("Copied") : L10n.text("Copy brew install smartmontools")) {
                            store.copyToClipboard("brew install smartmontools", feedbackID: brewID)
                        }
                        .controlSize(.small)
                    }
                }
            } header: {
                Text(L10n.text("Optional USB-Bridge Fallback (smartmontools)"))
            } footer: {
                Text(L10n.text("macOS blocks SAT pass-through on most standard USB enclosures; installing smartctl adds probing for JMicron, Realtek, and ASMedia bridges."))
            }

            driveReliabilityLedgerSection
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private var driveReliabilityLedgerSection: some View {
        Section(L10n.text("Drive Reliability & Repair History")) {
            let allKeys = Array(Set(store.volumeBaselines.keys).union(store.driveLedgers.keys)).sorted { lhs, rhs in
                let leftName = store.driveLedgers[lhs]?.volumeName ?? store.volumeBaselines[lhs]?.volumeName ?? lhs
                let rightName = store.driveLedgers[rhs]?.volumeName ?? store.volumeBaselines[rhs]?.volumeName ?? rhs
                return leftName.localizedCaseInsensitiveCompare(rightName) == .orderedAscending
            }

            if allKeys.isEmpty {
                Text(L10n.text("No drive reliability data or learned baselines yet. MountWatch records behavioral metrics automatically as external drives connect and mount."))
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
                                    Text(L10n.text("ETA baseline: \(MountWatchFormatters.formatBytes(baseline.lastBytesScanned)) · \(baseline.checkCount) \(baseline.checkCount == 1 ? L10n.text("check") : L10n.text("checks"))"))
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
                                                let usedNote = sample.volumeUsedBytes.flatMap { $0 > 0 ? L10n.text(" · \(MountWatchFormatters.formatBytes($0)) used") : nil } ?? ""
                                                Text("\(MountWatchFormatters.formatBytes(sample.bytesScanned))\(speed)\(usedNote)")
                                                    .foregroundStyle(.secondary)
                                            } else if let used = sample.volumeUsedBytes, used > 0 {
                                                Text(L10n.text("\(MountWatchFormatters.formatBytes(used)) used"))
                                                    .foregroundStyle(.secondary)
                                            }
                                            if sample.totalErrors > 0 {
                                                Text(L10n.text("\(sample.totalErrors) err"))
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
                                Text(L10n.text("Repair History (\(ledger.repairHistory.count))"))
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
                                                Text(L10n.text("\(max(0, 100 - wear))% life"))
                                                    .foregroundStyle(.secondary)
                                            }
                                            if snap.mediaOrSectorErrors > 0 {
                                                Text(L10n.text("\(snap.mediaOrSectorErrors) err"))
                                                    .foregroundStyle(.red)
                                            }
                                            if let crc = snap.crcErrors, crc > 0 {
                                                Text("\(crc) CRC")
                                                    .foregroundStyle(.orange)
                                            }
                                            Spacer()
                                            if let passed = snap.passed {
                                                Text(passed ? L10n.text("PASSED") : L10n.text("FAILED"))
                                                    .foregroundStyle(passed ? Color.green : Color.red)
                                            }
                                        }
                                        .font(.caption2.monospacedDigit())
                                    }
                                }
                                .padding(.top, 4)
                            } label: {
                                Text(L10n.text("S.M.A.R.T. History (\(ledger.smartSnapshots.count))"))
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                HStack {
                    Spacer()
                    Button(L10n.text("Clear All Drive History"), role: .destructive) {
                        store.clearAllBaselines()
                    }
                }
            }
        }
    }

    private var notificationsTab: some View {
        Form {
            paneHeader(for: .notifications)

            Section(L10n.text("macOS Permission")) {
                notificationPermissionRow
            }

            Section {
                Toggle(L10n.text("Enable macOS notifications"), isOn: $store.settings.notifications.enabled)
                Toggle(L10n.text("Play notification sound"), isOn: $store.settings.notifications.playSound)
                    .disabled(!store.settings.notifications.enabled)
            }
            .disabled(store.notificationPermissionStatus == .denied)

            Section(L10n.text("Notify Me When")) {
                Toggle(L10n.text("Background fsck check starts"), isOn: $store.settings.notifications.onCheckStarted)
                Toggle(L10n.text("Volume mounts cleanly"), isOn: $store.settings.notifications.onMountedCleanly)
                Toggle(L10n.text("Drive reports retries, errors, or stalls"), isOn: $store.settings.notifications.onHealthWarning)
                Toggle(L10n.text("Mounted drive disconnects unexpectedly"), isOn: $store.settings.notifications.onUnexpectedDisconnect)
                Toggle(L10n.text("Check finishes without mounting"), isOn: $store.settings.notifications.onFailedToMount)
                Toggle(L10n.text("S.M.A.R.T. health, wear, or temperature alert"), isOn: $store.settings.notifications.onSmartAlert)
                Toggle(L10n.text("Drive slows down, wears out, or damages files"), isOn: $store.settings.notifications.onHealthFinding)
            }
            .disabled(!store.settings.notifications.enabled || store.notificationPermissionStatus == .denied)

            Section {
                HStack(spacing: 10) {
                    Button(L10n.text("Send Test Notification")) {
                        store.sendTestNotification()
                    }
                    .disabled(!store.isNotificationsAvailable || store.notificationPermissionStatus == .denied)

                    if store.testNotificationSentFeedback {
                        Label(L10n.text("Sent"), systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                    }

                    Spacer()

                    if !store.isNotificationsAvailable {
                        Text(L10n.text("Requires running from MountWatch.app"))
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
                Text(L10n.text("Notifications Allowed"))
                    .font(.callout.weight(.medium))
                Spacer()
                Button(L10n.text("System Settings…")) {
                    store.openSystemNotificationSettings()
                }
                .controlSize(.small)
            }

        case .notDetermined, .unknown:
            HStack(spacing: 10) {
                Image(systemName: "bell.badge")
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.text("Permission Required"))
                        .font(.callout.weight(.medium))
                    Text(L10n.text("Allow MountWatch to alert you when background fsck checks or S.M.A.R.T. warnings occur."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(L10n.text("Allow Notifications")) {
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
                    Text(L10n.text("Notifications Disabled in macOS"))
                        .font(.callout.weight(.medium))
                    Text(L10n.text("Turn on Allow Notifications for MountWatch in System Settings."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(L10n.text("Open Notification Settings…")) {
                    store.openSystemNotificationSettings()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }

        case .unavailable:
            Label(L10n.text("Run MountWatch.app to enable macOS notifications."), systemImage: "info.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var drivesDataTab: some View {
        Form {
            paneHeader(for: .drivesData)

            customNamesSection

            Section {
                Toggle(L10n.text("Show mounted .dmg Disk Images"), isOn: $store.settings.includeMountedDiskImages)

                HStack {
                    TextField(L10n.text("Ignore volume name, UUID, or BSD name"), text: $newIgnoredVolume)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(addIgnored)
                    Button(L10n.text("Add"), action: addIgnored)
                        .disabled(newIgnoredVolume.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                let quickIgnoreCandidates = store.mountedExternalVolumes.filter {
                    !store.settings.isVolumeIgnored($0)
                }
                if !quickIgnoreCandidates.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            Text(L10n.text("Connected:"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            ForEach(quickIgnoreCandidates.prefix(4)) { volume in
                                Button(L10n.text("+ Ignore \(volume.displayName)")) {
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
                            Button(L10n.text("Remove")) {
                                store.removeIgnoredVolume(item)
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.red)
                        }
                    }
                }
            } header: {
                Text(L10n.text("Volume Filters"))
            } footer: {
                Text(L10n.text("macOS hidden system mounts and CoreSimulator runtime images are always excluded."))
            }

            Section(L10n.text("Command-Line Tool (mountwatch)")) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        if let path = store.installedCLIPath {
                            Label(L10n.text("Installed at \(path)"), systemImage: "checkmark.circle.fill")
                                .font(.callout)
                                .foregroundStyle(.green)
                        } else {
                            Text(L10n.text("Not installed on PATH"))
                                .font(.callout.weight(.medium))
                            Text(L10n.text("Install symlink to /usr/local/bin/mountwatch for terminal scripting."))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button(store.installedCLIPath == nil ? L10n.text("Install to /usr/local/bin") : L10n.text("Reinstall Symlink")) {
                        store.installCLIToPath()
                    }
                }
                if let feedback = store.cliInstallFeedback {
                    Text(feedback)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section(L10n.text("Check History (\(store.recentHistory.count))")) {
                if store.recentHistory.isEmpty {
                    Text(L10n.text("No completed filesystem checks recorded yet."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    TextField(L10n.text("Filter by volume name, filesystem, or device…"), text: $historySearchQuery)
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
                                Text(L10n.text("\(repairOutcomeLabel(record.outcome)) · \(MountWatchFormatters.formatElapsed(record.durationSeconds)) · \(MountWatchFormatters.formatBytes(record.totalBytesRead)) read · R:\(record.readErrors)/W:\(record.writeErrors) err"))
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
                        Button(L10n.text("Clear History"), role: .destructive) {
                            store.clearHistory()
                        }
                    }
                }
            }

            Section(L10n.text("History & Diagnostics")) {
                Picker(L10n.text("History Retention"), selection: $store.settings.historyRetentionLimit) {
                    Text(L10n.text("25 checks")).tag(25)
                    Text(L10n.text("50 checks (Default)")).tag(50)
                    Text(L10n.text("100 checks")).tag(100)
                    Text(L10n.text("200 checks")).tag(200)
                }

                ViewThatFits(in: .horizontal) {
                    HStack { exportButtons }
                    VStack(alignment: .leading) { exportButtons }
                }
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private var exportButtons: some View {
        Button(L10n.text("Reveal history.json")) {
            store.revealHistoryFile()
        }
        Button(L10n.text("Export History JSON…")) {
            store.exportHistoryJSON()
        }
        Button(store.copiedFeedbackID == "full-diagnostic-report" ? L10n.text("Copied Report") : L10n.text("Copy Full Diagnostic Report")) {
            store.copyFullDiagnosticReport()
        }
        .help(L10n.text("Copies a Markdown summary for bug reports (includes volume names, hardware models, S.M.A.R.T. metrics, and recent disk logs)"))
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
                Text(L10n.text("Right-click any hub or drive in the popover to assign a local nickname, or connect a drive here."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            ForEach(store.hubReports) { report in
                let key = report.effectiveHardwareKey
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(report.displayName)
                            .font(.callout.weight(.medium))
                        Text(report.macPortLabel ?? L10n.text("USB Hub"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    TextField(
                        L10n.text("Custom hub name"),
                        text: Binding(
                            get: { store.customAlias(for: report) ?? "" },
                            set: { store.setCustomHubName($0, forHardwareKey: key) }
                        ),
                        prompt: Text(L10n.text("Custom hub name"))
                    )
                    .labelsHidden()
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
                        Text("/dev/\(volume.bsdName) · \((volume.filesystemKind ?? L10n.text("disk")).uppercased())")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    TextField(
                        L10n.text("Custom drive name"),
                        text: Binding(
                            get: { store.customAlias(for: volume) ?? "" },
                            set: { store.setCustomDriveName($0, forVolumeKey: key) }
                        ),
                        prompt: Text(L10n.text("Custom drive name"))
                    )
                    .labelsHidden()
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
                        Text(L10n.text("Saved Hub · \(entry.key)"))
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
                        Text(L10n.text("Saved Drive · \(entry.key)"))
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
                    Button(L10n.text("Clear All Custom Names"), role: .destructive) {
                        store.clearAllCustomNames()
                    }
                }
            }
        } header: {
            Text(L10n.text("Custom Names"))
        } footer: {
            Text(L10n.text("Local display nicknames only — MountWatch never modifies disk labels or firmware."))
        }
    }

    @ViewBuilder
    private func updateStatusBanner(for result: UpdateCheckResult) -> some View {
        switch result {
        case .upToDate(let current):
            Label(L10n.text("MountWatch v\(current) is up to date."), systemImage: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.green)

        case .updateAvailable(let latest, let releaseURL, _, let assetDownloadURL):
            HStack(spacing: 8) {
                Label(L10n.text("MountWatch v\(latest) is available"), systemImage: "arrow.down.circle.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.accentColor)
                Spacer()
                if let assetDownloadURL {
                    Link(L10n.text("Download"), destination: assetDownloadURL)
                        .controlSize(.small)
                }
                Link(L10n.text("Open Release"), destination: releaseURL)
                    .controlSize(.small)
                let brewID = "update-brew-upgrade"
                Button(store.copiedFeedbackID == brewID ? L10n.text("Copied") : L10n.text("Copy brew upgrade")) {
                    store.copyToClipboard("brew upgrade --cask mountwatch", feedbackID: brewID)
                }
                .controlSize(.small)
            }

        case .failed(let message):
            Label(L10n.text("Update check failed: \(message)"), systemImage: "exclamationmark.triangle")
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
            return L10n.text("Mounted")
        case .failedToMount:
            return L10n.text("Mount Failed")
        case .interrupted:
            return L10n.text("Interrupted")
        case .unexpectedDisconnect:
            return L10n.text("Disconnected")
        }
    }
}
