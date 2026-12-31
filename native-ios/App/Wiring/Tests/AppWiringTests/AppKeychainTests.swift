import Foundation
import ShinStore
import XCTest
@testable import AppWiring

final class AppKeychainTests: XCTestCase {
    func testTheGroupsComeFromTheInfoPlistSharedGroup() throws {
        let info = ["ShinphonyKeychainAccessGroup": "DKSW9646HG.net.potafree.shinphony.shared"]
        let groups = try XCTUnwrap(AppKeychain.groups(info: info))
        XCTAssertEqual(groups.defaultGroup, "DKSW9646HG.net.potafree.shinphony")
        XCTAssertEqual(groups.sharedGroup, "DKSW9646HG.net.potafree.shinphony.shared")
        XCTAssertEqual(try XCTUnwrap(AppKeychain.groups(info: ["ShinphonyKeychainAccessGroup":
            "DKSW9646HG.spike.net.potafree.shinphony.shared"])).sharedGroup,
            "DKSW9646HG.spike.net.potafree.shinphony.shared")
        let exampleFork = try XCTUnwrap(AppKeychain.groups(info: [
            "ShinphonyKeychainAccessGroup": "TEAM123456.com.example.shinphony.shared"]))
        XCTAssertEqual(exampleFork.defaultGroup, "TEAM123456.com.example.shinphony")
        XCTAssertEqual(exampleFork.sharedGroup, "TEAM123456.com.example.shinphony.shared")
        let customFork = try XCTUnwrap(AppKeychain.groups(info: [
            "ShinphonyKeychainAccessGroup": "ABCD123456.org.myfork.term.shared"]))
        XCTAssertEqual(customFork.defaultGroup, "ABCD123456.org.myfork.term")
        XCTAssertEqual(customFork.sharedGroup, "ABCD123456.org.myfork.term.shared")
    }

    func testAnUnstampedInfoPlistBuildsNoGroups() {
        XCTAssertNil(AppKeychain.groups(info: [:]))
        XCTAssertNil(AppKeychain.groups(info: [
            "ShinphonyKeychainAccessGroup": "$(DEVELOPMENT_TEAM).$(SHIN_SHARED_KEYCHAIN_GROUP)"]))
        XCTAssertNil(AppKeychain.groups(info: [
            "ShinphonyKeychainAccessGroup": "$(AppIdentifierPrefix)com.example.shinphony.shared"]))
    }
}
