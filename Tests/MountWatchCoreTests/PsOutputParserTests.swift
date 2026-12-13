import XCTest
@testable import MountWatchCore

final class PsOutputParserTests: XCTestCase {
    func testParsesRealMacOSFsckExfatWithGermanCommaDecimal() {
        let output = """
        21910   125   4,9  14:27  U    /System/Library/Filesystems/exfat.fs/Contents/Resources/./fsck_exfat -y /dev/rdisk4s1
        """

        let parsed = PsOutputParser.parse(output: output, diskArbitrationPID: 125)
        XCTAssertEqual(parsed.count, 1)

        let info = parsed[0]
        XCTAssertEqual(info.pid, 21910)
        XCTAssertEqual(info.ppid, 125)
        XCTAssertEqual(info.executableName, "fsck_exfat")
        XCTAssertEqual(info.filesystemDisplayName, "exFAT")
        XCTAssertEqual(info.mode, .autoRepair)
        XCTAssertEqual(info.targetPartitionBSDName, "disk4s1")
        XCTAssertEqual(info.wholeDiskBSDName, "disk4")
        XCTAssertEqual(info.cpuPercent, 4.9, accuracy: 0.001)
        XCTAssertEqual(info.elapsedSeconds, 14 * 60 + 27, accuracy: 0.001)
        XCTAssertEqual(info.processState, "U")
        XCTAssertTrue(info.isSystemTriggered)
    }

    func testParsesDotDecimalsVerifyFlagsAndMultipleFilesystems() {
        let output = """
          412     1   0.8  01:05:12  S    /sbin/fsck_apfs -n /dev/rdisk5s2
          518     1  12.4  2-03:04:05 R   /System/Library/Filesystems/msdos.fs/Contents/Resources/fsck_msdos -p /dev/disk6s1
          600   999   1.2     00:42  S+   /sbin/fsck_hfs -fy /dev/rdisk7s1
          700   125   0.1     00:05  S    /usr/sbin/diskarbitrationd
        """

        let parsed = PsOutputParser.parse(output: output, diskArbitrationPID: 125)
        XCTAssertEqual(parsed.count, 3)

        XCTAssertEqual(parsed[0].executableName, "fsck_apfs")
        XCTAssertEqual(parsed[0].filesystemDisplayName, "APFS")
        XCTAssertEqual(parsed[0].mode, .verifyOnly)
        XCTAssertEqual(parsed[0].elapsedSeconds, 3600 + 5 * 60 + 12, accuracy: 0.001)

        XCTAssertEqual(parsed[1].executableName, "fsck_msdos")
        XCTAssertEqual(parsed[1].filesystemDisplayName, "FAT32 / MS-DOS")
        XCTAssertEqual(parsed[1].mode, .autoRepair)
        XCTAssertEqual(parsed[1].targetPartitionBSDName, "disk6s1")
        XCTAssertEqual(parsed[1].wholeDiskBSDName, "disk6")
        XCTAssertEqual(parsed[1].elapsedSeconds, 2 * 86_400 + 3 * 3_600 + 4 * 60 + 5, accuracy: 0.001)

        XCTAssertEqual(parsed[2].executableName, "fsck_hfs")
        XCTAssertEqual(parsed[2].mode, .autoRepair)
        XCTAssertFalse(parsed[2].isSystemTriggered)
    }

    func testExtractsWholeDiskFromMultiDigitAndNestedPartitions() {
        XCTAssertEqual(MountWatchFormatters.extractWholeDiskBSDName(from: "disk4s1"), "disk4")
        XCTAssertEqual(MountWatchFormatters.extractWholeDiskBSDName(from: "disk12s3s1"), "disk12")
        XCTAssertEqual(MountWatchFormatters.extractWholeDiskBSDName(from: "/dev/rdisk10s2"), "disk10")
        XCTAssertEqual(MountWatchFormatters.extractWholeDiskBSDName(from: "disk4"), "disk4")
    }
}
