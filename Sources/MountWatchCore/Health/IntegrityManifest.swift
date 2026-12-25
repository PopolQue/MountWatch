import Foundation

public enum IntegrityIssueKind: String, Sendable, Codable, CaseIterable {
    /// Contents changed although size, modification date, and change date did not.
    case corrupted
    /// Contents changed under the same modification date, but something else touched the file.
    case unclear
    /// The drive returned an I/O error.
    case unreadable
    /// Two reads disagreed: likely a cable, enclosure, or memory problem.
    case unstable
}

public struct IntegrityIssue: Sendable, Equatable, Codable, Identifiable {
    public var id: String { path }
    public let path: String
    public let kind: IntegrityIssueKind
    public let detectedAt: Date
}

public struct IntegritySummary: Sendable, Equatable, Codable {
    public let trackedFiles: Int
    public let lastCompletedAt: Date?
    public let issueCounts: [IntegrityIssueKind: Int]

    public init(trackedFiles: Int, lastCompletedAt: Date?, issueCounts: [IntegrityIssueKind: Int]) {
        self.trackedFiles = trackedFiles
        self.lastCompletedAt = lastCompletedAt
        self.issueCounts = issueCounts
    }

    public func count(_ kind: IntegrityIssueKind) -> Int {
        issueCounts[kind] ?? 0
    }
}

struct IntegrityFileRecord: Equatable {
    var size: Int64
    var modifiedNs: Int64
    var changedNs: Int64
    var sha256: Data
    var verifiedAt: Date
}

/// Checksums for one volume. Kept on this Mac; nothing is written to the checked drive.
public final class IntegrityManifest: Sendable {
    private let database: SQLiteDatabase

