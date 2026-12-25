import Foundation

/// Text format for Prometheus, e.g. for node_exporter's textfile collector.
public enum PrometheusExporter {
    public struct Drive: Sendable {
        public let device: String
        public let assessment: DriveAssessment
        public let freeBytes: UInt64?
        public let capacityBytes: UInt64?
        public let isMounted: Bool

        public init(device: String, assessment: DriveAssessment, freeBytes: UInt64?, capacityBytes: UInt64?, isMounted: Bool) {
            self.device = device
            self.assessment = assessment
            self.freeBytes = freeBytes
            self.capacityBytes = capacityBytes
            self.isMounted = isMounted
        }

        /// Errors and disconnects are only counted for external drives.
        var isInternal: Bool { assessment.driveKey == DriveHealthMonitor.internalDriveKey(device) }
    }

    public static func render(_ drives: [Drive], activeChecks: Int) -> String {
        var lines: [String] = []
        func gauge(_ name: String, _ help: String, _ value: (Drive) -> Double?) {
            let samples = drives.compactMap { drive in value(drive).map { (drive, $0) } }
            guard !samples.isEmpty else { return }
            lines.append("# HELP mountwatch_\(name) \(help)")
            lines.append("# TYPE mountwatch_\(name) gauge")
            for (drive, number) in samples {
                lines.append("mountwatch_\(name){device=\"\(escape(drive.device))\",name=\"\(escape(drive.assessment.name))\"} \(format(number))")
            }
        }

        lines.append("# HELP mountwatch_active_checks Filesystem checks running now.")
        lines.append("# TYPE mountwatch_active_checks gauge")
        lines.append("mountwatch_active_checks \(activeChecks)")
        gauge("drive_verdict", "Overall verdict: 0 healthy, 1 watch, 2 replace soon, -1 not enough data.") {
            switch $0.assessment.verdict.level {
            case .unknown: return -1
            case .healthy: return 0
            case .watch: return 1
            case .replaceSoon: return 2
            }
        }
        gauge("drive_mounted", "Whether the main volume is mounted.") { $0.isMounted ? 1 : 0 }
        gauge("drive_temperature_celsius", "Drive temperature.") { $0.assessment.temperatureCelsius.map(Double.init) }
        gauge("drive_wear_percent", "Share of rated SSD endurance used.") { $0.assessment.wearPercent.map(Double.init) }
        gauge("drive_latency_milliseconds", "Median daily response time over the last week.") {
            switch $0.assessment.latency {
            case .learning: return nil
            case .stable(_, let recent), .slowing(_, _, let recent): return recent
            }
        }
        gauge("drive_io_errors_30d", "I/O errors in the last 30 days.") { $0.isInternal ? nil : Double($0.assessment.recentIOErrors) }
        gauge("drive_disconnects_30d", "Unexpected disconnects in the last 30 days.") { $0.isInternal ? nil : Double($0.assessment.recentDisconnects) }
        gauge("drive_free_bytes", "Free space on the main volume.") { $0.freeBytes.map(Double.init) }
        gauge("drive_size_bytes", "Size of the main volume.") { $0.capacityBytes.map(Double.init) }
        gauge("drive_integrity_issues", "Files flagged by the integrity check.") {
            $0.assessment.integrity.map { Double($0.issueCounts.values.reduce(0, +)) }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
    }

    private static func format(_ value: Double) -> String {
        value == value.rounded() && abs(value) < 1e15 ? String(Int64(value)) : String(value)
    }
}
