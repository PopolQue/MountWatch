import Foundation
import MountWatchCore
import SwiftUI

struct HoverIconButtonStyle: ButtonStyle {
    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: 24, height: 24)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.12 : (isHovered ? 0.08 : 0)))
            )
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.94 : 1.0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: configuration.isPressed)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .onHover { hovering in
                isHovered = hovering
            }
    }
}

struct AccordionRowButton<Trailing: View>: View {
    let title: String
    @Binding var isExpanded: Bool
    var onToggle: ((Bool) -> Void)? = nil
    @ViewBuilder let trailing: () -> Trailing

    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        title: String,
        isExpanded: Binding<Bool>,
        onToggle: ((Bool) -> Void)? = nil,
        @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }
    ) {
        self.title = title
        self._isExpanded = isExpanded
        self.onToggle = onToggle
        self.trailing = trailing
    }

    var body: some View {
        Button {
            let next = !isExpanded
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                isExpanded = next
            }
            onToggle?(next)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: isExpanded)
                    .frame(width: 12)

                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)

                Spacer()

                trailing()
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(isHovered ? 0.05 : 0))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(TactileButtonStyle())
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

enum PopoverDateFormatting {
    static func relative(_ date: Date, relativeTo now: Date = Date()) -> String {
        let delta = abs(now.timeIntervalSince(date))
        if delta < 5 {
            return L10n.text("Just now")
        }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: now)
    }
}

