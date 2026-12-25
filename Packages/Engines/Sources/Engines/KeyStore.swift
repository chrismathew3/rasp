import Foundation
import PillCore
import Security

/// API keys, in this Mac's Keychain and nowhere else.
public struct KeyStore: Sendable {
    private let service: String

    public init(service: String = Home.keychain) { self.service = service }

    /// `writer` is the writer's `info.id`.
    public func key(for writer: String) throws -> String? {
        for guarded in [true, false] {
            var item = item(writer, guarded: guarded), found: CFTypeRef?
            item[kSecReturnData] = true
            switch SecItemCopyMatching(item as CFDictionary, &found) {
            case errSecSuccess: return (found as? Data).map { String(decoding: $0, as: UTF8.self) }
            case errSecItemNotFound, errSecMissingEntitlement: continue
            case let status: throw Self.plain("read", status)
            }
        }
        return nil
    }

    /// Only asks whether there is one. Reading it could make macOS ask the person for their password.
    public func hasKey(for writer: String) -> Bool {
        [true, false].contains { SecItemCopyMatching(item(writer, guarded: $0) as CFDictionary, nil) == errSecSuccess }
    }

    public func save(_ key: String, for writer: String) throws {
        try remove(for: writer)
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        // macOS only enforces "this device only" in its newer keychain, which needs the app to be signed with a
        // keychain entitlement. Without one the key goes in the login keychain, which iCloud doesn't sync either.
        for guarded in [true, false] {
            var item = item(writer, guarded: guarded)
            item[kSecValueData] = Data(key.utf8)
            item[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            switch SecItemAdd(item as CFDictionary, nil) {
            case errSecSuccess: return
            case errSecMissingEntitlement where guarded: continue
            case let status: throw Self.plain("save", status)
            }
        }
    }

    public func remove(for writer: String) throws {
        for guarded in [true, false] {
            let status = SecItemDelete(item(writer, guarded: guarded) as CFDictionary)
            guard [errSecSuccess, errSecItemNotFound, errSecMissingEntitlement].contains(status) else { throw Self.plain("remove", status) }
        }
    }

    private func item(_ writer: String, guarded: Bool) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: writer,
         kSecAttrSynchronizable: false, kSecUseDataProtectionKeychain: guarded]
    }

    private static func plain(_ action: String, _ status: OSStatus) -> Plain {
        Plain("Your Mac’s keychain wouldn’t \(action) the key (error \(status)). Unlock your Mac, then try again.")
    }
}
