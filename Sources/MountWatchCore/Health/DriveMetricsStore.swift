import Foundation

public enum DriveMetric: String, CaseIterable, Sendable, Codable {
    case temperature = "temperature_c"
    case wear = "wear_percent"
    case mediaErrors = "media_errors"
    case crcErrors = "crc_errors"
    case ioErrors = "io_errors"
    case disconnects = "disconnects"
    case usedBytes = "used_bytes"
    /// Latency depends on request size, so small (up to 64 KiB) and large requests are tracked apart.
    case readLatencySmall = "read_latency_small_ms"
    case readLatencyLarge = "read_latency_large_ms"
    case writeLatencySmall = "write_latency_small_ms"
    case writeLatencyLarge = "write_latency_large_ms"
    case testReadSpeed = "test_read_mbps"
    case testWriteSpeed = "test_write_mbps"

    public static let latency: [DriveMetric] = [
        .readLatencySmall, .readLatencyLarge, .writeLatencySmall, .writeLatencyLarge,
    ]
}

/// One UTC day of one metric.
public struct DailyMetric: Sendable, Equatable, Codable {
    public let day: Date
    public let minimum: Double
    public let maximum: Double
    public let mean: Double
    public let last: Double
    public let total: Double

    public init(day: Date, minimum: Double, maximum: Double, mean: Double, last: Double, total: Double) {
        self.day = day
        self.minimum = minimum
        self.maximum = maximum
        self.mean = mean
        self.last = last
        self.total = total
    }
}

/// Years of per-drive history, stored as one row per drive, metric, and day.
public final class DriveMetricsStore: Sendable {
    public static let retentionDays = 5 * 366
    private static let secondsPerDay: TimeInterval = 86_400
    private let database: SQLiteDatabase

    public init?(fileURL: URL = MountWatchStorage.defaultDirectory.appendingPathComponent("metrics.sqlite")) {
        guard let database = SQLiteDatabase(url: fileURL, schema: [
            """
            CREATE TABLE IF NOT EXISTS daily (
                drive TEXT NOT NULL, metric TEXT NOT NULL, day INTEGER NOT NULL,
                minimum REAL NOT NULL, maximum REAL NOT NULL, sum REAL NOT NULL, weight REAL NOT NULL,
                last REAL NOT NULL, PRIMARY KEY (drive, metric, day)
            ) WITHOUT ROWID
            """,
            "CREATE TABLE IF NOT EXISTS drive_tests (drive TEXT PRIMARY KEY, result BLOB NOT NULL)",
        ]) else { return nil }
        self.database = database
    }

    /// `weight` is the number of observations behind `value`, e.g. the I/O count of a latency average.
    public func record(_ metric: DriveMetric, _ value: Double, weight: Double = 1, drive: String, at date: Date = Date()) {
        guard value.isFinite, weight.isFinite, weight > 0, !drive.isEmpty else { return }
        database.run(
            """
            INSERT INTO daily (drive, metric, day, minimum, maximum, sum, weight, last)
            VALUES (?1, ?2, ?3, ?4, ?4, ?5, ?6, ?4)
            ON CONFLICT (drive, metric, day) DO UPDATE SET
                minimum = min(minimum, excluded.minimum), maximum = max(maximum, excluded.maximum),
                sum = sum + excluded.sum, weight = weight + excluded.weight, last = excluded.last
            """,
            [.text(drive), .text(metric.rawValue), .int(Self.dayNumber(date)), .real(value), .real(value * weight), .real(weight)]
        )
    }

    public func series(_ metric: DriveMetric, drive: String, since: Date = .distantPast) -> [DailyMetric] {
        database.rows(
            """
            SELECT day, minimum, maximum, sum, weight, last FROM daily
            WHERE drive = ? AND metric = ? AND day >= ? ORDER BY day
            """,
            [.text(drive), .text(metric.rawValue), .int(Self.dayNumber(since))]
        ).compactMap { row in
            guard let day = row[0].intValue, let minimum = row[1].doubleValue, let maximum = row[2].doubleValue,
                  let sum = row[3].doubleValue, let weight = row[4].doubleValue, weight > 0,
                  let last = row[5].doubleValue else { return nil }
            return DailyMetric(
                day: Date(timeIntervalSince1970: TimeInterval(day) * Self.secondsPerDay),
                minimum: minimum,
                maximum: maximum,
                mean: sum / weight,
                last: last,
                total: sum
            )
        }
    }

    /// Sum of an event-count metric such as `.ioErrors`.
    public func total(_ metric: DriveMetric, drive: String, since: Date) -> Double {
        series(metric, drive: drive, since: since).reduce(0) { $0 + $1.total }
    }

    public func recordSmart(_ report: SmartHealthReport, drive: String, at date: Date = Date()) {
        database.transaction {
            if let temperature = report.temperatureCelsius {
                record(.temperature, Double(temperature), drive: drive, at: date)
            }
            if let wear = report.percentageUsed {
                record(.wear, Double(wear), drive: drive, at: date)
            }
            record(.mediaErrors, Double(report.totalMediaOrSectorErrors), drive: drive, at: date)
            if let crc = report.crcErrorCount {
                record(.crcErrors, Double(crc), drive: drive, at: date)
            }
        }
    }

    public func saveTest(_ result: DriveTestResult, drive: String) {
        guard let data = try? JSONEncoder().encode(result) else { return }
        database.run("INSERT OR REPLACE INTO drive_tests (drive, result) VALUES (?, ?)", [.text(drive), .blob(data)])
        if let speed = result.readMegabytesPerSecond { record(.testReadSpeed, speed, drive: drive, at: result.finishedAt) }
        if let speed = result.writeMegabytesPerSecond { record(.testWriteSpeed, speed, drive: drive, at: result.finishedAt) }
    }

    public func lastTest(drive: String) -> DriveTestResult? {
        database.rows("SELECT result FROM drive_tests WHERE drive = ?", [.text(drive)])
            .first?.first?.blobValue
            .flatMap { try? JSONDecoder().decode(DriveTestResult.self, from: $0) }
    }

    public func removeDrive(_ drive: String) {
        database.transaction {
            database.run("DELETE FROM daily WHERE drive = ?", [.text(drive)])
            database.run("DELETE FROM drive_tests WHERE drive = ?", [.text(drive)])
        }
    }

    public func removeAll() {
        database.transaction {
            database.run("DELETE FROM daily")
            database.run("DELETE FROM drive_tests")
        }
    }

    public func prune(now: Date = Date()) {
        database.run("DELETE FROM daily WHERE day < ?", [.int(Self.dayNumber(now) - Int64(Self.retentionDays))])
    }

    private static func dayNumber(_ date: Date) -> Int64 {
        Int64((max(0, date.timeIntervalSince1970) / secondsPerDay).rounded(.down))
    }
}