struct EjectBlockerBannerView: View {
    @Bindable var store: MountWatchStore
    let volume: DiskVolumeInfo
    let message: String
    let blockers: [EjectBlocker]
    var isUnmountOnly: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Label(isUnmountOnly ? L10n.text("Unmount blocked") : L10n.text("Eject blocked"), systemImage: "exclamationmark.triangle.fill")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.orange)
                Spacer()
                Button(L10n.text("Retry")) {
                    if isUnmountOnly {
                        store.unmount(volume)
                    } else {
                        store.eject(volume)
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                Button(L10n.text("Dismiss")) {
                    store.dismissEjectBlockers(for: volume.bsdName)
                }
                .buttonStyle(.borderless)
                .font(.caption2)
            }

            if blockers.isEmpty {
                Text(message)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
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
                        Button(L10n.text("Reveal")) {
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
}

struct SmartResultBannerView: View {
    @Bindable var store: MountWatchStore
    let wholeDiskBSDName: String
    let result: SmartCtlResult
    var onRefresh: (() -> Void)? = nil
    var onDismiss: (() -> Void)? = nil

    @State private var showAllAttributes = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if case .report(let report) = result {
                    Circle()
                        .fill(statusColor(for: health(of: report)))
                        .frame(width: 6, height: 6)
                }
                Text("S.M.A.R.T. (\(wholeDiskBSDName))")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                if case .report(let report) = result {
                    Text(report.source.displayLabel)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(.quaternary.opacity(0.6)))
                }
                Spacer()
                Button {
                    if let onRefresh {
                        onRefresh()
                    } else {
                        store.inspectSmart(forWholeDisk: wholeDiskBSDName)
                    }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption2)
                }
                .buttonStyle(.borderless)
                .help(L10n.text("Refresh S.M.A.R.T. data"))

                if let onDismiss {
                    Button(L10n.text("Dismiss"), action: onDismiss)
                        .buttonStyle(.borderless)
                        .font(.caption2)
                } else {
                    Button(L10n.text("Dismiss")) {
                        store.dismissSmart(forWholeDisk: wholeDiskBSDName)
                    }
                    .buttonStyle(.borderless)
                    .font(.caption2)
                }
            }

            switch result {
            case .report(let report):
                reportBody(report)

            case .notInstalled:
                HStack(spacing: 6) {
                    Text(L10n.text("No native IOKit S.M.A.R.T. interface on this enclosure. Install smartmontools to probe USB bridges:"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    let brewID = "brew-smart-\(wholeDiskBSDName)"
                    Button(store.copiedFeedbackID == brewID ? L10n.text("Copied") : L10n.text("Copy brew cmd")) {
                        store.copyToClipboard("brew install smartmontools", feedbackID: brewID)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }

            case .unsupported(let reason):
                HStack(alignment: .top, spacing: 5) {
                    Image(systemName: "info.circle")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(reason)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(7)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(.quaternary.opacity(0.35))
        )
    }

    private func health(of report: SmartHealthReport) -> SmartHealthStatus {
        report.health(temperatureWarningCelsius: store.smartTemperatureLimit(for: report))
    }

    @ViewBuilder
    private func reportBody(_ report: SmartHealthReport) -> some View {
        let healthColor = statusColor(for: health(of: report))

        HStack(spacing: 6) {
            if let model = report.modelName, !model.isEmpty {
                Text(model)
                    .font(.caption2.weight(.medium))
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Text(health(of: report).label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(healthColor)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(Capsule().fill(healthColor.opacity(0.14)))
        }

        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 4) {
            if let temp = report.temperatureCelsius {
                metricCell(
                    label: L10n.text("Temperature"),
                    value: "\(temp)°C",
                    color: temp >= store.smartTemperatureLimit(for: report) ? .orange : .primary
                )
            }
            if let life = report.lifeRemainingPercent {
                let spareNote = report.availableSparePercent.map { L10n.text(" · \($0)% spare") } ?? ""
                metricCell(
                    label: L10n.text("SSD Life Left"),
                    value: "\(life)%\(spareNote)",
                    color: life <= 10 ? .red : (life <= 20 ? .orange : .green)
                )
            }
            if let written = report.dataUnitsWrittenBytes, written > 0 {
                metricCell(
                    label: L10n.text("Data Written"),
                    value: MountWatchFormatters.formatBytes(written),
                    color: .primary
                )
            }
            if let hours = report.powerOnHours {
                metricCell(
                    label: L10n.text("Power-On"),
                    value: "\(hours)h" + (report.powerCycles.map { " · \($0)×" } ?? ""),
                    color: .primary
                )
            }
            if let unsafe = report.unsafeShutdowns {
                metricCell(
                    label: L10n.text("Unsafe Shutdowns"),
                    value: "\(unsafe)",
                    color: unsafe > 0 ? .secondary : .primary
                )
            }
            let mediaErr = report.totalMediaOrSectorErrors
            if mediaErr > 0 || report.driveKind == .nvme || report.reallocatedSectors != nil {
                metricCell(
                    label: report.driveKind == .nvme ? L10n.text("Media Errors") : L10n.text("Sector Errors"),
                    value: "\(mediaErr)",
                    color: mediaErr > 0 ? .red : .green
                )
            }
            if let crc = report.crcErrorCount, crc > 0 {
                metricCell(
                    label: L10n.text("UDMA CRC Errors"),
                    value: "\(crc)",
                    color: crc >= 5 ? .orange : .secondary
                )
            }
        }

        if let life = report.lifeRemainingPercent {
            ProgressView(value: Double(min(100, max(0, life))), total: 100.0)
                .tint(life <= 10 ? .red : (life <= 20 ? .orange : .green))
                .controlSize(.mini)
        }

        ForEach(report.healthAlerts(temperatureWarningCelsius: store.smartTemperatureLimit(for: report)), id: \.self) { alertText in
            HStack(alignment: .top, spacing: 4) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption2)
                    .foregroundStyle(healthColor)
                Text(alertText)
                    .font(.caption2)
                    .foregroundStyle(healthColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

        if !report.keyAttributes.isEmpty {
            DisclosureGroup(L10n.text("Key Attributes (\(report.keyAttributes.count))"), isExpanded: $showAllAttributes) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(report.keyAttributes) { attr in
                        HStack(spacing: 6) {
                            Text(attr.name)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(attr.formattedValue)
                                .foregroundStyle(statusColor(for: attr.severity))
                        }
                        .font(.caption2.monospacedDigit())
                    }
                }
                .padding(.top, 2)
            }
            .font(.caption2.weight(.medium))
            .foregroundStyle(.secondary)
        }
    }

    private func metricCell(label: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label)
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
            Text(value)
                .font(.caption2.weight(.medium).monospacedDigit())
                .foregroundStyle(color)
                .lineLimit(1)
        }
    }

    private func statusColor(for status: SmartHealthStatus) -> Color {
        switch status {
        case .healthy:
            return .green
        case .warning:
            return .orange
        case .failing:
            return .red
        }
    }
}

struct RenameTarget: Identifiable, Equatable {
    enum Kind: Equatable {
        case hub(hardwareKey: String)
        case drive(volumeKey: String)
    }

    let id: String
    let kind: Kind
    let originalName: String
    let currentAlias: String?

    var title: String {
        switch kind {
        case .hub:
            return L10n.text("Rename Hub")
        case .drive:
            return L10n.text("Rename Drive")
        }
    }
}

struct InlineRenameBannerView: View {
    let target: RenameTarget
    let onSave: (String) -> Void
    let onReset: () -> Void
    let onCancel: () -> Void

    @State private var draftName: String
    @FocusState private var isFieldFocused: Bool

