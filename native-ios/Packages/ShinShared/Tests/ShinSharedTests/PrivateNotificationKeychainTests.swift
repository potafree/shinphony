import CryptoKit
import Foundation
import Security
import XCTest
@testable import ShinSharedShared

final class PrivateNotificationKeychainTests: XCTestCase {
    final class FakeKeychain {
        var reads: [String: PrivateNotificationShared.KeychainRead] = [:]
        var addStatus: OSStatus = errSecSuccess
        var updateStatus: OSStatus = errSecItemNotFound
        var deleteStatus: OSStatus = errSecSuccess
        var calls: [String] = []
        var addedAccounts: [String] = []
        var updatedData: [Data] = []

        var access: PrivateNotificationShared.KeychainAccess {
            PrivateNotificationShared.KeychainAccess(
                read: { [unowned self] query in
                    let account = query[kSecAttrAccount as String] as? String ?? ""
                    calls.append("read \(account)")
                    return reads[account] ?? .absent
                },
                add: { [unowned self] query in
                    let account = query[kSecAttrAccount as String] as? String ?? ""
                    calls.append("add \(account)")
                    addedAccounts.append(account)
                    if let data = query[kSecValueData as String] as? Data { updatedData.append(data) }
                    return addStatus
                },
                update: { [unowned self] query, attributes in
                    let account = query[kSecAttrAccount as String] as? String ?? ""
                    calls.append("update \(account)")
                    if let data = attributes[kSecValueData as String] as? Data { updatedData.append(data) }
                    return updateStatus
                },
                delete: { [unowned self] query in
                    let account = query[kSecAttrAccount as String] as? String ?? ""
                    calls.append("delete \(account)")
                    return deleteStatus
                })
        }
    }

    private var fake = FakeKeychain()

    override func setUp() {
        super.setUp()
        fake = FakeKeychain()
        PrivateNotificationShared.keychain = fake.access
    }

    override func tearDown() {
        PrivateNotificationShared.keychain = .system
        super.tearDown()
    }

    func testResolvedKeychainAccessGroupAcceptsDefaultAndCustomForksAndRejectsMalformed() {
        for valid in [
            "TEAM123456.net.potafree.shinphony.shared",
            "DKSW9646HG.spike.net.potafree.shinphony.shared",
            "TEAM123456.com.example.shinphony.shared",
            "ABCD123456.org.myfork.term.shared",
        ] {
            XCTAssertEqual(
                PrivateNotificationShared.resolvedKeychainAccessGroup(info: ["ShinphonyKeychainAccessGroup": valid]),
                valid,
                valid)
        }

        for invalid in [
            "",
            "$(AppIdentifierPrefix)net.potafree.shinphony.shared",
            "$(DEVELOPMENT_TEAM).$(SHIN_SHARED_KEYCHAIN_GROUP)",
            "TEAM123456.com.example.shinphony",
            "SHORT.com.example.shinphony.shared",
            "TEAM123456.single.shared",
            ".net.potafree.shinphony.shared",
            "TEAM123456.com..shinphony.shared",
        ] {
            XCTAssertNil(
                PrivateNotificationShared.resolvedKeychainAccessGroup(info: ["ShinphonyKeychainAccessGroup": invalid]),
                invalid)
        }
        XCTAssertNil(PrivateNotificationShared.resolvedKeychainAccessGroup(info: [:]))
    }

    // MARK: preview

    func testAnUnsetPreviewIsFullAndAReadErrorIsNone() {
        XCTAssertEqual(PrivateNotificationShared.preview(), "full")

        fake.reads[PrivateNotificationShared.previewAccount] = .failed(errSecInteractionNotAllowed)
        XCTAssertEqual(PrivateNotificationShared.preview(), "none", "a keychain that cannot be read is the strictest level")

        fake.reads[PrivateNotificationShared.previewAccount] = .data(Data(#"{"level":"title"}"#.utf8))
        XCTAssertEqual(PrivateNotificationShared.preview(), "title")

        fake.reads[PrivateNotificationShared.previewAccount] = .data(Data("not json".utf8))
        XCTAssertEqual(PrivateNotificationShared.preview(), "none", "a corrupt preview record is not full")
    }

    // MARK: write

    func testWritingUpdatesAnExistingItemInsteadOfReplacingIt() {
        fake.updateStatus = errSecSuccess
        XCTAssertTrue(PrivateNotificationShared.setPreview("none"))
        XCTAssertEqual(fake.calls, ["update \(PrivateNotificationShared.previewAccount)"])
        XCTAssertTrue(fake.addedAccounts.isEmpty)
        XCTAssertEqual(fake.updatedData,
                       [try? JSONSerialization.data(withJSONObject: ["level": "none"])].compactMap { $0 })
    }

    func testWritingAddsOnlyWhenTheItemIsMissing() {
        fake.updateStatus = errSecItemNotFound
        XCTAssertTrue(PrivateNotificationShared.setPreview("title"))
        XCTAssertEqual(fake.calls, ["update \(PrivateNotificationShared.previewAccount)",
                                    "add \(PrivateNotificationShared.previewAccount)"])
    }

    func testAWriteErrorOtherThanMissingIsFalseAndNeverAdds() {
        fake.updateStatus = errSecInteractionNotAllowed
        XCTAssertFalse(PrivateNotificationShared.setPreview("title"))
        XCTAssertEqual(fake.calls, ["update \(PrivateNotificationShared.previewAccount)"])
        XCTAssertTrue(fake.addedAccounts.isEmpty)
    }

    // MARK: ensureKey

    func testATransientReadErrorNeverReplacesTheKey() {
        fake.reads["host-a"] = .failed(errSecInteractionNotAllowed)
        XCTAssertNil(PrivateNotificationShared.ensureKey(hostId: "host-a"))
        XCTAssertEqual(fake.calls, ["read host-a"])
        XCTAssertTrue(fake.updatedData.isEmpty)
    }

    func testAnExistingKeyIsReturnedWithoutWriting() throws {
        let key = Curve25519.KeyAgreement.PrivateKey()
        fake.reads["host-b"] = .data(key.rawRepresentation)
        XCTAssertEqual(PrivateNotificationShared.ensureKey(hostId: "host-b"), key.publicKey.rawRepresentation)
        XCTAssertEqual(fake.calls, ["read host-b"])
    }

    func testAnAbsentKeyIsCreatedOnce() throws {
        XCTAssertNotNil(PrivateNotificationShared.ensureKey(hostId: "host-c"))
        XCTAssertEqual(fake.calls, ["read host-c", "add host-c"])
        XCTAssertEqual(fake.updatedData.count, 1)
        XCTAssertEqual(fake.updatedData.first?.count, 32)
    }

    func testTheKeyIsNotCreatedWhenTheKeychainRefuses() {
        fake.addStatus = errSecInteractionNotAllowed
        XCTAssertNil(PrivateNotificationShared.ensureKey(hostId: "host-d"))
        XCTAssertEqual(fake.calls, ["read host-d", "add host-d"])
    }
}
