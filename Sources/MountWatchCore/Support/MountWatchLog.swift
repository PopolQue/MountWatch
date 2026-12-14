import Foundation
import os

public enum MountWatchLog {
    private static let subsystem = "io.github.popolque.MountWatch"

    public static let app = Logger(subsystem: subsystem, category: "app")
    public static let coordinator = Logger(subsystem: subsystem, category: "coordinator")
    public static let notifications = Logger(subsystem: subsystem, category: "notifications")
    public static let persistence = Logger(subsystem: subsystem, category: "persistence")
    public static let actions = Logger(subsystem: subsystem, category: "actions")
    public static let hub = Logger(subsystem: subsystem, category: "hub")
}
