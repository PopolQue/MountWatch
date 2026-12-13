import MountWatchCore
import SwiftUI

struct PopoverRootView: View {
    @Bindable var store: MountWatchStore
    @State private var showSettings = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerView

            if !store.activeSessions.isEmpty {
                ForEach(store.activeSessions) { session in
                    ActiveCheckCardView(
                        session: session,
                        isSleepPrevented: store.isSleepPrevented,
                        copiedFeedbackID: store.copiedFeedbackID,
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

                    if let stats {
                        Text("IOKit: \(stats.totalErrors) errors · \(stats.totalRetries) retries")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(stats.totalErrors > 0 ? .red : .secondary)
                    }

                    HStack(spacing: 6) {
                        let cmdID = "ro-\(volume.bsdName)"
                        Button(store.copiedFeedbackID == cmdID ? "Copied Command" : "Copy Read-Only Mount") {
                            store.copyToClipboard(
                                "diskutil mount readOnly /dev/\(volume.bsdName)",
                                feedbackID: cmdID
                            )
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)

                        Button("Disk Utility") {
                            store.openDiskUtility()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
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
                HStack(spacing: 8) {
                    Image(systemName: "externaldrive.fill")
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(volume.displayName)
                            .font(.caption.weight(.medium))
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
                    }
                    Spacer()
                    if let url = volume.volumePath {
                        Button("Open") {
                            store.openInFinder(url)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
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
        }
    }

    private var footerView: some View {
        HStack {
            Text("Zero-sudo · DiskArbitration + IOKit")
                .font(.caption2)
                .foregroundStyle(.tertiary)
            Spacer()
            Button("Quit") {
                store.quit()
            }
            .buttonStyle(.borderless)
            .font(.caption)
        }
    }
}
