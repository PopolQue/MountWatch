import Foundation

public enum DriveVerdictLevel: String, Sendable, Codable, Comparable {
    case unknown
    case healthy
    case watch
    case replaceSoon

    private var rank: Int {
        switch self {
        case .unknown: return 0
        case .healthy: return 1
        case .watch: return 2
        case .replaceSoon: return 3
        }
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.rank < rhs.rank
    }

    public var label: String {
        switch self {
        case .unknown: return L10n.text("Not enough data")
        case .healthy: return L10n.text("Healthy")
        case .watch: return L10n.text("Watch")
        case .replaceSoon: return L10n.text("Replace soon")
        }
    }
}

public struct DriveFinding: Sendable, Equatable, Codable {
    public enum Kind: String, Sendable, Codable, CaseIterable {
        case smartFailure
        case smartWarning
        case heat
        case ioErrors
        case disconnects
        case failedMounts
        case slowResponses
        case slowRepairs
        case wearOut
        case unreadableFiles
        case corruptedFiles
        case unstableReads
        case failedTest
    }

    public let kind: Kind
    /// Either `.watch` or `.replaceSoon`.
    public let level: DriveVerdictLevel
    public let text: String

    public init(_ kind: Kind, _ level: DriveVerdictLevel, _ text: String) {
        self.kind = kind
        self.level = level
        self.text = text
    }
}

public struct DriveVerdict: Sendable, Equatable {
    public let level: DriveVerdictLevel
    /// Why, most serious first. Empty for healthy drives.
    public let findings: [DriveFinding]
    /// Set only when there is a problem, since that is when a backup matters.
    public let backupNote: String?

    public init(level: DriveVerdictLevel, findings: [DriveFinding] = [], backupNote: String? = nil) {
        self.level = level
        self.findings = findings
        self.backupNote = backupNote
    }

    public var reasons: [String] {
        findings.map(\.text) + [backupNote].compactMap { $0 }
    }
}

/// Everything known about one drive, gathered from the stores and the latest readings.
public struct DriveAssessment: Sendable, Equatable {
    public let driveKey: String
    public let name: String
    public let verdict: DriveVerdict
    public let latency: LatencyTrend
    public let wearOutDate: Date?
    public let diskFullDate: Date?
    public let temperatureCelsius: Int?
    public let wearPercent: Int?
    public let recentIOErrors: Int
    public let recentDisconnects: Int
    public let integrity: IntegritySummary?
    public let lastTest: DriveTestResult?
}

public enum DriveHealthAssessor {
    static let recentDays = 30

    public struct Input: Sendable {
        /// Key of the drive's main volume, shared with the reliability ledger.
        public var driveKey: String
        public var name: String
        public var ledger: DriveReliabilityLedger?
        public var smart: SmartHealthReport?
        public var temperatureLimitCelsius: Int
        public var capacityBytes: UInt64?
        public var integrity: IntegritySummary?
        public var backup: BackupStatus

        public init(
            driveKey: String,
            name: String,
            ledger: DriveReliabilityLedger?,
            smart: SmartHealthReport?,
            temperatureLimitCelsius: Int,
            capacityBytes: UInt64?,
            integrity: IntegritySummary?,
            backup: BackupStatus = .unknown
        ) {
            self.driveKey = driveKey
            self.name = name
            self.ledger = ledger
            self.smart = smart
            self.temperatureLimitCelsius = temperatureLimitCelsius
            self.capacityBytes = capacityBytes
            self.integrity = integrity
            self.backup = backup
        }
    }

    public static func assess(_ input: Input, metrics: DriveMetricsStore, now: Date = Date()) -> DriveAssessment {
        let recent = now.addingTimeInterval(-Double(recentDays) * 86_400)
        let latency = LatencyTrend.evaluate(drive: input.driveKey, metrics: metrics, now: now)
        let wearOut = DriveForecast.wearOut(metrics.series(.wear, drive: input.driveKey), now: now)
        let ioErrors = Int(metrics.total(.ioErrors, drive: input.driveKey, since: recent))
        let disconnects = Int(metrics.total(.disconnects, drive: input.driveKey, since: recent))
        let lastTest = metrics.lastTest(drive: input.driveKey)

        return DriveAssessment(
            driveKey: input.driveKey,
            name: input.name,
            verdict: verdict(
                input, latency: latency, wearOut: wearOut, ioErrors: ioErrors,
                disconnects: disconnects, lastTest: lastTest, now: now
            ),
            latency: latency,
            wearOutDate: wearOut,
            diskFullDate: input.capacityBytes.flatMap {
                DriveForecast.diskFull(metrics.series(.usedBytes, drive: input.driveKey), capacityBytes: $0, now: now)
            },
            temperatureCelsius: input.smart?.temperatureCelsius,
            wearPercent: input.smart?.percentageUsed ?? input.ledger?.lastSmartWearPercent,
            recentIOErrors: ioErrors,
            recentDisconnects: disconnects,
            integrity: input.integrity,
            lastTest: lastTest
        )
    }

