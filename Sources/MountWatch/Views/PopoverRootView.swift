import MountWatchCore
import SwiftUI

struct PopoverRootView: View {
    @Bindable var store: MountWatchStore
    @State private var showSettings = false
    @State private var expandedLogDisks: Set<String> = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerView

            if !store.activeSessions.isEmpty {
                ForEach(store.activeSessions) { session in
                    ActiveCheckCardView(
                        session: session,
                        isSleepPrevented: store.isSleepPrevented,
                        copiedFeedbackID: store.copiedFeedbackID,
                        logs: store.logsByDisk[session.partitionBSDName] ?? [],
                        isLoadingLogs: store.loadingLogsForDisk.contains(session.partitionBSDName),
                        onRefreshLogs: {
                            store.loadSystemLogs(
                                partitionBSDName: session.partitionBSDName,
                                wholeDiskBSDName: session.wholeDiskBSDName,
                                isSimulated: session.isSimulated
                            )
                        },
                        onCopyDiagnostics: {
                            store.copyToClipboard(
                                session.diagnosticSummary,
                                feedbackID: "diag-\(session.id)"
                            )
                        },
                        onFinishSimulated: session.isSimulated
                            ? { outcome in store.completeSimulation(with: outcome) }
                            : nil
                    )
                }
            } else {
                idleBannerView
            }

            if !store.unmountedExternalVolumes.isEmpty {
                unmountedVolumesSection
            }

            if !store.mountedExternalVolumes.isEmpty {
                mountedVolumesSection
            }

            if !store.recentHistory.isEmpty {
                historySection
            }

            settingsAccordionSection

