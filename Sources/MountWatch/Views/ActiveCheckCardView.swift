import MountWatchCore
import SwiftUI

struct ActiveCheckCardView: View {
    let session: ActiveCheckSession
    let isSleepPrevented: Bool
    let copiedFeedbackID: String?
    let hubReport: USBHubReport?
    let logs: [SystemLogEntry]
    let isLoadingLogs: Bool
    let onRefreshLogs: () -> Void
    let onCopyLogs: () -> Void
    let onCopyDiagnostics: () -> Void
    let onFinishSimulated: ((CheckOutcome) -> Void)?

    @State private var showLogs = false

    private var accentColor: Color {
        switch session.health.severity {
        case .ok:
            return .green
        case .caution:
            return .orange
        case .critical:
            return .red
        }
    }

    private var bannerColor: Color {
        session.health.severity == .critical ? .red : .orange
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Do-not-unplug warning banner
            HStack(spacing: 8) {
                Image(systemName: session.health.severity == .critical ? "exclamationmark.triangle.fill" : "exclamationmark.shield.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(bannerColor)

                VStack(alignment: .leading, spacing: 1) {
                    Text("Do not unplug — macOS is checking this volume")
                        .font(.caption.weight(.semibold))
                    Text("Triggered \(session.process.isSystemTriggered ? "automatically by macOS" : "manually") · \(session.process.executableName) (\(session.process.mode.displayLabel))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(8)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(bannerColor.opacity(0.12))
            )

            // Drive & partition header
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(session.displayVolumeName)
                            .font(.headline)
                        if session.isSimulated {
                            Text("SIMULATED")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(.purple.opacity(0.18)))
                                .foregroundStyle(.purple)
                        }
                    }
                    Text("\(session.volume?.hardwareSubtitle ?? session.wholeDiskBSDName) · \(session.filesystemLabel) · /dev/\(session.partitionBSDName)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                if let size = session.volume?.mediaSizeBytes, size > 0 {
                    Text(MountWatchFormatters.formatBytes(size))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            // Hardware health badge
            HStack(spacing: 8) {
                Circle()
                    .fill(accentColor)
                    .frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 1) {
                    Text(session.health.headline)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(accentColor)
                    Text(session.health.detail)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(8)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(accentColor.opacity(0.10))
            )

            // Learned ETA progress bar (when prior baseline exists)
            if let est = session.estimatedProgress {
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: est.fraction)
                        .tint(accentColor)
                    HStack {
                        Text("~\(MountWatchFormatters.formatBytes(session.bytesScanned)) / ~\(MountWatchFormatters.formatBytes(est.expectedTotalBytes))")
                        Spacer()
                        if let rem = est.estimatedRemainingSeconds {
                            Text("~\(MountWatchFormatters.formatElapsed(rem)) left (est.)")
                        } else {
                            Text("Based on \(est.basedOnCheckCount) prior \(est.basedOnCheckCount == 1 ? "check" : "checks")")
                        }
                    }
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
            }

            // Live 2x2 metrics grid
            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 8),
                    GridItem(.flexible(), spacing: 8),
                ],
                spacing: 8
            ) {
                metricTile(
                    label: "Throughput",
                    value: session.readBytesPerSecond > 0
                        ? MountWatchFormatters.formatSpeed(session.readBytesPerSecond)
                        : (session.writeBytesPerSecond > 0 ? MountWatchFormatters.formatSpeed(session.writeBytesPerSecond) : "0 B/s"),
                    subvalue: session.writeBytesPerSecond > 0 ? "+\(MountWatchFormatters.formatSpeed(session.writeBytesPerSecond)) write" : "Read rate"
                )
                metricTile(
                    label: "Data Scanned",
                    value: MountWatchFormatters.formatBytes(session.bytesScanned),
                    subvalue: session.bytesWritten > 0 ? "\(MountWatchFormatters.formatBytes(session.bytesWritten)) repaired" : "Since attach"
                )
                metricTile(
                    label: "Elapsed",
                    value: MountWatchFormatters.formatElapsed(session.process.elapsedSeconds),
                    subvalue: String(format: "CPU %.1f%% · PID %d", session.process.cpuPercent, session.process.pid)
                )
                metricTile(
                    label: "Activity",
                    value: "\(Int(session.iops.rounded())) IOPS",
                    subvalue: "State \(session.process.processState)"
                )
            }

            // 60s throughput sparkline
            ThroughputSparklineView(samples: session.throughputHistory, tint: accentColor)

            // Footer pills & copy action
            HStack(spacing: 6) {
                if isSleepPrevented {
                    Label("Sleep off", systemImage: "moon.zzz.fill")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(.quaternary.opacity(0.6)))
                }

                if let link = session.linkInfo {
                    Label(link.badgeText, systemImage: link.isDegradedUSB2 ? "exclamationmark.triangle.fill" : "cable.connector")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(link.isDegradedUSB2 ? .orange : .secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(
                            Capsule().fill(link.isDegradedUSB2 ? Color.orange.opacity(0.14) : Color.secondary.opacity(0.12))
                        )
                        .lineLimit(1)
                        .help(link.hubTooltip ?? link.badgeText)
                }

                Spacer(minLength: 4)

                let diagID = "diag-\(session.id)"
                Button(action: onCopyDiagnostics) {
                    Label(
                        copiedFeedbackID == diagID ? "Copied" : "Diagnostics",
                        systemImage: copiedFeedbackID == diagID ? "checkmark" : "doc.on.doc"
                    )
                    .font(.caption2.weight(.medium))
                }
                .buttonStyle(TactileButtonStyle())
            }

            // Expandable live system log drawer
            if let hubReport,
               hubReport.overallSeverity == .critical || hubReport.attachedWholeDiskBSDNames.count >= 2 {
                let isCritical = hubReport.overallSeverity == .critical
                let message = isCritical
                    ? "Hub bus faults on \(hubReport.macPortLabel ?? hubReport.displayName): \(hubReport.totalFaults.compactSummary)"
                    : "Shared hub \(hubReport.macPortLabel ?? hubReport.displayName) (\(hubReport.attachedWholeDiskBSDNames.count) drives) — do not unplug hub"
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption2)
                    .foregroundStyle(isCritical ? .red : .orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            AccordionRowButton(
                title: "System Log",
                isExpanded: $showLogs,
                onToggle: { expanded in
                    if expanded && logs.isEmpty {
                        onRefreshLogs()
                    }
                }
            ) {
                if !logs.isEmpty {
                    Text("\(logs.count)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }

            if showLogs {
                SystemLogDrawerView(
                    entries: logs,
                    isLoading: isLoadingLogs,
                    copiedFeedback: copiedFeedbackID == "log-\(session.partitionBSDName)",
                    onCopy: onCopyLogs,
                    onRefresh: onRefreshLogs
                )
                .transition(.opacity.combined(with: .scale(scale: 0.98)))
            }

            if session.isSimulated, let onFinishSimulated {
                Divider()
                HStack(spacing: 6) {
                    Text("End Demo:")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Button("Mount") {
                        onFinishSimulated(.mounted(URL(fileURLWithPath: "/Volumes/Portable 2TB")))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)

                    Button("Unplug") {
                        onFinishSimulated(.interrupted)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)

                    Button("Fail Mount") {
                        onFinishSimulated(.failedToMount)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(.background.secondary)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(accentColor.opacity(0.28), lineWidth: 1)
        )
    }

    private func metricTile(label: String, value: String, subvalue: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(.subheadline, design: .default).weight(.semibold).monospacedDigit())
                .lineLimit(1)
            Text(subvalue)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(.quaternary.opacity(0.35))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
        )
    }
}
