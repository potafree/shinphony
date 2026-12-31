import AppWiring
import Foundation
import ShinModels
import ShinStore
import XCTest

final class ComputerBookTests: XCTestCase {
    private func book() async -> (ComputerBook, DefaultsStore, KeychainStore) {
        let defaults = DefaultsStore(backend: InMemoryDefaultsBackend())
        let keychain = KeychainStore(backend: InMemoryKeychainBackend())
        let receipt = await defaults.migrationRead().receipt
        return (ComputerBook(defaults: defaults, keychain: keychain, receipt: receipt), defaults, keychain)
    }

    private let server = ServerProfile(id: "s1", name: "Studio", host: "studio.example", port: 22, username: "me")

    func testSavingANewComputerAddsItWithItsPassword() async throws {
        let (book, _, keychain) = await book()
        try await book.save(server, password: "pw", jumpPasswords: [:])
        let servers = await book.servers()
        XCTAssertEqual(servers.map(\.id), ["s1"])
        let saved = try await keychain.password(forServer: "s1").value
        XCTAssertEqual(saved, "pw")
    }

    func testSavingAnExistingComputerReplacesItInPlace() async throws {
        let (book, _, _) = await book()
        let other = ServerProfile(id: "s2", name: "Lab", host: "lab.example", port: 22, username: "me")
        try await book.save(server, password: nil, jumpPasswords: [:])
        try await book.save(other, password: nil, jumpPasswords: [:])
        var renamed = server
        renamed.name = "Studio 2"
        try await book.save(renamed, password: nil, jumpPasswords: [:])
        let servers = await book.servers()
        XCTAssertEqual(servers.map(\.name), ["Studio 2", "Lab"])
    }

    func testSaveServerDeletesProfileSecretWhenFieldIsEmpty() async throws {
        let (book, _, keychain) = await book()
        try await book.save(server, password: "pw", jumpPasswords: [:])
        try await book.save(server, password: "", jumpPasswords: [:])
        let saved = try await keychain.password(forServer: "s1")
        XCTAssertNil(saved.value)
    }

    func testANilPasswordKeepsTheSavedOne() async throws {
        let (book, _, keychain) = await book()
        try await book.save(server, password: "pw", jumpPasswords: [:])
        try await book.save(server, password: nil, jumpPasswords: [:])
        let saved = try await keychain.password(forServer: "s1").value
        XCTAssertEqual(saved, "pw")
    }

    func testJumpPasswordsAreSavedUnderTheJumpsCredentialOwner() async throws {
        let (book, _, keychain) = await book()
        let jump = SshJumpHost(id: "j1", name: "Bastion", host: "bastion.example", port: 22, username: "me", linkedServerId: "s9")
        var profile = server
        profile.jumpChain = [jump]
        try await book.save(profile, password: nil, jumpPasswords: ["j1": "jump-pw"])
        let saved = try await keychain.password(forServer: "s9").value
        XCTAssertEqual(saved, "jump-pw")
    }

    func testSavePrivateKeyValidatesAndNormalizesImportedKeys() async throws {
        let (book, _, keychain) = await book()
        let key = try await book.importKey(
            name: "lab", text: "  -----BEGIN OPENSSH PRIVATE KEY-----\nAAAA\n-----END OPENSSH PRIVATE KEY-----\n\n", encrypted: true)
        let keys = await book.keys()
        XCTAssertEqual(keys.map(\.id), [key.id])
        XCTAssertEqual(keys.first?.passphrase, true)
        let pem = try await keychain.privateKey(key.id).value
        XCTAssertEqual(pem, "-----BEGIN OPENSSH PRIVATE KEY-----\nAAAA\n-----END OPENSSH PRIVATE KEY-----\n")
    }

