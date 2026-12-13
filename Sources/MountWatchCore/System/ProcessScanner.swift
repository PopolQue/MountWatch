import Darwin
import Foundation

public protocol ProcessScanning: Sendable {
    func scanFsckProcesses() -> [FsckProcessInfo]
}

public final class SystemProcessScanner: ProcessScanning {
    public init() {}

    public func scanFsckProcesses() -> [FsckProcessInfo] {
        let snapshot = scanKernelProcessTable()
        guard !snapshot.fsckPIDs.isEmpty else {
            return []
        }

        let pidList = snapshot.fsckPIDs.map(String.init).joined(separator: ",")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-p", pidList, "-o", "pid=,ppid=,pcpu=,etime=,state=,command="]
        process.environment = [
            "LC_ALL": "C",
            "LANG": "C",
        ]

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        do {
            try process.run()
        } catch {
            return []
        }

        let outputData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        guard let output = String(data: outputData, encoding: .utf8), !output.isEmpty else {
            return []
        }

        return PsOutputParser.parse(output: output, diskArbitrationPID: snapshot.diskArbitrationPID)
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

            if comm == "diskarbitrationd" {
                snapshot.diskArbitrationPID = pid
            } else if PsOutputParser.isFsckProcessName(comm) {
                snapshot.fsckPIDs.append(pid)
            }
        }

        return snapshot
    }
}
