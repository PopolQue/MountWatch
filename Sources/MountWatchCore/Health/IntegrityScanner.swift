import CryptoKit
import Darwin
import Foundation

public struct IntegrityProgress: Sendable, Equatable {
    public var filesChecked = 0
    public var bytesRead: UInt64 = 0
    public var issues = 0
    public init() {}
}

public struct IntegrityScanResult: Sendable, Equatable, Codable {
    public enum Status: String, Sendable, Codable {
        case completed
        case cancelled
        case volumeUnavailable
        /// macOS denied access to the volume, usually in Privacy & Security settings.
        case accessDenied
    }

    public var status: Status = .completed
    public var added = 0
    public var updated = 0
    public var verified = 0
    public var recentlyVerified = 0
    public var removed = 0
    /// Files MountWatch may not read, that changed while being read, or that exist only in iCloud.
    public var skipped = 0
    public var bytesRead: UInt64 = 0
    /// Every issue on record for the volume, including ones found by earlier checks.
    public var issues: [IntegrityIssue] = []
}

/// Reads every file on a volume and compares it with the checksum stored earlier.
public struct IntegrityScanner: Sendable {
    private enum HashOutcome {
        case hashed(Data)
        case ioError
        case skipped
        case cancelled
    }

    private static let bufferSize = 1 << 20
    private static let filesPerTransaction = 100
    private static let skippedTopLevelNames: Set<String> = [
        ".Spotlight-V100", ".fseventsd", ".Trashes", ".DocumentRevisions-V100", ".TemporaryItems",
        ".PKInstallSandboxManager", "Backups.backupdb", "System Volume Information", "$RECYCLE.BIN",
    ]

    private let manifest: IntegrityManifest

    public init(manifest: IntegrityManifest) {
        self.manifest = manifest
    }

    /// - Parameters:
    ///   - reverifyBefore: Files verified after this date are not read again, which lets an interrupted check resume.
    ///   - lowPriority: Yields the disk to other apps. Affects the calling thread, so use a dedicated queue.
    public func scan(
        root: URL,
        reverifyBefore: Date? = nil,
        lowPriority: Bool = false,
        isCancelled: @Sendable () -> Bool = { false },
        progress: (IntegrityProgress) -> Void = { _ in }
    ) -> IntegrityScanResult {
        var result = IntegrityScanResult()
        let rootPath = root.standardizedFileURL.path
        var rootInfo = stat()
        guard stat(rootPath, &rootInfo) == 0 else {
            result.status = .volumeUnavailable
            return result
        }
        let rootDevice = rootInfo.st_dev

        if lowPriority {
            setiopolicy_np(IOPOL_TYPE_DISK, IOPOL_SCOPE_THREAD, IOPOL_UTILITY)
        }
        defer {
            if lowPriority {
                setiopolicy_np(IOPOL_TYPE_DISK, IOPOL_SCOPE_THREAD, IOPOL_DEFAULT)
            }
        }

        guard let rootCString = strdup(rootPath) else {
            result.status = .volumeUnavailable
            return result
        }
        defer { free(rootCString) }
        var arguments: [UnsafeMutablePointer<CChar>?] = [rootCString, nil]
        guard let walker = fts_open(&arguments, FTS_PHYSICAL | FTS_XDEV | FTS_NOCHDIR, nil) else {
            result.status = .volumeUnavailable
            return result
        }
        defer { fts_close(walker) }

        guard let buffer = Self.allocateBuffer() else {
            return result
        }
        defer { free(buffer) }

        let run = manifest.nextRun()
        var state = IntegrityProgress()
        var sawEveryDirectory = true
        var pending: [() -> Void] = []

        func flush() {
            guard !pending.isEmpty else { return }
            let writes = pending
            pending.removeAll(keepingCapacity: true)
            manifest.transaction { writes.forEach { $0() } }
        }

        walk: while true {
            if isCancelled() {
                result.status = .cancelled
                break
            }
            errno = 0
            guard let entry = fts_read(walker) else {
                if errno != 0 { sawEveryDirectory = false }
                break
            }

            switch Int32(entry.pointee.fts_info) {
            case FTS_D:
                if entry.pointee.fts_level == 1, Self.isSkipped(directory: String(cString: entry.pointee.fts_path)) {
                    fts_set(walker, entry, FTS_SKIP)
                }
                continue
            case FTS_DNR, FTS_ERR, FTS_NS:
                if entry.pointee.fts_level == 0 {
                    result.status = Self.isStillMounted(rootPath, device: rootDevice) ? .accessDenied : .volumeUnavailable
                    break walk
                }
                sawEveryDirectory = false
                result.skipped += 1
                continue
            case FTS_F:
                break
            default:
                continue
            }

            let path = String(cString: entry.pointee.fts_path)
            let info = entry.pointee.fts_statp.pointee
            let relative = Self.relativePath(path, root: rootPath)
            // Reading a cloud placeholder would download it.
            if info.st_flags & UInt32(bitPattern: SF_DATALESS) != 0 {
                result.skipped += 1
                pending.append { manifest.markSeen(relative, run: run) }
                continue
            }

            let size = Int64(info.st_size)
            let modified = Self.nanoseconds(info.st_mtimespec)
            let changed = Self.nanoseconds(info.st_ctimespec)
            let known = manifest.record(for: relative)
            let isUnmodified = known.map { $0.size == size && $0.modifiedNs == modified } ?? false

            if isUnmodified, let known, let reverifyBefore, known.verifiedAt >= reverifyBefore {
                result.recentlyVerified += 1
                pending.append { manifest.markSeen(relative, run: run) }
                if pending.count >= Self.filesPerTransaction { flush() }
                continue
            }

            let now = Date()
            var issue: IntegrityIssueKind?
            var newRecord: IntegrityFileRecord?

            switch hash(path, expected: info, buffer: buffer, isCancelled: isCancelled, bytesRead: &state.bytesRead) {
            case .cancelled:
                result.status = .cancelled
                break walk
            case .skipped:
                if !Self.isStillMounted(rootPath, device: rootDevice) {
                    result.status = .volumeUnavailable
                    break walk
                }
                result.skipped += 1
                pending.append { manifest.markSeen(relative, run: run) }
                continue
            case .ioError:
                // A pulled drive fails every read; that is not the file's fault.
                if !Self.isStillMounted(rootPath, device: rootDevice) {
                    result.status = .volumeUnavailable
                    break walk
                }
                issue = .unreadable
            case .hashed(let digest):
                let fresh = IntegrityFileRecord(size: size, modifiedNs: modified, changedNs: changed, sha256: digest, verifiedAt: now)
                if let known, isUnmodified, known.sha256 != digest {
                    switch hash(path, expected: info, buffer: buffer, isCancelled: isCancelled, bytesRead: &state.bytesRead) {
                    case .cancelled:
                        result.status = .cancelled
                        break walk
                    case .skipped:
                        // Saved between the two reads, so there is nothing to compare.
                        result.skipped += 1
                        pending.append { manifest.markSeen(relative, run: run) }
                        continue walk
                    case .hashed(let second) where second == digest:
                        issue = known.changedNs == changed ? .corrupted : .unclear
                    case .hashed, .ioError:
                        if !Self.isStillMounted(rootPath, device: rootDevice) {
                            result.status = .volumeUnavailable
                            break walk
                        }
                        issue = .unstable
                    }
                } else {
                    newRecord = fresh
                    if known == nil {
                        result.added += 1
                    } else if isUnmodified {
                        result.verified += 1
                    } else {
                        result.updated += 1
                    }
                }
            }

            state.filesChecked += 1
            if issue != nil { state.issues += 1 }
            let foundIssue = issue
            let recordToSave = newRecord
            pending.append {
                // On an issue the original checksum stays, so the file keeps being flagged until accepted.
                if let recordToSave {
                    manifest.save(recordToSave, path: relative, run: run)
                } else {
                    manifest.markSeen(relative, run: run)
                }
                manifest.setIssue(foundIssue, path: relative, at: now)
            }
            if pending.count >= Self.filesPerTransaction { flush() }
            progress(state)
        }

        flush()
        if result.status == .completed, !Self.isStillMounted(rootPath, device: rootDevice) {
            result.status = .volumeUnavailable
        }
        if result.status == .completed {
            result.removed = manifest.finish(run: run, forgetMissing: sawEveryDirectory, at: Date())
        }
        result.bytesRead = state.bytesRead
        result.issues = manifest.issues()
        return result
    }

