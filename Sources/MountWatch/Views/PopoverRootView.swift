import MountWatchCore
import SwiftUI

private enum StorageViewMode: String {
    case tree
    case list
}

private struct CappedScrollHeightLayout: Layout {
    let maxHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        let width = proposal.width ?? 396
        let ideal = subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
        return CGSize(width: width, height: min(ceil(ideal.height), maxHeight))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let subview = subviews.first else { return }
        subview.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
    }
}

struct PopoverRootView: View {
    @Bindable var store: MountWatchStore
    var onOpenSettings: () -> Void = {}
    @AppStorage("MountWatch.storageViewMode") private var storageViewModeRaw: String = StorageViewMode.tree.rawValue
    @State private var showSettings = false
    @State private var expandedLogDisks: Set<String> = []
    @State private var expandedLedgerVolumeKeys: Set<String> = []
    @State private var refreshRotation: Double = 0
    @State private var pendingReadOnlyMountVolume: DiskVolumeInfo?
    @State private var unlockingVolume: DiskVolumeInfo?
    @State private var activeRenameTarget: RenameTarget?
    @State private var showAllRecentHistory = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var storageViewMode: StorageViewMode {
        StorageViewMode(rawValue: storageViewModeRaw) ?? .tree
    }

    private var maxMiddleContentHeight: CGFloat {
        let visibleHeight = store.popoverScreenVisibleHeight ?? NSScreen.main?.visibleFrame.height ?? 900
        return min(640, max(320, visibleHeight - 200))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerView
                .padding(.horizontal, 14)
                .padding(.top, 14)

            if store.activeSessions.isEmpty {
                compactIdleStatusBar
                    .padding(.horizontal, 14)
            }

            if let renameTarget = activeRenameTarget {
                InlineRenameBannerView(
                    target: renameTarget,
                    onSave: { newName in
                        switch renameTarget.kind {
                        case .hub(let key):
                            store.setCustomHubName(newName, forHardwareKey: key)
                        case .drive(let key):
                            store.setCustomDriveName(newName, forVolumeKey: key)
                        }
                        activeRenameTarget = nil
                    },
                    onReset: {
                        switch renameTarget.kind {
                        case .hub(let key):
                            store.removeCustomHubName(forHardwareKey: key)
                        case .drive(let key):
                            store.removeCustomDriveName(forVolumeKey: key)
                        }
                        activeRenameTarget = nil
                    },
                    onCancel: {
                        activeRenameTarget = nil
                    }
                )
                .padding(.horizontal, 14)
            }

            if let unlocking = unlockingVolume {
                UnlockEncryptedVolumeBannerView(
                    volume: unlocking,
                    isUnlocking: store.unlockingVolumeIDs.contains(unlocking.bsdName),
                    onUnlock: { passphrase in
                        store.unlockEncryptedVolume(unlocking, passphrase: passphrase)
                        unlockingVolume = nil
                    },
                    onOpenDiskUtility: {
                        store.openDiskUtility()
                    },
                    onCancel: {
                        unlockingVolume = nil
                    }
                )
                .padding(.horizontal, 14)
            }

            CappedScrollHeightLayout(maxHeight: maxMiddleContentHeight) {
                ScrollView(.vertical) {
                    middleSectionsView
                }
                .scrollIndicators(.automatic)
                .scrollBounceBehavior(.basedOnSize)
            }

            Divider()
                .padding(.horizontal, 14)

            footerView
                .padding(.horizontal, 14)
                .padding(.bottom, 12)
        }
        .frame(width: 396)
        .onAppear {
            if let pendingLog = store.requestedExpandedLogDisk {
                expandedLogDisks.insert(pendingLog)
                store.requestedExpandedLogDisk = nil
            }
        }
        .onChange(of: store.requestedExpandedLogDisk) { _, newValue in
            if let newValue {
                expandedLogDisks.insert(newValue)
                store.requestedExpandedLogDisk = nil
            }
        }
        .alert(
            L10n.text("Mount \(pendingReadOnlyMountVolume?.displayName ?? L10n.text("Volume")) Read-Only?"),
            isPresented: Binding(
                get: { pendingReadOnlyMountVolume != nil },
                set: { if !$0 { pendingReadOnlyMountVolume = nil } }
            ),
            presenting: pendingReadOnlyMountVolume
        ) { volume in
            Button(L10n.text("Mount Read-Only")) {
                pendingReadOnlyMountVolume = nil
                store.mountReadOnly(volume)
            }
            Button(L10n.text("Cancel"), role: .cancel) {
                pendingReadOnlyMountVolume = nil
            }
        } message: { volume in
            Text(L10n.text("MountWatch will run diskutil mount readOnly on /dev/\(volume.bsdName) and check for any active fsck pass on /dev/\(volume.wholeDiskBSDName) first. If macOS is still holding or repairing the volume, wait until the check finishes before forcing a mount."))
        }
    }

    private var middleSectionsView: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !store.hasCompletedOnboarding {
                OnboardingWelcomeCardView(store: store)
            }

            if let update = store.visibleUpdateBanner {
                UpdateAvailableBannerView(
                    version: update.version,
                    releaseURL: update.releaseURL,
                    downloadURL: update.downloadURL,
                    copiedFeedback: store.copiedFeedbackID == "popover-brew-upgrade",
                    onCopyBrew: {
                        store.copyToClipboard("brew upgrade --cask mountwatch", feedbackID: "popover-brew-upgrade")
                    },
                    onDismiss: {
                        store.dismissUpdateBanner(version: update.version)
                    }
                )
            }

            if let notice = store.safeToUnplugBanner {
                SafeToUnplugBannerView(notice: notice) {
                    store.dismissSafeToUnplugBanner()
                }
            }

            if !store.activeSessions.isEmpty {
                ForEach(store.activeSessions) { session in
                    let matchedHub = store.hubReport(forWholeDisk: session.wholeDiskBSDName)
                    ActiveCheckCardView(
                        session: session,
                        isSleepPrevented: store.isSleepPrevented,
                        copiedFeedbackID: store.copiedFeedbackID,
                        hubReport: matchedHub,
                        logs: store.logsByDisk[session.partitionBSDName] ?? [],
                        isLoadingLogs: store.loadingLogsForDisk.contains(session.partitionBSDName),
                        onRefreshLogs: {
                            store.loadSystemLogs(
                                partitionBSDName: session.partitionBSDName,
                                wholeDiskBSDName: session.wholeDiskBSDName
                            )
                        },
                        onCopyLogs: {
                            store.copyLogs(for: session.partitionBSDName)
                        },
                        onCopyDiagnostics: {
                            var summary = session.diagnosticSummary
                            if let vol = session.volume, let alias = store.customAlias(for: vol) {
                                summary += "\nDrive Alias: \(alias)"
                            }
                            if let matchedHub {
                                summary += "\n\n" + matchedHub.diagnosticText(alias: store.customAlias(for: matchedHub))
                            }
                            store.copyToClipboard(
                                summary,
                                feedbackID: "diag-\(session.id)"
                            )
                        }
                    )
                }
            }

            if !store.mountedExternalVolumes.isEmpty
                || !store.unmountedExternalVolumes.isEmpty
                || !store.hubReports.isEmpty {
                externalStorageSection
            }

            if !store.recentHistory.isEmpty {
                historySection
            }

            settingsAccordionSection
        }
        .padding(.horizontal, 14)
        .padding(.top, 2)
        .padding(.bottom, 6)
    }

    private func openAdvancedSettings() {
        onOpenSettings()
    }

    private var settingsAccordionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            AccordionRowButton(
                title: L10n.tr("popover.quick_settings", default: "Quick Settings"),
                isExpanded: $showSettings,
                onToggle: nil
            ) {}

            if showSettings {
                SettingsSectionView(store: store)
            }
        }
    }

    private var statusDotColor: Color {
        let severity = store.appHealthState.severity
        if !store.activeSessions.isEmpty {
            switch severity {
            case .ok:
                return .accentColor
            case .caution:
                return .orange
            case .critical:
                return .red
            }
        }
        switch severity {
        case .ok:
            return .green
        case .caution:
            return .orange
        case .critical:
            return .red
        }
    }

    private var headerView: some View {
        HStack {
            HStack(spacing: 8) {
                Image(systemName: store.menuBarSymbolName)
                    .font(.title3)
                    .foregroundStyle(store.activeSessions.isEmpty ? Color.secondary : Color.accentColor)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(L10n.tr("app.name", default: "MountWatch"))
                            .font(.headline)
                        Circle()
                            .fill(statusDotColor)
                            .frame(width: 6, height: 6)
                    }
                    Text(statusSubtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            HStack(spacing: 4) {
                Button(action: openAdvancedSettings) {
                    Image(systemName: "gearshape")
                        .font(.caption)
                }
                .buttonStyle(HoverIconButtonStyle())
                .keyboardShortcut(",", modifiers: .command)
                .help(L10n.text("Advanced Settings (⌘,)"))
                .accessibilityLabel(L10n.text("Advanced Settings"))
                .accessibilityHint(L10n.text("Opens MountWatch preferences window"))

                Button {
                    if !reduceMotion {
                        withAnimation(.easeOut(duration: 0.3)) {
                            refreshRotation += 360
                        }
                    }
                    store.refreshNow()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption)
                        .rotationEffect(.degrees(refreshRotation))
                }
                .buttonStyle(HoverIconButtonStyle())
                .keyboardShortcut("r", modifiers: .command)
                .help(L10n.text("Refresh disk and fsck state (⌘R)"))
                .accessibilityLabel(L10n.tr("app.refresh", default: "Refresh"))
                .accessibilityHint(L10n.text("Rescans external drives and background checks"))
            }
        }
    }

    private var statusSubtitle: String {
        if !store.activeSessions.isEmpty {
            let count = store.activeSessions.count
            return count == 1
                ? L10n.tr("popover.status.active_check", default: "1 active filesystem check")
                : L10n.tr("popover.status.active_checks", default: "%d active filesystem checks", count)
        }
        if let idleHeadline = store.appHealthState.idleAlertHeadline {
            return idleHeadline
        }
        if !store.unmountedExternalVolumes.isEmpty {
            return L10n.tr("popover.status.unmounted", default: "External volume unmounted")
        }
        let mountedCount = store.mountedExternalVolumes.count
        if mountedCount > 0 {
            return mountedCount == 1
                ? L10n.tr("popover.status.mounted_volume", default: "1 external volume mounted")
                : L10n.tr("popover.status.mounted_volumes", default: "%d external volumes mounted", mountedCount)
        }
        return L10n.tr("popover.status.watching", default: "Watching for background fsck checks")
    }

    private var compactIdleStatusBar: some View {
        let state = store.appHealthState
        let dotColor: Color = state.severity == .critical ? .red : (state.severity == .caution ? .orange : .green)
        return HStack(spacing: 6) {
            Circle()
                .fill(dotColor)
                .frame(width: 6, height: 6)
            Text(state.idleAlertHeadline ?? L10n.tr("popover.idle.no_fsck", default: "No background fsck running"))
                .font(.caption2.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text(L10n.tr("popover.idle.watching", default: "Watching external drives"))
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(state.severity == .ok ? AnyShapeStyle(.quaternary.opacity(0.35)) : AnyShapeStyle(dotColor.opacity(0.10)))
        )
    }

    private var unmountedVolumesSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.text("Unmounted External Partitions"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            ForEach(store.unmountedExternalVolumes) { volume in
                let stats = store.externalDiskStats[volume.wholeDiskBSDName]
                let link = store.externalDiskLinks[volume.wholeDiskBSDName]
                let isMountingRW = store.mountingVolumeIDs.contains(volume.bsdName)
                let isMountingRO = store.mountingReadOnlyIDs.contains(volume.bsdName)
                let isAnyMounting = isMountingRW || isMountingRO
                let showLog = expandedLogDisks.contains(volume.bsdName)

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            let resolvedName = store.displayName(for: volume)
                            let alias = store.customAlias(for: volume)
                            Text(resolvedName)
                                .font(.subheadline.weight(.medium))
                                .help(alias != nil ? L10n.text("Volume: \(volume.displayName) (/dev/\(volume.bsdName))") : resolvedName)
                            Text("\(volume.hardwareSubtitle) · \((volume.filesystemKind ?? "unknown").uppercased()) · /dev/\(volume.bsdName)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(MountWatchFormatters.formatBytes(volume.mediaSizeBytes))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    HStack(spacing: 8) {
                        if let stats {
                            Text(L10n.text("IOKit: \(stats.totalErrors) errors · \(stats.totalRetries) retries"))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(stats.totalErrors > 0 ? .red : .secondary)
                        }
                        if let link {
                            Text("· \(link.badgeText)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(link.isDegradedUSB2 ? .orange : .secondary)
                                .help(link.hubTooltip ?? link.badgeText)
                        }
                    }

                    let blockingFsck = store.activeFsckBlocking(volume)
                    if let blockingFsck {
                        Label(
                            L10n.text("\(blockingFsck.executableName) (PID \(blockingFsck.pid)) is active on /dev/\(volume.wholeDiskBSDName) — wait before mounting."),
                            systemImage: "exclamationmark.triangle.fill"
                        )
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                    }

                    if let roMessage = store.readOnlyMountMessageByVolume[volume.bsdName] {
                        Text(roMessage)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            if volume.isLocked {
                                Button {
                                    unlockingVolume = volume
                                } label: {
                                    if store.unlockingVolumeIDs.contains(volume.bsdName) {
                                        ProgressView().controlSize(.mini)
                                    } else {
                                        Label(L10n.tr("action.unlock", default: "Unlock…"), systemImage: "lock.open")
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.mini)
                                .disabled(isAnyMounting || blockingFsck != nil)
                            } else {
                                Button {
                                    store.mount(volume)
                                } label: {
                                    if isMountingRW {
                                        ProgressView().controlSize(.mini)
                                    } else {
                                        Label(L10n.tr("action.mount", default: "Mount"), systemImage: "externaldrive.badge.plus")
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.mini)
                                .disabled(isAnyMounting || blockingFsck != nil)
                                .help(blockingFsck != nil ? L10n.text("Wait for active fsck to finish before mounting") : L10n.text("Mount \(volume.displayName)"))

                                Button {
                                    pendingReadOnlyMountVolume = volume
                                } label: {
                                    if isMountingRO {
                                        ProgressView().controlSize(.mini)
                                    } else {
                                        Label(L10n.tr("action.mount_ro", default: "Mount Read-Only"), systemImage: "lock.open")
                                    }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                .disabled(isAnyMounting || blockingFsck != nil)

                                let cmdID = "ro-\(volume.bsdName)"
                                Button(store.copiedFeedbackID == cmdID ? L10n.text("Copied") : L10n.text("Copy Cmd")) {
                                    store.copyToClipboard(
                                        "diskutil mount readOnly /dev/\(volume.bsdName)",
                                        feedbackID: cmdID
                                    )
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }

                            Spacer()
                        }

                        HStack(spacing: 6) {
                            Button(showLog ? L10n.tr("action.hide_log", default: "Hide Log") : L10n.tr("action.log", default: "Log")) {
                                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                                    if showLog {
                                        expandedLogDisks.remove(volume.bsdName)
                                    } else {
                                        expandedLogDisks.insert(volume.bsdName)
                                        store.loadSystemLogs(
                                            partitionBSDName: volume.bsdName,
                                            wholeDiskBSDName: volume.wholeDiskBSDName
                                        )
                                    }
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)

                            Button(L10n.text("Disk Utility")) {
                                store.openDiskUtility()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                    }

                    if showLog {
                        SystemLogDrawerView(
                            entries: store.logsByDisk[volume.bsdName] ?? [],
                            isLoading: store.loadingLogsForDisk.contains(volume.bsdName),
                            copiedFeedback: store.copiedFeedbackID == "log-\(volume.bsdName)",
                            onCopy: {
                                store.copyLogs(for: volume.bsdName)
                            },
                            onRefresh: {
                                store.loadSystemLogs(
                                    partitionBSDName: volume.bsdName,
                                    wholeDiskBSDName: volume.wholeDiskBSDName
                                )
                            }
                        )
                    }
                }
                .padding(9)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(.orange.opacity(0.10))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.orange.opacity(0.25), lineWidth: 0.5)
                )
                .contextMenu {
                    let volKey = store.driveAliasKey(for: volume)
                    let alias = store.customAlias(for: volume)
                    let blockingFsck = store.activeFsckBlocking(volume)
                    if volume.isLocked {
                        Button(L10n.tr("action.unlock", default: "Unlock…")) {
                            unlockingVolume = volume
                        }
                        .disabled(blockingFsck != nil)
                        Button(L10n.tr("action.disk_utility", default: "Disk Utility")) {
                            store.openDiskUtility()
                        }
                    } else {
                        Button(L10n.text("Mount")) {
                            store.mount(volume)
                        }
                        .disabled(blockingFsck != nil)
                        Button(L10n.text("Mount Read-Only…")) {
                            pendingReadOnlyMountVolume = volume
                        }
                        .disabled(blockingFsck != nil)
                    }
                    Divider()
                    Button(L10n.text("Rename Drive…")) {
                        activeRenameTarget = RenameTarget(
                            id: "drive-\(volKey)",
                            kind: .drive(volumeKey: volKey),
                            originalName: volume.displayName,
                            currentAlias: alias
                        )
                    }
                    if alias != nil {
                        Button(L10n.text("Reset Name")) {
                            store.removeCustomDriveName(forVolumeKey: volKey)
                        }
                    }
                    Divider()
                    Button(L10n.text("Check S.M.A.R.T.")) {
                        store.inspectSmart(forWholeDisk: volume.wholeDiskBSDName)
                    }
                }
            }
        }
    }

    private var mountedVolumesSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.text("Connected External Volumes"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            ForEach(store.mountedExternalVolumes) { volume in
                let stats = store.externalDiskStats[volume.wholeDiskBSDName]
                let link = store.externalDiskLinks[volume.wholeDiskBSDName]
                let activity = store.externalDiskActivity[volume.wholeDiskBSDName]
                let ledger = store.ledger(for: volume)
                let volKey = store.driveAliasKey(for: volume)
                let baseline = store.baseline(for: volume)
                let isEjecting = store.ejectingVolumeIDs.contains(volume.bsdName)
                let blockerInfo = store.ejectBlockersByVolume[volume.bsdName]
                let smartResult = store.smartResultsByDisk[volume.wholeDiskBSDName]
                let isLoadingSmart = store.loadingSmartForDisk.contains(volume.wholeDiskBSDName)

                VStack(alignment: .leading, spacing: 6) {
                    // Row 1: Drive icon, volume name, eject-safely pill, and capacity
                    HStack(spacing: 6) {
                        Image(systemName: "externaldrive.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(store.displayName(for: volume))
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(store.customAlias(for: volume) != nil ? L10n.text("Volume: \(volume.displayName) (/dev/\(volume.bsdName))") : store.displayName(for: volume))
                        if let activity, activity.isActivelyTransferring {
                            Text(activity.compactRateLabel)
                                .font(.caption2.monospacedDigit().weight(.medium))
                                .foregroundStyle(Color.cyan)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Color.cyan.opacity(0.12)))
                        } else if let downgradedPeak = link?.downgradedFromPeakLabel {
                            Text("↓ \(downgradedPeak)")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.orange)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(.orange.opacity(0.14)))
                                .help(L10n.text("Usually connects at \(downgradedPeak) — check cable or port"))
                        } else if volume.isNonJournaled && store.settings.showNonJournaledReminder {
                            Text(L10n.text("eject safely"))
                                .font(.caption2)
                                .foregroundStyle(.orange)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(.orange.opacity(0.12)))
                        }
                        if let bgContext = store.backgroundContext(for: volume) {
                            let bgColor: Color = bgContext.kind == .encryptedLocked ? .orange : (bgContext.kind == .timeMachine ? Color.accentColor : .secondary)
                            Text(bgContext.badgeLabel)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(bgColor)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(bgColor.opacity(0.13)))
                        }
                        DriveVerdictBadge(store: store, volume: volume) {
                            toggleLedgerDrawer(forVolumeKey: volKey)
                        }
                        if let smartCached = store.cachedSmartReport(forWholeDisk: volume.wholeDiskBSDName),
                           let temp = smartCached.temperatureCelsius {
                            let tempHealth = smartCached.health(temperatureWarningCelsius: store.smartTemperatureLimit(for: smartCached))
                            let tempColor: Color = tempHealth == .failing ? .red : (tempHealth == .warning ? .orange : .secondary)
                            Button {
                                store.toggleSmartBanner(forWholeDisk: volume.wholeDiskBSDName)
                            } label: {
                                Text("\(temp)°C")
                                    .font(.caption2.monospacedDigit().weight(.medium))
                                    .foregroundStyle(tempColor)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Capsule().fill(tempColor.opacity(0.13)))
                            }
                            .buttonStyle(.plain)
                            .help(smartCached.localizedSummary)
                        }
                        Spacer(minLength: 4)
                        Text(MountWatchFormatters.formatBytes(volume.mediaSizeBytes))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    // Row 2: Filesystem/errors/link metadata + aligned action buttons
                    HStack(alignment: .center, spacing: 6) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 4) {
                                Text((volume.filesystemKind ?? L10n.text("disk")).uppercased())
                                if let freeBytes = volume.volumeFreeBytes {
                                    Text(L10n.text("· \(MountWatchFormatters.formatBytes(freeBytes)) free"))
                                        .foregroundStyle(volume.isLowFreeSpace ? .orange : .secondary)
                                }
                                if let stats, stats.totalErrors > 0 {
                                    Text(L10n.text("· \(stats.totalErrors) I/O errors"))
                                        .foregroundStyle(.red)
                                } else if stats != nil {
                                    Text(L10n.text("· 0 errors"))
                                        .foregroundStyle(.green)
                                }
                            }
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)

                            if link != nil || baseline != nil {
                                HStack(spacing: 5) {
                                    if let link {
                                        Text(link.badgeText)
                                            .foregroundStyle(link.isDegradedUSB2 ? .orange : .secondary)
                                            .help(link.hubTooltip ?? link.badgeText)
                                    }
                                    if let baseline {
                                        Text("· \(baseline.checkCount) \(baseline.checkCount == 1 ? L10n.text("check") : L10n.text("checks"))")
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                                .font(.caption2.monospacedDigit())
                                .lineLimit(1)
                            }
                        }

                        Spacer(minLength: 4)

                        HStack(spacing: 4) {
                            if let url = volume.volumePath {
                                Button(L10n.tr("action.open", default: "Open")) {
                                    store.openInFinder(url)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }

                            if store.shouldShowInlineSmartButton(
                                forWholeDisk: volume.wholeDiskBSDName,
                                protocolName: volume.protocolName,
                                link: link
                            ) {
                                Button {
                                    store.inspectSmart(forWholeDisk: volume.wholeDiskBSDName)
                                } label: {
                                    if isLoadingSmart {
                                        ProgressView().controlSize(.mini)
                                    } else {
                                        Text(L10n.tr("action.smart", default: "SMART"))
                                    }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                .disabled(isLoadingSmart)
                                .help(L10n.text("Inspect S.M.A.R.T. health"))
                            }

                            Button {
                                store.eject(volume)
                            } label: {
                                if isEjecting {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Image(systemName: "eject.fill")
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .disabled(isEjecting)
                            .help(L10n.text("Safely eject \(volume.displayName)"))
                            .accessibilityLabel(L10n.text("Eject \(volume.displayName)"))
                        }
                    }

                    if let blockerInfo {
                        EjectBlockerBannerView(
                            store: store,
                            volume: volume,
                            message: blockerInfo.message,
                            blockers: blockerInfo.blockers,
                            isUnmountOnly: blockerInfo.isUnmountOnly
                        )
                    }

                    if let smartResult {
                        SmartResultBannerView(
                            store: store,
                            wholeDiskBSDName: volume.wholeDiskBSDName,
                            result: smartResult
                        )
                    }

                    if store.openFilesByVolume[volume.bsdName] != nil || store.inspectingOpenFilesVolumeIDs.contains(volume.bsdName) {
                        OpenFilesBannerView(
                            store: store,
                            volume: volume,
                            blockers: store.openFilesByVolume[volume.bsdName] ?? [],
                            isLoading: store.inspectingOpenFilesVolumeIDs.contains(volume.bsdName),
                            onDismiss: { store.dismissOpenFiles(for: volume.bsdName) }
                        )
                    }

                    if expandedLedgerVolumeKeys.contains(volKey), let ledger {
                        DriveReliabilityBannerView(
                            ledger: ledger,
                            assessment: store.health.assessment(for: volume),
                            onShowDetails: { store.showDriveHealth() },
                            onDismiss: { toggleLedgerDrawer(forVolumeKey: volKey) }
                        )
                    }
                }
                .padding(9)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(.quaternary.opacity(0.28))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5)
                )
                .contextMenu {
                    let alias = store.customAlias(for: volume)
                    Button(L10n.text("Unmount (Keep Connected)")) {
                        store.unmount(volume)
                    }
                    Button(L10n.text("Eject Safely")) {
                        store.eject(volume)
                    }
                    Button(L10n.text("Inspect Open Files…")) {
                        store.inspectOpenFiles(for: volume)
                    }
                    Divider()
                    Button(L10n.text("Drive Health History")) {
                        toggleLedgerDrawer(forVolumeKey: volKey)
                    }
                    Button(store.isSleepGuardEnabled(forVolumeKey: volKey) ? L10n.text("✓ Unmount on Sleep") : L10n.text("Unmount on Sleep")) {
                        store.toggleSleepGuard(forVolumeKey: volKey)
                    }
                    Divider()
                    Button(L10n.text("Rename Drive…")) {
                        activeRenameTarget = RenameTarget(
                            id: "drive-\(volKey)",
                            kind: .drive(volumeKey: volKey),
                            originalName: volume.displayName,
                            currentAlias: alias
                        )
                    }
                    if alias != nil {
                        Button(L10n.text("Reset Name")) {
                            store.removeCustomDriveName(forVolumeKey: volKey)
                        }
                    }
                    Divider()
                    Button(L10n.text("Check S.M.A.R.T.")) {
                        store.inspectSmart(forWholeDisk: volume.wholeDiskBSDName)
                    }
                }
            }
        }
    }

    private var historySection: some View {
        let visibleLimit = showAllRecentHistory ? 10 : 3
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L10n.tr("popover.recent_checks", default: "Recent Checks"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if store.recentHistory.count > 3 {
                    Button(showAllRecentHistory
                           ? L10n.tr("popover.recent_checks.show_less", default: "Show Less")
                           : L10n.tr("popover.recent_checks.show_all", default: "Show All (%d)", store.recentHistory.count)) {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                            showAllRecentHistory.toggle()
                        }
                    }
                    .buttonStyle(.borderless)
                    .font(.caption2)
                }
                Button(L10n.tr("popover.recent_checks.clear", default: "Clear")) {
                    store.clearHistory()
                }
                .buttonStyle(.borderless)
                .font(.caption2)
            }

            ForEach(store.recentHistory.prefix(visibleLimit)) { record in
                HStack(spacing: 8) {
                    outcomeIcon(for: record.outcome)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Text(record.volumeName)
                                .font(.caption.weight(.medium))
                                .lineLimit(1)
                            Text("(\(record.filesystem))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 4)
                            Text(PopoverDateFormatting.relative(record.finishedAt))
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        Text(historySubtitle(for: record))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if case .mounted(let url) = record.outcome {
                        Button("Finder") {
                            store.openInFinder(url)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(.quaternary.opacity(0.25))
                )
            }

            if showAllRecentHistory && store.recentHistory.count > 10 {
                HStack {
                    Spacer()
                    Button(L10n.tr("popover.recent_checks.view_all_settings", default: "View All in Settings…")) {
                        store.requestedSettingsPane = "drivesData"
                        onOpenSettings()
                    }
                    .buttonStyle(.borderless)
                    .font(.caption2)
                }
            }
        }
    }

    @ViewBuilder
    private func outcomeIcon(for outcome: CheckOutcome) -> some View {
        switch outcome {
        case .mounted:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .interrupted:
            Image(systemName: "eject.circle.fill")
                .foregroundStyle(.orange)
        case .failedToMount:
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
        case .unexpectedDisconnect:
            Image(systemName: "bolt.slash.fill")
                .foregroundStyle(.orange)
        }
    }

    private func historySubtitle(for record: CompletedCheckRecord) -> String {
        if case .unexpectedDisconnect = record.outcome {
            return outcomeLabel(for: record.outcome)
        }
        return L10n.text("\(outcomeLabel(for: record.outcome)) · \(MountWatchFormatters.formatElapsed(record.durationSeconds)) · \(MountWatchFormatters.formatBytes(record.totalBytesRead)) read")
    }

    private func outcomeLabel(for outcome: CheckOutcome) -> String {
        switch outcome {
        case .mounted:
            return L10n.text("Mounted cleanly")
        case .interrupted:
            return L10n.text("Disconnected mid-check")
        case .failedToMount:
            return L10n.text("Finished without mounting")
        case .unexpectedDisconnect:
            return L10n.text("Disconnected unexpectedly")
        }
    }

    private var externalStorageSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(L10n.tr("popover.external_storage", default: "External Storage"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                Spacer()

                if store.mountedExternalVolumes.count >= 2 {
                    Button {
                        store.ejectAllExternalDrives()
                    } label: {
                        if store.isEjectingAll {
                            ProgressView().controlSize(.mini)
                        } else {
                            Label(L10n.tr("popover.eject_all", default: "Eject All"), systemImage: "eject.fill")
                                .font(.caption2.weight(.medium))
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(store.isEjectingAll)
                    .help(L10n.text("Safely eject all connected external drives"))
                }

                HStack(spacing: 2) {
                    viewModeButton(mode: .tree, icon: "list.bullet.indent", help: L10n.text("Hardware-to-Volume Tree"))
                    viewModeButton(mode: .list, icon: "list.bullet", help: L10n.text("Flat Drive List"))
                }
                .padding(2)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(.quaternary.opacity(0.45))
                )
            }

            if storageViewMode == .tree {
                let treeNodes = StorageTopologyTreeBuilder.buildTree(
                    hubReports: store.hubReports,
                    externalVolumes: store.externalVolumes,
                    diskStats: store.externalDiskStats,
                    diskLinks: store.externalDiskLinks,
                    activeSessions: store.activeSessions
                )
                StorageTopologyTreeView(
                    store: store,
                    rootNodes: treeNodes,
                    expandedLogDisks: $expandedLogDisks,
                    onRequestReadOnlyMount: { pendingReadOnlyMountVolume = $0 },
                    onRequestUnlock: { unlockingVolume = $0 },
                    onRequestRename: { activeRenameTarget = $0 }
                )
            } else {
                if !store.unmountedExternalVolumes.isEmpty {
                    unmountedVolumesSection
                }
                if !store.mountedExternalVolumes.isEmpty {
                    mountedVolumesSection
                }
                if !store.hubReports.isEmpty {
                    HubAnalysisSectionView(
                        store: store,
                        onRequestRename: { activeRenameTarget = $0 }
                    )
                }
            }
        }
    }

    private func viewModeButton(mode: StorageViewMode, icon: String, help: String) -> some View {
        let isSelected = storageViewMode == mode
        return Button {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
                storageViewModeRaw = mode.rawValue
            }
        } label: {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(isSelected ? .primary : .secondary)
                .frame(width: 22, height: 18)
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(isSelected ? Color(nsColor: .controlBackgroundColor) : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }

    private func toggleLedgerDrawer(forVolumeKey key: String) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
            if expandedLedgerVolumeKeys.contains(key) {
                expandedLedgerVolumeKeys.remove(key)
            } else {
                expandedLedgerVolumeKeys.insert(key)
            }
        }
    }

    private var appVersionLabel: String {
        let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? MountWatchVersion.fallback
        return "MountWatch v\(ver)"
    }

    private var footerView: some View {
        HStack {
            Text(appVersionLabel)
                .font(.caption2)
                .foregroundStyle(.tertiary)
            Spacer()
            Button(L10n.tr("app.quit", default: "Quit")) {
                store.quit()
            }
            .buttonStyle(.borderless)
            .font(.caption)
            .keyboardShortcut("q", modifiers: .command)
        }
    }
}