    func testDeletePrivateKeyClearsTargetAndJumpHostReferences() async throws {
        let (book, _, keychain) = await book()
        let key = try await book.importKey(name: "lab", text: "-----BEGIN OPENSSH PRIVATE KEY-----\nAAAA\n-----END OPENSSH PRIVATE KEY-----", encrypted: false)
        var profile = server
        profile.identityKeyId = key.id
        var jump = SshJumpHost(id: "j1", name: "Bastion", host: "bastion.example", port: 22, username: "me")
        jump.identityKeyId = key.id
        profile.jumpChain = [jump]
        try await book.save(profile, password: nil, jumpPasswords: [:])
        try await book.deleteKey(key.id)
        let servers = await book.servers()
        XCTAssertNil(servers.first?.identityKeyId)
        XCTAssertNil(servers.first?.jumpChain.first?.identityKeyId)
        let pem = try await keychain.privateKey(key.id)
        XCTAssertNil(pem.value)
        let keys = await book.keys()
        XCTAssertEqual(keys.count, 0)
    }

    func testDeletingAComputerRemovesItAndItsPassword() async throws {
        let (book, _, keychain) = await book()
        try await book.save(server, password: "pw", jumpPasswords: [:])
        try await book.delete("s1")
        let servers = await book.servers()
        XCTAssertEqual(servers.count, 0)
        let saved = try await keychain.password(forServer: "s1")
        XCTAssertNil(saved.value)
    }

    func testSaveServerPreservesSSHKeyPassphrasesAsProfileSecrets() async throws {
        let (book, _, keychain) = await book()
        var keyed = server
        keyed.authMethod = .sshKey
        keyed.identityKeyId = "k1"
        try await book.save(keyed, password: "phrase", jumpPasswords: [:])
        keyed.name = "Studio key"
        try await book.save(keyed, password: nil, jumpPasswords: [:])
        let saved = try await keychain.password(forServer: "s1").value
        XCTAssertEqual(saved, "phrase")
    }

    func testServerRowMenuDuplicatesProfilesWithSavedPasswords() async throws {
        let (book, _, keychain) = await book()
        try await book.save(server, password: "pw", jumpPasswords: [:])
        let copy = try await book.duplicate("s1")
        let servers = await book.servers()
        XCTAssertEqual(servers.count, 2)
        XCTAssertNotEqual(copy?.id, "s1")
        XCTAssertEqual(copy?.name, "Studio copy")
        XCTAssertEqual(copy?.host, "studio.example")
        let saved = try await keychain.password(forServer: copy?.id ?? "").value
        XCTAssertEqual(saved, "pw")
    }

    /// NR-98d: a keychain that refuses every write (an unsigned simulator app, a locked device).
    private actor RefusingKeychainBackend: KeychainBackend {
        func data(for id: KeychainItemID) async throws -> Data? { nil }
        func add(_ data: Data, for id: KeychainItemID, accessibility: KeychainAccessibility) async throws {
            throw KeychainError.status(-34018)
        }
        func update(_ data: Data, for id: KeychainItemID) async throws { throw KeychainError.status(-34018) }
        func delete(_ id: KeychainItemID, _ deletion: KeychainDeletion) async throws {}
    }

    func testAFailedPasswordWriteSavesNothingAndSaysWhy() async throws {
        let defaults = DefaultsStore(backend: InMemoryDefaultsBackend())
        let keychain = KeychainStore(backend: RefusingKeychainBackend())
        let receipt = await defaults.migrationRead().receipt
        let book = ComputerBook(defaults: defaults, keychain: keychain, receipt: receipt)
        let failure = await book.editorSave(server, password: "pw", jumpPasswords: [:])
        XCTAssertEqual(failure, ComputerBook.passwordNotStored)
        let servers = await book.servers()
        XCTAssertEqual(servers.count, 0, "a computer without its password is not saved")
    }

    func testASuccessfulEditorSaveReportsNoFailure() async throws {
        let (book, _, keychain) = await book()
        let failure = await book.editorSave(server, password: "pw", jumpPasswords: [:])
        XCTAssertNil(failure)
        let saved = try await keychain.password(forServer: "s1").value
        XCTAssertEqual(saved, "pw")
    }
}
