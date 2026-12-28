import Foundation
import Security

/// The device the iPhone app chose, passed to the broadcast extension through their shared keychain group.
/// An app group would also work, but it has to be registered with Apple for each developer team.
struct BroadcastTarget: Codable {
    var ip: String
    var name: String

    private static let query: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword, kSecAttrService: "quickshare.target", kSecAttrAccount: "target",
    ]

    func save() {
        SecItemDelete(Self.query as CFDictionary)
        var item = Self.query
        item[kSecValueData] = try? JSONEncoder().encode(self)
        item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }

    static func load() -> BroadcastTarget? {
        var search = query
        search[kSecReturnData] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(search as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(BroadcastTarget.self, from: data)
    }
}
