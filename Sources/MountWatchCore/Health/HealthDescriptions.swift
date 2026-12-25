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
            var text = L10n.text("Passed. \(MountWatchFormatters.formatBytes(bytesTested)) written and read back correctly.")
            if let write = writeMegabytesPerSecond, let read = readMegabytesPerSecond {
                text += L10n.text(" Write \(Int(write)) MB/s, read \(Int(read)) MB/s.")
            }
            if let ratio = sustainedWriteRatio, ratio < 0.5 {
                text += L10n.text(" Writing slowed to \(Int(ratio * 100))% once the fast cache was full.")
            }
            return text
        case .dataMismatch:
            let position = firstBadByte.map { L10n.text(" after \(MountWatchFormatters.formatBytes($0))") } ?? ""
            return L10n.text("Failed. Data came back wrong\(position). The drive is failing or has less capacity than it claims.")
        case .ioError:
            let position = firstBadByte.map { L10n.text(" after \(MountWatchFormatters.formatBytes($0))") } ?? ""
            return L10n.text("Failed. The drive reported an error\(position).")
        case .cancelled:
            return L10n.text("Stopped. The test files were deleted.")
        case .notEnoughSpace:
            return L10n.text("Not enough free space for this test.")
        case .notWritable:
            return L10n.text("MountWatch can't write to this volume.")
        case .volumeUnavailable:
            return L10n.text("The drive disappeared during the test. Leftover test files are deleted the next time you test it.")
        }
    }
}

extension DriveAssessment {
    /// Details worth showing even when nothing is wrong.
    public func facts() -> [String] {
        var facts: [String] = []
        if case .stable(let usual, let recent) = latency {
            facts.append(L10n.text("Response time: \(L10n.decimal(recent)) ms (usually \(L10n.decimal(usual)) ms)"))
        }
        if let wearPercent {
            facts.append(L10n.text("SSD endurance used: \(wearPercent)%"))
        }
        if let wearOutDate {
            facts.append(L10n.text("Reaches its rated endurance around \(Self.month(wearOutDate))"))
        }
        if let diskFullDate {
            facts.append(L10n.text("Full around \(Self.month(diskFullDate)) at the current rate"))
        }
        if let integrity {
            let checked = integrity.lastCompletedAt.map { L10n.text("last checked \($0.formatted(Self.day))") } ?? L10n.text("first check not finished")
            facts.append(L10n.text("Files: \(integrity.trackedFiles) tracked, \(checked)"))
        }
        if let lastTest {
            facts.append(L10n.text("Drive test on \(lastTest.finishedAt.formatted(Self.day)): \(lastTest.summary)"))
        }
        return facts
    }

    private static var day: Date.FormatStyle {
        Date.FormatStyle(date: .abbreviated, time: .omitted, locale: L10n.locale)
    }

    private static func month(_ date: Date) -> String {
        date.formatted(.dateTime.month(.wide).year().locale(L10n.locale))
    }
}
