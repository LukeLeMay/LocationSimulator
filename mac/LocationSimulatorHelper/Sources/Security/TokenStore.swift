import Foundation
import Security

/// Stores the pairing token in the login keychain.
///
/// The token is what stops any other machine on the network from driving your phone after
/// finding the service via Bonjour. It is generated once, never written to disk in the clear,
/// and never committed — which is why nothing in this repository contains one.
struct TokenStore {

    private let service = "com.locsim.helper.pairing-token"
    private let account = "default"

    enum TokenError: Error, LocalizedError {
        case keychain(OSStatus)
        case generationFailed

        var errorDescription: String? {
            switch self {
            case .keychain(let status):
                let message = SecCopyErrorMessageString(status, nil) as String? ?? "status \(status)"
                return "Keychain error: \(message)"
            case .generationFailed:
                return "Could not generate a secure random token."
            }
        }
    }

    /// Returns the existing token, creating one on first run.
    func loadOrCreate() throws -> String {
        if let existing = try load() { return existing }
        let token = try Self.generateToken()
        try save(token)
        return token
    }

    func load() throws -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        switch status {
        case errSecSuccess:
            guard let data = item as? Data, let token = String(data: data, encoding: .utf8) else {
                return nil
            }
            return token
        case errSecItemNotFound:
            return nil
        default:
            throw TokenError.keychain(status)
        }
    }

    /// Replaces any existing token. Used by "Re-pair", which deliberately invalidates every
    /// device previously paired with this helper.
    func save(_ token: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)

        var attributes = query
        attributes[kSecValueData as String] = Data(token.utf8)
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock

        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status == errSecSuccess else { throw TokenError.keychain(status) }
    }

    func regenerate() throws -> String {
        let token = try Self.generateToken()
        try save(token)
        return token
    }

    /// 32 bytes from the system CSPRNG, base32-style encoded so it can be typed or shown as a
    /// QR code without ambiguous characters.
    static func generateToken() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw TokenError.generationFailed
        }
        let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")  // no I, O, 0, 1
        return String(bytes.map { alphabet[Int($0) % alphabet.count] })
    }

    /// Compares in constant time so a network peer cannot learn the token by timing guesses.
    static func matches(_ candidate: String, expected: String) -> Bool {
        let a = Array(candidate.utf8)
        let b = Array(expected.utf8)
        guard a.count == b.count else { return false }
        var difference: UInt8 = 0
        for index in a.indices {
            difference |= a[index] ^ b[index]
        }
        return difference == 0
    }
}
