import MountWatchCore
import SwiftUI

struct StorageTopologyTreeView: View {
    @Bindable var store: MountWatchStore
    let rootNodes: [StorageTreeNode]
    @Binding var expandedLogDisks: Set<String>
    let onRequestReadOnlyMount: (DiskVolumeInfo) -> Void
    let onRequestUnlock: (DiskVolumeInfo) -> Void
    let onRequestRename: (RenameTarget) -> Void

    @State private var expandedSubHubIDs: Set<String> = []
    @State private var collapsedSubHubIDs: Set<String> = []
    @State private var expandedHubFindingIDs: Set<String> = []
    @State private var expandedLedgerVolumeKeys: Set<String> = []
    @State private var pulsePhase = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var hasActiveScan: Bool {
        rootNodes.contains { nodeContainsActiveScan($0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(rootNodes) { root in
                VStack(alignment: .leading, spacing: 4) {
                    treeBranch(
                        node: root,
                        depth: 0,
                        ancestorPipes: [],
                        isLastChild: true
                    )
                }
                .padding(9)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(.quaternary.opacity(0.26))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(
                            root.pipeStyle == .fault ? Color.red.opacity(0.32) : Color.primary.opacity(0.07),
                            lineWidth: root.pipeStyle == .fault ? 1 : 0.5
                        )
                )
            }
        }
        .onAppear {
            updatePulseAnimation()
        }
        .onChange(of: hasActiveScan) { _, _ in
            updatePulseAnimation()
        }
    }