    init(
        target: RenameTarget,
        onSave: @escaping (String) -> Void,
        onReset: @escaping () -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.target = target
        self.onSave = onSave
        self.onReset = onReset
        self.onCancel = onCancel
        self._draftName = State(initialValue: target.currentAlias ?? target.originalName)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(target.title)
                    .font(.caption.weight(.semibold))
                Spacer()
                Text(L10n.text("Original: \(target.originalName)"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            HStack(spacing: 6) {
                TextField(target.originalName, text: $draftName)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .focused($isFieldFocused)
                    .onSubmit {
                        onSave(draftName)
                    }

                Button(L10n.tr("action.save", default: "Save")) {
                    onSave(draftName)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                if target.currentAlias != nil {
                    Button(L10n.tr("action.reset", default: "Reset")) {
                        onReset()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Button(L10n.text("Cancel")) {
                    onCancel()
                }
                .buttonStyle(.borderless)
                .font(.caption2)
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(.quaternary.opacity(0.4))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(0.35), lineWidth: 0.5)
        )
        .onAppear {
            isFieldFocused = true
        }
        .onChange(of: target.id) { _, _ in
            draftName = target.currentAlias ?? target.originalName
            isFieldFocused = true
        }
    }
}

struct SafeToUnplugBannerView: View {
    let notice: SafeToUnplugNotice
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.green)

            VStack(alignment: .leading, spacing: 1) {
                Text(notice.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                if let subtitle = notice.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 4)

            Button(L10n.text("Dismiss")) {
                onDismiss()
            }
            .buttonStyle(.borderless)
            .font(.caption2)
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(.green.opacity(0.11))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.green.opacity(0.28), lineWidth: 0.5)
        )
    }
}

struct OpenFilesBannerView: View {
    @Bindable var store: MountWatchStore
    let volume: DiskVolumeInfo
    let blockers: [EjectBlocker]
    let isLoading: Bool
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Label(L10n.text("Open Files (\(volume.bsdName))"), systemImage: "doc.text.magnifyingglass")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if isLoading {
                    ProgressView().controlSize(.mini)
                } else {
                    Button(L10n.text("Refresh")) {
                        store.inspectOpenFiles(for: volume)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
                if volume.isMounted {
                    Button(L10n.tr("action.eject", default: "Eject")) {
                        store.eject(volume)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
                Button(L10n.text("Dismiss"), action: onDismiss)
                    .buttonStyle(.borderless)
                    .font(.caption2)
            }

            if !isLoading && blockers.isEmpty {
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption2)
                        .foregroundStyle(.green)
                    Text(L10n.text("No open files detected — ready to eject."))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            } else {
                ForEach(blockers.prefix(5)) { blocker in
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
                        Button(L10n.text("Reveal")) {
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
                .fill(.quaternary.opacity(0.35))
        )
    }
}

struct DriveReliabilityBannerView: View {
    let ledger: DriveReliabilityLedger
    let assessment: DriveAssessment?
    let onShowDetails: () -> Void
    let onDismiss: () -> Void

    private var level: DriveVerdictLevel { assessment?.verdict.level ?? .unknown }
    private var tierColor: Color { level.color }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Circle()
                    .fill(tierColor)
                    .frame(width: 6, height: 6)
                Text("\(L10n.tr("settings.pane.drive_health", default: "Drive Health")): \(level.localizedLabel)")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(level >= .watch ? tierColor : .secondary)
                Spacer()
                Button(L10n.tr("health.details", default: "Details…"), action: onShowDetails)
                    .buttonStyle(.borderless)
                    .font(.caption2)
                Button(L10n.text("Dismiss"), action: onDismiss)
                    .buttonStyle(.borderless)
                    .font(.caption2)
            }

            ForEach(assessment?.verdict.reasons ?? [], id: \.self) { reason in
                Text(reason)
                    .font(.caption2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text(
                L10n.text("\(ledger.dirtyMountCount) dirty \(ledger.dirtyMountCount == 1 ? L10n.text("mount") : L10n.text("mounts")) · ")
                    + L10n.text("\(ledger.unexpectedDisconnectCount) unexpected \(ledger.unexpectedDisconnectCount == 1 ? L10n.text("disconnect") : L10n.text("disconnects")) · ")
                    + L10n.text("\(ledger.totalCumulativeErrors) lifetime I/O \(ledger.totalCumulativeErrors == 1 ? L10n.text("error") : L10n.text("errors")) · ")
                    + "\(ledger.cumulativeRetries) \(ledger.cumulativeRetries == 1 ? L10n.text("retry") : L10n.text("retries"))"
            )
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            if let progression = ledger.recentDurationProgression {
                let recent = Array(ledger.meaningfulRepairSamples.suffix(8))
                let maxDuration = max(recent.map(\.durationSeconds).max() ?? 1.0, 1.0)
                HStack(alignment: .bottom, spacing: 6) {
                    HStack(alignment: .bottom, spacing: 2) {
                        ForEach(Array(recent.enumerated()), id: \.element.id) { index, sample in
                            let normalized = max(0.2, sample.durationSeconds / maxDuration)
                            let isRecentSlow = index >= recent.count - 2 && ledger.repairTrend.isLengthening
                            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                .fill(isRecentSlow ? Color.orange : Color.secondary.opacity(0.55))
                                .frame(width: 4, height: CGFloat(4.0 + normalized * 10.0))
                        }
                    }
                    .frame(height: 14, alignment: .bottom)

                    Text(L10n.text("Repairs: \(progression)"))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
            }

            if case let .lengthening(ratio, baselineSeconds, latestSeconds, throughputDropped, basis) = ledger.repairTrend {
                let message: String = switch basis {
                case let .bytesScanned(baseBps, latestBps):
                    L10n.text("Repairs \(L10n.decimal(ratio))× slower per GB ")
                        + "(\(MountWatchFormatters.formatSpeed(baseBps)) → \(MountWatchFormatters.formatSpeed(latestBps)))"
                case .usedCapacity:
                    L10n.text("Repairs \(L10n.decimal(ratio))× slower per GB used ")
                        + "(\(MountWatchFormatters.formatElapsed(baselineSeconds)) → \(MountWatchFormatters.formatElapsed(latestSeconds)))"
                case .rawDuration:
                    L10n.text("Repairs taking \(L10n.decimal(ratio))× longer ")
                        + "(\(MountWatchFormatters.formatElapsed(baselineSeconds)) → \(MountWatchFormatters.formatElapsed(latestSeconds)))"
                        + (throughputDropped ? L10n.text(" · throughput dropped") : "")
                }
                Text(message)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(Color.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                if let peak = ledger.peakLinkSpeedLabel, !peak.isEmpty {
                    Text(L10n.text("Peak link: \(peak)"))
                }
                if let smartPassed = ledger.lastSmartPassed {
                    let temp = ledger.lastSmartTemperatureC.map { " \($0)°C" } ?? ""
                    let peak = ledger.peakSmartTemperatureC.map { L10n.text(" (peak \($0)°C)") } ?? ""
                    let life = ledger.lastSmartWearPercent.map { L10n.text(" · \(max(0, 100 - $0))% life") } ?? ""
                    let written = ledger.lastSmartTotalWrittenBytes.map { L10n.text(" · \(MountWatchFormatters.formatBytes($0)) written") } ?? ""
                    Text("· SMART \(smartPassed ? "OK" : L10n.text("FAIL"))\(temp)\(peak)\(life)\(written)")
                        .foregroundStyle(smartPassed ? Color.green : Color.red)
                }
                Spacer()
                Text(L10n.text("Last seen \(PopoverDateFormatting.relative(ledger.lastSeenAt))"))
                    .foregroundStyle(.tertiary)
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)

            if !ledger.smartSnapshots.isEmpty {
                let recentSnaps = Array(ledger.smartSnapshots.suffix(8))
                let temps = recentSnaps.compactMap(\.temperatureCelsius)
                if !temps.isEmpty {
                    let maxTemp = max(temps.max() ?? 60, 45)
                    HStack(alignment: .bottom, spacing: 6) {
                        HStack(alignment: .bottom, spacing: 2) {
                            ForEach(recentSnaps) { snap in
                                if let t = snap.temperatureCelsius {
                                    let frac = max(0.2, min(1.0, Double(t) / Double(maxTemp)))
                                    let barColor: Color = t >= 70 ? .red : (t >= 55 ? .orange : .teal)
                                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                        .fill(barColor.opacity(0.8))
                                        .frame(width: 4, height: CGFloat(4.0 + frac * 9.0))
                                }
                            }
                        }
                        .frame(height: 13, alignment: .bottom)

                        let tempSeries = temps.map { "\($0)°C" }.joined(separator: " → ")
                        Text(L10n.text("Temps: \(tempSeries)"))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.head)
                    }
                }
            }
        }
        .padding(6)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(tierColor.opacity(level >= .watch ? 0.09 : 0.06))
        )
    }
}

struct UpdateAvailableBannerView: View {
    let version: String
    let releaseURL: URL
    let downloadURL: URL?
    let copiedFeedback: Bool
    let onCopyBrew: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.caption)
                    .foregroundStyle(Color.accentColor)
                Text(L10n.tr("update.available", default: "MountWatch v%@ is available", version))
                    .font(.caption.weight(.semibold))
                Spacer()
                Button(L10n.tr("action.dismiss", default: "Dismiss"), action: onDismiss)
                    .buttonStyle(.borderless)
                    .font(.caption2)
            }

