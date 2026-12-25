import Foundation

/// Turns cumulative driver counters into average latency per request.
public struct LatencySampler: Sendable {
    public struct Sample: Sendable, Equatable {
        public let metric: DriveMetric
        public let milliseconds: Double
        public let operations: Double
    }

    private struct Bucket: Sendable {
        var nanoseconds: Double = 0
        var operations: Double = 0
    }

    /// Quiet intervals are skipped: a spin-up delay spread over two requests says nothing about health.
    static let minimumOperationsPerInterval: UInt64 = 10
    static let minimumOperationsPerFlush: Double = 100
    static let smallRequestLimit: Double = 64 * 1024

    private let flushInterval: TimeInterval
    private var previous: [String: IOBlockStorageStats] = [:]
    private var buckets: [String: [DriveMetric: Bucket]] = [:]
    private var lastFlush: [String: Date] = [:]

    public init(flushInterval: TimeInterval = 300) {
        self.flushInterval = flushInterval
    }

    /// Returns samples to store, at most once per flush interval for each drive.
    public mutating func ingest(_ stats: IOBlockStorageStats, drive: String) -> [Sample] {
        defer { previous[drive] = stats }
        guard let old = previous[drive] else {
            lastFlush[drive] = stats.sampledAt
            return []
        }
        accumulate(
            drive: drive, small: .readLatencySmall, large: .readLatencyLarge,
            operations: (old.readOperations, stats.readOperations),
            bytes: (old.bytesRead, stats.bytesRead),
            nanoseconds: (old.readTimeNanoseconds, stats.readTimeNanoseconds)
        )
        accumulate(
            drive: drive, small: .writeLatencySmall, large: .writeLatencyLarge,
            operations: (old.writeOperations, stats.writeOperations),
            bytes: (old.bytesWritten, stats.bytesWritten),
            nanoseconds: (old.writeTimeNanoseconds, stats.writeTimeNanoseconds)
        )

        guard stats.sampledAt.timeIntervalSince(lastFlush[drive] ?? .distantPast) >= flushInterval else { return [] }
        lastFlush[drive] = stats.sampledAt
        var samples: [Sample] = []
        for (metric, bucket) in buckets[drive] ?? [:] where bucket.operations >= Self.minimumOperationsPerFlush {
            samples.append(Sample(
                metric: metric,
                milliseconds: bucket.nanoseconds / bucket.operations / 1_000_000,
                operations: bucket.operations
            ))
            buckets[drive]?[metric] = nil
        }
        return samples
    }

    public mutating func forget(drivesExcept present: Set<String>) {
        previous = previous.filter { present.contains($0.key) }
        buckets = buckets.filter { present.contains($0.key) }
        lastFlush = lastFlush.filter { present.contains($0.key) }
    }

    private mutating func accumulate(
        drive: String,
        small: DriveMetric,
        large: DriveMetric,
        operations: (old: UInt64, new: UInt64),
        bytes: (old: UInt64, new: UInt64),
        nanoseconds: (old: UInt64, new: UInt64)
    ) {
        // Counters restart from zero when a drive is reconnected.
        guard operations.new >= operations.old, bytes.new >= bytes.old, nanoseconds.new > nanoseconds.old else { return }
        let count = operations.new - operations.old
        guard count >= Self.minimumOperationsPerInterval else { return }
        let averageSize = Double(bytes.new - bytes.old) / Double(count)
        let metric = averageSize <= Self.smallRequestLimit ? small : large
        var bucket = buckets[drive]?[metric] ?? Bucket()
        bucket.nanoseconds += Double(nanoseconds.new - nanoseconds.old)
        bucket.operations += Double(count)
        buckets[drive, default: [:]][metric] = bucket
    }
}

public enum LatencyTrend: Sendable, Equatable {
    case learning
    case stable(baselineMs: Double, recentMs: Double)
    case slowing(ratio: Double, baselineMs: Double, recentMs: Double)

    static let recentDays = 7
    static let baselineWindowDays = 180
    static let minimumBaselineDays = 7
    static let minimumRecentDays = 3
    static let slowingRatio = 2.0
    /// Ignores large ratios on tiny numbers, such as 0.1 ms to 0.3 ms.
    static let minimumIncreaseMs = 1.0

    /// Compares the last week with this drive's own past, and reports the worst request type.
    public static func evaluate(drive: String, metrics: DriveMetricsStore, now: Date = Date()) -> LatencyTrend {
        let since = now.addingTimeInterval(-Double(baselineWindowDays) * 86_400)
        return worst(DriveMetric.latency.map { evaluate(metrics.series($0, drive: drive, since: since), now: now) })
    }

    static func evaluate(_ series: [DailyMetric], now: Date) -> LatencyTrend {
        let cutoff = now.addingTimeInterval(-Double(recentDays) * 86_400)
        let recent = series.filter { $0.day >= cutoff }.map(\.mean)
        let past = series.filter { $0.day < cutoff }.map(\.mean)
        guard recent.count >= minimumRecentDays, past.count >= minimumBaselineDays,
              let recentMs = Statistics.median(recent), let baselineMs = Statistics.median(past), baselineMs > 0 else {
            return .learning
        }
        let ratio = recentMs / baselineMs
        if ratio >= slowingRatio, recentMs - baselineMs >= minimumIncreaseMs {
            return .slowing(ratio: ratio, baselineMs: baselineMs, recentMs: recentMs)
        }
        return .stable(baselineMs: baselineMs, recentMs: recentMs)
    }

    private static func worst(_ trends: [LatencyTrend]) -> LatencyTrend {
        trends.max { $0.rank < $1.rank } ?? .learning
    }

    private var rank: Double {
        switch self {
        case .learning: return -1
        case .stable: return 0
        case .slowing(let ratio, _, _): return ratio
        }
    }
}

enum Statistics {
    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }

    /// Least-squares slope per unit of x, with the share of variance it explains.
    static func trend(_ points: [(x: Double, y: Double)]) -> (slope: Double, rSquared: Double)? {
        guard points.count >= 2 else { return nil }
        let count = Double(points.count)
        let meanX = points.reduce(0) { $0 + $1.x } / count
        let meanY = points.reduce(0) { $0 + $1.y } / count
        var xx = 0.0, xy = 0.0, yy = 0.0
        for point in points {
            xx += (point.x - meanX) * (point.x - meanX)
            xy += (point.x - meanX) * (point.y - meanY)
            yy += (point.y - meanY) * (point.y - meanY)
        }
        guard xx > 0, yy > 0 else { return nil }
        return (xy / xx, (xy * xy) / (xx * yy))
    }
}
