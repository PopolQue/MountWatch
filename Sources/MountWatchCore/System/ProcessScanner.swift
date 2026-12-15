import Darwin
import Foundation

public protocol ProcessScanning: Sendable {
    func scanFsckProcesses() -> [FsckProcessInfo]
}

public final class SystemProcessScanner: ProcessScanning {
    public init() {}

    public static func isDiskArbitrationProcessName(_ comm: String) -> Bool {
        // Darwin kp_proc.p_comm is capped at MAXCOMLEN (16 chars / 15-char string + NUL),
        // truncating "diskarbitrationd" to "diskarbitration".
        comm == "diskarbitrationd" || comm == "diskarbitration"
    }

    public func scanFsckProcesses() -> [FsckProcessInfo] {
        scanFsckProcesses(psTimeoutSeconds: 5.0)
    }

    public func scanFsckProcesses(psTimeoutSeconds: TimeInterval) -> [FsckProcessInfo] {
        let snapshot = scanKernelProcessTable()
        guard !snapshot.fsckPIDs.isEmpty else {
            return []
        }

        let pidList = snapshot.fsckPIDs.map(String.init).joined(separator: ",")
        guard let result = SubprocessRunner.run(
            executableURL: URL(fileURLWithPath: "/bin/ps"),
            arguments: ["-p", pidList, "-o", "pid=,ppid=,pcpu=,etime=,state=,command="],
            environment: [
                "LC_ALL": "C",
                "LANG": "C",
            ],
            timeoutSeconds: max(0.5, psTimeoutSeconds)
        ), !result.timedOut else {
            return []
        }

        guard let output = String(data: result.stdout, encoding: .utf8), !output.isEmpty else {
            return []
        }

        return PsOutputParser.parse(output: output, diskArbitrationPID: snapshot.diskArbitrationPID)
    }

    public func pidsForProcessNames(_ targetNames: Set<String>) -> [String: [Int32]] {
        guard !targetNames.isEmpty else { return [:] }
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL]
        var byteCount = 0

        guard sysctl(&mib, UInt32(mib.count), nil, &byteCount, nil, 0) == 0, byteCount > 0 else {
            return [:]
        }

        let stride = MemoryLayout<kinfo_proc>.stride
        let capacity = (byteCount / stride) + 32
        var processes = Array(repeating: kinfo_proc(), count: capacity)
        var actualBytes = capacity * stride

        let status = processes.withUnsafeMutableBytes { rawBuffer -> Int32 in
            guard let baseAddress = rawBuffer.baseAddress else { return -1 }
            return sysctl(&mib, UInt32(mib.count), baseAddress, &actualBytes, nil, 0)
        }
        guard status == 0, actualBytes > 0 else { return [:] }

        let count = actualBytes / stride
        var matches: [String: [Int32]] = [:]

        for index in 0..<count {
            let kp = processes[index]
            let pid = kp.kp_proc.p_pid
            guard pid > 0 else { continue }
            let comm = withUnsafeBytes(of: kp.kp_proc.p_comm) { rawBytes -> String in
                let bytes = rawBytes.prefix { $0 != 0 }
                return String(decoding: bytes, as: UTF8.self)
            }
            if targetNames.contains(comm) {
                matches[comm, default: []].append(pid)
            }
        }
        return matches
    }

    private struct KernelProcessSnapshot {
        var fsckPIDs: [Int32] = []
        var diskArbitrationPID: Int32?
    }

    private func scanKernelProcessTable() -> KernelProcessSnapshot {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL]
        var byteCount = 0

        guard sysctl(&mib, UInt32(mib.count), nil, &byteCount, nil, 0) == 0, byteCount > 0 else {
            return KernelProcessSnapshot()
        }

        // Add headroom for processes spawned between the size query and the fetch.
        let stride = MemoryLayout<kinfo_proc>.stride
        let capacity = (byteCount / stride) + 32
        var processes = Array(repeating: kinfo_proc(), count: capacity)
        var actualBytes = capacity * stride

        let status = processes.withUnsafeMutableBytes { rawBuffer -> Int32 in
            guard let baseAddress = rawBuffer.baseAddress else { return -1 }
            return sysctl(&mib, UInt32(mib.count), baseAddress, &actualBytes, nil, 0)
        }
        guard status == 0, actualBytes > 0 else {
            return KernelProcessSnapshot()
        }

        let count = actualBytes / stride
        var snapshot = KernelProcessSnapshot()

        for index in 0..<count {
            let kp = processes[index]
            let pid = kp.kp_proc.p_pid
            guard pid > 0 else { continue }

            let comm = withUnsafeBytes(of: kp.kp_proc.p_comm) { rawBytes -> String in
                let bytes = rawBytes.prefix { $0 != 0 }
                return String(decoding: bytes, as: UTF8.self)
            }

            if Self.isDiskArbitrationProcessName(comm) {
                if Self.verifiedProcessName(pid: pid) == "diskarbitrationd" || comm == "diskarbitration" {
                    snapshot.diskArbitrationPID = pid
                }
            } else if PsOutputParser.isFsckProcessName(comm) {
                snapshot.fsckPIDs.append(pid)
            }
        }

        return snapshot
    }

    private static func verifiedProcessName(pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 64)
        let length = proc_name(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }
}
