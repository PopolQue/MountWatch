import Darwin
import Foundation

public struct SubprocessResult: Sendable {
    public let exitCode: Int32
    public let stdout: Data
    public let stderr: Data
    public let timedOut: Bool

    public init(exitCode: Int32, stdout: Data, stderr: Data, timedOut: Bool) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
        self.timedOut = timedOut
    }
}

public enum SubprocessRunner: Sendable {
    private final class Box<T>: @unchecked Sendable {
        private let lock = NSLock()
        private var storage: T

        init(_ initialValue: T) {
            self.storage = initialValue
        }

        func set(_ value: T) {
            lock.withLock {
                storage = value
            }
        }

        func get() -> T {
            lock.withLock {
                storage
            }
        }
    }

    private final class TimeoutState: @unchecked Sendable {
        private let lock = NSLock()
        private var exited = false
        private var timedOut = false

        func markExited() {
            lock.withLock { exited = true }
        }

        /// Checks and signals under the lock, so a finished child's reused PID is never signalled.
        func expire(pid: pid_t, signal: Int32) {
            lock.withLock {
                guard !exited, pid > 0 else { return }
                timedOut = true
                _ = Darwin.kill(pid, signal)
            }
        }

        var didTimeOut: Bool {
            lock.withLock { timedOut }
        }
    }

    /// Blocks the caller until the child exits. Pipes and the timeout get their own threads: callers often block
    /// every Swift concurrency thread, and then the shared dispatch queues may never run anything.
    public static func run(
        executableURL: URL,
        arguments: [String],
        environment: [String: String]? = nil,
        standardInputData: Data? = nil,
        timeoutSeconds: TimeInterval
    ) -> SubprocessResult? {
        let process = Process()
        process.executableURL = executableURL
        process.arguments = arguments
        if let environment {
            process.environment = environment
        }

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        let stdinPipe: Pipe?
        let nullInput: FileHandle?
        if standardInputData != nil {
            let pipe = Pipe()
            // Without this, a child that exits before reading stdin raises SIGPIPE and kills this process.
            _ = fcntl(pipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
            process.standardInput = pipe
            stdinPipe = pipe
            nullInput = nil
        } else {
            let devNull = FileHandle(forReadingAtPath: "/dev/null")
            if let devNull {
                process.standardInput = devNull
            }
            nullInput = devNull
            stdinPipe = nil
        }
        defer {
            try? nullInput?.close()
        }
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let timeoutState = TimeoutState()

        do {
            try process.run()
        } catch {
            try? stdoutPipe.fileHandleForReading.close()
            try? stderrPipe.fileHandleForReading.close()
            try? stdinPipe?.fileHandleForReading.close()
            try? stdinPipe?.fileHandleForWriting.close()
            return nil
        }

        // Close the parent's copy of the stdin read end so the writer sees EPIPE immediately if the child exits early.
        try? stdinPipe?.fileHandleForReading.close()

        let outHandle = stdoutPipe.fileHandleForReading
        let errHandle = stderrPipe.fileHandleForReading
        let stdoutBox = Box(Data())
        let stderrBox = Box(Data())

        let group = DispatchGroup()

        if let standardInputData, let writeHandle = stdinPipe?.fileHandleForWriting {
            group.enter()
            Thread.detachNewThread {
                defer { group.leave() }
                writeHandle.writeabilityHandler = nil
                do {
                    try writeHandle.write(contentsOf: standardInputData)
                } catch {
                    // Ignore broken pipe if child exited before reading stdin.
                }
                try? writeHandle.close()
            }
        }

        group.enter()
        Thread.detachNewThread {
            stdoutBox.set(outHandle.readDataToEndOfFile())
            group.leave()
        }

        group.enter()
        Thread.detachNewThread {
            stderrBox.set(errHandle.readDataToEndOfFile())
            group.leave()
        }

        let pid = process.processIdentifier
        let exited = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            guard exited.wait(timeout: .now() + max(0.05, timeoutSeconds)) == .timedOut else { return }
            timeoutState.expire(pid: pid, signal: SIGTERM)
            guard exited.wait(timeout: .now() + 1) == .timedOut else { return }
            timeoutState.expire(pid: pid, signal: SIGKILL)
        }

        process.waitUntilExit()
        timeoutState.markExited()
        exited.signal()
        group.wait()

        try? outHandle.close()
        try? errHandle.close()

        return SubprocessResult(
            exitCode: process.terminationStatus,
            stdout: stdoutBox.get(),
            stderr: stderrBox.get(),
            timedOut: timeoutState.didTimeOut
        )
    }
}
