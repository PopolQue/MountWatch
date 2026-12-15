import Foundation
import IOKit
import IOKit.pwr_mgt

public final class SystemSleepGuardMonitor: @unchecked Sendable {
    private static let messageCanSystemSleep: UInt32 = 0xe000_0270
    private static let messageSystemWillSleep: UInt32 = 0xe000_0280
    private static let messageSystemWillNotSleep: UInt32 = 0xe000_0290
    private static let queueKey = DispatchSpecificKey<UInt8>()

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "io.github.popolque.MountWatch.sleepguard", qos: .userInitiated)
    private let workQueue = DispatchQueue(label: "io.github.popolque.MountWatch.sleepguard.work", qos: .userInitiated)

    private var rootPort: io_connect_t = 0
    private var notifyPort: IONotificationPortRef?
    private var notifierObject: io_object_t = IO_OBJECT_NULL
    private var isStopped = true

    private var onWillSleepHandler: (@Sendable () -> Void)?
    private var onWillNotSleepHandler: (@Sendable () -> Void)?

    public init() {
        queue.setSpecific(key: Self.queueKey, value: 1)
    }

    deinit {
        stop()
    }

    public func start(
        onWillSleep: @escaping @Sendable () -> Void,
        onWillNotSleep: @escaping @Sendable () -> Void
    ) {
        lock.withLock {
            guard isStopped else { return }
            isStopped = false
            onWillSleepHandler = onWillSleep
            onWillNotSleepHandler = onWillNotSleep

            var portRef: IONotificationPortRef?
            var notifier: io_object_t = IO_OBJECT_NULL
            let refcon = Unmanaged.passUnretained(self).toOpaque()

            let connectedPort = IORegisterForSystemPower(
                refcon,
                &portRef,
                { refcon, _, messageType, messageArgument in
                    guard let refcon else { return }
                    let monitor = Unmanaged<SystemSleepGuardMonitor>.fromOpaque(refcon).takeUnretainedValue()
                    monitor.handlePowerMessage(messageType: messageType, messageArgument: messageArgument)
                },
                &notifier
            )

            guard connectedPort != 0, let portRef else {
                MountWatchLog.app.error("IORegisterForSystemPower failed; Sleep-Guard power hook unavailable")
                isStopped = true
                return
            }

            rootPort = connectedPort
            notifyPort = portRef
            notifierObject = notifier
            IONotificationPortSetDispatchQueue(portRef, queue)
            MountWatchLog.app.info("SystemSleepGuardMonitor registered for IOKit sleep notifications")
        }
    }

    public func stop() {
        let didStop: Bool = lock.withLock {
            guard !isStopped else { return false }
            isStopped = true
            onWillSleepHandler = nil
            onWillNotSleepHandler = nil

            if notifierObject != IO_OBJECT_NULL {
                IODeregisterForSystemPower(&notifierObject)
                notifierObject = IO_OBJECT_NULL
            }
            if let notifyPort {
                IONotificationPortDestroy(notifyPort)
                self.notifyPort = nil
            }
            if rootPort != 0 {
                IOServiceClose(rootPort)
                rootPort = 0
            }
            return true
        }

        if didStop && DispatchQueue.getSpecific(key: Self.queueKey) == nil {
            queue.sync {}
        }
    }

    private func handlePowerMessage(messageType: UInt32, messageArgument: UnsafeMutableRawPointer?) {
        let port = lock.withLock { rootPort }
        let notificationID = Int(bitPattern: messageArgument)

        switch messageType {
        case Self.messageCanSystemSleep:
            if port != 0 {
                IOAllowPowerChange(port, notificationID)
            }

        case Self.messageSystemWillSleep:
            defer {
                if port != 0 {
                    IOAllowPowerChange(port, notificationID)
                }
            }
            let handler = lock.withLock { isStopped ? nil : onWillSleepHandler }
            guard let handler else { return }

            let done = DispatchSemaphore(value: 0)
            workQueue.async {
                handler()
                done.signal()
            }
            if done.wait(timeout: .now() + .seconds(8)) == .timedOut {
                MountWatchLog.app.warning("Sleep-Guard timed out after 8s; allowing macOS sleep immediately")
            }

        case Self.messageSystemWillNotSleep:
            let handler = lock.withLock { isStopped ? nil : onWillNotSleepHandler }
            guard let handler else { return }
            workQueue.async {
                handler()
            }

        default:
            break
        }
    }
}
