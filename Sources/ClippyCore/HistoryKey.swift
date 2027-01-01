import CryptoKit
import Foundation
import Security

/// The key that encrypts the history.
///
/// On Macs with a Secure Enclave it comes from a private key that only that Mac's chip can use,
/// so a copy of the history folder is useless anywhere else. Other Macs keep it in the keychain.
/// The keychain isn't the first choice because Clippy has no Apple developer signature: macOS
/// would ask for the login password after every update.
public enum HistoryKey {
    enum Failure: LocalizedError {
        case missing

        var errorDescription: String? { "The key file is missing." }
    }

    /// What `key.plist` holds. Neither form is secret: one only works in this Mac's Secure
    /// Enclave, the other is the name of a keychain item.
    private enum Saved: Codable {
        case enclave(privateKey: Data, publicKey: Data)
        case keychain(account: String)
    }

    private static let service = "io.github.stefanmihalache.clippy"

    private static func file(in directory: URL) -> URL {
        directory.appendingPathComponent("key.plist")
    }

    /// Reads the key, or makes one if there is no encrypted history yet.
    public static func load(in directory: URL) throws -> SymmetricKey {
        let file = file(in: directory)
        if FileManager.default.fileExists(atPath: file.path) {
            return try open(PropertyListDecoder().decode(Saved.self, from: Data(contentsOf: file)))
        }
        guard !FileManager.default.fileExists(atPath: HistoryStore.indexURL(in: directory).path) else {
            throw Failure.missing
        }
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
        // Virtual machines can claim to have a Secure Enclave and then fail to use it.
        if SecureEnclave.isAvailable, let saved = try? makeEnclaveKey(), let key = try? open(saved) {
            try PropertyListEncoder().encode(saved).write(to: file, options: .atomic)
            return key
        }
        let saved = try makeKeychainKey()
        let key = try open(saved)
        try PropertyListEncoder().encode(saved).write(to: file, options: .atomic)
        return key
    }

    /// Moves a history that can't be opened out of the way, without deleting it.
    public static func setAside(in directory: URL) throws {
        let destination = directory.appendingPathComponent("unreadable-\(Int(Date().timeIntervalSince1970))")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let urls = [file(in: directory), HistoryStore.indexURL(in: directory), HistoryStore.payloadsURL(in: directory)]
        for url in urls where FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.moveItem(at: url, to: destination.appendingPathComponent(url.lastPathComponent))
        }
    }

    private static func open(_ saved: Saved) throws -> SymmetricKey {
        switch saved {
        case let .enclave(privateKey, publicKey):
            let secret = try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: privateKey)
                .sharedSecretFromKeyAgreement(with: P256.KeyAgreement.PublicKey(rawRepresentation: publicKey))
            return secret.hkdfDerivedSymmetricKey(
                using: SHA256.self, salt: Data(), sharedInfo: Data("Clippy history".utf8), outputByteCount: 32
            )
        case let .keychain(account):
            var result: CFTypeRef?
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account,
                kSecReturnData as String: true,
            ]
            try check(SecItemCopyMatching(query as CFDictionary, &result))
            guard let data = result as? Data else { throw Failure.missing }
            return SymmetricKey(data: data)
        }
    }

    private static func makeEnclaveKey() throws -> Saved {
        // Also usable while the screen is locked, in case Clippy restarts then.
        guard let access = SecAccessControlCreateWithFlags(
            nil, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly, .privateKeyUsage, nil
        ) else { throw Failure.missing }
        // Only the public half of the second key is kept. The secret can then only be worked
        // out with the first one, which never leaves the chip.
        return .enclave(
            privateKey: try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: access).dataRepresentation,
            publicKey: P256.KeyAgreement.PrivateKey().publicKey.rawRepresentation
        )
    }

    private static func makeKeychainKey() throws -> Saved {
        let account = UUID().uuidString
        let item: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrLabel as String: "Clippy history",
            kSecValueData as String: SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) },
        ]
        try check(SecItemAdd(item as CFDictionary, nil))
        return .keychain(account: account)
    }

    private static func check(_ status: OSStatus) throws {
        if status != errSecSuccess { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }
}
