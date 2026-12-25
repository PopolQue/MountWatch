import AppKit
import Charts
import MountWatchCore
import SwiftUI

extension DriveVerdictLevel {
    var color: Color {
        switch self {
        case .unknown: return .secondary
        case .healthy: return .green
        case .watch: return .orange
        case .replaceSoon: return .red
        }
    }

    var symbolName: String {
        switch self {
        case .unknown: return "questionmark.circle"
        case .healthy: return "checkmark.circle.fill"
        case .watch: return "exclamationmark.triangle.fill"
        case .replaceSoon: return "xmark.octagon.fill"
        }
    }

    var localizedLabel: String {
        switch self {
        case .unknown: return L10n.tr("health.verdict.unknown", default: "Not enough data")
        case .healthy: return L10n.tr("health.verdict.healthy", default: "Healthy")
        case .watch: return L10n.tr("health.verdict.watch", default: "Watch")
        case .replaceSoon: return L10n.tr("health.verdict.replace_soon", default: "Replace soon")
        }
    }
}

/// Appears in drive rows only when something is wrong.
struct DriveVerdictBadge: View {
    let store: MountWatchStore
    let volume: DiskVolumeInfo
    let action: () -> Void

    var body: some View {
        if let verdict = store.health.assessment(for: volume)?.verdict, verdict.level >= .watch {
            Button(action: action) {
                Text(verdict.level.localizedLabel)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(verdict.level.color)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(verdict.level.color.opacity(0.13)))
            }
            .buttonStyle(.plain)
            .help(verdict.reasons.joined(separator: "\n"))
        }
    }
}

struct DriveHealthSettingsView<Header: View>: View {
    @Bindable var store: MountWatchStore
    @ViewBuilder let header: () -> Header

    var body: some View {
        Form {
            header()

            if store.health.monitor == nil {
                Section {
                    Label(L10n.text("The health database could not be opened, so no history is recorded."), systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            } else if store.health.assessments.isEmpty {
                Section {
                    Text(L10n.tr("health.empty", default: "Connect an external drive to see its health."))
                        .foregroundStyle(.secondary)
                }
            }

            ForEach(store.health.assessments, id: \.driveKey) { assessment in
                DriveHealthSection(
                    store: store,
                    assessment: assessment,
                    drive: store.health.drives.first { $0.key == assessment.driveKey }
                )
            }

            Section {
                Picker(L10n.tr("health.files.interval", default: "Check files every"), selection: $store.settings.integrityCheckIntervalDays) {
                    Text(L10n.text("7 days")).tag(7)
                    Text(L10n.text("30 days")).tag(30)
                    Text(L10n.text("90 days")).tag(90)
                }
            } header: {
                Text(L10n.tr("health.files.scheduled", default: "Scheduled File Checks"))
            } footer: {
                Text(L10n.text("Turn this on for each drive above. MountWatch reads every file and compares it with a checksum stored on this Mac, so files that change silently are noticed. Scheduled checks run at low priority, only on mains power, and stop when you eject the drive."))
            }
        }
        .formStyle(.grouped)
    }
}

private struct DriveHealthSection: View {
    @Bindable var store: MountWatchStore
    let assessment: DriveAssessment
    /// Nil for the internal SSD, which is only watched through S.M.A.R.T.
    let drive: MonitoredDrive?

    @State private var isConfirmingFullTest = false
    @State private var isConfirmingChecksumDeletion = false
    @State private var flaggedFiles: [(file: URL, issue: IntegrityIssue)] = []

    private static let shownFileLimit = 20
    private var health: DriveHealthModel { store.health }

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: assessment.verdict.level.symbolName)
                        .foregroundStyle(assessment.verdict.level.color)
                    Text(assessment.name)
                        .font(.callout.weight(.medium))
                    Spacer()
                    Text(assessment.verdict.level.localizedLabel)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)

