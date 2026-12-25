import Foundation

public struct RemoteAlert: Sendable, Equatable {
    public let title: String
    public let body: String
    public let isCritical: Bool
    public let host: String
    public let date: Date

    public init(title: String, body: String, isCritical: Bool, host: String, date: Date = Date()) {
        self.title = title
        self.body = body
        self.isCritical = isCritical
        self.host = host
        self.date = date
    }
}

public enum RemoteAlertService: String, Codable, Sendable, CaseIterable, Identifiable {
    case json
    case ntfy
    case slack
    case discord

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .json: return L10n.text("Webhook (JSON)")
        case .ntfy: return "ntfy"
        case .slack: return "Slack"
        case .discord: return "Discord"
        }
    }
}

public enum RemoteAlertError: Error, Equatable, LocalizedError {
    case invalidURL
    case rejected(status: Int)
    case unreachable(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL: return L10n.text("Enter an https:// address. Plain http:// works only on your local network.")
        case .rejected(let status): return L10n.text("The server answered with error \(status).")
        case .unreachable(let reason): return reason
        }
    }
}

public enum RemoteAlertRequest {
    public static func validatedURL(_ text: String) -> URL? {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              let host = url.host?.lowercased(), !host.isEmpty else { return nil }
        switch url.scheme?.lowercased() {
        case "https": return url
        case "http": return isLocal(host) ? url : nil
        default: return nil
        }
    }

    public static func make(_ alert: RemoteAlert, service: RemoteAlertService, address: String) throws -> URLRequest {
        guard var url = validatedURL(address) else { throw RemoteAlertError.invalidURL }
        let payload: [String: Any]
        let text = "\(alert.title)\n\(alert.body)\n(\(alert.host))"
        switch service {
        case .json:
            payload = [
                "title": alert.title,
                "message": alert.body,
                "severity": alert.isCritical ? "critical" : "warning",
                "host": alert.host,
                "timestamp": ISO8601DateFormatter().string(from: alert.date),
            ]
        case .ntfy:
            // JSON publishing goes to the server root and names the topic in the body.
            let topic = url.lastPathComponent
            guard !topic.isEmpty, topic != "/" else { throw RemoteAlertError.invalidURL }
            url.deleteLastPathComponent()
            payload = [
                "topic": topic,
                "title": alert.title,
                "message": "\(alert.body)\n(\(alert.host))",
                "priority": alert.isCritical ? 5 : 3,
                "tags": [alert.isCritical ? "rotating_light" : "warning"],
            ]
        case .slack:
            payload = ["text": text]
        case .discord:
            payload = ["content": String(text.prefix(2_000)), "allowed_mentions": ["parse": [String]()]]
        }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("MountWatch", forHTTPHeaderField: "User-Agent")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        return request
    }

    private static func isLocal(_ host: String) -> Bool {
        if host == "localhost" || host.hasSuffix(".local") || host == "::1" { return true }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false).map { UInt8($0) }
        guard parts.count == 4, let first = parts[0], let second = parts[1], parts[2] != nil, parts[3] != nil else { return false }
        return first == 10 || first == 127
            || (first == 192 && second == 168)
            || (first == 172 && (16...31).contains(second))
    }
}

public struct RemoteAlertSender: Sendable {
    public typealias Transport = @Sendable (URLRequest) async throws -> Int

    private let transport: Transport
    private let retryDelays: [Duration]

    public init(retryDelays: [Duration] = [.seconds(5), .seconds(30)], transport: Transport? = nil) {
        self.retryDelays = retryDelays
        self.transport = transport ?? { request in
            let session = URLSession(configuration: .ephemeral)
            defer { session.finishTasksAndInvalidate() }
            let (_, response) = try await session.data(for: request)
            return (response as? HTTPURLResponse)?.statusCode ?? 0
        }
    }

    /// Retries network failures and overloaded servers; a rejected request fails at once.
    public func send(_ alert: RemoteAlert, service: RemoteAlertService, address: String) async throws {
        let request = try RemoteAlertRequest.make(alert, service: service, address: address)
        var delays = retryDelays[...]
        while true {
            let failure: RemoteAlertError
            switch await attempt(request) {
            case .success(let status) where (200..<300).contains(status):
                return
            case .success(let status):
                failure = .rejected(status: status)
                guard status == 429 || status >= 500 else { throw failure }
            case .failure(let error):
                failure = error
            }
            guard let delay = delays.popFirst() else { throw failure }
            try await Task.sleep(for: delay)
        }
    }

    private func attempt(_ request: URLRequest) async -> Result<Int, RemoteAlertError> {
        do {
            return .success(try await transport(request))
        } catch {
            return .failure(.unreachable(error.localizedDescription))
        }
    }
}
