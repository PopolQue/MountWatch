import AppKit
import Foundation

/// The app's language. Uses the same per-app preference as System Settings → Language & Region → Applications,
/// so both always agree. macOS reads it when the app starts.
enum AppLanguage: String, CaseIterable, Identifiable {
    case system
    case english = "en"
    case german = "de"

    private static let key = "AppleLanguages"

    var id: String { rawValue }

    static var selected: AppLanguage {
        get {
            // UserDefaults.standard would also return the Mac's own languages.
            guard let domain = Bundle.main.bundleIdentifier,
                  let languages = UserDefaults.standard.persistentDomain(forName: domain)?[key] as? [String],
                  let first = languages.first else { return .system }
            return allCases.first { $0 != .system && first.hasPrefix($0.rawValue) } ?? .system
        }
        set {
            if newValue == .system {
                UserDefaults.standard.removeObject(forKey: key)
            } else {
                UserDefaults.standard.set([newValue.rawValue], forKey: key)
            }
        }
    }

    /// Opens the app again as soon as this copy has quit.
    @MainActor
    static func restartApp() {
        // Without -n, `open` sometimes does nothing because macOS still lists the old copy as running.
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [
            "-c", "while /bin/kill -0 \"$1\" 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open -n \"$2\"",
            "sh", String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundlePath,
        ]
        guard (try? process.run()) != nil else { return }
        NSApp.terminate(nil)
    }
}
