import Foundation

public enum MountWatchURLCommand: Sendable, Equatable {
    case open
    case settings(pane: String?)
    case refresh
    case ejectAll
    case eject(disk: String)
    case smart(disk: String?)
    case report

    public static func parse(_ url: URL) -> MountWatchURLCommand? {
        guard let scheme = url.scheme?.lowercased(), scheme == "mountwatch" else {
            return nil
        }

        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let host = url.host?.lowercased() ?? ""
        let pathComponent = url.path
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            .lowercased()
        let route = host.isEmpty ? pathComponent : host
        let queryItems = components?.queryItems ?? []

        func queryValue(_ name: String) -> String? {
            queryItems.first(where: { $0.name.lowercased() == name })?.value?
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        switch route {
        case "", "open", "status":
            return .open
        case "settings", "preferences":
            let pane = queryValue("pane") ?? (host == "settings" && !pathComponent.isEmpty ? pathComponent : nil)
            return .settings(pane: pane?.isEmpty == true ? nil : pane)
        case "refresh":
            return .refresh
        case "eject-all", "ejectall":
            return .ejectAll
        case "eject":
            guard let disk = queryValue("disk") ?? (!pathComponent.isEmpty && host == "eject" ? pathComponent : nil),
                  !disk.isEmpty else {
                return nil
            }
            return .eject(disk: disk)
        case "smart":
            let disk = queryValue("disk") ?? (!pathComponent.isEmpty && host == "smart" ? pathComponent : nil)
            return .smart(disk: disk?.isEmpty == true ? nil : disk)
        case "report":
            return .report
        default:
            return nil
        }
    }
}