            Divider()
            footerView
        }
        .padding(14)
        .frame(width: 368)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func toggleSettings() {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
            showSettings.toggle()
        }
    }

    private var settingsAccordionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: toggleSettings) {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(showSettings ? 90 : 0))
                        .frame(width: 12)

                    Text("Settings & Simulation")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)

                    Spacer()

                    if store.isSimulationActive {
                        Text("Demo Active")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.purple)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(.purple.opacity(0.14)))
                    } else {
                        Text("Demo")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showSettings {
                SettingsSectionView(store: store)
                    .transition(.opacity)
            }
        }
    }

    private var headerView: some View {
        HStack {
            HStack(spacing: 8) {
                Image(systemName: store.menuBarSymbolName)
                    .font(.title3)
                    .foregroundStyle(store.activeSessions.isEmpty ? Color.secondary : Color.accentColor)
                VStack(alignment: .leading, spacing: 1) {
                    Text("MountWatch")
                        .font(.headline)
                    Text(statusSubtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            HStack(spacing: 10) {
                Button(action: toggleSettings) {
                    Image(systemName: showSettings ? "gearshape.fill" : "gearshape")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .help("Toggle Settings & Simulation")

                Button {
                    store.refreshNow()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .help("Refresh disk and fsck state")
            }
        }
    }

    private var statusSubtitle: String {
        if !store.activeSessions.isEmpty {
            let count = store.activeSessions.count
            return "\(count) active filesystem \(count == 1 ? "check" : "checks")"
        }
        if !store.unmountedExternalVolumes.isEmpty {
            return "External volume unmounted"
        }
        let mountedCount = store.mountedExternalVolumes.count
        if mountedCount > 0 {
            return "\(mountedCount) external \(mountedCount == 1 ? "volume" : "volumes") mounted"
        }
        return "Watching for background fsck checks"
    }

    private var idleBannerView: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .font(.title3)
                .foregroundStyle(.green)
            VStack(alignment: .leading, spacing: 2) {
                Text("No background fsck running")
                    .font(.subheadline.weight(.medium))
                Text("MountWatch automatically surfaces silent pre-mount repairs when you plug in an external drive.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(.quaternary.opacity(0.35))
        )
    }

    private var unmountedVolumesSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Unmounted External Partitions")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            ForEach(store.unmountedExternalVolumes) { volume in
                let stats = store.externalDiskStats[volume.wholeDiskBSDName]
                let link = store.externalDiskLinks[volume.wholeDiskBSDName]
                let isMounting = store.mountingReadOnlyIDs.contains(volume.bsdName)
                let showLog = expandedLogDisks.contains(volume.bsdName)

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(volume.displayName)
                                .font(.subheadline.weight(.medium))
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
                            Text("IOKit: \(stats.totalErrors) errors · \(stats.totalRetries) retries")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(stats.totalErrors > 0 ? .red : .secondary)
                        }
                        if let link {
                            Text("· \(link.badgeText)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(link.isDegradedUSB2 ? .orange : .secondary)
                        }
                    }

                    if let roMessage = store.readOnlyMountMessageByVolume[volume.bsdName] {
                        Text(roMessage)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    HStack(spacing: 6) {
                        Button {
                            store.mountReadOnly(volume)
                        } label: {
                            if isMounting {
                                ProgressView().controlSize(.mini)
                            } else {
                                Text("Mount Read-Only")
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.mini)
                        .disabled(isMounting)

                        let cmdID = "ro-\(volume.bsdName)"
                        Button(store.copiedFeedbackID == cmdID ? "Copied" : "Copy Cmd") {
                            store.copyToClipboard(
                                "diskutil mount readOnly /dev/\(volume.bsdName)",
                                feedbackID: cmdID
                            )
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)

                        Button(showLog ? "Hide Log" : "Log") {
                            if showLog {
                                expandedLogDisks.remove(volume.bsdName)
                            } else {
                                expandedLogDisks.insert(volume.bsdName)
                                store.loadSystemLogs(
                                    partitionBSDName: volume.bsdName,
                                    wholeDiskBSDName: volume.wholeDiskBSDName,
                                    isSimulated: false
                                )
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)

                        Button("Disk Utility") {
                            store.openDiskUtility()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }

                    if showLog {
                        SystemLogDrawerView(
                            entries: store.logsByDisk[volume.bsdName] ?? [],
                            isLoading: store.loadingLogsForDisk.contains(volume.bsdName),
                            onRefresh: {
                                store.loadSystemLogs(
                                    partitionBSDName: volume.bsdName,
                                    wholeDiskBSDName: volume.wholeDiskBSDName,
                                    isSimulated: false
                                )
                            }
                        )
                    }
                }
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(.orange.opacity(0.10))
                )
            }
        }
    }

    private var mountedVolumesSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Connected External Volumes")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            ForEach(store.mountedExternalVolumes) { volume in
                let stats = store.externalDiskStats[volume.wholeDiskBSDName]
                let link = store.externalDiskLinks[volume.wholeDiskBSDName]
                let baseline = store.baseline(for: volume)
                let isEjecting = store.ejectingVolumeIDs.contains(volume.bsdName)
                let blockerInfo = store.ejectBlockersByVolume[volume.bsdName]
                let smartResult = store.smartResultsByDisk[volume.wholeDiskBSDName]
                let isLoadingSmart = store.loadingSmartForDisk.contains(volume.wholeDiskBSDName)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Image(systemName: "externaldrive.fill")
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 5) {
                                Text(volume.displayName)
                                    .font(.caption.weight(.medium))
                                if volume.isNonJournaled && store.settings.showNonJournaledReminder {
                                    Text("eject safely")
                                        .font(.caption2)
                                        .foregroundStyle(.orange)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Capsule().fill(.orange.opacity(0.12)))
                                }
                            }
                            HStack(spacing: 4) {
                                Text("\((volume.filesystemKind ?? "disk").uppercased()) · \(MountWatchFormatters.formatBytes(volume.mediaSizeBytes))")
                                if let stats, stats.totalErrors > 0 {
                                    Text("· \(stats.totalErrors) I/O errors")
                                        .foregroundStyle(.red)
                                } else if stats != nil {
                                    Text("· 0 errors")
                                        .foregroundStyle(.green)
                                }
                            }
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)

                            if link != nil || baseline != nil {
                                HStack(spacing: 6) {
                                    if let link {
                                        Text(link.badgeText)
                                            .foregroundStyle(link.isDegradedUSB2 ? .orange : .secondary)
                                    }
                                    if let baseline {
                                        Text("· \(baseline.checkCount) \(baseline.checkCount == 1 ? "check" : "checks")")
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                                .font(.caption2.monospacedDigit())
                            }
                        }
                        Spacer(minLength: 4)

                        HStack(spacing: 4) {
                            if let url = volume.volumePath {
                                Button("Open") {
                                    store.openInFinder(url)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }

                            Button {
                                store.inspectSmart(forWholeDisk: volume.wholeDiskBSDName)
                            } label: {
                                if isLoadingSmart {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Text("SMART")
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .disabled(isLoadingSmart)
                            .help("Inspect S.M.A.R.T. health")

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
                            .help("Safely eject \(volume.displayName)")
                        }
                    }

                    if let blockerInfo {
                        ejectBlockerView(volume: volume, message: blockerInfo.message, blockers: blockerInfo.blockers)
                    }

                    if let smartResult {
                        smartResultView(wholeDiskBSDName: volume.wholeDiskBSDName, result: smartResult)
                    }
                }
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(.quaternary.opacity(0.28))
                )
            }
        }
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Recent Checks")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Clear") {
                    store.clearHistory()
                }
                .buttonStyle(.borderless)
                .font(.caption2)
            }

            ForEach(store.recentHistory.prefix(3)) { record in
                HStack(spacing: 8) {
                    outcomeIcon(for: record.outcome)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 4) {
                            Text(record.volumeName)
                                .font(.caption.weight(.medium))
                            Text("(\(record.filesystem))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Text("\(outcomeLabel(for: record.outcome)) · \(MountWatchFormatters.formatElapsed(record.durationSeconds)) · \(MountWatchFormatters.formatBytes(record.totalBytesRead)) read")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if case .mounted(let url) = record.outcome, !record.isSimulated {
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

    private func outcomeLabel(for outcome: CheckOutcome) -> String {
        switch outcome {
        case .mounted:
            return "Mounted cleanly"
        case .interrupted:
            return "Disconnected mid-check"
        case .failedToMount:
            return "Finished without mounting"
        case .unexpectedDisconnect:
            return "Disconnected unexpectedly"
        }
    }

    private func ejectBlockerView(volume: DiskVolumeInfo, message: String, blockers: [EjectBlocker]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Label("Eject blocked", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.orange)
                Spacer()
                Button("Retry") {
                    store.eject(volume)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                Button("Dismiss") {
                    store.dismissEjectBlockers(for: volume.bsdName)
                }
                .buttonStyle(.borderless)
                .font(.caption2)
            }

            if blockers.isEmpty {
                Text(message)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(blockers.prefix(4)) { blocker in
                    HStack(spacing: 6) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("\(blocker.processName) (PID \(blocker.pid))")
                                .font(.caption2.weight(.medium))
                            if let firstPath = blocker.openPaths.first {
                                Text(firstPath)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                        Spacer()
                        Button("Reveal") {
                            store.revealBlockerApp(pid: blocker.pid)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }
            }
        }
        .padding(6)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(.orange.opacity(0.10))
        )
    }

    private func smartResultView(wholeDiskBSDName: String, result: SmartCtlResult) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("S.M.A.R.T. (\(wholeDiskBSDName))")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Dismiss") {
                    store.dismissSmart(forWholeDisk: wholeDiskBSDName)
                }
                .buttonStyle(.borderless)
                .font(.caption2)
            }

            switch result {
            case .report(let report):
                HStack(spacing: 6) {
                    Circle()
                        .fill(report.passed == false ? .red : .green)
                        .frame(width: 6, height: 6)
                    Text(report.summary)
                        .font(.caption2.monospacedDigit())
                }
            case .notInstalled:
                HStack(spacing: 6) {
                    Text("Install smartmontools for deep S.M.A.R.T. metrics:")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    let brewID = "brew-smart-\(wholeDiskBSDName)"
                    Button(store.copiedFeedbackID == brewID ? "Copied" : "Copy brew cmd") {
                        store.copyToClipboard("brew install smartmontools", feedbackID: brewID)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            case .unsupported(let reason):
                Text(reason)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(6)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(.quaternary.opacity(0.35))
        )
    }

    private var footerView: some View {
        HStack {
            Text("Zero-sudo · DiskArbitration + IOKit")
                .font(.caption2)
                .foregroundStyle(.tertiary)
            Spacer()
            Button("Settings…") {
                openWindow(id: "settings")
                NSApplication.shared.activate()
            }
            .buttonStyle(.borderless)
            .font(.caption)

            Text("·")
                .font(.caption2)
                .foregroundStyle(.tertiary)

            Button("Quit") {
                store.quit()
            }
            .buttonStyle(.borderless)
            .font(.caption)
        }
    }
}
