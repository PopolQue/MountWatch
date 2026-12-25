import Foundation

public enum DriveForecast {
    /// When the SSD reaches 100% of its rated endurance, if wear is rising steadily.
    public static func wearOut(_ wear: [DailyMetric], now: Date = Date()) -> Date? {
        project(wear, to: 100, now: now, minimumSpanDays: 30, minimumRSquared: 0.6, horizonDays: 3_650)
    }

    /// When the volume runs out of space, if usage is growing steadily.
    public static func diskFull(_ usedBytes: [DailyMetric], capacityBytes: UInt64, now: Date = Date()) -> Date? {
        let recent = usedBytes.filter { $0.day >= now.addingTimeInterval(-90 * 86_400) }
        return project(recent, to: Double(capacityBytes), now: now, minimumSpanDays: 14, minimumRSquared: 0.5, horizonDays: 730)
    }

    private static func project(
        _ series: [DailyMetric],
        to target: Double,
        now: Date,
        minimumSpanDays: Double,
        minimumRSquared: Double,
        horizonDays: Double
    ) -> Date? {
        guard series.count >= 7, let first = series.first, let last = series.last,
              last.day.timeIntervalSince(first.day) >= minimumSpanDays * 86_400 else { return nil }
        let points = series.map { (x: $0.day.timeIntervalSince(first.day) / 86_400, y: $0.last) }
        guard let trend = Statistics.trend(points), trend.slope > 0, trend.rSquared >= minimumRSquared else { return nil }
        let days = max(0, target - last.last) / trend.slope
        guard days <= horizonDays else { return nil }
        return now.addingTimeInterval(days * 86_400)
    }
}
