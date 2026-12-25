import Foundation
import IOKit
import IOKit.storage

public protocol DiskStatsReading: Sendable {
    func readStats(forWholeDiskBSDName wholeDiskBSDName: String, at timestamp: Date) -> IOBlockStorageStats?
}

public final class IOKitDiskStatsReader: DiskStatsReading {
    public init() {}

    public func readStats(forWholeDiskBSDName wholeDiskBSDName: String, at timestamp: Date = Date()) -> IOBlockStorageStats? {
        let normalized = MountWatchFormatters.extractWholeDiskBSDName(from: wholeDiskBSDName)
        guard let matching = IOBSDNameMatching(kIOMainPortDefault, 0, normalized) else {
            return nil
        }

        let mediaService = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard mediaService != IO_OBJECT_NULL else {
            return nil
        }

        guard let driverService = findBlockStorageDriverParent(startingAt: mediaService) else {
            return nil
        }
        defer { IOObjectRelease(driverService) }

        guard let statsRef = IORegistryEntryCreateCFProperty(
            driverService,
            kIOBlockStorageDriverStatisticsKey as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() else {
            return nil
        }

        guard let stats = statsRef as? [String: Any] else {
            return nil
        }

        func uint64Value(_ key: String) -> UInt64 {
            (stats[key] as? NSNumber)?.uint64Value ?? 0
        }

        return IOBlockStorageStats(
            wholeDiskBSDName: normalized,
            bytesRead: uint64Value(kIOBlockStorageDriverStatisticsBytesReadKey),
            bytesWritten: uint64Value(kIOBlockStorageDriverStatisticsBytesWrittenKey),
            readOperations: uint64Value(kIOBlockStorageDriverStatisticsReadsKey),
            writeOperations: uint64Value(kIOBlockStorageDriverStatisticsWritesKey),
            readErrors: uint64Value(kIOBlockStorageDriverStatisticsReadErrorsKey),
            writeErrors: uint64Value(kIOBlockStorageDriverStatisticsWriteErrorsKey),
            readRetries: uint64Value(kIOBlockStorageDriverStatisticsReadRetriesKey),
            writeRetries: uint64Value(kIOBlockStorageDriverStatisticsWriteRetriesKey),
            readTimeNanoseconds: uint64Value(kIOBlockStorageDriverStatisticsTotalReadTimeKey),
            writeTimeNanoseconds: uint64Value(kIOBlockStorageDriverStatisticsTotalWriteTimeKey),
            sampledAt: timestamp
        )
    }

    /// Consumes ownership of `mediaService` and returns a retained `IOBlockStorageDriver` entry on success.
    private func findBlockStorageDriverParent(startingAt mediaService: io_object_t) -> io_object_t? {
        var current = mediaService

        for _ in 0..<8 {
            if IOObjectConformsTo(current, kIOBlockStorageDriverClass) != 0 {
                return current
            }

            var parent: io_registry_entry_t = IO_OBJECT_NULL
            let result = IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent)
            IOObjectRelease(current)

            guard result == KERN_SUCCESS, parent != IO_OBJECT_NULL else {
                return nil
            }
            current = parent
        }

        IOObjectRelease(current)
        return nil
    }
}
