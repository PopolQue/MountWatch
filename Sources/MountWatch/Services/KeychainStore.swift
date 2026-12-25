import Foundation
import MountWatchCore
import Security

/// Holds the alert address. Anyone who has a webhook address can post to it, so it is treated as a password.
enum KeychainStore {
    private static var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "io.github.popolque.MountWatch",
            kSecAttrAccount as String: "remote-alert-address",
        ]
    }

    static func readAlertAddress() -> String? {
        var request = query
        request[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Pass an empty string to delete the entry.
    static func saveAlertAddress(_ address: String) -> Bool {
        SecItemDelete(query as CFDictionary)
        guard !address.isEmpty else { return true }
        var item = query
        item[kSecValueData as String] = Data(address.utf8)
        let status = SecItemAdd(item as CFDictionary, nil)
        if status != errSecSuccess {
            MountWatchLog.app.error("Saving the alert address failed: \(status)")
        }
        return status == errSecSuccess
    }
}