            HStack(spacing: 6) {
                if let downloadURL {
                    Link(L10n.tr("update.download", default: "Download"), destination: downloadURL)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.mini)
                }
                Link(L10n.tr("update.open_release", default: "Release Notes"), destination: releaseURL)
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                Button(copiedFeedback ? L10n.text("Copied") : L10n.tr("update.copy_brew", default: "Copy brew upgrade"), action: onCopyBrew)
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
            }
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.accentColor.opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(0.28), lineWidth: 0.5)
        )
    }
}

struct OnboardingWelcomeCardView: View {
    @Bindable var store: MountWatchStore

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "externaldrive.badge.checkmark")
                    .font(.subheadline)
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 1) {
                    Text(L10n.tr("onboarding.title", default: "Welcome to MountWatch"))
                        .font(.caption.weight(.semibold))
                    Text(L10n.tr("onboarding.subtitle", default: "Zero-sudo protection for external drives & pre-mount fsck checks."))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }

            VStack(alignment: .leading, spacing: 6) {
                if store.isNotificationsAvailable && store.notificationPermissionStatus != .authorized {
                    HStack {
                        Text(L10n.tr("onboarding.notifications", default: "Enable macOS Alerts"))
                            .font(.caption2)
                        Spacer()
                        Button(L10n.text("Allow")) {
                            store.requestNotificationPermission()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.mini)
                    }
                }

                HStack {
                    Text(L10n.tr("onboarding.login", default: "Launch at Login"))
                        .font(.caption2)
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { store.launchAtLogin },
                        set: { store.toggleLaunchAtLogin($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                }

                HStack {
                    Text(L10n.tr("onboarding.sleep_guard", default: "Sleep-Guard (All External)"))
                        .font(.caption2)
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { store.settings.sleepGuardMode != .off },
                        set: { store.settings.sleepGuardMode = $0 ? .allExternal : .off }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                }

                HStack {
                    Text(L10n.tr("onboarding.auto_updates", default: "Check GitHub Releases Automatically"))
                        .font(.caption2)
                    Spacer()
                    Toggle("", isOn: $store.settings.checkForUpdatesAutomatically)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                }
            }

            HStack {
                Spacer()
                Button(L10n.tr("onboarding.done", default: "Get Started")) {
                    store.completeOnboarding()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.mini)
            }
        }
        .padding(9)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.accentColor.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(0.24), lineWidth: 0.5)
        )
    }
}

