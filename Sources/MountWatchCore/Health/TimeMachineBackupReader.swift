import Foundation

/// What Time Machine knows about one volume. Other backup tools are not visible to MountWatch.
public enum BackupStatus: Sendable, Equatable {
    case unknown
    case notConfigured
    case excluded
    case included(lastBackup: Date?)

    /// One sentence for a drive that already has a problem.
    public func note(now: Date = Date()) -> String? {
        switch self {
        case .unknown:
            return nil
        case .notConfigured:
            return L10n.text("Time Machine is not set up on this Mac, so make sure you have another backup.")
        case .excluded:
            return L10n.text("Time Machine does not back up this drive, so make sure you have another backup.")
        case .included(nil):
            return L10n.text("Time Machine has not backed up this drive yet.")
        case .included(let date?):
            let days = max(0, Int(now.timeIntervalSince(date) / 86_400))
            return days == 0
                ? L10n.text("Time Machine last ran today.")
                : L10n.text("Time Machine last ran \(days) \(days == 1 ? L10n.text("day") : L10n.text("days")) ago.")
        }
    }
}

public final class TimeMachineBackupReader: @unchecked Sendable {
    private static let preferencesURL = URL(fileURLWithPath: "/Library/Preferences/com.apple.TimeMachine.plist")
    private static let cacheLifetime: TimeInterval = 3_600
    private let lock = NSLock()
    private var cache: [String: (status: BackupStatus, readAt: Date)] = [:]

    public init() {}

    /// Runs `tmutil`, so call it off the main thread. Results are cached for an hour.
    public func status(forVolumeAt url: URL, now: Date = Date()) -> BackupStatus {
        if let cached = lock.withLock({ cache[url.path] }), now.timeIntervalSince(cached.readAt) < Self.cacheLifetime {
            return cached.status
        }
        let status = read(url)
        lock.withLock { cache[url.path] = (status, now) }
        return status
    }

    private func read(_ url: URL) -> BackupStatus {
        guard let data = try? Data(contentsOf: Self.preferencesURL),
              let destinations = Self.parseDestinations(data) else { return .unknown }
        guard destinations.isConfigured else { return .notConfigured }
        guard let output = SubprocessRunner.run(
            executableURL: URL(fileURLWithPath: "/usr/bin/tmutil"),
            arguments: ["isexcluded", url.path],
            timeoutSeconds: 5
        ), output.exitCode == 0, let text = String(data: output.stdout, encoding: .utf8),
            let isExcluded = Self.parseIsExcluded(text) else { return .unknown }
        return isExcluded ? .excluded : .included(lastBackup: destinations.lastBackup)
    }

    static func parseDestinations(_ data: Data) -> (isConfigured: Bool, lastBackup: Date?)? {
        guard let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
        let destinations = root["Destinations"] as? [[String: Any]] ?? []
        let dates = destinations.flatMap { $0["SnapshotDates"] as? [Date] ?? [] }
        return (!destinations.isEmpty, dates.max())
    }

    static func parseIsExcluded(_ output: String) -> Bool? {
        if output.contains("[Excluded]") { return true }
        if output.contains("[Included]") { return false }
        return nil
    }
}