    private func hash(
        _ path: String,
        expected: stat,
        buffer: UnsafeMutableRawPointer,
        isCancelled: () -> Bool,
        bytesRead: inout UInt64
    ) -> HashOutcome {
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else {
            return errno == EIO ? .ioError : .skipped
        }
        defer { close(descriptor) }
        // Read from the drive, not from memory, and leave other apps' cached files alone.
        _ = fcntl(descriptor, F_NOCACHE, 1)

        var hasher = SHA256()
        while true {
            if isCancelled() { return .cancelled }
            let count = read(descriptor, buffer, Self.bufferSize)
            if count == 0 { break }
            if count < 0 {
                if errno == EINTR { continue }
                return errno == EIO || errno == ENXIO ? .ioError : .skipped
            }
            hasher.update(bufferPointer: UnsafeRawBufferPointer(start: buffer, count: count))
            bytesRead += UInt64(count)
        }

        // A file saved while we were reading it has a meaningless checksum.
        var after = stat()
        guard fstat(descriptor, &after) == 0, after.st_size == expected.st_size,
              Self.nanoseconds(after.st_mtimespec) == Self.nanoseconds(expected.st_mtimespec) else {
            return .skipped
        }
        return .hashed(Data(hasher.finalize()))
    }

    private static func allocateBuffer() -> UnsafeMutableRawPointer? {
        var pointer: UnsafeMutableRawPointer?
        return posix_memalign(&pointer, Int(getpagesize()), bufferSize) == 0 ? pointer : nil
    }

    static func isStillMounted(_ path: String, device: dev_t) -> Bool {
        var info = stat()
        return stat(path, &info) == 0 && info.st_dev == device
    }

    private static func isSkipped(directory path: String) -> Bool {
        let name = (path as NSString).lastPathComponent
        return skippedTopLevelNames.contains(name) || name.hasPrefix(DriveTester.folderPrefix)
    }

    private static func relativePath(_ path: String, root: String) -> String {
        let trimmed = path.dropFirst(root.count)
        return String(trimmed.drop { $0 == "/" })
    }

    private static func nanoseconds(_ time: timespec) -> Int64 {
        Int64(time.tv_sec) &* 1_000_000_000 &+ Int64(time.tv_nsec)
    }
}
