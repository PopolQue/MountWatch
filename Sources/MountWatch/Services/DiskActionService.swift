import AppKit
import Foundation
import MountWatchCore

enum EjectResult: Sendable {
    case ejected
    case blocked(message: String, blockers: [EjectBlocker])
}

enum ReadOnlyMountResult: Sendable {
    case mounted(message: String)
    case failed(message: String)
}

final class DiskActionService: Sendable {
    private let executor = DiskActionExecutor()

    func ejectVolume(at url: URL) async -> EjectResult {
        let ejectFailure: (domain: String, code: Int, description: String)? = await MainActor.run {
            do {
                try NSWorkspace.shared.unmountAndEjectDevice(at: url)
                return nil
            } catch {
                let nsError = error as NSError
                return (nsError.domain, nsError.code, error.localizedDescription)
            }
        }

        guard let ejectFailure else {
            return .ejected
        }

        MountWatchLog.actions.warning("Eject failed for \(url.path, privacy: .public): \(ejectFailure.description, privacy: .public)")
        let blockers = await Task.detached(priority: .userInitiated) {
            DiskActionExecutor.findBlockers(at: url)
        }.value
        let friendlyMessage = DiskUtilMessageFormatter.friendlyEjectError(
            domain: ejectFailure.domain,
            code: ejectFailure.code,
            fallbackDescription: ejectFailure.description,
            hasDetectedBlockers: !blockers.isEmpty
        )
        return .blocked(
            message: friendlyMessage,
            blockers: blockers
        )
    }

    func ejectWholeDisk(
        bsdName: String,
        mountedVolumeURLs: [URL],
        physicalDiskMap: [String: String] = [:]
    ) async -> EjectResult {
        let executor = self.executor
        return await Task.detached(priority: .userInitiated) {
            let opResult = executor.ejectWholeDisk(
                bsdName: bsdName,
                mountedVolumeURLs: mountedVolumeURLs,
                physicalDiskMap: physicalDiskMap
            )
            switch opResult {
            case .succeeded:
                return .ejected
            case .blockedByFsck(let process):
                return .blocked(
                    message: L10n.text("Skipped: \(process.executableName) (PID \(process.pid)) is active on /dev/\(process.targetPartitionBSDName ?? bsdName)."),
                    blockers: []
                )
            case .blocked(let message, let blockers):
                MountWatchLog.actions.warning("Whole-disk eject failed for /dev/\(bsdName, privacy: .public): \(message, privacy: .public)")
                return .blocked(message: message, blockers: blockers)
            case .failed(let message):
                MountWatchLog.actions.error("Whole-disk eject failed for /dev/\(bsdName, privacy: .public): \(message, privacy: .public)")
                return .blocked(message: message, blockers: [])
            }
        }.value
    }

    static func unmountWholeDiskSync(bsdName: String, timeoutSeconds: TimeInterval = 6.0) -> Bool {
        let wholeDisk = MountWatchFormatters.extractWholeDiskBSDName(from: bsdName)
        guard let result = SubprocessRunner.run(
            executableURL: URL(fileURLWithPath: "/usr/sbin/diskutil"),
            arguments: ["unmountDisk", "/dev/\(wholeDisk)"],
            timeoutSeconds: timeoutSeconds
        ) else {
            MountWatchLog.actions.error("Sleep-Guard failed to launch diskutil unmountDisk for /dev/\(wholeDisk, privacy: .public)")
            return false
        }
        if result.timedOut || result.exitCode != 0 {
            MountWatchLog.actions.warning("Sleep-Guard unmountDisk failed for /dev/\(wholeDisk, privacy: .public) (exit \(result.exitCode), timedOut=\(result.timedOut))")
            return false
        }
        return true
    }

