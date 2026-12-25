import Foundation
import IOKit

public protocol APFSPhysicalStoreResolving: Sendable {
    func physicalWholeDiskBSDName(forWholeDisk wholeDiskBSDName: String) -> String?
    func physicalDiskMap(forVolumes volumes: [DiskVolumeInfo]) -> [String: String]
}

public final class IOKitAPFSPhysicalStoreResolver: APFSPhysicalStoreResolving {
    public init() {}

    public func physicalWholeDiskBSDName(forWholeDisk wholeDiskBSDName: String) -> String? {
        let normalized = MountWatchFormatters.extractWholeDiskBSDName(from: wholeDiskBSDName)
        guard !normalized.isEmpty,
              let matching = IOBSDNameMatching(kIOMainPortDefault, 0, normalized) else {
            return nil
        }

        let mediaService = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard mediaService != IO_OBJECT_NULL else {
            return nil
        }

        var current: io_object_t = mediaService
        var sawAPFSContainer = false

        for _ in 0..<14 {
            if IOObjectConformsTo(current, "AppleAPFSContainer") != 0
                || IOObjectConformsTo(current, "AppleAPFSContainerScheme") != 0 {
                sawAPFSContainer = true
            }

            if sawAPFSContainer,
               IOObjectConformsTo(current, "IOMedia") != 0,
               let bsdName = readBSDName(from: current) {
                let candidateWhole = MountWatchFormatters.extractWholeDiskBSDName(from: bsdName)
                if !candidateWhole.isEmpty && candidateWhole != normalized {
                    IOObjectRelease(current)
                    return candidateWhole
                }
            }

            var parent: io_registry_entry_t = IO_OBJECT_NULL
            let status = IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent)
            IOObjectRelease(current)

            guard status == KERN_SUCCESS, parent != IO_OBJECT_NULL else {
                return nil
            }
            current = parent
        }

        IOObjectRelease(current)
        return nil
    }

    public func physicalDiskMap(forVolumes volumes: [DiskVolumeInfo]) -> [String: String] {
        var map: [String: String] = [:]
        var seen = Set<String>()
        for volume in volumes where !volume.isInternal && !volume.isVirtualDiskImage {
            let whole = MountWatchFormatters.extractWholeDiskBSDName(from: volume.wholeDiskBSDName)
            guard !whole.isEmpty, seen.insert(whole).inserted else { continue }
            if let physical = physicalWholeDiskBSDName(forWholeDisk: whole) {
                map[whole] = physical
            }
        }
        return map
    }

    private func readBSDName(from entry: io_registry_entry_t) -> String? {
        IORegistryEntryCreateCFProperty(
            entry,
            "BSD Name" as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() as? String
    }
}