                ForEach(assessment.verdict.reasons, id: \.self) { reason in
                    Text(reason)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if assessment.verdict.level == .unknown {
                    Text(L10n.text("This drive's enclosure may hide S.M.A.R.T. data. Response times need about ten days of use; a file check or drive test gives an answer sooner."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach(assessment.facts(), id: \.self) { fact in
                    Text(fact)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if let metrics = health.monitor?.metrics {
                DriveHistoryChart(metrics: metrics, driveKey: assessment.driveKey, revision: assessment)
            }

            if let drive {
                actions(drive)
                if !flaggedFiles.isEmpty {
                    flaggedFileList(drive)
                }
            }
        }
        .task(id: assessment.integrity) {
            guard let drive, assessment.integrity?.issueCounts.isEmpty == false else {
                flaggedFiles = []
                return
            }
            flaggedFiles = await health.flaggedFiles(drive)
        }
    }

    @ViewBuilder
    private func actions(_ drive: MonitoredDrive) -> some View {
        let isMounted = !drive.mountedVolumes.isEmpty

        if let job = health.jobs[drive.key] {
            HStack(spacing: 8) {
                if let fraction = job.fraction {
                    ProgressView(value: fraction)
                        .frame(width: 120)
                } else {
                    ProgressView()
                        .controlSize(.small)
                }
                Text(job.detail.isEmpty ? L10n.text("Starting") : job.detail)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                Button(L10n.tr("health.job.stop", default: "Stop")) {
                    health.cancelJob(drive)
                }
                .controlSize(.small)
            }
        } else {
            HStack(spacing: 8) {
                Button(L10n.tr("health.files.check_now", default: "Check Files")) {
                    health.checkFiles(drive)
                }
                Menu(L10n.tr("health.test.menu", default: "Test Drive")) {
                    Button(L10n.tr("health.test.quick", default: "Quick Test (1 GB)")) {
                        health.testDrive(drive, isFullCapacity: false)
                    }
                    Button(L10n.tr("health.test.full", default: "Full Capacity Test…")) {
                        isConfirmingFullTest = true
                    }
                }
                .fixedSize()
                Spacer()
                if assessment.integrity != nil {
                    Button(L10n.tr("health.files.forget", default: "Delete Checksums…")) {
                        isConfirmingChecksumDeletion = true
                    }
                    .buttonStyle(.borderless)
                }
            }
            .controlSize(.small)
            .disabled(!isMounted)
            .confirmationDialog(L10n.text("Fill the free space on \(assessment.name)?"), isPresented: $isConfirmingFullTest) {
                Button(L10n.text("Start Test")) {
                    health.testDrive(drive, isFullCapacity: true)
                }
                Button(L10n.text("Cancel"), role: .cancel) {}
            } message: {
                Text(L10n.text("MountWatch fills the free space with temporary files, reads them back, and deletes them. This finds drives that claim more capacity than they have. Your files are not touched, but on a drive with fake capacity, writing can overwrite existing data, so back it up first. Large drives take hours, and the test adds wear to SSDs."))
            }
            .confirmationDialog(L10n.text("Delete the stored checksums for \(assessment.name)?"), isPresented: $isConfirmingChecksumDeletion) {
                Button(L10n.text("Delete Checksums"), role: .destructive) {
                    health.deleteChecksums(drive)
                }
                Button(L10n.text("Cancel"), role: .cancel) {}
            } message: {
                Text(L10n.text("Files on the drive stay as they are. The next check starts from scratch and can't tell whether files changed before it."))
            }

            if let message = health.jobMessages[drive.key] {
                Text(message)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

        Toggle(L10n.tr("health.files.automatic", default: "Check files automatically"), isOn: Binding(
            get: { store.settings.integrityCheckDriveKeys.contains(drive.key) },
            set: { isOn in
                store.settings.integrityCheckDriveKeys.removeAll { $0 == drive.key }
                if isOn { store.settings.integrityCheckDriveKeys.append(drive.key) }
            }
        ))
    }

    private func flaggedFileList(_ drive: MonitoredDrive) -> some View {
        DisclosureGroup("\(L10n.tr("health.files.flagged", default: "Flagged Files")) (\(flaggedFiles.count))") {
            ForEach(flaggedFiles.prefix(Self.shownFileLimit), id: \.file) { entry in
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(entry.issue.path)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(entry.issue.path)
                        Text(Self.explanation(entry.issue.kind))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(L10n.text("Show in Finder")) {
                        NSWorkspace.shared.activateFileViewerSelecting([entry.file])
                    }
                    .controlSize(.small)
                }
            }
            if flaggedFiles.count > Self.shownFileLimit {
                Text(L10n.text("And \(flaggedFiles.count - Self.shownFileLimit) more. Run “mountwatch verify” in Terminal for the full list."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Text(L10n.text("Changed these files yourself, or restored them from a backup?"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(L10n.tr("health.files.accept", default: "Trust Current Contents")) {
                    health.acceptFlaggedFiles(drive)
                }
                .controlSize(.small)
                .disabled(health.jobs[drive.key] != nil)
            }
        }
    }

    private static func explanation(_ kind: IntegrityIssueKind) -> String {
        switch kind {
        case .corrupted: return L10n.text("Contents changed, but nothing recorded a change. Restore it from a backup.")
        case .unclear: return L10n.text("Contents changed under the same modification date. Some apps do this on purpose.")
        case .unreadable: return L10n.text("The drive reported an error while reading it.")
        case .unstable: return L10n.text("Reading it twice gave different results. Try another cable or port.")
        }
    }
}

/// One metric per day: the line is the daily average, the band its lowest and highest reading.
private struct DriveHistoryChart: View {
    let metrics: DriveMetricsStore
    let driveKey: String
    /// Reloads the chart when new data has arrived.
    let revision: DriveAssessment

    private struct Point: Identifiable {
        let id: Date
        let low: Double
        let high: Double
        let value: Double
    }

    @State private var metric: DriveMetric?
    @State private var days = 90
    @State private var available: [DriveMetric] = []
    @State private var points: [Point] = []
    @State private var selectedDate: Date?
    @State private var isExpanded = false

    private static let choices: [DriveMetric] = [.temperature, .wear, .usedBytes] + DriveMetric.latency

    var body: some View {
        DisclosureGroup(L10n.tr("health.history", default: "History"), isExpanded: $isExpanded) {
            if available.isEmpty {
                Text(L10n.text("The chart appears after two days of readings."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                HStack {
                    Picker(L10n.text("Metric"), selection: $metric) {
                        ForEach(available, id: \.self) { Text(Self.name($0)).tag(DriveMetric?.some($0)) }
                    }
                    Picker(L10n.text("Period"), selection: $days) {
                        Text(L10n.text("30 days")).tag(30)
                        Text(L10n.text("90 days")).tag(90)
                        Text(L10n.text("1 year")).tag(365)
                        Text(L10n.text("5 years")).tag(1_830)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(maxWidth: .infinity, alignment: .leading)
                chart
            }
        }
        .onChange(of: isExpanded) { load() }
        .onChange(of: metric) { load() }
        .onChange(of: days) { load() }
        .onChange(of: revision) { load() }
    }

    private var selected: Point? {
        guard let selectedDate else { return nil }
        return points.min { abs($0.id.timeIntervalSince(selectedDate)) < abs($1.id.timeIntervalSince(selectedDate)) }
    }

    private var chart: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(caption)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            Chart {
                ForEach(points) { point in
                    AreaMark(x: .value(L10n.text("Day"), point.id), yStart: .value(L10n.text("Lowest"), point.low), yEnd: .value(L10n.text("Highest"), point.high))
                        .foregroundStyle(Color.accentColor.opacity(0.15))
                    LineMark(x: .value(L10n.text("Day"), point.id), y: .value(L10n.text("Average"), point.value))
                        .foregroundStyle(Color.accentColor)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
                if let selected {
                    RuleMark(x: .value(L10n.text("Day"), selected.id))
                        .foregroundStyle(Color.secondary.opacity(0.5))
                        .lineStyle(StrokeStyle(lineWidth: 1))
                    PointMark(x: .value(L10n.text("Day"), selected.id), y: .value(L10n.text("Average"), selected.value))
                        .foregroundStyle(Color.accentColor)
                        .symbolSize(64)
                }
            }
            .chartYScale(domain: .automatic(includesZero: metric != .temperature))
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let number = value.as(Double.self) { Text(format(number)) }
                    }
                }
            }
            .chartXSelection(value: $selectedDate)
            .frame(height: 130)
        }
    }

    private var caption: String {
        guard let point = selected ?? points.last else { return "" }
        let date = point.id.formatted(date: .abbreviated, time: .omitted)
        guard point.low != point.high else { return "\(date): \(format(point.value))" }
        return L10n.text("\(date): average \(format(point.value)), from \(format(point.low)) to \(format(point.high))")
    }

    private func load() {
        guard isExpanded else { return }
        available = Self.choices.filter { metrics.series($0, drive: driveKey).count >= 2 }
        if metric.map({ !available.contains($0) }) ?? true {
            metric = available.first
        }
        guard let metric else {
            points = []
            return
        }
        let since = Date().addingTimeInterval(-Double(days) * 86_400)
        points = metrics.series(metric, drive: driveKey, since: since).map {
            Point(id: $0.day, low: $0.minimum, high: $0.maximum, value: $0.mean)
        }
    }

    private func format(_ value: Double) -> String {
        switch metric {
        case .temperature: return "\(Int(value.rounded()))°C"
        case .wear: return "\(Int(value.rounded()))%"
        case .usedBytes: return MountWatchFormatters.formatBytes(UInt64(max(0, value)))
        default: return "\(value.formatted(.number.precision(.fractionLength(0...1)))) ms"
        }
    }

    private static func name(_ metric: DriveMetric) -> String {
        switch metric {
        case .temperature: return L10n.text("Temperature")
        case .wear: return L10n.text("SSD endurance used")
        case .usedBytes: return L10n.text("Used space")
        case .readLatencySmall: return L10n.text("Response time: small reads")
        case .readLatencyLarge: return L10n.text("Response time: large reads")
        case .writeLatencySmall: return L10n.text("Response time: small writes")
        case .writeLatencyLarge: return L10n.text("Response time: large writes")
        default: return metric.rawValue
        }
    }
}

struct RemoteAlertsSection: View {
    @Bindable var store: MountWatchStore
    @State private var address = ""

    private var hint: String {
        switch store.settings.remoteAlertService {
        case .ntfy: return "https://ntfy.sh/your-secret-topic"
        case .slack: return "https://hooks.slack.com/services/…"
        case .discord: return "https://discord.com/api/webhooks/…"
        case .json: return "https://example.com/hook"
        }
    }

    var body: some View {
        Section {
            Toggle(L10n.tr("remote.enable", default: "Send alerts to my other devices"), isOn: $store.settings.remoteAlertsEnabled)
            if store.settings.remoteAlertsEnabled {
                Picker(L10n.tr("remote.service", default: "Service"), selection: $store.settings.remoteAlertService) {
                    ForEach(RemoteAlertService.allCases) { Text($0.label).tag($0) }
                }
                HStack {
                    TextField(L10n.tr("remote.address", default: "Address"), text: $address, prompt: Text(verbatim: hint))
                        .onSubmit { save() }
                    Button(L10n.tr("remote.save", default: "Save")) { save() }
                        .disabled(address == store.health.savedAlertAddress)
                }
                HStack {
                    Button(L10n.tr("remote.test", default: "Send Test Alert")) {
                        store.health.sendTestAlert(service: store.settings.remoteAlertService)
                    }
                    .disabled(store.health.isSendingTestAlert || store.health.savedAlertAddress.isEmpty)
                    if store.health.isSendingTestAlert {
                        ProgressView().controlSize(.small)
                    }
                    if let status = store.health.remoteAlertStatus {
                        Text(status)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text(L10n.tr("remote.title", default: "Remote Alerts"))
        } footer: {
            Text(L10n.text("Sent when a drive develops a problem, fails to mount, or disconnects. Alerts contain the drive's name, the problem, and this Mac's name, and go only to the address you enter. Anyone who knows an ntfy topic can read it, so choose a name that is hard to guess."))
        }
        .onChange(of: store.settings.remoteAlertsEnabled, initial: true) { _, isEnabled in
            // Reading the keychain only when needed avoids a pointless permission prompt.
            if isEnabled { address = store.health.savedAlertAddress }
        }
    }

    private func save() {
        _ = store.health.saveAlertAddress(address)
    }
}