    public static func fileURL(volumeKey: String, directory: URL = MountWatchStorage.defaultDirectory) -> URL {
        let safe = volumeKey.map { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") ? String($0) : "_" }.joined()
        return directory.appendingPathComponent("integrity", isDirectory: true).appendingPathComponent("\(safe).sqlite")
    }

    public static func exists(volumeKey: String, directory: URL = MountWatchStorage.defaultDirectory) -> Bool {
        FileManager.default.fileExists(atPath: fileURL(volumeKey: volumeKey, directory: directory).path)
    }

    public static func delete(volumeKey: String, directory: URL = MountWatchStorage.defaultDirectory) {
        let path = fileURL(volumeKey: volumeKey, directory: directory).path
        for suffix in ["", "-wal", "-shm"] {
            try? FileManager.default.removeItem(atPath: path + suffix)
        }
    }

    public init?(volumeKey: String, directory: URL = MountWatchStorage.defaultDirectory) {
        guard let database = SQLiteDatabase(url: Self.fileURL(volumeKey: volumeKey, directory: directory), schema: [
            """
            CREATE TABLE IF NOT EXISTS files (
                path TEXT PRIMARY KEY, size INTEGER NOT NULL, modified INTEGER NOT NULL, changed INTEGER NOT NULL,
                sha256 BLOB NOT NULL, verified REAL NOT NULL, run INTEGER NOT NULL
            ) WITHOUT ROWID
            """,
            "CREATE TABLE IF NOT EXISTS issues (path TEXT PRIMARY KEY, kind TEXT NOT NULL, detected REAL NOT NULL)",
            "CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value REAL NOT NULL)",
        ]) else { return nil }
        self.database = database
    }

    public func summary() -> IntegritySummary {
        var counts: [IntegrityIssueKind: Int] = [:]
        for row in database.rows("SELECT kind, count(*) FROM issues GROUP BY kind") {
            if let kind = row[0].textValue.flatMap(IntegrityIssueKind.init), let count = row[1].intValue {
                counts[kind] = Int(count)
            }
        }
        return IntegritySummary(
            trackedFiles: Int(database.rows("SELECT count(*) FROM files").first?.first?.intValue ?? 0),
            lastCompletedAt: meta("completed").map(Date.init(timeIntervalSince1970:)),
            issueCounts: counts
        )
    }

    public func issues() -> [IntegrityIssue] {
        database.rows("SELECT path, kind, detected FROM issues ORDER BY path").compactMap { row in
            guard let path = row[0].textValue, let kind = row[1].textValue.flatMap(IntegrityIssueKind.init),
                  let detected = row[2].doubleValue else { return nil }
            return IntegrityIssue(path: path, kind: kind, detectedAt: Date(timeIntervalSince1970: detected))
        }
    }

    /// Files verified after this date need no second read, so an interrupted check can continue where it stopped.
    public func resumePoint(window: TimeInterval, now: Date = Date()) -> Date {
        max(summary().lastCompletedAt ?? .distantPast, now.addingTimeInterval(-window))
    }

    /// Trust the current contents of every flagged file. They get a fresh checksum on the next check.
    public func acceptIssues() {
        transaction {
            database.run("DELETE FROM files WHERE path IN (SELECT path FROM issues)")
            database.run("DELETE FROM issues")
        }
    }

    // MARK: - Scanner access

    func transaction(_ body: () -> Void) {
        database.transaction(body)
    }

    func nextRun() -> Int64 {
        let run = Int64(meta("run") ?? 0) + 1
        setMeta("run", Double(run))
        return run
    }

    func record(for path: String) -> IntegrityFileRecord? {
        guard let row = database.rows(
            "SELECT size, modified, changed, sha256, verified FROM files WHERE path = ?", [.text(path)]
        ).first,
            let size = row[0].intValue, let modified = row[1].intValue, let changed = row[2].intValue,
            let hash = row[3].blobValue, let verified = row[4].doubleValue else { return nil }
        return IntegrityFileRecord(
            size: size, modifiedNs: modified, changedNs: changed, sha256: hash,
            verifiedAt: Date(timeIntervalSince1970: verified)
        )
    }

    func save(_ record: IntegrityFileRecord, path: String, run: Int64) {
        database.run(
            "INSERT OR REPLACE INTO files (path, size, modified, changed, sha256, verified, run) VALUES (?, ?, ?, ?, ?, ?, ?)",
            [.text(path), .int(record.size), .int(record.modifiedNs), .int(record.changedNs), .blob(record.sha256),
             .real(record.verifiedAt.timeIntervalSince1970), .int(run)]
        )
    }

    func markSeen(_ path: String, run: Int64) {
        database.run("UPDATE files SET run = ? WHERE path = ?", [.int(run), .text(path)])
    }

    func setIssue(_ kind: IntegrityIssueKind?, path: String, at date: Date) {
        guard let kind else {
            database.run("DELETE FROM issues WHERE path = ?", [.text(path)])
            return
        }
        database.run(
            """
            INSERT INTO issues (path, kind, detected) VALUES (?, ?, ?)
            ON CONFLICT (path) DO UPDATE SET kind = excluded.kind
            """,
            [.text(path), .text(kind.rawValue), .real(date.timeIntervalSince1970)]
        )
    }

    /// Only call after a complete pass; an interrupted one has not seen every file.
    func finish(run: Int64, forgetMissing: Bool, at date: Date) -> Int {
        var removed = 0
        transaction {
            if forgetMissing {
                removed = Int(database.rows("SELECT count(*) FROM files WHERE run != ?", [.int(run)]).first?.first?.intValue ?? 0)
                database.run("DELETE FROM issues WHERE path IN (SELECT path FROM files WHERE run != ?)", [.int(run)])
                database.run("DELETE FROM files WHERE run != ?", [.int(run)])
            }
            setMeta("completed", date.timeIntervalSince1970)
        }
        return removed
    }

    private func meta(_ key: String) -> Double? {
        database.rows("SELECT value FROM meta WHERE key = ?", [.text(key)]).first?.first?.doubleValue
    }

    private func setMeta(_ key: String, _ value: Double) {
        database.run("INSERT OR REPLACE INTO meta (key, value) VALUES (?, ?)", [.text(key), .real(value)])
    }
}
