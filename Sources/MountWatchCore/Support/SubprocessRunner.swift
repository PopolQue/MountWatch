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

    public static func run(
        executableURL: URL,
        arguments: [String],
        environment: [String: String]? = nil,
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
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        do {
            try process.run()
        } catch {
            try? stdoutPipe.fileHandleForReading.close()
            try? stderrPipe.fileHandleForReading.close()
            return nil
        }

        let outHandle = stdoutPipe.fileHandleForReading
        let errHandle = stderrPipe.fileHandleForReading
        let stdoutBox = Box(Data())
        let stderrBox = Box(Data())
        let timedOutBox = Box(false)

        let group = DispatchGroup()
        let readQueue = DispatchQueue.global(qos: .utility)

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
        let killBox = Box<DispatchSourceTimer?>(nil)

        timeoutTimer.schedule(deadline: .now() + .milliseconds(max(50, Int(timeoutSeconds * 1000))))
        timeoutTimer.setEventHandler {
            timedOutBox.set(true)
            if process.isRunning {
                process.terminate()
                let killTimer = DispatchSource.makeTimerSource(queue: timerQueue)
                killTimer.schedule(deadline: .now() + .seconds(1))
                killTimer.setEventHandler {
                    if process.isRunning && pid > 0 {
                        kill(pid, SIGKILL)
                    }
                }
                killBox.set(killTimer)
                killTimer.resume()
            }
        }
        timeoutTimer.resume()

        process.waitUntilExit()
        timeoutTimer.cancel()
        killBox.get()?.cancel()
        group.wait()

        try? outHandle.close()
        try? errHandle.close()

        return SubprocessResult(
            exitCode: process.terminationStatus,
            stdout: stdoutBox.get(),
            stderr: stderrBox.get(),
            timedOut: timedOutBox.get()
        )
    }
}
