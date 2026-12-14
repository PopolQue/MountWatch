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
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    try NSWorkspace.shared.unmountAndEjectDevice(at: url)
                    continuation.resume(returning: .ejected)
                } catch {
                    MountWatchLog.actions.warning("Eject failed for \(url.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
                    let blockers = Self.findBlockers(at: url)
                    let nsError = error as NSError
                    let friendlyMessage = DiskUtilMessageFormatter.friendlyEjectError(
                        domain: nsError.domain,
                        code: nsError.code,
                        fallbackDescription: error.localizedDescription,
                        hasDetectedBlockers: !blockers.isEmpty
                    )
                    continuation.resume(
                        returning: .blocked(
                            message: friendlyMessage,
                            blockers: blockers
                        )
                    )
                }
            }
        }
    }

    func unmountVolume(bsdName: String, at url: URL?) async -> EjectResult {
        let normalized = bsdName
            .replacingOccurrences(of: "/dev/r", with: "")
            .replacingOccurrences(of: "/dev/", with: "")

        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/sbin/diskutil")
                process.arguments = ["unmount", "/dev/\(normalized)"]

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe

                do {
                    try process.run()
                } catch {
                    MountWatchLog.actions.error("Failed to launch diskutil unmount for /dev/\(normalized, privacy: .public): \(error.localizedDescription, privacy: .public)")
                    continuation.resume(returning: .blocked(message: error.localizedDescription, blockers: []))
                    return
                }

                let outData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()

                if process.terminationStatus == 0 {
                    continuation.resume(returning: .ejected)
                } else {
                    let outText = String(data: outData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let errText = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let raw = errText.isEmpty ? (outText.isEmpty ? "diskutil exited with \(process.terminationStatus)" : outText) : errText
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
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/sbin/diskutil")
                process.arguments = readOnly
                    ? ["mount", "readOnly", "/dev/\(normalized)"]
                    : ["mount", "/dev/\(normalized)"]

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe

                do {
                    try process.run()
                } catch {
                    MountWatchLog.actions.error("Failed to launch diskutil for /dev/\(normalized, privacy: .public): \(error.localizedDescription, privacy: .public)")
                    continuation.resume(returning: .failed(message: error.localizedDescription))
                    return
                }

                let outData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()

                let outText = String(data: outData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let errText = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

                if process.terminationStatus == 0 {
                    let fallback = readOnly ? "Mounted read-only" : "Mounted"
                    continuation.resume(returning: .mounted(message: outText.isEmpty ? fallback : outText))
                } else {
                    let raw = errText.isEmpty ? (outText.isEmpty ? "diskutil exited with \(process.terminationStatus)" : outText) : errText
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

    private static func findBlockers(at url: URL) -> [EjectBlocker] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        process.arguments = ["-F", "pcn", "-n", "-P", "--", url.path]

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        do {
            try process.run()
        } catch {
            MountWatchLog.actions.error("Failed to launch lsof for \(url.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return []
        }

        let data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        guard let output = String(data: data, encoding: .utf8), !output.isEmpty else {
            return []
        }
        return LsofParser.parse(output: output, excludingPID: ProcessInfo.processInfo.processIdentifier)
    }
}
