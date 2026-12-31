import Foundation
import Security
import XCTest
@testable import ShinStore

final class KeychainIdentityTests: XCTestCase {
    func testInfoPlistSharedGroupBuildsBothAppGroups() throws {
        let shared = "DKSW9646HG.net.potafree.shinphony.shared"
        let groups = try XCTUnwrap(KeychainAccessGroups(sharedGroup: shared))
        XCTAssertEqual(groups, KeychainAccessGroups(teamPrefix: "DKSW9646HG"))
        XCTAssertEqual(groups.defaultGroup, "DKSW9646HG.net.potafree.shinphony")
        XCTAssertEqual(groups.sharedGroup, shared)
        XCTAssertEqual(
            KeychainAccessGroups.sharedGroup(fromInfo: ["ShinphonyKeychainAccessGroup": shared]), shared)
    }

    func testAnUnstampedOrForeignSharedGroupBuildsNoGroups() {
        for value in [
            "",
            "$(DEVELOPMENT_TEAM).$(SHIN_SHARED_KEYCHAIN_GROUP)",
            "$(AppIdentifierPrefix)com.example.shinphony.shared",
            "DKSW9646HG.net.potafree.shinphony",
            "DKSW9646HG.net.potafree.shinphony.other",
            ".net.potafree.shinphony.shared",
            "SHORT.com.example.shinphony.shared",
            "TEAM123456.singlelabel.shared",
            "TEAM123456..com.example.shared",
            "TEAM123456.com.bad_char.shared",
        ] {
            XCTAssertNil(KeychainAccessGroups(sharedGroup: value), value)
            XCTAssertNil(KeychainAccessGroups.sharedGroup(fromInfo: ["ShinphonyKeychainAccessGroup": value]), value)
        }
        XCTAssertNil(KeychainAccessGroups.sharedGroup(fromInfo: [:]))
        XCTAssertNil(KeychainAccessGroups.sharedGroup(fromInfo: ["ShinphonyKeychainAccessGroup": 3]))
    }

    func testCustomForkBundleIdsBuildValidSharedGroups() throws {
        let cases: [(shared: String, expectedDefault: String)] = [
            ("TEAM123456.net.potafree.shinphony.shared", "TEAM123456.net.potafree.shinphony"),
            ("TEAM123456.com.example.shinphony.shared", "TEAM123456.com.example.shinphony"),
            ("ABCD123456.org.myfork.term.shared", "ABCD123456.org.myfork.term"),
        ]
        for (shared, expectedDefault) in cases {
            let groups = try XCTUnwrap(KeychainAccessGroups(sharedGroup: shared), shared)
            XCTAssertEqual(groups.defaultGroup, expectedDefault)
            XCTAssertEqual(groups.sharedGroup, shared)
            XCTAssertEqual(
                KeychainAccessGroups.sharedGroup(fromInfo: ["ShinphonyKeychainAccessGroup": shared]),
                shared)
            let fromEntitlement = try KeychainAccessGroups(entitlementOrder: [expectedDefault, shared])
            XCTAssertEqual(fromEntitlement, groups)
        }
    }

    func testTheSpikeSharedGroupKeepsItsPrefix() throws {
        let shared = "DKSW9646HG.spike.net.potafree.shinphony.shared"
        let groups = try XCTUnwrap(KeychainAccessGroups(sharedGroup: shared))
        XCTAssertEqual(groups.defaultGroup, "DKSW9646HG.spike.net.potafree.shinphony")
        XCTAssertEqual(groups.sharedGroup, shared)
        XCTAssertNotEqual(groups.sharedGroup, KeychainAccessGroups(teamPrefix: "DKSW9646HG").sharedGroup)
    }

    /// NR-66: a `.shared` write must name the group the extension reads; an `appDefault` write must not name one.
    func testSharedWriteCarriesTheInfoPlistAccessGroup() throws {
        let info = ["ShinphonyKeychainAccessGroup": "DKSW9646HG.net.potafree.shinphony.shared"]
        let groups = try XCTUnwrap(KeychainAccessGroups.sharedGroup(fromInfo: info))
            .flatMap(KeychainAccessGroups.init(sharedGroup:))
        let sharedAdd = KeychainQuery.add(Data(), KeychainKeys.notifyPreview.id, .afterFirstUnlockThisDeviceOnly, groups: groups)
        XCTAssertEqual(sharedAdd[kSecAttrAccessGroup as String] as? String,
                       "DKSW9646HG.net.potafree.shinphony.shared")
        let defaultAdd = KeychainQuery.add(Data(), KeychainKeys.phoneTagSecret.id, .afterFirstUnlockThisDeviceOnly, groups: groups)
        XCTAssertNil(defaultAdd[kSecAttrAccessGroup as String])
    }

    func testTheActivityServiceIsK13InTheProductionBundle() {
        XCTAssertEqual(KeychainKeys.activityService(bundleIdentifier: "net.potafree.shinphony"), KeychainKeys.activityService)
        XCTAssertEqual(KeychainKeys.activity("a").id.service, "net.potafree.shinphony.activity")
        XCTAssertEqual(KeychainKeys.activityService(bundleIdentifier: "net.potafree.shinphony.spike"),
                       "net.potafree.shinphony.spike.activity")
        XCTAssertNotEqual(KeychainKeys.activityService(bundleIdentifier: "net.potafree.shinphony.spike"),
                          KeychainKeys.activityService)
    }
}
