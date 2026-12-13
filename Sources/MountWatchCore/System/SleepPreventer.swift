import Foundation
import IOKit.pwr_mgt

public protocol SleepPreventing: Sendable {
    var isAssertionActive: Bool { get }
    func setActive(_ active: Bool, reason: String)
}

public final class SystemSleepPreventer: SleepPreventing, @unchecked Sendable {
    private let lock = NSLock()
    private var assertionID: IOPMAssertionID = 0
    private var active = false

    public init() {}

    deinit {
        setActive(false, reason: "MountWatch deinit")
    }

    public var isAssertionActive: Bool {
        lock.withLock { active }
    }

    public func setActive(_ shouldBeActive: Bool, reason: String) {
        lock.withLock {
            if shouldBeActive == active {
                return
            }

            if shouldBeActive {
                var id: IOPMAssertionID = 0
                let status = IOPMAssertionCreateWithName(
                    kIOPMAssertPreventUserIdleSystemSleep as CFString,
                    IOPMAssertionLevel(kIOPMAssertionLevelOn),
                    reason as CFString,
                    &id
                )
                if status == kIOReturnSuccess {
                    assertionID = id
                    active = true
                }
            } else {
                if assertionID != 0 {
                    IOPMAssertionRelease(assertionID)
                }
                assertionID = 0
                active = false
            }
        }
    }
}
