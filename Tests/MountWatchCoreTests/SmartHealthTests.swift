import Foundation
import Testing
@testable import MountWatchCore

@Suite("S.M.A.R.T. Health & Diagnostics")
struct SmartHealthTests {
    @Test("IOKitSmartParser decodes 512-byte NVMe SMART log including Kelvin temp, TBW, wear, spare, and critical flags")
    func parsesNVMeBinaryLog() {
        var bytes = [UInt8](repeating: 0, count: 512)
        bytes[0] = 0x05 // spare below threshold + reliability degraded
        // 318 K = 45 C (0x013E LE)
        bytes[1] = 0x3E
        bytes[2] = 0x01
        bytes[3] = 8    // available spare 8%
        bytes[4] = 10   // threshold 10%
        bytes[5] = 88   // 88% used -> 12% life left

        func writeUInt64LE(_ value: UInt64, at offset: Int) {
            for i in 0..<8 {
                bytes[offset + i] = UInt8((value >> (i * 8)) & 0xFF)
            }
        }

        writeUInt64LE(100_000, at: 32)  // dataUnitsRead
        writeUInt64LE(200_000, at: 48)  // dataUnitsWritten = 102.4 GB
        writeUInt64LE(42, at: 112)      // powerCycles
        writeUInt64LE(1234, at: 128)    // powerOnHours
        writeUInt64LE(7, at: 144)       // unsafeShutdowns
        writeUInt64LE(2, at: 160)       // mediaErrors

        let report = IOKitSmartParser.parseNVMeData(
            Data(bytes),
            wholeDiskBSDName: "disk4",
            modelName: "Samsung SSD 990 PRO"
        )
        #expect(report != nil)
        #expect(report?.source == .iokitNVMe)
        #expect(report?.driveKind == .nvme)
        #expect(report?.passed == false)
        #expect(report?.temperatureCelsius == 45)
        #expect(report?.percentageUsed == 88)
        #expect(report?.lifeRemainingPercent == 12)
        #expect(report?.availableSparePercent == 8)
        #expect(report?.availableSpareThresholdPercent == 10)
        #expect(report?.dataUnitsWrittenBytes == 102_400_000_000)
        #expect(report?.powerOnHours == 1234)
        #expect(report?.powerCycles == 42)
        #expect(report?.unsafeShutdowns == 7)
        #expect(report?.mediaErrors == 2)
        #expect(report?.overallHealth == .failing)
        #expect(report?.criticalWarningDescriptions.contains("Available spare below threshold") == true)
        #expect(report?.criticalWarningDescriptions.contains("NVM subsystem reliability degraded") == true)
    }

    @Test("IOKitSmartParser decodes 512-byte ATA SMART data and thresholds including CRC and pending sectors")
    func parsesATABinaryLog() {
        var data = [UInt8](repeating: 0, count: 512)
        var thresholds = [UInt8](repeating: 0, count: 512)

        func setAttr(slot: Int, id: UInt8, current: UInt8, worst: UInt8, raw: UInt64, threshold: UInt8) {
            let offset = 2 + slot * 12
            data[offset] = id
            data[offset + 3] = current
            data[offset + 4] = worst
            for i in 0..<6 {
                data[offset + 5 + i] = UInt8((raw >> (i * 8)) & 0xFF)
            }
            thresholds[offset] = id
            thresholds[offset + 1] = threshold
        }

        setAttr(slot: 0, id: 5, current: 100, worst: 100, raw: 3, threshold: 10)
        setAttr(slot: 1, id: 9, current: 95, worst: 95, raw: 2500, threshold: 0)
        setAttr(slot: 2, id: 194, current: 61, worst: 50, raw: 39, threshold: 0)
        setAttr(slot: 3, id: 197, current: 100, worst: 100, raw: 1, threshold: 0)
        setAttr(slot: 4, id: 199, current: 199, worst: 199, raw: 12, threshold: 0)

        let report = IOKitSmartParser.parseATAData(
            Data(data),
            thresholds: Data(thresholds),
            exceededCondition: false,
            wholeDiskBSDName: "disk5",
            modelName: "WDC WD40EFRX"
        )
        #expect(report != nil)
        #expect(report?.source == .iokitATA)
        #expect(report?.driveKind == .ata)
        #expect(report?.passed == true)
        #expect(report?.temperatureCelsius == 39)
        #expect(report?.powerOnHours == 2500)
        #expect(report?.reallocatedSectors == 3)
        #expect(report?.pendingSectors == 1)
        #expect(report?.crcErrorCount == 12)
        #expect(report?.overallHealth == .failing)
        #expect(report?.healthAlerts.contains { $0.contains("UDMA CRC errors") } == true)
    }

