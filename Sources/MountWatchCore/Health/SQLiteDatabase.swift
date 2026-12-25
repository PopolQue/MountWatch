import Foundation
import SQLite3

/// Minimal thread-safe wrapper around the system SQLite library.
final class SQLiteDatabase: @unchecked Sendable {
    enum Value: Equatable {
        case int(Int64)
        case real(Double)
        case text(String)
        case blob(Data)
        case null

        var intValue: Int64? {
            if case .int(let value) = self { return value }
            return nil
        }

        var doubleValue: Double? {
            switch self {
            case .real(let value): return value
            case .int(let value): return Double(value)
            default: return nil
            }
        }

        var textValue: String? {
            if case .text(let value) = self { return value }
            return nil
        }

        var blobValue: Data? {
            if case .blob(let value) = self { return value }
            return nil
        }
    }

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    private let lock = NSRecursiveLock()
    private var handle: OpaquePointer?
    private var statements: [String: OpaquePointer] = [:]

    init?(url: URL, schema: [String]) {
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
        } catch {
            MountWatchLog.persistence.error("Cannot create database folder: \(error.localizedDescription, privacy: .public)")
            return nil
        }

        guard sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            logError("open")
            sqlite3_close_v2(handle)
            return nil
        }
        // Holds file names and drive identifiers, so keep it readable by this user only.
        chmod(url.path, 0o600)
        // The app and the CLI may use the same file at once.
        sqlite3_busy_timeout(handle, 5_000)
        run("PRAGMA journal_mode=WAL")
        run("PRAGMA synchronous=NORMAL")
        for statement in schema {
            guard run(statement) else {
                sqlite3_close_v2(handle)
                handle = nil
                return nil
            }
        }
    }

    deinit {
        for statement in statements.values {
            sqlite3_finalize(statement)
        }
        sqlite3_close_v2(handle)
    }

    @discardableResult
    func run(_ sql: String, _ values: [Value] = []) -> Bool {
        lock.withLock {
            guard let statement = prepare(sql, values) else { return false }
            defer { sqlite3_reset(statement) }
            while true {
                switch sqlite3_step(statement) {
                case SQLITE_ROW: continue
                case SQLITE_DONE: return true
                default:
                    logError(sql)
                    return false
                }
            }
        }
    }

    func rows(_ sql: String, _ values: [Value] = []) -> [[Value]] {
        lock.withLock {
            guard let statement = prepare(sql, values) else { return [] }
            defer { sqlite3_reset(statement) }
            var result: [[Value]] = []
            while sqlite3_step(statement) == SQLITE_ROW {
                result.append((0..<sqlite3_column_count(statement)).map { column(statement, $0) })
            }
            return result
        }
    }

    /// Runs `body` atomically; also much faster than separate writes.
    func transaction(_ body: () -> Void) {
        lock.withLock {
            guard run("BEGIN IMMEDIATE") else { return }
            body()
            if !run("COMMIT") {
                run("ROLLBACK")
            }
        }
    }

    private func prepare(_ sql: String, _ values: [Value]) -> OpaquePointer? {
        guard handle != nil else { return nil }
        let statement: OpaquePointer
        if let cached = statements[sql] {
            statement = cached
        } else {
            var fresh: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &fresh, nil) == SQLITE_OK, let fresh else {
                logError(sql)
                return nil
            }
            statements[sql] = fresh
            statement = fresh
        }
        sqlite3_clear_bindings(statement)
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            switch value {
            case .int(let number): sqlite3_bind_int64(statement, index, number)
            case .real(let number): sqlite3_bind_double(statement, index, number)
            case .text(let string): sqlite3_bind_text(statement, index, string, -1, Self.transient)
            case .blob(let data):
                _ = data.withUnsafeBytes {
                    sqlite3_bind_blob(statement, index, $0.baseAddress, Int32($0.count), Self.transient)
                }
            case .null: sqlite3_bind_null(statement, index)
            }
        }
        return statement
    }

    private func column(_ statement: OpaquePointer, _ index: Int32) -> Value {
        switch sqlite3_column_type(statement, index) {
        case SQLITE_INTEGER:
            return .int(sqlite3_column_int64(statement, index))
        case SQLITE_FLOAT:
            return .real(sqlite3_column_double(statement, index))
        case SQLITE_TEXT:
            return sqlite3_column_text(statement, index).map { .text(String(cString: $0)) } ?? .null
        case SQLITE_BLOB:
            guard let bytes = sqlite3_column_blob(statement, index) else { return .blob(Data()) }
            return .blob(Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, index))))
        default:
            return .null
        }
    }

    private func logError(_ context: String) {
        let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "no database"
        MountWatchLog.persistence.error("SQLite error (\(context, privacy: .public)): \(message, privacy: .public)")
    }
}

public enum MountWatchStorage {
    public static var defaultDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("MountWatch", isDirectory: true)
    }
}
