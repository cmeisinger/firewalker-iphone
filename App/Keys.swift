import Foundation
import Security

/// The keys that a Pi gives in exchange for its passcode. Each is only ever sent to the address it came from.
enum Keys {
    private static let cookie = "firewalker"

    private static func query(_ address: PiAddress) -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "Firewalker",
            kSecAttrAccount: address.url.absoluteString,
        ]
    }

    static func key(for address: PiAddress) -> String? {
        var wanted = query(address)
        wanted[kSecReturnData] = true
        var found: CFTypeRef?
        guard SecItemCopyMatching(wanted as CFDictionary, &found) == errSecSuccess else { return nil }
        return (found as? Data).flatMap { String(data: $0, encoding: .utf8) }
    }

    static func keep(_ key: String, for address: PiAddress) {
        SecItemDelete(query(address) as CFDictionary)
        var new = query(address)
        new[kSecValueData] = Data(key.utf8)
        new[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(new as CFDictionary, nil)
    }

    /// The key in a `Set-Cookie` header, if there is one.
    static func key(in header: String?) -> String? {
        guard let pair = header?.split(separator: ";").first?.split(separator: "=", maxSplits: 1),
              pair.count == 2, pair[0].trimmingCharacters(in: .whitespaces) == cookie
        else { return nil }
        return String(pair[1])
    }

    /// Show the Pi its key, if it gave one.
    static func add(to request: inout URLRequest, for address: PiAddress) {
        request.httpShouldHandleCookies = false
        if let key = key(for: address) {
            request.setValue("\(cookie)=\(key)", forHTTPHeaderField: "Cookie")
        }
    }
}