struct UnlockEncryptedVolumeBannerView: View {
    let volume: DiskVolumeInfo
    let isUnlocking: Bool
    let onUnlock: (String) -> Void
    let onOpenDiskUtility: () -> Void
    let onCancel: () -> Void

    @State private var passphrase = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("\(L10n.tr("unlock.title", default: "Unlock Encrypted Volume")) (\(volume.displayName))", systemImage: "lock.fill")
                    .font(.caption2.weight(.semibold))
                Spacer()
                Button(L10n.tr("action.disk_utility", default: "Disk Utility"), action: onOpenDiskUtility)
                    .buttonStyle(.borderless)
                    .font(.caption2)
            }

            HStack(spacing: 6) {
                SecureField(L10n.tr("unlock.placeholder", default: "APFS Passphrase"), text: $passphrase)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .focused($isFocused)
                    .onSubmit {
                        submit()
                    }

                Button {
                    submit()
                } label: {
                    if isUnlocking {
                        ProgressView().controlSize(.mini)
                            .accessibilityLabel(L10n.tr("unlock.unlocking", default: "Unlocking…"))
                    } else {
                        Text(L10n.tr("unlock.submit", default: "Unlock"))
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(passphrase.isEmpty || isUnlocking)

                Button(L10n.tr("action.cancel", default: "Cancel")) {
                    passphrase = ""
                    onCancel()
                }
                .buttonStyle(.borderless)
                .font(.caption2)
            }
        }
        .padding(7)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(.orange.opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.25), lineWidth: 0.5)
        )
        .onAppear {
            isFocused = true
        }
    }

    private func submit() {
        guard !passphrase.isEmpty, !isUnlocking else { return }
        let secret = passphrase
        passphrase = ""
        onUnlock(secret)
    }
}
