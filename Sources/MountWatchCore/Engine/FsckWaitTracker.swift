import Foundation

/// Decides when `mountwatch wait` is done: matching checks must exit *and* have a known outcome.
public struct FsckWaitTracker: Sendable {
    public enum State: Sendable, Equatable {
        /// No matching check is running and none has been seen yet.
        case idle
        /// A matching check is running.
        case checking(ActiveCheckSession)
        /// The check exited; still waiting to learn whether the volume mounted.
        case settling
        case finished(failed: Bool)
    }

    private let diskFilter: String?
    private var trackedPartitions: Set<String> = []
    private var outcomeByPartition: [String: CheckOutcome] = [:]

    public init(diskFilter: String?) {
        self.diskFilter = diskFilter
    }

    public var hasSeenCheck: Bool {
        !trackedPartitions.isEmpty
    }

    public mutating func update(with tick: TickResult) -> State {
        let active = tick.activeSessions.filter(matches)
        trackedPartitions.formUnion(active.map(\.partitionBSDName))

        for case .completed(let record) in tick.events where trackedPartitions.contains(record.bsdName) {
            outcomeByPartition[record.bsdName] = record.outcome
        }

        if let primary = active.first {
            return .checking(primary)
        }
        guard hasSeenCheck else {
            return .idle
        }
        if tick.settlingSessions.contains(where: { trackedPartitions.contains($0.partitionBSDName) }) {
            return .settling
        }
        return .finished(failed: outcomeByPartition.values.contains(where: Self.isFailure))
    }

    private func matches(_ session: ActiveCheckSession) -> Bool {
        guard let diskFilter, !diskFilter.isEmpty else { return true }
        return session.partitionBSDName.localizedCaseInsensitiveCompare(diskFilter) == .orderedSame
            || session.wholeDiskBSDName.localizedCaseInsensitiveCompare(diskFilter) == .orderedSame
            || session.displayVolumeName.localizedCaseInsensitiveContains(diskFilter)
    }

    private static func isFailure(_ outcome: CheckOutcome) -> Bool {
        switch outcome {
        case .mounted:
            return false
        case .interrupted, .failedToMount, .unexpectedDisconnect:
            return true
        }
    }
}
