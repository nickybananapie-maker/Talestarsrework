import Foundation
import Security
import TradeCheckKit

/// Keeps the Kalshi key in this device's Keychain. It isn't backed up or synced.
enum KeyStore {
    struct Credentials: Codable {
        let keyID: String
        let pem: String
        let environment: KalshiEnvironment
    }

    struct SaveError: LocalizedError {
        let status: OSStatus
        var errorDescription: String? { "The iPhone Keychain wouldn't save the key (error \(status))." }
    }

    private static let item: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword,
        kSecAttrService: "TradeCheck",
        kSecAttrAccount: "kalshi",
    ]

    static func load() -> Credentials? {
        var query = item
        query[kSecReturnData] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data
        else { return nil }
        return try? JSONDecoder().decode(Credentials.self, from: data)
    }

    static func save(_ credentials: Credentials) throws {
        delete()
        var query = item
        query[kSecValueData] = try JSONEncoder().encode(credentials)
        query[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else { throw SaveError(status: status) }
    }

    static func delete() { SecItemDelete(item as CFDictionary) }
}
