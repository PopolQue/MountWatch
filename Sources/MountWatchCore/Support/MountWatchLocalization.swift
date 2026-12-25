import Foundation

public enum L10n: Sendable {
    public static func tr(_ key: String, default defaultValue: String, bundle: Bundle = .main) -> String {
        let value = bundle.localizedString(forKey: key, value: defaultValue, table: "Localizable")
        return value == key ? defaultValue : value
    }

    public static func tr(
        _ key: String,
        default defaultValue: String,
        bundle: Bundle = .main,
        _ arguments: CVarArg...
    ) -> String {
        let format = tr(key, default: defaultValue, bundle: bundle)
        return String(format: format, locale: Locale.current, arguments: arguments)
    }
}
