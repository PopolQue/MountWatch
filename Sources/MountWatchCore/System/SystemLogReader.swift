import Foundation

public enum SystemLogParser {
    private static let noiseSubstrings = [
        "Found FSModule",
        "media is not present",
        "FSBundleID",
    ]

    public static func parse(output: String, maxEntries: Int = 25) -> [SystemLogEntry] {
        var entries: [SystemLogEntry] = []

        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = String(rawLine).trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            if line.hasPrefix("Timestamp") || line.hasPrefix("Filtering the log") {
                continue
            }
            if noiseSubstrings.contains(where: { line.contains($0) }) {
                continue
            }

            if let entry = parseCompactLine(line) {
                entries.append(entry)
            }
        }

        if entries.count > maxEntries {
            return Array(entries.suffix(maxEntries))
        }
        return entries
    }

    private static func parseCompactLine(_ line: String) -> SystemLogEntry? {
        // Format: 2026-12-12 10:31:58.893 Df diskarbitrationd[125:dfb1c] message...
        let parts = line.split(maxSplits: 4, omittingEmptySubsequences: true, whereSeparator: { $0.isWhitespace })
        guard parts.count == 5 else { return nil }
        let datePart = String(parts[0])
        let timePart = String(parts[1])
        guard datePart.contains("-"), timePart.contains(":") else { return nil }

        let level = String(parts[2])
        let rawProcess = String(parts[3])
        let processName = rawProcess.split(separator: "[").first.map(String.init) ?? rawProcess
        let message = String(parts[4])

        return SystemLogEntry(
            timestamp: timePart,
            level: level,
            process: processName,
            message: message
        )
    }
}

public protocol SystemLogReading: Sendable {
    func fetchRecentLogs(
        partitionBSDName: String,
        wholeDiskBSDName: String,
        lookbackMinutes: Int
    ) async -> [SystemLogEntry]
}

public final class SystemLogReader: SystemLogReading {
    public init() {}

    public func fetchRecentLogs(
        partitionBSDName: String,
        wholeDiskBSDName: String,
        lookbackMinutes: Int = 10
    ) async -> [SystemLogEntry] {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let predicate = """
                (process == "diskarbitrationd" AND (eventMessage CONTAINS "\(partitionBSDName)" OR eventMessage CONTAINS "\(wholeDiskBSDName)" OR eventMessage CONTAINS "fsck" OR eventMessage CONTAINS "unable to mount")) OR (process == "kernel" AND (eventMessage CONTAINS "\(partitionBSDName)" OR eventMessage CONTAINS "\(wholeDiskBSDName)" OR eventMessage CONTAINS[c] "I/O error" OR eventMessage CONTAINS[c] "abortGated"))
                """

                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/log")
                process.arguments = [
                    "show",
                    "--last", "\(max(1, lookbackMinutes))m",
                    "--predicate", predicate,
                    "--style", "compact",
                ]

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe

                do {
                    try process.run()
                } catch {
                    continuation.resume(returning: [])
                    return
                }

                let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
                timer.schedule(deadline: .now() + .seconds(10))
                timer.setEventHandler {
                    if process.isRunning {
                        process.terminate()
                    }
                }
                timer.resume()

                let data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                timer.cancel()

                let text = String(data: data, encoding: .utf8) ?? ""
                continuation.resume(returning: SystemLogParser.parse(output: text, maxEntries: 25))
            }
        }
    }
}
