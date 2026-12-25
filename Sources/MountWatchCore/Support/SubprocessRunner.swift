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
        private var terminated = false
        private var timedOut = false
        private var killTimer: DispatchSourceTimer?

        func markTerminated() {
            lock.withLock {
                terminated = true
                killTimer?.cancel()
                killTimer = nil
            }
        }

        func handleTimeout(pid: pid_t, timerQueue: DispatchQueue) {
            lock.withLock {
                guard !terminated else { return }
                timedOut = true
                guard pid > 0 else { return }

                _ = Darwin.kill(pid, SIGTERM)

                let timer = DispatchSource.makeTimerSource(queue: timerQueue)
                timer.schedule(deadline: .now() + .seconds(1))
                timer.setEventHandler { [weak self] in
                    self?.handleForceKill(pid: pid)
                }
                killTimer = timer
                timer.resume()
            }
        }

        private func handleForceKill(pid: pid_t) {
            lock.withLock {
                guard !terminated, pid > 0 else { return }
                _ = Darwin.kill(pid, SIGKILL)
            }
        }

        var didTimeOut: Bool {
            lock.withLock {
                timedOut
            }
        }
    }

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
        let readQueue = DispatchQueue.global(qos: .utility)

        if let standardInputData, let writeHandle = stdinPipe?.fileHandleForWriting {
            group.enter()
            readQueue.async {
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
        readQueue.async {
            stdoutBox.set(outHandle.readDataToEndOfFile())
            group.leave()
        }

        group.enter()
        readQueue.async {
            stderrBox.set(errHandle.readDataToEndOfFile())
            group.leave()
        }

        let pid = process.processIdentifier
        let timerQueue = DispatchQueue.global(qos: .utility)
        let timeoutTimer = DispatchSource.makeTimerSource(queue: timerQueue)

        timeoutTimer.schedule(deadline: .now() + .milliseconds(max(50, Int(timeoutSeconds * 1000))))
        timeoutTimer.setEventHandler {
            timeoutState.handleTimeout(pid: pid, timerQueue: timerQueue)
        }
        timeoutTimer.resume()

        process.waitUntilExit()
        timeoutTimer.cancel()
        timeoutState.markTerminated()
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
