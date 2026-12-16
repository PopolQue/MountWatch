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
            let detail = report.criticalWarningDescriptions.first ?? "Drive failed its S.M.A.R.T. health check."
            alerts.append(SmartAlert(
                kind: .failed,
                title: "S.M.A.R.T. Health Failure",
                body: "\(detail) Back up data immediately.",
                isCritical: true
            ))
        }

        if let temp = report.temperatureCelsius {
            let threshold = isRotational ? hddTempThresholdC : nvmeTempThresholdC
            if temp >= threshold {
                alerts.append(SmartAlert(
                    kind: .overheating,
                    title: "Drive Overheating (\(temp)°C)",
                    body: "Drive temperature reached \(temp)°C (warning threshold \(threshold)°C). Improve airflow or pause heavy transfers.",
                    isCritical: temp >= threshold + 10
                ))
            }
        }

        if let wear = report.percentageUsed, wear >= 90 {
            let lifeLeft = max(0, 100 - wear)
            alerts.append(SmartAlert(
                kind: .highWear,
                title: "SSD Wear Critical (\(lifeLeft)% Life Left)",
                body: "SSD has consumed \(wear)% of its rated endurance. Plan a replacement and keep backups current.",
                isCritical: wear >= 98
            ))
        }

        if report.isSpareLow,
           let spare = report.availableSparePercent,
           let thresh = report.availableSpareThresholdPercent {
            alerts.append(SmartAlert(
                kind: .lowSpare,
                title: "Low Available Spare (\(spare)%)",
                body: "NVMe spare blocks dropped to \(spare)% (threshold \(thresh)%). Back up data soon.",
                isCritical: true
            ))
        }

        let currentMediaErrors = report.totalMediaOrSectorErrors
        let previousMediaErrors = previousLedger?.lastSmartMediaErrors ?? 0
        if currentMediaErrors > previousMediaErrors {
            let delta = currentMediaErrors - previousMediaErrors
            alerts.append(SmartAlert(
                kind: .newMediaErrors,
                title: "New Media / Sector Errors (\(currentMediaErrors))",
                body: "Detected \(delta) new uncorrectable or pending sector \(delta == 1 ? "error" : "errors") via S.M.A.R.T. Back up important files.",
                isCritical: true
            ))
        }

        if let crc = report.crcErrorCount, crc >= 5 {
            let prevCrc = previousLedger?.lastSmartCrcErrors ?? 0
            if crc > prevCrc {
                alerts.append(SmartAlert(
                    kind: .newCrcErrors,
                    title: "USB / SATA Cable Errors (\(crc) CRC)",
                    body: "UDMA CRC error count increased to \(crc). This usually indicates a loose or faulty cable or enclosure.",
                    isCritical: false
                ))
            }
        }

        return alerts
    }
}