    private func updatePulseAnimation() {
        guard hasActiveScan && !reduceMotion else {
            pulsePhase = false
            return
        }
        pulsePhase = false
        withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
            pulsePhase = true
        }
    }

    private func nodeContainsActiveScan(_ node: StorageTreeNode) -> Bool {
        if node.pipeStyle == .activeScan { return true }
        return node.children.contains { nodeContainsActiveScan($0) }
    }

    private func isNodeExpanded(_ node: StorageTreeNode) -> Bool {
        switch node.kind {
        case .subHub:
            if node.isAutoExpanded {
                return !collapsedSubHubIDs.contains(node.id)
            } else {
                return expandedSubHubIDs.contains(node.id)
            }
        default:
            return true
        }
    }

    private func toggleSubHub(_ node: StorageTreeNode) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
            if node.isAutoExpanded {
                if collapsedSubHubIDs.contains(node.id) {
                    collapsedSubHubIDs.remove(node.id)
                } else {
                    collapsedSubHubIDs.insert(node.id)
                }
            } else {
                if expandedSubHubIDs.contains(node.id) {
                    expandedSubHubIDs.remove(node.id)
                } else {
                    expandedSubHubIDs.insert(node.id)
                }
            }
        }
    }

    private func treeBranch(
        node: StorageTreeNode,
        depth: Int,
        ancestorPipes: [SignalPipeStyle?],
        isLastChild: Bool
    ) -> AnyView {
        let expanded = isNodeExpanded(node)
        let visibleChildren = expanded ? node.children : []
        let nextAncestorPipes: [SignalPipeStyle?] = depth == 0
            ? []
            : ancestorPipes + [isLastChild ? nil : siblingRailStyle(ancestorLast: ancestorPipes.last ?? nil, current: node.pipeStyle)]

        return AnyView(
            VStack(alignment: .leading, spacing: 0) {
                rowContent(node: node, depth: depth, isExpanded: expanded)
                    .padding(.leading, depth == 0 ? (visibleChildren.isEmpty ? 0 : 14) : CGFloat(depth) * 14)
                    .padding(.vertical, 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(alignment: .leading) {
                        if depth == 0 && !visibleChildren.isEmpty {
                            SignalRootAnchor(pipeStyle: node.pipeStyle, pulsePhase: pulsePhase)
                        } else {
                            SignalPipeGutter(
                                depth: depth,
                                ancestorPipes: ancestorPipes,
                                nodePipe: node.pipeStyle,
                                isLastChild: isLastChild,
                                pulsePhase: pulsePhase
                            )
                        }
                    }

                ForEach(Array(visibleChildren.enumerated()), id: \.element.id) { index, child in
                    treeBranch(
                        node: child,
                        depth: depth + 1,
                        ancestorPipes: nextAncestorPipes,
                        isLastChild: index == visibleChildren.count - 1
                    )
                }

                if case .hubEnclosure(let report) = node.kind {
                    if expandedHubFindingIDs.contains(report.id) {
                        hubFindingsDrawer(for: report)
                            .padding(.top, 6)
                    } else if report.overallSeverity == .critical,
                              let critical = report.findings.first(where: { $0.severity == .critical }) {
                        Text(critical.title)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.red)
                            .lineLimit(1)
                            .padding(.top, 4)
                    } else if let optFinding = report.findings.first(where: \.isOptimization) {
                        HStack(alignment: .top, spacing: 5) {
                            Text(L10n.text("Optimize"))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Color.cyan)
                            Text(optFinding.detail)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        .padding(.top, 5)
                    }
                }
            }
        )
    }

    private func siblingRailStyle(ancestorLast: SignalPipeStyle?, current: SignalPipeStyle) -> SignalPipeStyle {
        if let ancestorLast, ancestorLast > current {
            return ancestorLast
        }
        return current
    }

    @ViewBuilder
    private func rowContent(node: StorageTreeNode, depth: Int, isExpanded: Bool) -> some View {
        switch node.kind {
        case .macPort(let portLabel, let totalMilliAmps, let limitMilliAmps):
            HStack(spacing: 6) {
                Text(portLabel)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let totalMilliAmps {
                    let totalText = formatMilliAmps(totalMilliAmps)
                    if let limitMilliAmps, limitMilliAmps > 0 {
                        Text("\(totalText) / \(formatMilliAmps(limitMilliAmps)) mA")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    } else {
                        Text("\(totalText) mA")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.bottom, 2)

        case .hubEnclosure(let report):
            let showFindings = expandedHubFindingIDs.contains(report.id)
            let badgeColor = severityColor(for: report.overallSeverity)
            let resolvedHubName = store.displayName(for: report)
            let hubAlias = store.customAlias(for: report)
            let mountedOnHub = mountedVolumes(onHub: report)
            let isEjectingHub = store.ejectingHubIDs.contains(report.id)

            HStack(spacing: 4) {
                Button {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                        if showFindings {
                            expandedHubFindingIDs.remove(report.id)
                        } else {
                            expandedHubFindingIDs.insert(report.id)
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(resolvedHubName)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        Text("[\(powerTag(for: report.powerMode))]")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        if report.hasOptimizationHint {
                            Text(L10n.text("Optimize"))
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(Color.cyan)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Color.cyan.opacity(0.15)))
                        }

                        if report.overallSeverity != .ok {
                            Text(report.statusBadgeLabel)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(badgeColor)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(badgeColor.opacity(0.14)))
                        }

                        Image(systemName: showFindings ? "chevron.down" : "chevron.right")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(TactileButtonStyle())
                .help(hubAlias != nil ? L10n.text("OEM hardware: \(report.displayName)") : report.displayName)

                if mountedOnHub.count >= 2 {
                    Button {
                        store.ejectHub(report)
                    } label: {
                        if isEjectingHub {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "eject.fill")
                                .font(.system(size: 9))
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(isEjectingHub || store.isEjectingAll)
                    .help(L10n.text("Safely eject all \(mountedOnHub.count) drives on \(resolvedHubName)"))
                    .accessibilityLabel(L10n.text("Eject all drives on \(resolvedHubName)"))
                }
            }
            .contextMenu {
                if !mountedOnHub.isEmpty {
                    Button(L10n.text("Eject All on Hub (\(mountedOnHub.count))")) {
                        store.ejectHub(report)
                    }
                    .disabled(isEjectingHub || store.isEjectingAll)
                    Divider()
                }
                Button(L10n.text("Rename Hub…")) {
                    onRequestRename(
                        RenameTarget(
                            id: "hub-\(report.effectiveHardwareKey)",
                            kind: .hub(hardwareKey: report.effectiveHardwareKey),
                            originalName: report.displayName,
                            currentAlias: hubAlias
                        )
                    )
                }
                if hubAlias != nil {
                    Button(L10n.text("Reset Name")) {
                        store.removeCustomHubName(forHardwareKey: report.effectiveHardwareKey)
                    }
                }
                Divider()
                Button(L10n.text("Copy Hub Report")) {
                    store.copyHubReport(report)
                }
            }

        case .usbRootLane(let label, _):
            Text(label)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)

        case .subHub(let name, let speedLabel, let occupied, let total, let isBottleneck, _):
            Button {
                toggleSubHub(node)
            } label: {
                HStack(spacing: 5) {
                    var summaryParts: [String] = []
                    let _ = {
                        if let speedLabel { summaryParts.append(speedLabel) }
                        if let occupied, let total { summaryParts.append(L10n.text("\(occupied)/\(total) ports")) }
                    }()
                    let suffix = summaryParts.isEmpty ? "" : " (\(summaryParts.joined(separator: " · ")))"

                    Text("\(name)\(suffix)")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if !isExpanded {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }

                    Spacer(minLength: 4)

                    if isBottleneck {
                        Text(L10n.text("Bottleneck"))
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(.orange.opacity(0.14)))
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(TactileButtonStyle())

        case .physicalDisk(
            let wholeDiskBSDName,
            let displayName,
            let hardwareSubtitle,
            let speedLabel,
            let isDegradedUSB2,
            let allocatedMilliAmps,
            let portLimitMilliAmps,
            let portNumber,
            let isSuperSpeedSlot,
            let mediaSizeBytes,
            let stats,
            let link,
            let volumes,
            let activeSession
        ):
            physicalDiskRow(
                wholeDiskBSDName: wholeDiskBSDName,
                displayName: displayName,
                hardwareSubtitle: hardwareSubtitle,
                speedLabel: speedLabel,
                isDegradedUSB2: isDegradedUSB2,
                allocatedMilliAmps: allocatedMilliAmps,
                portLimitMilliAmps: portLimitMilliAmps,
                portNumber: portNumber,
                isSuperSpeedSlot: isSuperSpeedSlot,
                mediaSizeBytes: mediaSizeBytes,
                stats: stats,
                link: link,
                volumes: volumes,
                activeSession: activeSession
            )

        case .volumeLeaf(let volume, let activeSession):
            volumeLeafRow(volume: volume, activeSession: activeSession)

        case .peripheral(let name, let speedLabel, let allocatedMilliAmps):
            HStack(spacing: 4) {
                Text(name)
                if let speedLabel {
                    Text("· \(speedLabel)")
                }
                if let allocatedMilliAmps, allocatedMilliAmps > 0 {
                    Text("· \(allocatedMilliAmps) mA")
                }
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.tertiary)
            .lineLimit(1)

        case .openPorts(let openCount, let speedLabel, let isSuperSpeed):
            let portWord = openCount == 1 ? L10n.text("open port") : L10n.text("open ports")
            let speedSuffix = speedLabel.map { " (\($0))" } ?? ""
            Text("\(openCount) \(portWord)\(speedSuffix)")
                .font(.caption2)
                .foregroundStyle(isSuperSpeed ? Color.cyan : Color.secondary.opacity(0.75))
                .lineLimit(1)
        }
    }

    @ViewBuilder
    private func physicalDiskRow(
        wholeDiskBSDName: String,
        displayName: String,
        hardwareSubtitle: String?,
        speedLabel: String?,
        isDegradedUSB2: Bool,
        allocatedMilliAmps: Int?,
        portLimitMilliAmps: Int?,
        portNumber: Int?,
        isSuperSpeedSlot: Bool,
        mediaSizeBytes: UInt64?,
        stats: IOBlockStorageStats?,
        link: DiskLinkInfo?,
        volumes: [DiskVolumeInfo],
        activeSession: ActiveCheckSession?
    ) -> some View {
        let singleVolume = volumes.count == 1 ? volumes[0] : nil
        let resolvedName = singleVolume.map { store.displayName(for: $0) } ?? displayName
        let driveAlias = singleVolume.flatMap { store.customAlias(for: $0) }
        let smartResult = store.smartResultsByDisk[wholeDiskBSDName]
        let isLoadingSmart = store.loadingSmartForDisk.contains(wholeDiskBSDName)

        VStack(alignment: .leading, spacing: 3) {
            // Line 1: [diskX] Name · Speed · mA + notable pill
            HStack(spacing: 5) {
                Text("[\(wholeDiskBSDName)]")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)

                let titleHelpText = (driveAlias != nil ? singleVolume.map { L10n.text("Volume: \($0.displayName) (/dev/\($0.bsdName))") } : nil) ?? resolvedName
                Text(resolvedName)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(titleHelpText)

                if let speedLabel {
                    Text("· \(speedLabel)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(isDegradedUSB2 ? .orange : .secondary)
                }

                if let mA = allocatedMilliAmps, mA > 0 {
                    if let limit = portLimitMilliAmps, limit > 0, limit <= 500 {
                        Text("· \(mA)/\(limit) mA")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    } else {
                        Text("· \(mA) mA")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer(minLength: 4)

                if activeSession != nil {
                    HStack(spacing: 3) {
                        ProgressView().controlSize(.mini)
                        Text("fsck")
                            .font(.caption2.weight(.medium))
                    }
                    .foregroundStyle(Color.accentColor)
                } else if let activity = store.externalDiskActivity[wholeDiskBSDName], activity.isActivelyTransferring {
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
                        .help(L10n.text("Usually connects at \(downgradedPeak) (currently \(speedLabel ?? L10n.text("slower"))) — check cable or port"))
                } else if isDegradedUSB2, let speedLabel {
                    Text(speedLabel)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(.orange.opacity(0.14)))
                } else if let vol = singleVolume, vol.isMounted, vol.isNonJournaled, store.settings.showNonJournaledReminder {
                    Text(L10n.text("eject safely"))
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }

                if let vol = singleVolume, let bgContext = store.backgroundContext(for: vol) {
                    let bgColor: Color = bgContext.kind == .encryptedLocked ? .orange : (bgContext.kind == .timeMachine ? Color.accentColor : .secondary)
                    Text(bgContext.badgeLabel)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(bgColor)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(bgColor.opacity(0.13)))
                        .help(bgContext.kind == .encryptedLocked ? L10n.text("Encrypted APFS volume — unlock in Finder or Disk Utility") : bgContext.badgeLabel)
                }

                if let vol = singleVolume {
                    DriveVerdictBadge(store: store, volume: vol) {
                        toggleLedgerDrawer(forVolumeKey: store.driveAliasKey(for: vol))
                    }
                }
                if let smartCached = store.cachedSmartReport(forWholeDisk: wholeDiskBSDName),
                   let temp = smartCached.temperatureCelsius {
                    let tempHealth = smartCached.health(temperatureWarningCelsius: store.smartTemperatureLimit(for: smartCached))
                    let tempColor: Color = tempHealth == .failing ? .red : (tempHealth == .warning ? .orange : .secondary)
                    Button {
                        store.toggleSmartBanner(forWholeDisk: wholeDiskBSDName)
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
            }

            // Line 2: metadata + inline actions
            if let vol = singleVolume {
                singleVolumeMetadataAndActions(
                    volume: vol,
                    wholeDiskBSDName: wholeDiskBSDName,
                    portNumber: portNumber,
                    isSuperSpeedSlot: isSuperSpeedSlot,
                    isDegradedUSB2: isDegradedUSB2,
                    mediaSizeBytes: mediaSizeBytes,
                    stats: stats,
                    link: link,
                    activeSession: activeSession,
                    isLoadingSmart: isLoadingSmart
                )
            } else {
                // Multi-volume physical disk or session without DiskVolumeInfo
                HStack(spacing: 6) {
                    HStack(spacing: 4) {
                        if let hardwareSubtitle, !hardwareSubtitle.isEmpty {
                            Text(hardwareSubtitle)
                        }
                        if let size = mediaSizeBytes, size > 0 {
                            Text("· \(MountWatchFormatters.formatBytes(size))")
                        }
                        if let stats {
                            Text("· \(stats.totalErrors) \(stats.totalErrors == 1 ? L10n.text("error") : L10n.text("errors"))")
                                .foregroundStyle(stats.totalErrors > 0 ? .red : .green)
                        }
                    }
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                    Spacer(minLength: 4)

                    if store.shouldShowInlineSmartButton(
                        forWholeDisk: wholeDiskBSDName,
                        protocolName: volumes.first?.protocolName,
                        link: link
                    ) {
                        Button {
                            store.inspectSmart(forWholeDisk: wholeDiskBSDName)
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
                    }
                }
            }

            if let vol = singleVolume, let blockerInfo = store.ejectBlockersByVolume[vol.bsdName] {
                EjectBlockerBannerView(
                    store: store,
                    volume: vol,
                    message: blockerInfo.message,
                    blockers: blockerInfo.blockers,
                    isUnmountOnly: blockerInfo.isUnmountOnly
                )
            }

            if let vol = singleVolume,
               store.openFilesByVolume[vol.bsdName] != nil || store.inspectingOpenFilesVolumeIDs.contains(vol.bsdName) {
                OpenFilesBannerView(
                    store: store,
                    volume: vol,
                    blockers: store.openFilesByVolume[vol.bsdName] ?? [],
                    isLoading: store.inspectingOpenFilesVolumeIDs.contains(vol.bsdName),
                    onDismiss: { store.dismissOpenFiles(for: vol.bsdName) }
                )
            }

            if let vol = singleVolume {
                let volKey = store.driveAliasKey(for: vol)
                if expandedLedgerVolumeKeys.contains(volKey), let ledger = store.ledger(for: vol) {
                    DriveReliabilityBannerView(
                        ledger: ledger,
                        assessment: store.health.assessment(for: vol),
                        onShowDetails: { store.showDriveHealth() },
                        onDismiss: { toggleLedgerDrawer(forVolumeKey: volKey) }
                    )
                }
            }

            if let smartResult {
                SmartResultBannerView(
                    store: store,
                    wholeDiskBSDName: wholeDiskBSDName,
                    result: smartResult
                )
            }

            if let vol = singleVolume, !vol.isMounted, expandedLogDisks.contains(vol.bsdName) {
                SystemLogDrawerView(
                    entries: store.logsByDisk[vol.bsdName] ?? [],
                    isLoading: store.loadingLogsForDisk.contains(vol.bsdName),
                    copiedFeedback: store.copiedFeedbackID == "log-\(vol.bsdName)",
                    onCopy: { store.copyLogs(for: vol.bsdName) },
                    onRefresh: {
                        store.loadSystemLogs(
                            partitionBSDName: vol.bsdName,
                            wholeDiskBSDName: vol.wholeDiskBSDName
                        )
                    }
                )
            }
        }
        .contextMenu {
            if let vol = singleVolume {
                let volKey = store.driveAliasKey(for: vol)
                let alias = store.customAlias(for: vol)
                let blockingFsck = store.activeFsckBlocking(vol)
                if vol.isMounted {
                    Button(L10n.text("Unmount (Keep Connected)")) {
                        store.unmount(vol)
                    }
                    Button(L10n.text("Eject Safely")) {
                        store.eject(vol)
                    }
                    Button(L10n.text("Inspect Open Files…")) {
                        store.inspectOpenFiles(for: vol)
                    }
                    Divider()
                } else if vol.isExternalUnmountedPartition {
                    if vol.isLocked {
                        Button(L10n.text("Unlock…")) {
                            onRequestUnlock(vol)
                        }
                        .disabled(blockingFsck != nil)
                        Button(L10n.text("Open Disk Utility")) {
                            store.openDiskUtility()
                        }
                    } else {
                        Button(L10n.text("Mount")) {
                            store.mount(vol)
                        }
                        .disabled(blockingFsck != nil)
                        Button(L10n.text("Mount Read-Only…")) {
                            onRequestReadOnlyMount(vol)
                        }
                        .disabled(blockingFsck != nil)
                    }
                    Divider()
                }
                Button(L10n.text("Drive Health History")) {
                    toggleLedgerDrawer(forVolumeKey: volKey)
                }
                Button(store.isSleepGuardEnabled(forVolumeKey: volKey) ? L10n.text("✓ Unmount on Sleep") : L10n.text("Unmount on Sleep")) {
                    store.toggleSleepGuard(forVolumeKey: volKey)
                }
                Divider()
                Button(L10n.text("Rename Drive…")) {
                    onRequestRename(
                        RenameTarget(
                            id: "drive-\(volKey)",
                            kind: .drive(volumeKey: volKey),
                            originalName: vol.displayName,
                            currentAlias: alias
                        )
                    )
                }
                if alias != nil {
                    Button(L10n.text("Reset Name")) {
                        store.removeCustomDriveName(forVolumeKey: volKey)
                    }
                }
            }
            if singleVolume != nil {
                Divider()
            }
            Button(L10n.text("Check S.M.A.R.T.")) {
                store.inspectSmart(forWholeDisk: wholeDiskBSDName)
            }
        }
    }

    @ViewBuilder
    private func singleVolumeMetadataAndActions(
        volume: DiskVolumeInfo,
        wholeDiskBSDName: String,
        portNumber: Int?,
        isSuperSpeedSlot: Bool,
        isDegradedUSB2: Bool,
        mediaSizeBytes: UInt64?,
        stats: IOBlockStorageStats?,
        link: DiskLinkInfo?,
        activeSession: ActiveCheckSession?,
        isLoadingSmart: Bool
    ) -> some View {
        let isEjecting = store.ejectingVolumeIDs.contains(volume.bsdName)
        let isMountingRW = store.mountingVolumeIDs.contains(volume.bsdName)
        let isMountingRO = store.mountingReadOnlyIDs.contains(volume.bsdName)
        let isAnyMounting = isMountingRW || isMountingRO
        let blockingFsck = store.activeFsckBlocking(volume)
        let showLog = expandedLogDisks.contains(volume.bsdName)

        HStack(spacing: 6) {
            HStack(spacing: 4) {
                Text((volume.filesystemKind ?? L10n.text("disk")).uppercased())
                if let size = mediaSizeBytes, size > 0 {
                    Text("· \(MountWatchFormatters.formatBytes(size))")
                }
                if !volume.isMounted {
                    if activeSession != nil {
                        Text(L10n.text("· checking"))
                            .foregroundStyle(Color.accentColor)
                    } else if volume.isLocked {
                        Text(L10n.text("· locked"))
                            .foregroundStyle(.orange)
                    } else {
                        Text(L10n.text("· unmounted"))
                            .foregroundStyle(.orange)
                    }
                } else {
                    if let freeBytes = volume.volumeFreeBytes {
                        Text(L10n.text("· \(MountWatchFormatters.formatBytes(freeBytes)) free"))
                            .foregroundStyle(volume.isLowFreeSpace ? .orange : .secondary)
                            .help(volume.isLowFreeSpace ? L10n.text("Low free space (< 5% remaining)") : L10n.text("Available space"))
                    }
                    if let stats {
                        Text("· \(stats.totalErrors) \(stats.totalErrors == 1 ? L10n.text("error") : L10n.text("errors"))")
                            .foregroundStyle(stats.totalErrors > 0 ? .red : .green)
                    }
                }
                if let portNumber, (isSuperSpeedSlot && isDegradedUSB2) || (isSuperSpeedSlot && volume.filesystemKind != nil && store.hubReport(forWholeDisk: wholeDiskBSDName)?.hasOptimizationHint == true) || (isDegradedUSB2 && store.hubReport(forWholeDisk: wholeDiskBSDName)?.hasOptimizationHint == true) {
                    Text(isSuperSpeedSlot ? L10n.text("· P\(portNumber) (5G slot)") : L10n.text("· P\(portNumber) (2.0 slot)"))
                        .foregroundStyle(isSuperSpeedSlot ? Color.cyan : Color.orange)
                }
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(1)

            Spacer(minLength: 4)

            if volume.isMounted {
                HStack(spacing: 4) {
                    if let url = volume.volumePath {
                        Button(L10n.tr("action.open", default: "Open")) {
                            store.openInFinder(url)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }

                    if store.shouldShowInlineSmartButton(
                        forWholeDisk: wholeDiskBSDName,
                        protocolName: volume.protocolName,
                        link: link
                    ) {
                        Button {
                            store.inspectSmart(forWholeDisk: wholeDiskBSDName)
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
            } else {
                HStack(spacing: 4) {
                    if volume.isExternalUnmountedPartition {
                        if volume.isLocked {
                            Button {
                                onRequestUnlock(volume)
                            } label: {
                                if store.unlockingVolumeIDs.contains(volume.bsdName) {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Text(L10n.text("Unlock…"))
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.mini)
                            .disabled(isAnyMounting || blockingFsck != nil)
                            .help(blockingFsck != nil ? L10n.text("Wait for active fsck to finish before unlocking") : L10n.text("Unlock \(volume.displayName)"))

                            Button(L10n.text("Disk Utility")) {
                                store.openDiskUtility()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        } else {
                            Button {
                                store.mount(volume)
                            } label: {
                                if isMountingRW {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Text(L10n.text("Mount"))
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.mini)
                            .disabled(isAnyMounting || blockingFsck != nil)
                            .help(blockingFsck != nil ? L10n.text("Wait for active fsck to finish before mounting") : L10n.text("Mount \(volume.displayName)"))
                            .accessibilityLabel(L10n.text("Mount \(volume.displayName)"))

                            Button {
                                onRequestReadOnlyMount(volume)
                            } label: {
                                if isMountingRO {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Text("RO")
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .disabled(isAnyMounting || blockingFsck != nil)
                            .help(blockingFsck != nil ? L10n.text("Wait for active fsck to finish before mounting") : L10n.text("Mount \(volume.displayName) read-only"))
                            .accessibilityLabel(L10n.text("Mount \(volume.displayName) read-only"))
                        }
                    }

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
                }
            }
        }

        if let roMessage = store.readOnlyMountMessageByVolume[volume.bsdName] {
            Text(roMessage)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func volumeLeafRow(volume: DiskVolumeInfo, activeSession: ActiveCheckSession?) -> some View {
        let isEjecting = store.ejectingVolumeIDs.contains(volume.bsdName)
        let isMountingRW = store.mountingVolumeIDs.contains(volume.bsdName)
        let isMountingRO = store.mountingReadOnlyIDs.contains(volume.bsdName)
        let isAnyMounting = isMountingRW || isMountingRO
        let blockingFsck = store.activeFsckBlocking(volume)
        let resolvedVolName = store.displayName(for: volume)
        let volAlias = store.customAlias(for: volume)
        let volKey = store.driveAliasKey(for: volume)

        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Text("[\(volume.bsdName)]")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                Text(resolvedVolName)
                    .font(.caption2.weight(.medium))
                    .lineLimit(1)
                    .help(volAlias != nil ? L10n.text("Volume: \(volume.displayName) (/dev/\(volume.bsdName))") : resolvedVolName)
                Text("· \((volume.filesystemKind ?? L10n.text("disk")).uppercased())")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                if !volume.isMounted {
                    if activeSession != nil {
                        Text(L10n.text("· fsck"))
                            .font(.caption2)
                            .foregroundStyle(Color.accentColor)
                    } else if volume.isLocked {
                        Text(L10n.text("· locked"))
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    } else {
                        Text(L10n.text("· unmounted"))
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                } else if let freeBytes = volume.volumeFreeBytes {
                    Text(L10n.text("· \(MountWatchFormatters.formatBytes(freeBytes)) free"))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(volume.isLowFreeSpace ? .orange : .secondary)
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

                Spacer(minLength: 4)

                if volume.isMounted {
                    HStack(spacing: 4) {
                        if let url = volume.volumePath {
                            Button(L10n.tr("action.open", default: "Open")) {
                                store.openInFinder(url)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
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
                } else if volume.isExternalUnmountedPartition {
                    let showLog = expandedLogDisks.contains(volume.bsdName)
                    HStack(spacing: 4) {
                        if volume.isLocked {
                            Button {
                                onRequestUnlock(volume)
                            } label: {
                                if store.unlockingVolumeIDs.contains(volume.bsdName) {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Text(L10n.text("Unlock…"))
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
                                    Text(L10n.text("Mount"))
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.mini)
                            .disabled(isAnyMounting || blockingFsck != nil)
                            .help(blockingFsck != nil ? L10n.text("Wait for active fsck to finish before mounting") : L10n.text("Mount \(volume.displayName)"))
                            .accessibilityLabel(L10n.text("Mount \(volume.displayName)"))

                            Button {
                                onRequestReadOnlyMount(volume)
                            } label: {
                                if isMountingRO {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Text("RO")
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .disabled(isAnyMounting || blockingFsck != nil)
                            .help(blockingFsck != nil ? L10n.text("Wait for active fsck to finish before mounting") : L10n.text("Mount \(volume.displayName) read-only"))
                            .accessibilityLabel(L10n.text("Mount \(volume.displayName) read-only"))
                        }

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
                    }
                }
            }

            if !volume.isMounted && expandedLogDisks.contains(volume.bsdName) {
                SystemLogDrawerView(
                    entries: store.logsByDisk[volume.bsdName] ?? [],
                    isLoading: store.loadingLogsForDisk.contains(volume.bsdName),
                    copiedFeedback: store.copiedFeedbackID == "log-\(volume.bsdName)",
                    onCopy: { store.copyLogs(for: volume.bsdName) },
                    onRefresh: {
                        store.loadSystemLogs(
                            partitionBSDName: volume.bsdName,
                            wholeDiskBSDName: volume.wholeDiskBSDName
                        )
                    }
                )
            }

            if let roMessage = store.readOnlyMountMessageByVolume[volume.bsdName] {
                Text(roMessage)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let blockerInfo = store.ejectBlockersByVolume[volume.bsdName] {
                EjectBlockerBannerView(
                    store: store,
                    volume: volume,
                    message: blockerInfo.message,
                    blockers: blockerInfo.blockers,
                    isUnmountOnly: blockerInfo.isUnmountOnly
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

            if expandedLedgerVolumeKeys.contains(volKey), let ledger = store.ledger(for: volume) {
                DriveReliabilityBannerView(
                    ledger: ledger,
                    assessment: store.health.assessment(for: volume),
                    onShowDetails: { store.showDriveHealth() },
                    onDismiss: { toggleLedgerDrawer(forVolumeKey: volKey) }
                )
            }
        }
        .contextMenu {
            if volume.isMounted {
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
            } else if volume.isExternalUnmountedPartition {
                if volume.isLocked {
                    Button(L10n.text("Unlock…")) {
                        onRequestUnlock(volume)
                    }
                    .disabled(blockingFsck != nil)
                    Button(L10n.text("Open Disk Utility")) {
                        store.openDiskUtility()
                    }
                } else {
                    Button(L10n.text("Mount")) {
                        store.mount(volume)
                    }
                    .disabled(blockingFsck != nil)
                    Button(L10n.text("Mount Read-Only…")) {
                        onRequestReadOnlyMount(volume)
                    }
                    .disabled(blockingFsck != nil)
                }
                Divider()
            }
            Button(L10n.text("Drive Health History")) {
                toggleLedgerDrawer(forVolumeKey: volKey)
            }
            Button(store.isSleepGuardEnabled(forVolumeKey: volKey) ? L10n.text("✓ Unmount on Sleep") : L10n.text("Unmount on Sleep")) {
                store.toggleSleepGuard(forVolumeKey: volKey)
            }
            Divider()
            Button(L10n.text("Rename Drive…")) {
                onRequestRename(
                    RenameTarget(
                        id: "drive-\(volKey)",
                        kind: .drive(volumeKey: volKey),
                        originalName: volume.displayName,
                        currentAlias: volAlias
                    )
                )
            }
            if volAlias != nil {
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

    @ViewBuilder
    private func hubFindingsDrawer(for report: USBHubReport) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if let util = report.powerUtilizationFraction {
                ProgressView(value: util)
                    .tint(powerProgressTint(for: report))
            }

            if let note = report.earlierFaultsNote {
                Text(note)
                    .foregroundStyle(.secondary)
                    .help(L10n.text("Counted by macOS before MountWatch was watching, or more than a day ago. Not a current problem."))
            }

            HStack(spacing: 6) {
                Text(report.totalFaults.compactSummary)
                    .foregroundStyle(report.totalFaults.totalFaults > 0 ? .red : .green)
                if report.displayPortCapable {
                    Text(report.displayPortActive ? L10n.text("· DP Alt-Mode Active") : L10n.text("· DP Alt-Mode Ready"))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                let mountedOnHub = mountedVolumes(onHub: report)
                if !mountedOnHub.isEmpty {
                    let isEjectingHub = store.ejectingHubIDs.contains(report.id)
                    Button {
                        store.ejectHub(report)
                    } label: {
                        Label(isEjectingHub ? L10n.text("Ejecting…") : L10n.text("Eject Hub"), systemImage: "eject.fill")
                    }
                    .buttonStyle(TactileButtonStyle())
                    .disabled(isEjectingHub || store.isEjectingAll)
                }
                let copyID = "hub-\(report.id)"
                Button {
                    store.copyHubReport(report)
                } label: {
                    Label(
                        store.copiedFeedbackID == copyID ? L10n.text("Copied") : L10n.text("Copy Hub Report"),
                        systemImage: store.copiedFeedbackID == copyID ? "checkmark" : "doc.on.doc"
                    )
                }
                .buttonStyle(TactileButtonStyle())
            }
            .font(.caption2.monospacedDigit())

            ForEach(report.findings) { finding in
                let color = finding.isOptimization ? Color.cyan : severityColor(for: finding.severity)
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
        .padding(6)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(0.03))
        )
    }

    private func mountedVolumes(onHub report: USBHubReport) -> [DiskVolumeInfo] {
        let wholeDisks = Set(report.attachedWholeDiskBSDNames.map { MountWatchFormatters.extractWholeDiskBSDName(from: $0) })
        return store.mountedExternalVolumes.filter {
            wholeDisks.contains(MountWatchFormatters.extractWholeDiskBSDName(from: $0.wholeDiskBSDName))
        }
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

    private func powerTag(for mode: USBHubPowerMode) -> String {
        switch mode {
        case .usbCPDActive:
            return L10n.text("USB-C PD")
        case .busPoweredNoPD:
            return L10n.text("Bus-Powered · No PD")
        case .selfPowered:
            return L10n.text("Self-Powered")
        case .busPowered:
            return L10n.text("Bus-Powered")
        case .unknown:
            return L10n.text("Power Unknown")
        }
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

    private func formatMilliAmps(_ value: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.groupingSeparator = L10n.groupingSeparator
        return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }
}

private struct SignalRootAnchor: View {
    let pipeStyle: SignalPipeStyle
    let pulsePhase: Bool

    private let colWidth: CGFloat = 14
    private let dotCenterY: CGFloat = 9

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let cx = colWidth * 0.5
            let color = SignalPipePalette.color(for: pipeStyle, pulsePhase: pulsePhase)

            Path { path in
                path.move(to: CGPoint(x: cx, y: dotCenterY))
                path.addLine(to: CGPoint(x: cx, y: h))
            }
            .stroke(
                color,
                style: StrokeStyle(lineWidth: SignalPipePalette.width(for: pipeStyle), lineCap: .round)
            )

            Circle()
                .fill(color)
                .frame(width: 5, height: 5)
                .position(x: cx, y: dotCenterY)
        }
        .frame(width: colWidth)
    }
}

private enum SignalPipePalette {
    static func color(for style: SignalPipeStyle, pulsePhase: Bool) -> Color {
        switch style {
        case .muted:
            return Color.secondary.opacity(0.35)
        case .highSpeed:
            return Color.cyan.opacity(0.85)
        case .bottleneck:
            return Color.orange.opacity(0.92)
        case .activeScan:
            return Color.accentColor.opacity(pulsePhase ? 1.0 : 0.35)
        case .fault:
            return Color.red.opacity(0.95)
        }
    }

    static func width(for style: SignalPipeStyle) -> CGFloat {
        switch style {
        case .muted:
            return 1.0
        case .bottleneck:
            return 1.5
        case .highSpeed:
            return 1.75
        case .activeScan, .fault:
            return 2.0
        }
    }
}

private struct SignalPipeGutter: View {
    let depth: Int
    let ancestorPipes: [SignalPipeStyle?]
    let nodePipe: SignalPipeStyle
    let isLastChild: Bool
    let pulsePhase: Bool

    private let colWidth: CGFloat = 14
    private let elbowY: CGFloat = 10

    var body: some View {
        if depth > 0 {
            GeometryReader { geo in
                let h = geo.size.height

                // Ancestor vertical rails
                ForEach(0..<max(0, depth - 1), id: \.self) { level in
                    if level < ancestorPipes.count, let style = ancestorPipes[level] {
                        let x = CGFloat(level) * colWidth + colWidth * 0.5
                        Path { path in
                            path.move(to: CGPoint(x: x, y: 0))
                            path.addLine(to: CGPoint(x: x, y: h))
                        }
                        .stroke(
                            pipeColor(for: style),
                            style: StrokeStyle(lineWidth: pipeWidth(for: style), lineCap: .round)
                        )
                    }
                }

                // Current depth elbow / tee connector
                let currentLevel = depth - 1
                let cx = CGFloat(currentLevel) * colWidth + colWidth * 0.5
                let rightX = CGFloat(depth) * colWidth - 2
                let radius: CGFloat = 4
                let cornerY = min(elbowY, max(4, h * 0.5))

                Path { path in
                    path.move(to: CGPoint(x: cx, y: 0))
                    if isLastChild {
                        path.addLine(to: CGPoint(x: cx, y: max(0, cornerY - radius)))
                        path.addQuadCurve(
                            to: CGPoint(x: min(rightX, cx + radius), y: cornerY),
                            control: CGPoint(x: cx, y: cornerY)
                        )
                        path.addLine(to: CGPoint(x: rightX, y: cornerY))
                    } else {
                        path.addLine(to: CGPoint(x: cx, y: h))
                        path.move(to: CGPoint(x: cx, y: cornerY))
                        path.addLine(to: CGPoint(x: rightX, y: cornerY))
                    }
                }
                .stroke(
                    pipeColor(for: nodePipe),
                    style: StrokeStyle(lineWidth: pipeWidth(for: nodePipe), lineCap: .round, lineJoin: .round)
                )
            }
            .frame(width: CGFloat(depth) * colWidth)
        }
    }

    private func pipeColor(for style: SignalPipeStyle) -> Color {
        SignalPipePalette.color(for: style, pulsePhase: pulsePhase)
    }

    private func pipeWidth(for style: SignalPipeStyle) -> CGFloat {
        SignalPipePalette.width(for: style)
    }
}

private func powerProgressTint(for report: USBHubReport) -> Color {
    if report.powerBudgetSeverity == .critical {
        return .red
    }
    let hasPowerCaution = report.powerBudgetSeverity == .caution
        || report.findings.contains(where: { $0.code == "bus_powered_multi_drive" || $0.code == "power_budget_high" })
    if hasPowerCaution {
        return .orange
    }
    return .accentColor
}
