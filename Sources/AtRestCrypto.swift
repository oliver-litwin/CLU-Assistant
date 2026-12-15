import Foundation
import CryptoKit
import Security

// =============================================================================
//  AtRestCrypto.swift
//  ---------------------------------------------------------------------------
//  Optional encryption of chat history on disk (Settings > Privacy).
//
//  • AES-256-GCM (CryptoKit). The file starts with "CLUENC1\n" so encrypted
//    and plain files can be told apart and either can be read.
//  • The key is a random 256-bit key in the login Keychain, this device only.
//  • A Keychain read that is refused is never treated as "no key yet":
//    creating a new key then would lock the person out of their chats.
// =============================================================================

enum AtRestCrypto {

    static let enabledKey = "clu.encryptChats"
    static let magic = Data("CLUENC1\n".utf8)

    static let service = "com.clu.assistant"
    static let account = "chat-encryption-key"

    struct KeyError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static var isEnabled: Bool {
        UserDefaults.standard.bool(forKey: enabledKey)
    }

    // MARK: Sealing

    static func isEncrypted(_ data: Data) -> Bool {
        data.starts(with: magic)
    }

    static func seal(_ plaintext: Data, key: SymmetricKey) throws -> Data {
        guard let combined = try AES.GCM.seal(plaintext, using: key).combined else {
            throw KeyError(message: "Encryption failed.")
        }
        return magic + combined
    }

    static func open(_ data: Data, key: SymmetricKey) throws -> Data {
        guard isEncrypted(data) else { throw KeyError(message: "Not an encrypted C.L.U. file.") }
        let box = try AES.GCM.SealedBox(combined: data.dropFirst(magic.count))
        return try AES.GCM.open(box, using: key)
    }

    // MARK: Key in Keychain

    /// The stored key, nil if there isn't one. Throws if the Keychain refused.
    static func existingKey() throws -> SymmetricKey? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        switch status {
        case errSecSuccess:
            guard let data = item as? Data, data.count == 32 else {
                throw KeyError(message: "C.L.U.\u{2019}s encryption key in Keychain is damaged.")
            }
            return SymmetricKey(data: data)
        case errSecItemNotFound:
            return nil
        default:
            throw KeyError(message: "Keychain didn\u{2019}t let C.L.U. open its encryption key (error \(status)). Chats aren\u{2019}t being saved until it does.")
        }
    }

    static func loadOrCreateKey() throws -> SymmetricKey {
        if let key = try existingKey() { return key }
        let key = SymmetricKey(size: .bits256)
        let data = key.withUnsafeBytes { Data($0) }
        let attributes: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrLabel as String: "C.L.U. chat encryption key",
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw KeyError(message: "C.L.U. couldn\u{2019}t store an encryption key in Keychain (error \(status)).")
        }
        return key
    }
}