    private static func verdict(
        _ input: Input,
        latency: LatencyTrend,
        wearOut: Date?,
        ioErrors: Int,
        disconnects: Int,
        lastTest: DriveTestResult?,
        now: Date
    ) -> DriveVerdict {
        var findings: [DriveFinding] = []
        func add(_ kind: DriveFinding.Kind, _ level: DriveVerdictLevel, _ text: String) {
            findings.append(DriveFinding(kind, level, text))
        }

        // S.M.A.R.T.: the drive's own opinion.
        if let smart = input.smart {
            let alerts = smart.healthAlerts(temperatureWarningCelsius: .max)
            if isOnlyTemperatureWarning(smart) {
                add(.heat, .watch, L10n.text("The drive reports that it is overheating."))
            } else {
                switch smart.health(temperatureWarningCelsius: .max) {
                case .failing:
                    add(.smartFailure, .replaceSoon, alerts.isEmpty ? L10n.text("S.M.A.R.T. reports a failure.") : alerts.joined(separator: " · "))
                case .warning:
                    add(.smartWarning, .watch, alerts.isEmpty ? L10n.text("S.M.A.R.T. reports a warning.") : alerts.joined(separator: " · "))
                default:
                    break
                }
            }
            if let temperature = smart.temperatureCelsius, temperature >= input.temperatureLimitCelsius {
                add(.heat, .watch, L10n.text("Running hot: \(temperature)°C (your limit is \(input.temperatureLimitCelsius)°C)."))
            }
        } else if input.ledger?.lastSmartPassed == false {
            add(.smartFailure, .replaceSoon, L10n.text("The last S.M.A.R.T. check failed."))
        }

        // Errors seen by macOS. Cables and hubs cause these too, so look for signs of a bad connection first.
        let looksLikeConnection = disconnects >= 3 || (input.smart?.crcErrorCount ?? 0) >= 5
        if ioErrors > 0 {
            let text = L10n.text("\(ioErrors) I/O \(ioErrors == 1 ? L10n.text("error") : L10n.text("errors")) in the last \(recentDays) days.")
            if looksLikeConnection {
                add(.ioErrors, .watch, text + L10n.text(" The connection looks unstable, so try another cable or port first."))
            } else {
                add(.ioErrors, ioErrors >= 10 ? .replaceSoon : .watch, text)
            }
        }
        if disconnects >= 3 {
            add(.disconnects, .watch, L10n.text("Disconnected unexpectedly \(disconnects) times in the last \(recentDays) days. Check the cable, hub, and power."))
        }
        let failedMounts = (input.ledger?.repairHistory ?? []).filter {
            $0.outcome == .failedToMount && now.timeIntervalSince($0.completedAt) < Double(recentDays) * 86_400
        }.count
        if failedMounts >= 2 {
            add(.failedMounts, .watch, L10n.text("Failed to mount \(failedMounts) times in the last \(recentDays) days."))
        }

        if case .slowing(let ratio, let baseline, let recent) = latency {
            let text = L10n.text("Responses are \(L10n.decimal(ratio))× slower than usual (\(L10n.decimal(recent)) ms, normally \(L10n.decimal(baseline)) ms).")
            add(.slowResponses, ratio >= 4 && ioErrors > 0 && !looksLikeConnection ? .replaceSoon : .watch, text)
        }
        if case .lengthening(let ratio, _, _, _, _) = input.ledger?.repairTrend {
            add(.slowRepairs, .watch, L10n.text("Filesystem checks take \(L10n.decimal(ratio))× longer than they used to."))
        }

        if let wearOut {
            let days = max(0, Int(wearOut.timeIntervalSince(now) / 86_400))
            if days < 90 {
                add(.wearOut, .replaceSoon, L10n.text("At the current rate, the SSD reaches its rated endurance in about \(days) days."))
            } else if days < 365 {
                add(.wearOut, .watch, L10n.text("At the current rate, the SSD reaches its rated endurance in about \(days / 30) months."))
            }
        }

        // Your files.
        if let integrity = input.integrity {
            let unreadable = integrity.count(.unreadable)
            if unreadable > 0 {
                add(.unreadableFiles, .replaceSoon, L10n.text("\(files(unreadable)) can't be read."))
            }
            let corrupted = integrity.count(.corrupted)
            if corrupted > 0 {
                add(.corruptedFiles, .watch, L10n.text("\(files(corrupted)) changed without being modified, which points to silent corruption."))
            }
            let unstable = integrity.count(.unstable)
            if unstable > 0 {
                add(.unstableReads, .watch, L10n.text("\(files(unstable)) read back differently each time. Try another cable or port."))
            }
        }
        if let lastTest, lastTest.foundProblem {
            add(.failedTest, .replaceSoon, lastTest.status == .dataMismatch
                ? L10n.text("The drive test read back wrong data. The drive is failing or has less capacity than it claims.")
                : L10n.text("The drive test hit an I/O error."))
        }

        guard !findings.isEmpty else {
            let hasEvidence = input.smart != nil
                || latency != .learning
                || input.integrity?.lastCompletedAt != nil
                || lastTest?.status == .passed
            return DriveVerdict(level: hasEvidence ? .healthy : .unknown)
        }
        let serious = findings.filter { $0.level == .replaceSoon }
        return DriveVerdict(
            level: serious.isEmpty ? .watch : .replaceSoon,
            findings: serious + findings.filter { $0.level != .replaceSoon },
            backupNote: input.backup.note(now: now)
        )
    }

    /// NVMe raises its "critical" flag for heat alone, which is not a reason to replace a drive.
    private static func isOnlyTemperatureWarning(_ report: SmartHealthReport) -> Bool {
        report.criticalWarningFlags == 0x02
            && report.passed != false
            && (report.percentageUsed ?? 0) < 98
            && report.totalMediaOrSectorErrors == 0
            && !report.isSpareLow
    }

    private static func files(_ count: Int) -> String {
        "\(count) \(count == 1 ? L10n.text("file") : L10n.text("files"))"
    }
}
