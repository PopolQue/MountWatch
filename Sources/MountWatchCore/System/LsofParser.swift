import Foundation

public enum LsofParser {
    public static func parse(output: String, excludingPID: Int32? = nil) -> [EjectBlocker] {
        struct Entry {
            var command: String
            var paths: [String]
            var seenPaths: Set<String>
        }

        var entriesByPID: [Int32: Entry] = [:]
        var currentPID: Int32?

        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            guard let prefix = line.first else { continue }
            let value = String(line.dropFirst())

            switch prefix {
            case "p":
                if let pid = Int32(value) {
                    currentPID = pid
                    if entriesByPID[pid] == nil {
                        entriesByPID[pid] = Entry(command: "PID \(pid)", paths: [], seenPaths: [])
                    }
                } else {
                    currentPID = nil
                }
            case "c":
                if let pid = currentPID, !value.isEmpty {
                    entriesByPID[pid]?.command = value
                }
            case "n":
                if let pid = currentPID, !value.isEmpty {
                    if var entry = entriesByPID[pid], entry.paths.count < 3, entry.seenPaths.insert(value).inserted {
                        entry.paths.append(value)
                        entriesByPID[pid] = entry
                    }
                }
            default:
                break
            }
        }

        return entriesByPID
            .filter { pid, _ in pid != excludingPID }
            .map { pid, entry in
                EjectBlocker(pid: pid, processName: entry.command, openPaths: entry.paths)
            }
            .sorted { $0.processName.localizedCaseInsensitiveCompare($1.processName) == .orderedAscending }
    }
}
