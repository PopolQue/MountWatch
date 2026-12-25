import MountWatchCore
import SwiftUI

struct HubAnalysisSectionView: View {
    @Bindable var store: MountWatchStore
    var onRequestRename: ((RenameTarget) -> Void)? = nil
    @State private var expandedHubIDs: Set<String> = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.text("USB Hub Analysis"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            ForEach(store.hubReports) { report in
                let isExpanded = expandedHubIDs.contains(report.id)
                let accent = severityColor(for: report.overallSeverity)

                VStack(alignment: .leading, spacing: 8) {
                    Button {
                        var tx = Transaction()
                        tx.disablesAnimations = true
                        withTransaction(tx) {
                            if isExpanded {
                                expandedHubIDs.remove(report.id)
                            } else {
                                expandedHubIDs.insert(report.id)
                            }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                                .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: isExpanded)
                                .frame(width: 10)

                            Image(systemName: "rectangle.connected.to.line.below")
                                .font(.caption)
                                .foregroundStyle(accent)

                            VStack(alignment: .leading, spacing: 1) {
                                let resolvedName = store.displayName(for: report)
                                let alias = store.customAlias(for: report)
                                Text(resolvedName)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                    .help(alias != nil ? L10n.text("OEM hardware: \(report.displayName)") : report.displayName)

                                let driveCount = report.attachedWholeDiskBSDNames.count
                                let driveWord = driveCount == 1 ? L10n.text("drive") : L10n.text("drives")
                                Text("\(report.macPortLabel ?? L10n.text("USB Hub")) · \(driveCount) \(driveWord) · \(report.powerSummaryText)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }

                            Spacer(minLength: 4)

                            if report.hasOptimizationHint {
                                Text(L10n.text("Optimize"))
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(Color.cyan)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(Color.cyan.opacity(0.15)))
                            }

                            if report.overallSeverity != .ok {
                                Text(report.statusBadgeLabel)
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(accent)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(accent.opacity(0.14)))
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(TactileButtonStyle())
                    .contextMenu {
                        if let onRequestRename {
                            Button(L10n.text("Rename Hub…")) {
                                onRequestRename(
                                    RenameTarget(
                                        id: "hub-\(report.effectiveHardwareKey)",
                                        kind: .hub(hardwareKey: report.effectiveHardwareKey),
                                        originalName: report.displayName,
                                        currentAlias: store.customAlias(for: report)
                                    )
                                )
                            }
                        }
                        if store.customAlias(for: report) != nil {
                            Button(L10n.text("Reset Name")) {
                                store.removeCustomHubName(forHardwareKey: report.effectiveHardwareKey)
                            }
                        }
                        Divider()
                        Button(L10n.text("Copy Hub Report")) {
                            store.copyHubReport(report)
                        }
                    }

                    if !isExpanded && report.overallSeverity == .critical,
                       let criticalFinding = report.findings.first(where: { $0.severity == .critical }) {
                        Label(criticalFinding.title, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.red)
                            .lineLimit(1)
                    }

                    if isExpanded {
                        expandedBody(for: report)
                    }
                }
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(.quaternary.opacity(0.35))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(
                            report.overallSeverity == .critical ? Color.red.opacity(0.35) : Color.primary.opacity(0.06),
                            lineWidth: report.overallSeverity == .critical ? 1 : 0.5
                        )
                )
            }
        }
    }

    @ViewBuilder
    private func expandedBody(for report: USBHubReport) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()

            // Power & Bus Fault Summary
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Label(report.powerMode.detailLabel, systemImage: report.powerMode.isBusPowered ? "bolt.badge.exclamationmark" : "bolt.fill")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(powerLabelColor(for: report))
                    Spacer()
                    Text(report.powerSummaryText)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                if let utilization = report.powerUtilizationFraction {
                    ProgressView(value: utilization)
                        .tint(powerProgressTint(for: report))
                }

                if let note = report.earlierFaultsNote {
                    Text(note)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .help(L10n.text("Counted by macOS before MountWatch was watching, or more than a day ago. Not a current problem."))
                }

