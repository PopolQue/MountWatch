import Darwin
import DiskArbitration
import Foundation
import IOKit

public protocol DiskCatalogProviding: Sendable {
    func currentVolumes() -> [DiskVolumeInfo]
    func volume(forBSDName bsdName: String) -> DiskVolumeInfo?
    func start(onChange: @escaping @Sendable () -> Void)
    func stop()
}

public final class DiskArbitrationMonitor: DiskCatalogProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var volumesByBSDName: [String: DiskVolumeInfo] = [:]
    private var session: DASession?
    private var queue: DispatchQueue?
    private var onChange: (@Sendable () -> Void)?

    public init() {}

    deinit {
        stop()
    }

    public func currentVolumes() -> [DiskVolumeInfo] {
        let volumes = lock.withLock {
            volumesByBSDName.values.sorted { $0.bsdName < $1.bsdName }
        }
        // DiskArbitration has no lock state and sends no event for an unlock without a mount, so ask IOKit.
        return volumes.map { volume in
            guard volume.isEncrypted, !volume.isMounted else { return volume }
            return volume.withLockState(Self.readLockState(bsdName: volume.bsdName))
        }
    }

    private static func readLockState(bsdName: String) -> Bool? {
        guard let matching = IOBSDNameMatching(kIOMainPortDefault, 0, bsdName) else { return nil }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(service) }
        return IORegistryEntryCreateCFProperty(service, "Locked" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? Bool
    }

    public func volume(forBSDName bsdName: String) -> DiskVolumeInfo? {
        let normalized = bsdName
            .replacingOccurrences(of: "/dev/r", with: "")
            .replacingOccurrences(of: "/dev/", with: "")
        return lock.withLock {
            volumesByBSDName[normalized]
        }
    }

    public func start(onChange: @escaping @Sendable () -> Void) {
        lock.withLock {
            guard session == nil else { return }
            self.onChange = onChange

            let dispatchQueue = DispatchQueue(label: "io.github.popolque.MountWatch.diskarbitration", qos: .utility)
            guard let daSession = DASessionCreate(kCFAllocatorDefault) else { return }

            let context = Unmanaged.passUnretained(self).toOpaque()

            DARegisterDiskAppearedCallback(daSession, nil, Self.appearedCallback, context)
            DARegisterDiskDescriptionChangedCallback(daSession, nil, nil, Self.descriptionChangedCallback, context)
            DARegisterDiskDisappearedCallback(daSession, nil, Self.disappearedCallback, context)

            DASessionSetDispatchQueue(daSession, dispatchQueue)
            self.queue = dispatchQueue
            self.session = daSession
        }
    }

    public func stop() {
        let activeSession: DASession? = lock.withLock {
            let existing = session
            session = nil
            queue = nil
            onChange = nil
            return existing
        }

        guard let activeSession else { return }
        let context = Unmanaged.passUnretained(self).toOpaque()
        DAUnregisterCallback(activeSession, unsafeBitCast(Self.appearedCallback, to: UnsafeMutableRawPointer.self), context)
        DAUnregisterCallback(activeSession, unsafeBitCast(Self.descriptionChangedCallback, to: UnsafeMutableRawPointer.self), context)
        DAUnregisterCallback(activeSession, unsafeBitCast(Self.disappearedCallback, to: UnsafeMutableRawPointer.self), context)
        DASessionSetDispatchQueue(activeSession, nil)
    }

    private static let appearedCallback: @convention(c) (DADisk, UnsafeMutableRawPointer?) -> Void = { disk, context in
        guard let context else { return }
        let monitor = Unmanaged<DiskArbitrationMonitor>.fromOpaque(context).takeUnretainedValue()
        monitor.handleDiskUpdate(disk)
    }

    private static let descriptionChangedCallback: @convention(c) (DADisk, CFArray, UnsafeMutableRawPointer?) -> Void = { disk, _, context in
        guard let context else { return }
        let monitor = Unmanaged<DiskArbitrationMonitor>.fromOpaque(context).takeUnretainedValue()
        monitor.handleDiskUpdate(disk)
    }

    private static let disappearedCallback: @convention(c) (DADisk, UnsafeMutableRawPointer?) -> Void = { disk, context in
        guard let context else { return }
        let monitor = Unmanaged<DiskArbitrationMonitor>.fromOpaque(context).takeUnretainedValue()
        monitor.handleDiskDisappeared(disk)
    }

    private func handleDiskUpdate(_ disk: DADisk) {
        guard let description = DADiskCopyDescription(disk) as? [String: Any] else { return }
        guard let bsdName = description[kDADiskDescriptionMediaBSDNameKey as String] as? String,
              !bsdName.isEmpty
        else {
            return
        }

        let volumeName = description[kDADiskDescriptionVolumeNameKey as String] as? String
        let deviceVendor = description[kDADiskDescriptionDeviceVendorKey as String] as? String
        let deviceModel = description[kDADiskDescriptionDeviceModelKey as String] as? String
        let mediaSize = (description[kDADiskDescriptionMediaSizeKey as String] as? NSNumber)?.uint64Value ?? 0
        let filesystemKind = description[kDADiskDescriptionVolumeKindKey as String] as? String
        let volumePath = description[kDADiskDescriptionVolumePathKey as String] as? URL
        let isInternal = (description[kDADiskDescriptionDeviceInternalKey as String] as? NSNumber)?.boolValue ?? false
        let isMountable = (description[kDADiskDescriptionVolumeMountableKey as String] as? NSNumber)?.boolValue ?? false
        let isWholeDisk = (description[kDADiskDescriptionMediaWholeKey as String] as? NSNumber)?.boolValue ?? false
        let isWritable = (description[kDADiskDescriptionMediaWritableKey as String] as? NSNumber)?.boolValue ?? false
        let protocolName = description[kDADiskDescriptionDeviceProtocolKey as String] as? String
        let mediaContent = description[kDADiskDescriptionMediaContentKey as String] as? String
        let isLeaf = (description[kDADiskDescriptionMediaLeafKey as String] as? NSNumber)?.boolValue ?? !isWholeDisk
        let isEncrypted = (description[kDADiskDescriptionMediaEncryptedKey as String] as? NSNumber)?.boolValue ?? false

        var isBrowsable = true
        var volumeTotalBytes: UInt64?
        var volumeFreeBytes: UInt64?
        if let volumePath {
            var st = statfs()
            if statfs(volumePath.path, &st) == 0 {
                isBrowsable = (st.f_flags & UInt32(MNT_DONTBROWSE)) == 0
                let blockSize = UInt64(st.f_bsize)
                if blockSize > 0 && st.f_blocks > 0 {
                    volumeTotalBytes = UInt64(st.f_blocks) &* blockSize
                    volumeFreeBytes = UInt64(st.f_bavail) &* blockSize
                }
            }
        }

        var volumeUUID: String?
        if let rawUUID = description[kDADiskDescriptionVolumeUUIDKey as String] {
            let cfUUID = rawUUID as CFTypeRef
            if CFGetTypeID(cfUUID) == CFUUIDGetTypeID() {
                volumeUUID = CFUUIDCreateString(kCFAllocatorDefault, unsafeDowncast(cfUUID, to: CFUUID.self)) as String?
            }
        }

        let info = DiskVolumeInfo(
            bsdName: bsdName,
            wholeDiskBSDName: MountWatchFormatters.extractWholeDiskBSDName(from: bsdName),
            volumeName: volumeName,
            deviceVendor: deviceVendor,
            deviceModel: deviceModel,
            mediaSizeBytes: mediaSize,
            filesystemKind: filesystemKind,
            volumePath: volumePath,
            volumeUUID: volumeUUID,
            isInternal: isInternal,
            isMountable: isMountable,
            isWholeDisk: isWholeDisk,
            isWritable: isWritable,
            protocolName: protocolName,
            isBrowsable: isBrowsable,
            mediaContent: mediaContent,
            isLeaf: isLeaf,
            isEncrypted: isEncrypted,
            volumeTotalBytes: volumeTotalBytes,
            volumeFreeBytes: volumeFreeBytes
        )

        let callback: (@Sendable () -> Void)? = lock.withLock {
            volumesByBSDName[bsdName] = info
            return onChange
        }
        callback?()
    }

    private func handleDiskDisappeared(_ disk: DADisk) {
        let bsdName: String?
        if let rawName = DADiskGetBSDName(disk) {
            bsdName = String(cString: rawName)
        } else if let description = DADiskCopyDescription(disk) as? [String: Any] {
            bsdName = description[kDADiskDescriptionMediaBSDNameKey as String] as? String
        } else {
            bsdName = nil
        }

        guard let bsdName else { return }

        let callback: (@Sendable () -> Void)? = lock.withLock {
            volumesByBSDName.removeValue(forKey: bsdName)
            return onChange
        }
        callback?()
    }
}
