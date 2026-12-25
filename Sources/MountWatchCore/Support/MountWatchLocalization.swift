import Foundation

/// English text that doubles as its own lookup key. Every interpolated value becomes `%@` in the key,
/// so `"Eject \(name)"` is looked up as `Eject %@`.
public struct LocalizedText: ExpressibleByStringInterpolation, Sendable {
    public struct StringInterpolation: StringInterpolationProtocol, Sendable {
        var key = ""
        var values: [String] = []

        public init(literalCapacity: Int, interpolationCount: Int) {}

        public mutating func appendLiteral(_ literal: String) {
            key += literal
        }

        public mutating func appendInterpolation(_ value: some CustomStringConvertible) {
            key += "%@"
            values.append(value.description)
        }
    }

    let key: String
    let values: [String]

    public init(stringLiteral value: String) {
        key = value
        values = []
    }

    public init(stringInterpolation: StringInterpolation) {
        key = stringInterpolation.key
        values = stringInterpolation.values
    }

    /// Fills `%@` in order, or `%1$@`, `%2$@` where a translation changes the order.
    func rendered(with format: String) -> String {
        var next = 0
        return format.replacing(/%(?:(\d)\$)?@/) { match in
            let index: Int
            if let position = match.1.flatMap({ Int($0) }) {
                index = position - 1
            } else {
                index = next
                next += 1
            }
            return values.indices.contains(index) ? values[index] : ""
        }
    }
}

public enum L10n: Sendable {
    /// Where translations come from. `nil` means English, which reports for bug reports use.
    @TaskLocal public static var bundle: Bundle? = .main

    private static let englishOnly = LockedFlag()

    private static var activeBundle: Bundle? {
        englishOnly.isSet ? nil : bundle
    }

    /// The command-line tool stays English, because scripts read its output. It shares the app's bundle, so it has to say so.
    public static func useEnglishOnly() {
        englishOnly.set()
    }

    public static func inEnglish<T>(_ body: () throws -> T) rethrows -> T {
        try $bundle.withValue(nil, operation: body)
    }

    /// Translates English text written at the call site.
    public static func text(_ text: LocalizedText) -> String {
        text.rendered(with: activeBundle?.localizedString(forKey: text.key, value: text.key, table: "Localizable") ?? text.key)
    }

    public static func tr(_ key: String, default defaultValue: String) -> String {
        let value = activeBundle?.localizedString(forKey: key, value: defaultValue, table: "Localizable") ?? defaultValue
        return value == key ? defaultValue : value
    }

    public static func tr(_ key: String, default defaultValue: String, _ arguments: CVarArg...) -> String {
        String(format: tr(key, default: defaultValue), locale: Locale.current, arguments: arguments)
    }

    /// The language of the texts, which can differ from the Mac's language.
    public static var languageCode: String {
        tr("app.language", default: "en")
    }

    /// Keeps the user's region, but writes month names in the language of the texts.
    public static var locale: Locale {
        let current = Locale.current
        guard current.language.languageCode?.identifier != languageCode else { return current }
        return Locale(identifier: current.region.map { "\(languageCode)_\($0.identifier)" } ?? languageCode)
    }

    public static var groupingSeparator: String {
        languageCode == "de" ? "." : ","
    }

    public static func decimal(_ value: Double, digits: Int = 1) -> String {
        let text = String(format: "%.\(digits)f", value)
        return languageCode == "de" ? text.replacingOccurrences(of: ".", with: ",") : text
    }
}

private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    var isSet: Bool { lock.withLock { value } }
    func set() { lock.withLock { value = true } }
}
