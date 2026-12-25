import Darwin
import Foundation

public struct DriveTestResult: Sendable, Equatable, Codable {
    public enum Status: String, Sendable, Codable {
        case passed
        /// Data read back differs from what was written: failing drive, or fake capacity.
        case dataMismatch
        case ioError
        case cancelled
        case notEnoughSpace
        case notWritable
        case volumeUnavailable
    }

    public var status: Status
    public var isFullCapacity: Bool
    public var bytesTested: UInt64
    public var writeMegabytesPerSecond: Double?
    public var readMegabytesPerSecond: Double?
    /// Speed of the last third of writes relative to the first third; low values mean a small fast cache.
    public var sustainedWriteRatio: Double?
    /// Position of the first bad block, i.e. roughly how much of the drive is really usable.
    public var firstBadByte: UInt64?
    public var finishedAt: Date

    public var foundProblem: Bool {
        status == .dataMismatch || status == .ioError
    }
}

public struct DriveTestProgress: Sendable, Equatable {
    public enum Phase: String, Sendable { case writing, reading }
    public let phase: Phase
    public let fraction: Double
}

/// Writes temporary files, reads them back, and deletes them. Existing files are never touched.
public struct DriveTester: Sendable {
    public static let folderPrefix = ".MountWatchTest-"
    public static let quickTestBytes: UInt64 = 1 << 30
    static let blockSize = 4 << 20
    /// Below FAT32's 4 GB limit.
    static let blocksPerFile = 256
    private static let stampStride = 4096

    public init() {}

