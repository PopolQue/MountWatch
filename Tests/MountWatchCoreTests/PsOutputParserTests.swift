import Foundation
import Testing
@testable import MountWatchCore

@Suite("PsOutputParser")
struct PsOutputParserTests {
    @Test("Parses real macOS fsck_exfat line with German comma decimal")
    func parsesRealMacOSFsckExfatWithGermanCommaDecimal() {
        let output = """
        21910   125   4,9  14:27  U    /System/Library/Filesystems/exfat.fs/Contents/Resources/./fsck_exfat -y /dev/rdisk4s1
        """

        let parsed = PsOutputParser.parse(output: output, diskArbitrationPID: 125)
        #expect(parsed.count == 1)

        let info = parsed[0]
        #expect(info.pid == 21910)
        #expect(info.ppid == 125)
        #expect(info.executableName == "fsck_exfat")
        #expect(info.filesystemDisplayName == "exFAT")
        #expect(info.mode == .autoRepair)
        #expect(info.targetPartitionBSDName == "disk4s1")
        #expect(info.wholeDiskBSDName == "disk4")
        #expect(abs(info.cpuPercent - 4.9) < 0.001)
        #expect(abs(info.elapsedSeconds - (14 * 60 + 27)) < 0.001)
        #expect(info.processState == "U")
        #expect(info.isSystemTriggered)
    }

    @Test("Parses dot decimals, verify flags, and multiple filesystems")
    func parsesDotDecimalsVerifyFlagsAndMultipleFilesystems() {
        let output = """
          412     1   0.8  01:05:12  S    /sbin/fsck_apfs -n /dev/rdisk5s2
          518     1  12.4  2-03:04:05 R   /System/Library/Filesystems/msdos.fs/Contents/Resources/fsck_msdos -p /dev/disk6s1
          600   999   1.2     00:42  S+   /sbin/fsck_hfs -fy /dev/rdisk7s1
          700   125   0.1     00:05  S    /usr/sbin/diskarbitrationd
        """

        let parsed = PsOutputParser.parse(output: output, diskArbitrationPID: 125)
        #expect(parsed.count == 3)

        #expect(parsed[0].executableName == "fsck_apfs")
        #expect(parsed[0].filesystemDisplayName == "APFS")
        #expect(parsed[0].mode == .verifyOnly)
        #expect(abs(parsed[0].elapsedSeconds - (3600 + 5 * 60 + 12)) < 0.001)

        #expect(parsed[1].executableName == "fsck_msdos")
        #expect(parsed[1].filesystemDisplayName == "FAT32 / MS-DOS")
        #expect(parsed[1].mode == .autoRepair)
        #expect(parsed[1].targetPartitionBSDName == "disk6s1")
        #expect(parsed[1].wholeDiskBSDName == "disk6")
        let expectedElapsed: TimeInterval = 183_845 // 2d 3h 4m 5s
        #expect(abs(parsed[1].elapsedSeconds - expectedElapsed) < 0.001)

        #expect(parsed[2].executableName == "fsck_hfs")
        #expect(parsed[2].mode == .autoRepair)
        #expect(!parsed[2].isSystemTriggered)
    }

    @Test("Extracts whole disk from multi-digit and nested partitions")
    func extractsWholeDiskFromMultiDigitAndNestedPartitions() {
        #expect(MountWatchFormatters.extractWholeDiskBSDName(from: "disk4s1") == "disk4")
        #expect(MountWatchFormatters.extractWholeDiskBSDName(from: "disk12s3s1") == "disk12")
        #expect(MountWatchFormatters.extractWholeDiskBSDName(from: "/dev/rdisk10s2") == "disk10")
        #expect(MountWatchFormatters.extractWholeDiskBSDName(from: "disk4") == "disk4")
    }
}
