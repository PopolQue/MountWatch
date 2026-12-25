import Foundation

/// macOS counts USB port faults from the moment the Mac starts and never clears them.
/// This splits each counter into faults that are current and faults that are only history.
public final class USBFaultTracker: @unchecked Sendable {
    /// A fault counts as current until its port has been free of new ones for this long.
    public static let currentWindow: TimeInterval = 24 * 60 * 60

    private struct Record {
        var baseline: USBPortFaultStats
        var last: USBPortFaultStats
        var lastIncrease: Date
    }

    private let lock = NSLock()
    private var records: [UInt64: Record] = [:]

    public init() {}

    /// Marks everything a port has counted so far as history. Call it for the ports that exist when watching starts.
    public func startWatching(portID: UInt64, stats: USBPortFaultStats, now: Date = Date()) {
        lock.withLock {
            records[portID] = Record(baseline: stats, last: stats, lastIncrease: now)
        }
    }

    /// A port that was not there when watching started belongs to a hub plugged in since, so all its faults are new.
    public func split(
        portID: UInt64,
        stats: USBPortFaultStats,
        now: Date = Date()
    ) -> (current: USBPortFaultStats, earlier: USBPortFaultStats) {
        lock.withLock {
            var record = records[portID] ?? Record(baseline: .zero, last: .zero, lastIncrease: now)
            if stats.totalFaults > record.last.totalFaults {
                record.lastIncrease = now
            } else if stats.totalFaults < record.last.totalFaults {
                record.baseline = .zero
                record.lastIncrease = now
            }
            if now.timeIntervalSince(record.lastIncrease) >= Self.currentWindow {
                record.baseline = stats
            }
            record.last = stats
            records[portID] = record
            return (stats.faults(since: record.baseline), record.baseline.faults(since: .zero))
        }
    }
}
