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
            Self.findBlockers(at: url)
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

    func ejectWholeDisk(bsdName: String, mountedVolumeURLs: [URL]) async -> EjectResult {
        let wholeDisk = MountWatchFormatters.extractWholeDiskBSDName(from: bsdName)
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                guard let result = SubprocessRunner.run(
                    executableURL: URL(fileURLWithPath: "/usr/sbin/diskutil"),
                    arguments: ["eject", "/dev/\(wholeDisk)"],
                    timeoutSeconds: 20.0
                ) else {
                    MountWatchLog.actions.error("Failed to launch diskutil eject for /dev/\(wholeDisk, privacy: .public)")
                    continuation.resume(returning: .blocked(message: "Unable to run diskutil eject.", blockers: []))
                    return
                }

                if result.timedOut {
                    MountWatchLog.actions.warning("diskutil eject timed out for /dev/\(wholeDisk, privacy: .public)")
                    let blockers = Self.findBlockersAcrossURLs(mountedVolumeURLs)
                    continuation.resume(returning: .blocked(message: "diskutil eject timed out — the drive may still be busy or unresponsive.", blockers: blockers))
                    return
                }

                if result.exitCode == 0 {
                    continuation.resume(returning: .ejected)
                } else {
                    let outText = String(data: result.stdout, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let errText = String(data: result.stderr, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let raw = errText.isEmpty ? (outText.isEmpty ? "diskutil exited with \(result.exitCode)" : outText) : errText
                    let blockers = Self.findBlockersAcrossURLs(mountedVolumeURLs)
                    let lower = raw.lowercased()

                    let message: String
                    if !blockers.isEmpty {
                        message = "Volume is in use by the processes below."
                    } else if lower.contains("in use") || lower.contains("busy") || lower.contains("failed to eject") || lower.contains("failed to unmount") {
                        message = "Drive is busy — likely in use by Finder, Spotlight, or a macOS background service. Close open files or wait a moment, then retry."
                    } else {
                        message = DiskUtilMessageFormatter.conciseError(from: raw)
                    }

                    MountWatchLog.actions.warning("Whole-disk eject failed for /dev/\(wholeDisk, privacy: .public): \(message, privacy: .public)")
                    continuation.resume(returning: .blocked(message: message, blockers: blockers))
                }
            }
        }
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
            Self.findBlockers(at: url)
        }.value
    }

    func unmountVolume(bsdName: String, at url: URL?) async -> EjectResult {
        let normalized = bsdName
            .replacingOccurrences(of: "/dev/r", with: "")
            .replacingOccurrences(of: "/dev/", with: "")

        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                guard let result = SubprocessRunner.run(
                    executableURL: URL(fileURLWithPath: "/usr/sbin/diskutil"),
                    arguments: ["unmount", "/dev/\(normalized)"],
                    timeoutSeconds: 15.0
                ) else {
                    MountWatchLog.actions.error("Failed to launch diskutil unmount for /dev/\(normalized, privacy: .public)")
                    continuation.resume(returning: .blocked(message: "Unable to run diskutil unmount.", blockers: []))
                    return
                }

                if result.timedOut {
                    MountWatchLog.actions.warning("diskutil unmount timed out for /dev/\(normalized, privacy: .public)")
                    let blockers = url.map { Self.findBlockers(at: $0) } ?? []
                    continuation.resume(returning: .blocked(message: "diskutil timed out — the drive may still be busy or unresponsive.", blockers: blockers))
                    return
                }

                if result.exitCode == 0 {
                    continuation.resume(returning: .ejected)
                } else {
                    let outText = String(data: result.stdout, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let errText = String(data: result.stderr, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let raw = errText.isEmpty ? (outText.isEmpty ? "diskutil exited with \(result.exitCode)" : outText) : errText
                    let blockers = url.map { Self.findBlockers(at: $0) } ?? []
                    let lower = raw.lowercased()

                    let message: String
                    if !blockers.isEmpty {
                        message = "Volume is in use by the processes below."
                    } else if lower.contains("in use") || lower.contains("busy") || lower.contains("failed to unmount") {
                        message = "Volume is busy — likely in use by Finder, Spotlight, or a macOS background service. Close open files or wait a moment, then retry."
                    } else {
                        message = DiskUtilMessageFormatter.conciseError(from: raw)
                    }

                    MountWatchLog.actions.warning("Unmount failed for /dev/\(normalized, privacy: .public): \(message, privacy: .public)")
                    continuation.resume(returning: .blocked(message: message, blockers: blockers))
                }
            }
        }
    }

    func mountReadOnly(bsdName: String) async -> ReadOnlyMountResult {
        await mountVolume(bsdName: bsdName, readOnly: true)
    }

    func mountVolume(bsdName: String, readOnly: Bool) async -> ReadOnlyMountResult {
        let normalized = bsdName
            .replacingOccurrences(of: "/dev/r", with: "")
            .replacingOccurrences(of: "/dev/", with: "")

        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let arguments = readOnly
                    ? ["mount", "readOnly", "/dev/\(normalized)"]
                    : ["mount", "/dev/\(normalized)"]

                guard let result = SubprocessRunner.run(
                    executableURL: URL(fileURLWithPath: "/usr/sbin/diskutil"),
                    arguments: arguments,
                    timeoutSeconds: 20.0
                ) else {
                    MountWatchLog.actions.error("Failed to launch diskutil for /dev/\(normalized, privacy: .public)")
                    continuation.resume(returning: .failed(message: "Unable to run diskutil."))
                    return
                }

                if result.timedOut {
                    MountWatchLog.actions.warning("diskutil mount timed out for /dev/\(normalized, privacy: .public)")
                    continuation.resume(returning: .failed(message: "diskutil timed out — the drive may still be busy or unresponsive."))
                    return
                }

                let outText = String(data: result.stdout, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let errText = String(data: result.stderr, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

                if result.exitCode == 0 {
                    let fallback = readOnly ? "Mounted read-only" : "Mounted"
                    continuation.resume(returning: .mounted(message: outText.isEmpty ? fallback : outText))
                } else {
                    let raw = errText.isEmpty ? (outText.isEmpty ? "diskutil exited with \(result.exitCode)" : outText) : errText
                    let msg = DiskUtilMessageFormatter.conciseError(from: raw)
                    let actionLabel = readOnly ? "Read-only mount" : "Mount"
                    MountWatchLog.actions.warning("\(actionLabel, privacy: .public) failed for /dev/\(normalized, privacy: .public): \(msg, privacy: .public)")
                    continuation.resume(returning: .failed(message: msg))
                }
            }
        }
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

    private static func findBlockersAcrossURLs(_ urls: [URL]) -> [EjectBlocker] {
        var byPID: [Int32: EjectBlocker] = [:]
        for url in urls {
            for blocker in findBlockers(at: url) {
                if let existing = byPID[blocker.pid] {
                    let mergedPaths = Array(Set(existing.openPaths + blocker.openPaths)).sorted()
                    byPID[blocker.pid] = EjectBlocker(
                        pid: blocker.pid,
                        processName: existing.processName,
                        openPaths: mergedPaths
                    )
                } else {
                    byPID[blocker.pid] = blocker
                }
            }
        }
        return byPID.values.sorted { $0.processName.localizedCaseInsensitiveCompare($1.processName) == .orderedAscending }
    }

    private static func findBlockers(at url: URL) -> [EjectBlocker] {
        guard let result = SubprocessRunner.run(
            executableURL: URL(fileURLWithPath: "/usr/sbin/lsof"),
            arguments: ["-F", "pcn", "-n", "-P", "--", url.path],
            timeoutSeconds: 6.0
        ) else {
            MountWatchLog.actions.error("Failed to launch lsof for \(url.path, privacy: .public)")
            return []
        }

        if result.timedOut {
            MountWatchLog.actions.warning("lsof timed out for \(url.path, privacy: .public)")
        }

        guard let output = String(data: result.stdout, encoding: .utf8), !output.isEmpty else {
            return []
        }
        return LsofParser.parse(output: output, excludingPID: ProcessInfo.processInfo.processIdentifier)
    }
}
