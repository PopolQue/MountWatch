import Foundation

public enum PsOutputParser {
    public static func isFsckProcessName(_ comm: String) -> Bool {
        let trimmed = comm.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed == "fsck" || trimmed.hasPrefix("fsck_")
    }

    public static func parseDecimal(_ raw: String) -> Double? {
        let normalized = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        return Double(normalized)
    }

    public static func parseElapsedTime(_ raw: String) -> TimeInterval {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return 0 }

        var days = 0.0
        var timePart = trimmed
        if let dashIndex = trimmed.firstIndex(of: "-") {
            let dayString = String(trimmed[..<dashIndex])
            days = Double(dayString) ?? 0
            timePart = String(trimmed[trimmed.index(after: dashIndex)...])
        }

        let components = timePart.split(separator: ":").compactMap { Double($0) }
        switch components.count {
        case 2:
            return days * 86_400 + components[0] * 60 + components[1]
        case 3:
            return days * 86_400 + components[0] * 3_600 + components[1] * 60 + components[2]
        case 1:
            return days * 86_400 + components[0]
        default:
            return 0
        }
    }

    public static func extractDeviceInfo(from command: String) -> (partition: String, wholeDisk: String)? {
        let tokens = command.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        for token in tokens {
            if token.hasPrefix("/dev/rdisk") {
                let partition = String(token.dropFirst("/dev/r".count))
                return (partition, MountWatchFormatters.extractWholeDiskBSDName(from: partition))
            }
            if token.hasPrefix("/dev/disk") {
                let partition = String(token.dropFirst("/dev/".count))
                return (partition, MountWatchFormatters.extractWholeDiskBSDName(from: partition))
            }
        }
        return nil
    }

    public static func filesystemDisplayName(for executableName: String) -> String {
        switch executableName {
        case "fsck_exfat":
            return "exFAT"
        case "fsck_msdos":
            return "FAT32 / MS-DOS"
        case "fsck_apfs":
            return "APFS"
        case "fsck_hfs":
            return "HFS+"
        case "fsck_udf":
            return "UDF"
        case "fsck_cs":
            return "CoreStorage"
        case "fsck_fskit":
            return "FSKit"
        default:
            return "Filesystem"
        }
    }

    public static func detectMode(from tokens: [String]) -> FsckMode {
        for token in tokens {
            if token == "-n" || token == "-q" {
                return .verifyOnly
            }
            if token == "-y" || token == "-p" || token == "-f" {
                return .autoRepair
            }
            if token.hasPrefix("-") && !token.hasPrefix("--") && token.count > 2 {
                let flags = Set(token.dropFirst())
                if flags.contains("n") || flags.contains("q") {
                    return .verifyOnly
                }
                if flags.contains("y") || flags.contains("p") || flags.contains("f") {
                    return .autoRepair
                }
            }
        }
        return .unknown
    }

    public static func parse(output: String, diskArbitrationPID: Int32? = nil) -> [FsckProcessInfo] {
        var results: [FsckProcessInfo] = []

        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            guard let parsed = splitFirstFiveColumns(from: line) else { continue }
            guard let pid = Int32(parsed.col1), let ppid = Int32(parsed.col2) else { continue }

            let command = parsed.rest
            let tokens = command.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            guard let executablePath = tokens.first else { continue }
            let executableName = URL(fileURLWithPath: executablePath).lastPathComponent
            guard isFsckProcessName(executableName) else { continue }

            let cpu = parseDecimal(parsed.col3) ?? 0
            let elapsed = parseElapsedTime(parsed.col4)
            let state = parsed.col5
            let deviceInfo = extractDeviceInfo(from: command)
            let mode = detectMode(from: Array(tokens.dropFirst()))
            let isSystemTriggered = (ppid == 1) || (diskArbitrationPID != nil && ppid == diskArbitrationPID)

            results.append(
                FsckProcessInfo(
                    pid: pid,
                    ppid: ppid,
                    executableName: executableName,
                    filesystemDisplayName: filesystemDisplayName(for: executableName),
                    mode: mode,
                    targetPartitionBSDName: deviceInfo?.partition,
                    wholeDiskBSDName: deviceInfo?.wholeDisk,
                    cpuPercent: cpu,
                    elapsedSeconds: elapsed,
                    processState: state,
                    rawCommand: command,
                    isSystemTriggered: isSystemTriggered
                )
            )
        }

        return results
    }

    private static func splitFirstFiveColumns(
        from line: String
    ) -> (col1: String, col2: String, col3: String, col4: String, col5: String, rest: String)? {
        var index = line.startIndex
        var columns: [String] = []

        while columns.count < 5 {
            while index < line.endIndex && line[index].isWhitespace {
                index = line.index(after: index)
            }
            guard index < line.endIndex else { return nil }
            let start = index
            while index < line.endIndex && !line[index].isWhitespace {
                index = line.index(after: index)
            }
            columns.append(String(line[start..<index]))
        }

        while index < line.endIndex && line[index].isWhitespace {
            index = line.index(after: index)
        }
        guard index < line.endIndex else { return nil }
        let rest = String(line[index...])

        return (columns[0], columns[1], columns[2], columns[3], columns[4], rest)
    }
}
