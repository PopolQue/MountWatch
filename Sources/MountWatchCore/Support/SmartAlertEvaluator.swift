import Foundation

public enum SmartAlertKind: String, Sendable, Equatable {
    case failed
    case overheating
    case highWear
    case lowSpare
    case newMediaErrors
    case newCrcErrors
}

public struct SmartAlert: Sendable, Equatable {
    public let kind: SmartAlertKind
    public let title: String
    public let body: String
    public let isCritical: Bool

    public init(kind: SmartAlertKind, title: String, body: String, isCritical: Bool) {
        self.kind = kind
        self.title = title
        self.body = body
        self.isCritical = isCritical
    }
}

public enum SmartAlertEvaluator {
    public static func evaluate(
        report: SmartHealthReport,
        previousLedger: DriveReliabilityLedger?,
        isRotational: Bool,
        nvmeTempThresholdC: Int = 75,
        hddTempThresholdC: Int = 55
    ) -> [SmartAlert] {
        var alerts: [SmartAlert] = []

        if report.passed == false || (report.criticalWarningFlags ?? 0) != 0 {
            let detail = report.criticalWarningDescriptions.first ?? L10n.text("Drive failed its S.M.A.R.T. health check.")
            alerts.append(SmartAlert(
                kind: .failed,
                title: L10n.text("S.M.A.R.T. Health Failure"),
                body: L10n.text("\(detail) Back up data immediately."),
                isCritical: true
            ))
        }

        if let temp = report.temperatureCelsius {
            let threshold = isRotational ? hddTempThresholdC : nvmeTempThresholdC
            if temp >= threshold {
                alerts.append(SmartAlert(
                    kind: .overheating,
                    title: L10n.text("Drive Overheating (\(temp)°C)"),
                    body: L10n.text("Drive temperature reached \(temp)°C (warning threshold \(threshold)°C). Improve airflow or pause heavy transfers."),
                    isCritical: temp >= threshold + 10
                ))
            }
        }

        if let wear = report.percentageUsed, wear >= 90 {
            let lifeLeft = max(0, 100 - wear)
            alerts.append(SmartAlert(
                kind: .highWear,
                title: L10n.text("SSD Wear Critical (\(lifeLeft)% Life Left)"),
                body: L10n.text("SSD has consumed \(wear)% of its rated endurance. Plan a replacement and keep backups current."),
                isCritical: wear >= 98
            ))
        }

        if report.isSpareLow,
           let spare = report.availableSparePercent,
           let thresh = report.availableSpareThresholdPercent {
            alerts.append(SmartAlert(
                kind: .lowSpare,
                title: L10n.text("Low Available Spare (\(spare)%)"),
                body: L10n.text("NVMe spare blocks dropped to \(spare)% (threshold \(thresh)%). Back up data soon."),
                isCritical: true
            ))
        }

        let currentMediaErrors = report.totalMediaOrSectorErrors
        let previousMediaErrors = previousLedger?.lastSmartMediaErrors ?? 0
        if currentMediaErrors > previousMediaErrors {
            let delta = currentMediaErrors - previousMediaErrors
            alerts.append(SmartAlert(
                kind: .newMediaErrors,
                title: L10n.text("New Media / Sector Errors (\(currentMediaErrors))"),
                body: L10n.text("Detected \(delta) new uncorrectable or pending sector \(delta == 1 ? L10n.text("error") : L10n.text("errors")) via S.M.A.R.T. Back up important files."),
                isCritical: true
            ))
        }

        if let crc = report.crcErrorCount, crc >= 5 {
            let prevCrc = previousLedger?.lastSmartCrcErrors ?? 0
            if crc > prevCrc {
                alerts.append(SmartAlert(
                    kind: .newCrcErrors,
                    title: L10n.text("USB / SATA Cable Errors (\(crc) CRC)"),
                    body: L10n.text("UDMA CRC error count increased to \(crc). This usually indicates a loose or faulty cable or enclosure."),
                    isCritical: false
                ))
            }
        }

        return alerts
    }
}