    static func unmountPartitionSync(bsdName: String, timeoutSeconds: TimeInterval = 5.0) -> Bool {
        let normalized = bsdName
            .replacingOccurrences(of: "/dev/r", with: "")
            .replacingOccurrences(of: "/dev/", with: "")
        guard let result = SubprocessRunner.run(
            executableURL: URL(fileURLWithPath: "/usr/sbin/diskutil"),
            arguments: ["unmount", "/dev/\(normalized)"],
            timeoutSeconds: timeoutSeconds
        ) else {
            MountWatchLog.actions.error("Sleep-Guard failed to launch diskutil unmount for /dev/\(normalized, privacy: .public)")
            return false
        }
        if result.timedOut || result.exitCode != 0 {
            MountWatchLog.actions.warning("Sleep-Guard unmount failed for /dev/\(normalized, privacy: .public) (exit \(result.exitCode), timedOut=\(result.timedOut))")
            return false
        }
        return true
    }

    func inspectOpenFiles(at url: URL) async -> [EjectBlocker] {
        await Task.detached(priority: .userInitiated) {
            DiskActionExecutor.findBlockers(at: url)
        }.value
    }

    func unmountVolume(
        bsdName: String,
        at url: URL?,
        physicalDiskMap: [String: String] = [:]
    ) async -> EjectResult {
        let executor = self.executor
        return await Task.detached(priority: .userInitiated) {
            let opResult = executor.unmountVolume(
                bsdName: bsdName,
                volumeURL: url,
                physicalDiskMap: physicalDiskMap
            )
            switch opResult {
            case .succeeded:
                return .ejected
            case .blockedByFsck(let process):
                return .blocked(
                    message: L10n.text("Blocked: \(process.executableName) (PID \(process.pid)) is active on /dev/\(process.targetPartitionBSDName ?? bsdName)."),
                    blockers: []
                )
            case .blocked(let message, let blockers):
                MountWatchLog.actions.warning("Unmount failed for /dev/\(bsdName, privacy: .public): \(message, privacy: .public)")
                return .blocked(message: message, blockers: blockers)
            case .failed(let message):
                MountWatchLog.actions.error("Unmount failed for /dev/\(bsdName, privacy: .public): \(message, privacy: .public)")
                return .blocked(message: message, blockers: [])
            }
        }.value
    }

    func mountReadOnly(bsdName: String, physicalDiskMap: [String: String] = [:]) async -> ReadOnlyMountResult {
        await mountVolume(bsdName: bsdName, readOnly: true, physicalDiskMap: physicalDiskMap)
    }

    func mountVolume(
        bsdName: String,
        readOnly: Bool,
        physicalDiskMap: [String: String] = [:]
    ) async -> ReadOnlyMountResult {
        let executor = self.executor
        return await Task.detached(priority: .userInitiated) {
            let opResult = executor.mountVolume(
                bsdName: bsdName,
                readOnly: readOnly,
                physicalDiskMap: physicalDiskMap
            )
            switch opResult {
            case .succeeded(let message):
                return .mounted(message: message)
            case .blockedByFsck(let process):
                return .failed(message: L10n.text("Blocked: \(process.executableName) (PID \(process.pid)) is active. Wait for it to finish before mounting."))
            case .blocked(let message, _), .failed(let message):
                return .failed(message: message)
            }
        }.value
    }

    func unlockEncryptedVolume(
        bsdName: String,
        passphrase: String,
        physicalDiskMap: [String: String] = [:]
    ) async -> ReadOnlyMountResult {
        let executor = self.executor
        return await Task.detached(priority: .userInitiated) {
            let opResult = executor.unlockEncryptedVolume(
                bsdName: bsdName,
                passphrase: passphrase,
                physicalDiskMap: physicalDiskMap
            )
            switch opResult {
            case .succeeded(let message):
                return .mounted(message: message)
            case .blockedByFsck(let process):
                return .failed(message: L10n.text("Blocked: \(process.executableName) (PID \(process.pid)) is active. Wait for it to finish before unlocking."))
            case .blocked(let message, _), .failed(let message):
                return .failed(message: message)
            }
        }.value
    }

    @MainActor
    func revealProcess(pid: Int32) {
        if let app = NSRunningApplication(processIdentifier: pid) {
            app.activate(options: [.activateAllWindows])
            if let bundleURL = app.bundleURL {
                NSWorkspace.shared.activateFileViewerSelecting([bundleURL])
            }
        }
    }
}
