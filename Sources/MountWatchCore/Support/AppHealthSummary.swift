import Foundation

public struct AppMenuBarState: Sendable, Equatable {
    public let symbolName: String
    public let severity: DriveHealthStatus.Severity
    public let idleAlertHeadline: String?

    public init(
        symbolName: String,
        severity: DriveHealthStatus.Severity,
        idleAlertHeadline: String?
    ) {
        self.symbolName = symbolName
        self.severity = severity
        self.idleAlertHeadline = idleAlertHeadline
    }
}

public enum AppHealthSummary: Sendable {
    public static func evaluate(
        activeSessions: [ActiveCheckSession],
        unmountedExternalVolumes: [DiskVolumeInfo],
        externalDiskStats: [String: IOBlockStorageStats],
        hubReports: [USBHubReport],
        smartReports: [String: SmartHealthReport],
        assessments: [DriveAssessment] = [],
        nvmeTempThresholdC: Int = 75,
        hddTempThresholdC: Int = 55
    ) -> AppMenuBarState {
        if let primary = activeSessions.first {
            switch primary.health.severity {
            case .critical:
                return AppMenuBarState(
                    symbolName: "externaldrive.badge.exclamationmark",
                    severity: .critical,
                    idleAlertHeadline: nil
                )
            case .caution, .ok:
                return AppMenuBarState(
                    symbolName: "externaldrive.badge.timemachine",
                    severity: primary.health.severity,
                    idleAlertHeadline: nil
                )
            }
        }

        // Idle critical checks: live I/O errors, critical hub faults, failing/severely hot SMART
        let totalIOErrors = externalDiskStats.values.reduce(UInt64(0)) { $0 + $1.totalErrors }
        if totalIOErrors > 0 {
            return AppMenuBarState(
                symbolName: "externaldrive.badge.exclamationmark",
                severity: .critical,
                idleAlertHeadline: L10n.text("Hardware I/O errors detected (\(totalIOErrors))")
            )
        }

        if let criticalHub = hubReports.first(where: { $0.overallSeverity == .critical }) {
            return AppMenuBarState(
                symbolName: "externaldrive.badge.exclamationmark",
                severity: .critical,
                idleAlertHeadline: "\(criticalHub.displayName): \(criticalHub.statusBadgeLabel)"
            )
        }

        for (disk, report) in smartReports.sorted(by: { $0.key < $1.key }) {
            let threshold = temperatureLimit(for: report, disk: disk, hubReports: hubReports, nvme: nvmeTempThresholdC, hdd: hddTempThresholdC)
            if report.overallHealth == .failing {
                return AppMenuBarState(
                    symbolName: "externaldrive.badge.exclamationmark",
                    severity: .critical,
                    idleAlertHeadline: L10n.text("S.M.A.R.T. failure on /dev/\(disk)")
                )
            }
            if let temp = report.temperatureCelsius, temp >= threshold + 10 {
                return AppMenuBarState(
                    symbolName: "externaldrive.badge.exclamationmark",
                    severity: .critical,
                    idleAlertHeadline: L10n.text("Critical temperature (\(temp)°C) on /dev/\(disk)")
                )
            }
        }

        if let failing = assessments.first(where: { $0.verdict.level == .replaceSoon }) {
            return AppMenuBarState(
                symbolName: "externaldrive.badge.exclamationmark",
                severity: .critical,
                idleAlertHeadline: "\(failing.name): \(failing.verdict.level.label)"
            )
        }

        if !unmountedExternalVolumes.isEmpty {
            return AppMenuBarState(
                symbolName: "externaldrive.badge.questionmark",
                severity: .caution,
                idleAlertHeadline: nil
            )
        }

        // Idle caution checks: warning SMART / elevated temp or hub caution
        for (disk, report) in smartReports.sorted(by: { $0.key < $1.key }) {
            let threshold = temperatureLimit(for: report, disk: disk, hubReports: hubReports, nvme: nvmeTempThresholdC, hdd: hddTempThresholdC)
            // Temperature is judged separately below, against the user's limit.
            if report.health(temperatureWarningCelsius: .max) == .warning {
                return AppMenuBarState(
                    symbolName: "externaldrive.badge.exclamationmark",
                    severity: .caution,
                    idleAlertHeadline: L10n.text("S.M.A.R.T. warning on /dev/\(disk)")
                )
            }
            if let temp = report.temperatureCelsius, temp >= threshold {
                return AppMenuBarState(
                    symbolName: "externaldrive.badge.exclamationmark",
                    severity: .caution,
                    idleAlertHeadline: L10n.text("High drive temperature (\(temp)°C) on /dev/\(disk)")
                )
            }
        }

        if let watched = assessments.first(where: { $0.verdict.level == .watch }) {
            return AppMenuBarState(
                symbolName: "externaldrive.badge.exclamationmark",
                severity: .caution,
                idleAlertHeadline: watched.verdict.findings.first.map { "\(watched.name): \($0.text)" }
            )
        }

        if let cautionHub = hubReports.first(where: { $0.overallSeverity == .caution }) {
            return AppMenuBarState(
                symbolName: "externaldrive.badge.exclamationmark",
                severity: .caution,
                idleAlertHeadline: "\(cautionHub.displayName): \(cautionHub.statusBadgeLabel)"
            )
        }

        return AppMenuBarState(
            symbolName: "externaldrive.badge.checkmark",
            severity: .ok,
            idleAlertHeadline: nil
        )
    }

    /// The user's warning limit that applies to this drive (HDD or SSD).
    public static func temperatureLimit(
        for report: SmartHealthReport,
        disk: String,
        hubReports: [USBHubReport],
        nvme: Int,
        hdd: Int
    ) -> Int {
        let isHDD = hubReports.contains { $0.containsRotationalDisk(disk) }
            || (report.driveKind == .ata && report.percentageUsed == nil)
        return isHDD ? hdd : nvme
    }
}
