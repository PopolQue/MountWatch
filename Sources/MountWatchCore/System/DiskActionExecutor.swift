import Foundation

public enum DiskOperationResult: Sendable, Equatable {
    case succeeded(message: String)
    case blockedByFsck(process: FsckProcessInfo)
    case blocked(message: String, blockers: [EjectBlocker])
    case failed(message: String)
}

public final class DiskActionExecutor: Sendable {
    private let processScanner: any ProcessScanning

    public init(processScanner: any ProcessScanning = SystemProcessScanner()) {
        self.processScanner = processScanner
    }

    public func ejectWholeDisk(
        bsdName: String,
        mountedVolumeURLs: [URL],
        physicalDiskMap: [String: String] = [:]
    ) -> DiskOperationResult {
        let wholeDisk = MountWatchFormatters.extractWholeDiskBSDName(from: bsdName)
        if let blocking = blockingFsck(partitionBSDName: wholeDisk, wholeDiskBSDName: wholeDisk, physicalDiskMap: physicalDiskMap) {
            return .blockedByFsck(process: blocking)
        }

        guard let result = SubprocessRunner.run(
            executableURL: URL(fileURLWithPath: "/usr/sbin/diskutil"),
            arguments: ["eject", "/dev/\(wholeDisk)"],
            timeoutSeconds: 20.0
        ) else {
            return .failed(message: L10n.text("Unable to run diskutil eject."))
        }

        if result.timedOut {
            let blockers = Self.findBlockersAcrossURLs(mountedVolumeURLs)
            return .blocked(
                message: L10n.text("diskutil eject timed out — the drive may still be busy or unresponsive."),
                blockers: blockers
            )
        }

        if result.exitCode == 0 {
            let outText = String(data: result.stdout, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return .succeeded(message: outText.isEmpty ? L10n.text("Ejected /dev/\(wholeDisk)") : outText)
        }

        let raw = Self.extractErrorText(stdout: result.stdout, stderr: result.stderr, exitCode: result.exitCode)
        let blockers = Self.findBlockersAcrossURLs(mountedVolumeURLs)
        let lower = raw.lowercased()
        let message: String
        if !blockers.isEmpty {
            message = L10n.text("Volume is in use by the processes below.")
        } else if lower.contains("in use") || lower.contains("busy") || lower.contains("failed to eject") || lower.contains("failed to unmount") {
            message = L10n.text("Drive is busy — likely in use by Finder, Spotlight, or a macOS background service. Close open files or wait a moment, then retry.")
        } else {
            message = DiskUtilMessageFormatter.conciseError(from: raw)
        }
        return .blocked(message: message, blockers: blockers)
    }

    public func unmountVolume(
        bsdName: String,
        volumeURL: URL?,
        physicalDiskMap: [String: String] = [:]
    ) -> DiskOperationResult {
        let normalized = Self.normalizeBSDName(bsdName)
        let wholeDisk = MountWatchFormatters.extractWholeDiskBSDName(from: normalized)
        if let blocking = blockingFsck(partitionBSDName: normalized, wholeDiskBSDName: wholeDisk, physicalDiskMap: physicalDiskMap) {
            return .blockedByFsck(process: blocking)
        }

        guard let result = SubprocessRunner.run(
            executableURL: URL(fileURLWithPath: "/usr/sbin/diskutil"),
            arguments: ["unmount", "/dev/\(normalized)"],
            timeoutSeconds: 15.0
        ) else {
            return .failed(message: L10n.text("Unable to run diskutil unmount."))
        }

        if result.timedOut {
            let blockers = volumeURL.map { Self.findBlockers(at: $0) } ?? []
            return .blocked(
                message: L10n.text("diskutil timed out — the drive may still be busy or unresponsive."),
                blockers: blockers
            )
        }

        if result.exitCode == 0 {
            let outText = String(data: result.stdout, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return .succeeded(message: outText.isEmpty ? L10n.text("Unmounted /dev/\(normalized)") : outText)
        }

        let raw = Self.extractErrorText(stdout: result.stdout, stderr: result.stderr, exitCode: result.exitCode)
        let blockers = volumeURL.map { Self.findBlockers(at: $0) } ?? []
        let lower = raw.lowercased()
        let message: String
        if !blockers.isEmpty {
            message = L10n.text("Volume is in use by the processes below.")
        } else if lower.contains("in use") || lower.contains("busy") || lower.contains("failed to unmount") {
            message = L10n.text("Volume is busy — likely in use by Finder, Spotlight, or a macOS background service. Close open files or wait a moment, then retry.")
        } else {
            message = DiskUtilMessageFormatter.conciseError(from: raw)
        }
        return .blocked(message: message, blockers: blockers)
    }

    public func mountVolume(
        bsdName: String,
        readOnly: Bool,
        physicalDiskMap: [String: String] = [:]
    ) -> DiskOperationResult {
        let normalized = Self.normalizeBSDName(bsdName)
        let wholeDisk = MountWatchFormatters.extractWholeDiskBSDName(from: normalized)
        if let blocking = blockingFsck(partitionBSDName: normalized, wholeDiskBSDName: wholeDisk, physicalDiskMap: physicalDiskMap) {
            return .blockedByFsck(process: blocking)
        }

        let arguments = readOnly
            ? ["mount", "readOnly", "/dev/\(normalized)"]
            : ["mount", "/dev/\(normalized)"]

        guard let result = SubprocessRunner.run(
            executableURL: URL(fileURLWithPath: "/usr/sbin/diskutil"),
            arguments: arguments,
            timeoutSeconds: 20.0
        ) else {
            return .failed(message: L10n.text("Unable to run diskutil."))
        }

        if result.timedOut {
            return .failed(message: "diskutil mount timed out — the drive may still be busy or unresponsive.")
        }

        let outText = String(data: result.stdout, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if result.exitCode == 0 {
            let fallback = readOnly ? L10n.text("Mounted read-only") : L10n.text("Mounted")
            return .succeeded(message: outText.isEmpty ? fallback : outText)
        }

        let raw = Self.extractErrorText(stdout: result.stdout, stderr: result.stderr, exitCode: result.exitCode)
        return .failed(message: DiskUtilMessageFormatter.conciseError(from: raw))
    }

    public func unlockEncryptedVolume(
        bsdName: String,
        passphrase: String,
        physicalDiskMap: [String: String] = [:]
    ) -> DiskOperationResult {
        let normalized = Self.normalizeBSDName(bsdName)
        let wholeDisk = MountWatchFormatters.extractWholeDiskBSDName(from: normalized)
        if let blocking = blockingFsck(partitionBSDName: normalized, wholeDiskBSDName: wholeDisk, physicalDiskMap: physicalDiskMap) {
            return .blockedByFsck(process: blocking)
        }

        guard let result = SubprocessRunner.run(
            executableURL: URL(fileURLWithPath: "/usr/sbin/diskutil"),
            arguments: ["apfs", "unlockVolume", "/dev/\(normalized)", "-stdinpassphrase"],
            standardInputData: Data((passphrase + "\n").utf8),
            timeoutSeconds: 25.0
        ) else {
            return .failed(message: L10n.text("Unable to run diskutil apfs unlockVolume."))
        }

        if result.timedOut {
            return .failed(message: L10n.text("diskutil unlock timed out — the drive may be busy or unresponsive."))
        }

        let outText = String(data: result.stdout, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if result.exitCode == 0 {
            return .succeeded(message: outText.isEmpty ? L10n.text("Unlocked /dev/\(normalized)") : outText)
        }

        let raw = Self.extractErrorText(stdout: result.stdout, stderr: result.stderr, exitCode: result.exitCode)
        if raw.lowercased().contains("passphrase") || raw.lowercased().contains("password") || raw.lowercased().contains("incorrect") {
            return .failed(message: L10n.text("Incorrect passphrase for /dev/\(normalized)."))
        }
        return .failed(message: DiskUtilMessageFormatter.conciseError(from: raw))
    }

    public static func findBlockers(at url: URL) -> [EjectBlocker] {
        guard let result = SubprocessRunner.run(
            executableURL: URL(fileURLWithPath: "/usr/sbin/lsof"),
            arguments: ["-F", "pcn", "-n", "-P", "--", url.path],
            timeoutSeconds: 6.0
        ) else {
            return []
        }

        guard let output = String(data: result.stdout, encoding: .utf8), !output.isEmpty else {
            return []
        }
        return LsofParser.parse(output: output, excludingPID: ProcessInfo.processInfo.processIdentifier)
    }

    public static func findBlockersAcrossURLs(_ urls: [URL]) -> [EjectBlocker] {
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

    private func blockingFsck(
        partitionBSDName: String,
        wholeDiskBSDName: String,
        physicalDiskMap: [String: String]
    ) -> FsckProcessInfo? {
        let processes = processScanner.scanFsckProcesses()
        return MountSafetyGuard.blockingFsckProcess(
            forPartitionBSDName: partitionBSDName,
            wholeDiskBSDName: wholeDiskBSDName,
            activeProcesses: processes,
            physicalDiskMap: physicalDiskMap
        )
    }

    private static func normalizeBSDName(_ bsdName: String) -> String {
        bsdName
            .replacingOccurrences(of: "/dev/r", with: "")
            .replacingOccurrences(of: "/dev/", with: "")
    }

    private static func extractErrorText(stdout: Data, stderr: Data, exitCode: Int32) -> String {
        let outText = String(data: stdout, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let errText = String(data: stderr, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !errText.isEmpty { return errText }
        if !outText.isEmpty { return outText }
        return L10n.text("diskutil exited with \(exitCode)")
    }
}
