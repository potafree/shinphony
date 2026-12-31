import Foundation
import Security
import XCTest
@testable import ShinStore

/// A throwaway file keychain under TMPDIR, so host tests never touch the login keychain.
@available(macOS, deprecated: 10.10, message: "SecKeychain file keychains are the only host-side keychain without entitlements")
final class TestKeychain {
    let directory: URL
    let keychain: SecKeychain

    init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("shinstore-keychain-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let password = "shinstore-test"
        var created: SecKeychain?
        let status = SecKeychainCreate(
            directory.appendingPathComponent("test.keychain").path,
            UInt32(password.utf8.count),
            password,
            false,
            nil,
            &created
        )
        guard status == errSecSuccess, let created else { throw KeychainError.status(status) }
        keychain = created
    }

    func backend() -> SecurityKeychainBackend {
        var opened: SecKeychain?
        SecKeychainOpen(directory.appendingPathComponent("test.keychain").path, &opened)
        guard let opened else { fatalError("the test keychain was created in init") }
        return SecurityKeychainBackend(searchKeychain: opened)
    }

    func addRaw(_ data: Data, service: String, account: String) -> OSStatus {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data,
            kSecUseKeychain as String: keychain,
        ]
        return SecItemAdd(query as CFDictionary, nil)
    }

    func dispose() {
        SecKeychainDelete(keychain)
        try? FileManager.default.removeItem(at: directory)
    }
}