                HStack(spacing: 8) {
                    Label(
                        report.totalFaults.compactSummary,
                        systemImage: report.totalFaults.totalFaults > 0 ? "exclamationmark.octagon.fill" : "checkmark.shield"
                    )
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(report.totalFaults.totalFaults > 0 ? .red : .green)

                    if report.displayPortCapable {
                        Text(report.displayPortActive ? L10n.text("· DP Alt-Mode Active") : L10n.text("· DP Alt-Mode Ready"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    if let plugs = report.plugEventCount, plugs > 0 {
                        Text(L10n.text("· \(plugs) plugs"))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }
                }
            }

            // Device Topology Tree
            if !report.rootNodes.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.text("Port Topology"))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)

                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(report.rootNodes) { node in
                            topologyNodeRow(node, depth: 0)
                        }
                    }
                    .padding(6)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.primary.opacity(0.03))
                    )
                }
            }

            // Findings & Recommendations
            if !report.findings.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(report.findings) { finding in
                        let color = finding.isOptimization ? Color.cyan : severityColor(for: finding.severity)
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: finding.isOptimization ? "arrow.left.arrow.right.circle.fill" : (finding.severity == .ok ? "info.circle.fill" : "exclamationmark.triangle.fill"))
                                .font(.caption2)
                                .foregroundStyle(color)
                                .padding(.top, 1)

                            VStack(alignment: .leading, spacing: 1) {
                                Text(finding.title)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle((finding.severity == .ok && !finding.isOptimization) ? .primary : color)
                                Text(finding.detail)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
            }

            // Footer Copy Button
            HStack {
                Spacer()
                let copyID = "hub-\(report.id)"
                Button {
                    store.copyHubReport(report)
                } label: {
                    Label(
                        store.copiedFeedbackID == copyID ? L10n.text("Copied") : L10n.text("Copy Hub Report"),
                        systemImage: store.copiedFeedbackID == copyID ? "checkmark" : "doc.on.doc"
                    )
                    .font(.caption2.weight(.medium))
                }
                .buttonStyle(TactileButtonStyle())
            }
        }
    }

    private func topologyNodeRow(_ node: USBHubDeviceNode, depth: Int) -> AnyView {
        AnyView(
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    if node.isStorageDrive {
                        Image(systemName: "externaldrive.fill")
                            .font(.caption2)
                            .foregroundStyle(node.isDegradedUSB2 ? .orange : Color.accentColor)
                    } else if node.isHub {
                        Image(systemName: "point.3.connected.trianglepath.dotted")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    } else {
                        Image(systemName: "circle.fill")
                            .font(.system(size: 5))
                            .foregroundStyle(.tertiary)
                            .frame(width: 11)
                    }

                    Text(node.volumeDisplayName ?? node.name)
                        .font(.caption2.weight(node.isStorageDrive || node.isHub ? .medium : .regular))
                        .foregroundStyle(node.isStorageDrive || node.isHub ? .primary : .secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if let bsd = node.wholeDiskBSDName {
                        Text(bsd)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(.quaternary.opacity(0.6)))
                    } else if node.isHub, let occ = node.occupiedPortCount, let total = node.hubPortCount {
                        Text(L10n.text("\(occ)/\(total) ports"))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }

                    Spacer(minLength: 4)

                    HStack(spacing: 4) {
                        if let speed = node.speedLabel {
                            Text(speed)
                                .foregroundStyle(node.isDegradedUSB2 && node.isStorageDrive ? .orange : .secondary)
                        }
                        if let alloc = node.allocatedMilliAmps {
                            if node.isStorageDrive, let limit = node.portLimitMilliAmps, limit > 0, limit <= 500 {
                                Text("· \(alloc)/\(limit) mA")
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("· \(alloc) mA")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .font(.caption2.monospacedDigit())
                    .lineLimit(1)
                }
                .padding(.leading, CGFloat(depth) * 12)

                ForEach(node.children) { child in
                    topologyNodeRow(child, depth: depth + 1)
                }
            }
        )
    }

    private func powerLabelColor(for report: USBHubReport) -> Color {
        if report.powerBudgetSeverity == .critical {
            return .red
        }
        let hasPowerCaution = report.powerBudgetSeverity == .caution
            || report.findings.contains(where: { $0.code == "bus_powered_multi_drive" || $0.code == "power_budget_high" })
        return hasPowerCaution ? .orange : .secondary
    }

    private func powerProgressTint(for report: USBHubReport) -> Color {
        if report.powerBudgetSeverity == .critical {
            return .red
        }
        let hasPowerCaution = report.powerBudgetSeverity == .caution
            || report.findings.contains(where: { $0.code == "bus_powered_multi_drive" || $0.code == "power_budget_high" })
        return hasPowerCaution ? .orange : .accentColor
    }

    private func severityColor(for severity: DriveHealthStatus.Severity) -> Color {
        switch severity {
        case .ok:
            return .green
        case .caution:
            return .orange
        case .critical:
            return .red
        }
    }
}