    /// - Parameter bytes: How much to test, or nil to fill the free space (leaving a small reserve).
    public func run(
        root: URL,
        bytes: UInt64?,
        isCancelled: @Sendable () -> Bool = { false },
        progress: (DriveTestProgress) -> Void = { _ in }
    ) -> DriveTestResult {
        var result = DriveTestResult(status: .passed, isFullCapacity: bytes == nil, bytesTested: 0, finishedAt: Date())
        func finish(_ status: DriveTestResult.Status) -> DriveTestResult {
            result.status = status
            result.finishedAt = Date()
            return result
        }

        Self.removeLeftovers(in: root)
        guard let capacity = SystemVolumeCapacityReader().readCapacity(forVolumePath: root) else { return finish(.notWritable) }
        let reserve = max(capacity.totalBytes / 100, 16 << 20)
        let available = capacity.freeBytes > reserve ? capacity.freeBytes - reserve : 0
        if let bytes, bytes > available { return finish(.notEnoughSpace) }
        var blockCount = Int((bytes ?? available) / UInt64(Self.blockSize))
        guard blockCount > 0 else { return finish(.notEnoughSpace) }

        let folder = root.appendingPathComponent(Self.folderPrefix + UUID().uuidString, isDirectory: true)
        guard mkdir(folder.path, 0o700) == 0 else { return finish(.notWritable) }
        var folderInfo = stat()
        guard stat(folder.path, &folderInfo) == 0 else { return finish(.volumeUnavailable) }
        let device = folderInfo.st_dev
        // An unplugged drive fails like a broken one, but it is not one.
        func finishAfterError() -> DriveTestResult {
            finish(IntegrityScanner.isStillMounted(folder.path, device: device) ? .ioError : .volumeUnavailable)
        }
        defer { Self.remove(testFolder: folder) }

        guard let expected = Self.allocateBlock(), let actual = Self.allocateBlock() else { return finish(.ioError) }
        defer {
            free(expected)
            free(actual)
        }
        arc4random_buf(expected, Self.blockSize)

        // Write everything before reading anything, so a drive that wraps around overwrites its own data.
        var writeTimes: [Double] = []
        var written = 0
        writing: for fileIndex in 0..<((blockCount + Self.blocksPerFile - 1) / Self.blocksPerFile) {
            let descriptor = open(Self.file(fileIndex, in: folder).path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
            guard descriptor >= 0 else { return finishAfterError() }
            defer { close(descriptor) }
            _ = fcntl(descriptor, F_NOCACHE, 1)

            for block in (fileIndex * Self.blocksPerFile)..<min(blockCount, (fileIndex + 1) * Self.blocksPerFile) {
                if isCancelled() { return finish(.cancelled) }
                Self.stamp(expected, block: block)
                let start = DispatchTime.now().uptimeNanoseconds
                guard Self.transfer(expected, { write(descriptor, $0, $1) }) else {
                    if errno == ENOSPC, bytes == nil, written > 0 {
                        // Something else used the space meanwhile; check what fitted.
                        blockCount = written
                        break writing
                    }
                    result.firstBadByte = UInt64(block) * UInt64(Self.blockSize)
                    return finishAfterError()
                }
                writeTimes.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9)
                written += 1
                progress(DriveTestProgress(phase: .writing, fraction: Double(written) / Double(blockCount)))
            }
            // Counts the time to empty the drive's own cache, which would otherwise flatter the result.
            let start = DispatchTime.now().uptimeNanoseconds
            _ = fcntl(descriptor, F_FULLFSYNC)
            writeTimes[writeTimes.count - 1] += Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9
        }
        result.writeMegabytesPerSecond = Self.speed(writeTimes)
        result.sustainedWriteRatio = Self.sustainedRatio(writeTimes)

        var readTimes: [Double] = []
        for fileIndex in 0..<((blockCount + Self.blocksPerFile - 1) / Self.blocksPerFile) {
            let descriptor = open(Self.file(fileIndex, in: folder).path, O_RDONLY | O_CLOEXEC)
            guard descriptor >= 0 else { return finishAfterError() }
            defer { close(descriptor) }
            _ = fcntl(descriptor, F_NOCACHE, 1)

            for block in (fileIndex * Self.blocksPerFile)..<min(blockCount, (fileIndex + 1) * Self.blocksPerFile) {
                if isCancelled() { return finish(.cancelled) }
                let start = DispatchTime.now().uptimeNanoseconds
                let succeeded = Self.transfer(actual) { read(descriptor, $0, $1) }
                readTimes.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9)
                Self.stamp(expected, block: block)
                guard succeeded, memcmp(expected, actual, Self.blockSize) == 0 else {
                    result.firstBadByte = UInt64(block) * UInt64(Self.blockSize)
                    return succeeded ? finish(.dataMismatch) : finishAfterError()
                }
                result.bytesTested += UInt64(Self.blockSize)
                progress(DriveTestProgress(phase: .reading, fraction: Double(block + 1) / Double(blockCount)))
            }
        }
        result.readMegabytesPerSecond = Self.speed(readTimes)
        return finish(.passed)
    }

    /// Deletes test files left behind by a crash or an unplugged drive, and nothing else.
    public static func removeLeftovers(in root: URL) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        for name in names where name.hasPrefix(folderPrefix) && UUID(uuidString: String(name.dropFirst(folderPrefix.count))) != nil {
            remove(testFolder: root.appendingPathComponent(name, isDirectory: true))
        }
    }

    private static func remove(testFolder folder: URL) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in names where name.wholeMatch(of: /(\._)?block-\d+\.bin/) != nil {
            unlink(folder.appendingPathComponent(name).path)
        }
        // Fails, on purpose, if anything unexpected is inside.
        rmdir(folder.path)
    }

    private static func file(_ index: Int, in folder: URL) -> URL {
        folder.appendingPathComponent("block-\(index).bin")
    }

    /// Marks every 4 KiB with its position so data returned from the wrong place is caught.
    private static func stamp(_ buffer: UnsafeMutableRawPointer, block: Int) {
        for offset in stride(from: 0, to: blockSize, by: stampStride) {
            buffer.storeBytes(of: UInt64(block) &* UInt64(blockSize) &+ UInt64(offset), toByteOffset: offset, as: UInt64.self)
        }
    }

    private static func transfer(_ buffer: UnsafeMutableRawPointer, _ operation: (UnsafeMutableRawPointer, Int) -> Int) -> Bool {
        var done = 0
        while done < blockSize {
            let count = operation(buffer + done, blockSize - done)
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { return false }
            done += count
        }
        return true
    }

    private static func allocateBlock() -> UnsafeMutableRawPointer? {
        var pointer: UnsafeMutableRawPointer?
        return posix_memalign(&pointer, Int(getpagesize()), blockSize) == 0 ? pointer : nil
    }

    private static func speed(_ times: [Double]) -> Double? {
        let total = times.reduce(0, +)
        guard total > 0 else { return nil }
        return Double(times.count * blockSize) / 1_000_000 / total
    }

    static func sustainedRatio(_ times: [Double]) -> Double? {
        let third = times.count / 3
        guard third >= 8, let first = speed(Array(times.prefix(third))), let last = speed(Array(times.suffix(third))), first > 0 else {
            return nil
        }
        return last / first
    }
}
