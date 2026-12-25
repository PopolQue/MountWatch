import Foundation

extension LatencyTrend {
    public var recentMilliseconds: Double? {
        switch self {
        case .learning: return nil
        case .stable(_, let recent), .slowing(_, _, let recent): return recent
        }
    }

    public var baselineMilliseconds: Double? {
        switch self {
        case .learning: return nil
        case .stable(let baseline, _), .slowing(_, let baseline, _): return baseline
        }
    }
}

extension DriveTestResult {
    public var summary: String {
        switch status {
        case .passed:
            var text = "Passed. \(MountWatchFormatters.formatBytes(bytesTested)) written and read back correctly."
            if let write = writeMegabytesPerSecond, let read = readMegabytesPerSecond {
                text += " Write \(Int(write)) MB/s, read \(Int(read)) MB/s."
            }
            if let ratio = sustainedWriteRatio, ratio < 0.5 {
                text += " Writing slowed to \(Int(ratio * 100))% once the fast cache was full."
            }
            return text
        case .dataMismatch:
            let position = firstBadByte.map { " after \(MountWatchFormatters.formatBytes($0))" } ?? ""
            return "Failed. Data came back wrong\(position). The drive is failing or has less capacity than it claims."
        case .ioError:
            let position = firstBadByte.map { " after \(MountWatchFormatters.formatBytes($0))" } ?? ""
            return "Failed. The drive reported an error\(position)."
        case .cancelled:
            return "Stopped. The test files were deleted."
        case .notEnoughSpace:
            return "Not enough free space for this test."
        case .notWritable:
            return "MountWatch can't write to this volume."
        case .volumeUnavailable:
            return "The drive disappeared during the test. Leftover test files are deleted the next time you test it."
        }
    }
}

extension DriveAssessment {
    /// Details worth showing even when nothing is wrong.
    public func facts() -> [String] {
        var facts: [String] = []
        if case .stable(let usual, let recent) = latency {
            facts.append(String(format: "Response time: %.1f ms (usually %.1f ms)", recent, usual))
        }
        if let wearPercent {
            facts.append("SSD endurance used: \(wearPercent)%")
        }
        if let wearOutDate {
            facts.append("Reaches its rated endurance around \(Self.month(wearOutDate))")
        }
        if let diskFullDate {
            facts.append("Full around \(Self.month(diskFullDate)) at the current rate")
        }
        if let integrity {
            let checked = integrity.lastCompletedAt.map { "last checked \($0.formatted(date: .abbreviated, time: .omitted))" } ?? "first check not finished"
            facts.append("Files: \(integrity.trackedFiles) tracked, \(checked)")
        }
        if let lastTest {
            facts.append("Drive test on \(lastTest.finishedAt.formatted(date: .abbreviated, time: .omitted)): \(lastTest.summary)")
        }
        return facts
    }

    private static func month(_ date: Date) -> String {
        date.formatted(.dateTime.month(.wide).year())
    }
}