    @Test("SmartCtlParser extracts extended NVMe and ATA attributes from JSON")
    func parsesExtendedSmartCtlJSON() {
        let nvmeJSON = """
        {
          "model_name": "WD_BLACK SN850X 2000GB",
          "smart_status": { "passed": true },
          "temperature": { "current": 48 },
          "power_on_time": { "hours": 410 },
          "nvme_smart_health_information_log": {
            "critical_warning": 0,
            "temperature": 48,
            "available_spare": 100,
            "available_spare_threshold": 10,
            "percentage_used": 6,
            "data_units_read": 40000,
            "data_units_written": 50000,
            "power_cycles": 31,
            "unsafe_shutdowns": 4,
            "media_errors": 0
          }
        }
        """
        let report = SmartCtlParser.parse(jsonData: Data(nvmeJSON.utf8), wholeDiskBSDName: "disk6")
        #expect(report?.source == .smartctl)
        #expect(report?.driveKind == .nvme)
        #expect(report?.percentageUsed == 6)
        #expect(report?.lifeRemainingPercent == 94)
        #expect(report?.dataUnitsWrittenBytes == 25_600_000_000)
        #expect(report?.unsafeShutdowns == 4)
        #expect(report?.overallHealth == .healthy)
    }

    @Test("SmartAlertEvaluator checks temperature thresholds, high wear, and delta-only media/CRC alerts")
    func evaluatesSmartAlerts() {
        let now = Date()
        let prevLedger = DriveReliabilityLedger(
            volumeKey: "VOL-SMART",
            volumeName: "FastNVMe",
            firstSeenAt: now,
            lastSeenAt: now,
            lastSmartMediaErrors: 2,
            lastSmartCrcErrors: 6
        )

        // Same mediaErrors (2) and crcErrors (6) -> no duplicate error alerts, but overheating triggers
        let hotSameErrors = SmartHealthReport(
            wholeDiskBSDName: "disk4",
            passed: true,
            temperatureCelsius: 78,
            powerOnHours: 100,
            reallocatedSectors: 0,
            pendingSectors: 0,
            modelName: "NVMe",
            summary: "",
            source: .iokitNVMe,
            driveKind: .nvme,
            percentageUsed: 92,
            mediaErrors: 2,
            crcErrorCount: 6
        )
        let alerts1 = SmartAlertEvaluator.evaluate(
            report: hotSameErrors,
            previousLedger: prevLedger,
            isRotational: false,
            nvmeTempThresholdC: 75,
            hddTempThresholdC: 55
        )
        #expect(alerts1.map(\.kind).contains(.overheating))
        #expect(alerts1.map(\.kind).contains(.highWear))
        #expect(!alerts1.map(\.kind).contains(.newMediaErrors))
        #expect(!alerts1.map(\.kind).contains(.newCrcErrors))

        // Incrementing mediaErrors (3) triggers newMediaErrors
        let moreErrors = SmartHealthReport(
            wholeDiskBSDName: "disk4",
            passed: true,
            temperatureCelsius: 45,
            powerOnHours: 100,
            reallocatedSectors: 0,
            pendingSectors: 0,
            modelName: "NVMe",
            summary: "",
            source: .iokitNVMe,
            driveKind: .nvme,
            mediaErrors: 3
        )
        let alerts2 = SmartAlertEvaluator.evaluate(
            report: moreErrors,
            previousLedger: prevLedger,
            isRotational: false
        )
        #expect(alerts2.map(\.kind) == [.newMediaErrors])
    }

    @Test("FileCheckHistoryStore records peak temp, caps smartSnapshots at 20, and decodes v0.3 settings")
    func persistsSmartSnapshotsAndBackCompatSettings() throws {
        let legacySettingsJSON = """
        {
          "idlePollIntervalSeconds": 5.0,
          "notifications": { "enabled": true, "playSound": false }
        }
        """
        let decoded = try JSONDecoder().decode(MountWatchSettings.self, from: Data(legacySettingsJSON.utf8))
        #expect(decoded.enableBackgroundSmartMonitoring == true)
        #expect(decoded.smartPollIntervalMinutes == 30)
        #expect(decoded.smartTempWarningCelsiusNVMe == 75)
        #expect(decoded.smartTempWarningCelsiusHDD == 55)
        #expect(decoded.notifications.onSmartAlert == true)
        #expect(decoded.notifications.playSound == false)

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mw-smart-store-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = FileCheckHistoryStore(fileURL: tempDir.appendingPathComponent("history.json"))
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)

        for idx in 0..<25 {
            let temp = idx == 10 ? 68 : 40 + (idx % 5)
            let report = SmartHealthReport(
                wholeDiskBSDName: "disk4",
                passed: true,
                temperatureCelsius: temp,
                powerOnHours: 100 + idx,
                reallocatedSectors: 0,
                pendingSectors: 0,
                modelName: "NVMe",
                summary: "",
                source: .iokitNVMe,
                driveKind: .nvme,
                percentageUsed: 5,
                dataUnitsWrittenBytes: 5_000_000_000
            )
            store.recordSmartReport(
                volumeKey: "UUID-SMART",
                volumeName: "WorkNVMe",
                report: report,
                at: baseDate.addingTimeInterval(Double(idx) * 3600)
            )
        }

        let ledger = store.loadDriveLedgers()["UUID-SMART"]
        #expect(ledger?.peakSmartTemperatureC == 68)
        #expect(ledger?.lastSmartWearPercent == 5)
        #expect(ledger?.lastSmartTotalWrittenBytes == 5_000_000_000)
        #expect(ledger?.smartSnapshots.count == FileCheckHistoryStore.maxSmartSnapshotsPerDrive)
    }
}
