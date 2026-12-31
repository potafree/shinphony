import ShinModels
import XCTest
@testable import ShinPairing

final class PairingUserTests: XCTestCase {
    func testOnlyTheComputersOwnNameIsDropped() {
        let names = ["DESKTOP-EXAMPLE"]
        XCTAssertEqual(PairingUser.plainUser(#"DESKTOP-EXAMPLE\demo-user"#, computerNames: names), "demo-user")
        XCTAssertEqual(PairingUser.plainUser(#"desktop-example\demo-user"#, computerNames: names), "demo-user")
        XCTAssertEqual(PairingUser.plainUser(#"DEVBOX\demo-user"#, computerNames: names), #"DEVBOX\demo-user"#)
        XCTAssertEqual(PairingUser.plainUser(#"MicrosoftAccount\build@example.invalid"#, computerNames: names), #"MicrosoftAccount\build@example.invalid"#)
        XCTAssertEqual(PairingUser.plainUser("demo-user", computerNames: names), "demo-user")
        XCTAssertEqual(PairingUser.plainUser("", computerNames: names), "")
        XCTAssertEqual(PairingUser.plainUser(#"\demo-user"#, computerNames: names), #"\demo-user"#)
        XCTAssertEqual(PairingUser.plainUser(#"DESKTOP-EXAMPLE\"#, computerNames: names), #"DESKTOP-EXAMPLE\"#)
        XCTAssertEqual(PairingUser.plainUser(#"DESKTOP-EXAMPLE\a\b"#, computerNames: names), #"DESKTOP-EXAMPLE\a\b"#)
        XCTAssertEqual(PairingUser.plainUser(#"DESKTOP-EXAMPLE\demo-user"#, computerNames: ["", " "]), #"DESKTOP-EXAMPLE\demo-user"#)
    }

    func testASavedPairingProfileMigratesByItsNameOrAddress() {
        func profile(id: String = "ssh-pair-1", name: String = "Desk", host: String = "desktop-example.local",
                     user: String = #"DESKTOP-EXAMPLE\demo-user"#) -> ServerProfile {
            ServerProfile(id: id, name: name, host: host, port: 22, username: user)
        }
        XCTAssertEqual(PairingUser.migratedUser(profile()), "demo-user")
        XCTAssertEqual(PairingUser.migratedUser(profile(name: "DESKTOP-EXAMPLE", host: "198.51.100.1")), "demo-user")
        XCTAssertNil(PairingUser.migratedUser(profile(host: "198.51.100.1", user: #"192\demo-user"#)))
        XCTAssertNil(PairingUser.migratedUser(profile(user: "demo-user")))
        XCTAssertNil(PairingUser.migratedUser(profile(user: #"DEVBOX\demo-user"#)))
        XCTAssertNil(PairingUser.migratedUser(profile(id: "manual")))
    }

    func testATypedUserIs1To64CharactersWithoutControlCharacters() {
        XCTAssertNil(PairingUser.problem("demo-user"))
        XCTAssertNil(PairingUser.problem(#"DEVBOX\demo-user"#))
        XCTAssertNil(PairingUser.problem("First Last"))
        XCTAssertEqual(PairingUser.problem("  "), .length)
        XCTAssertEqual(PairingUser.problem(String(repeating: "a", count: 65)), .length)
        XCTAssertEqual(PairingUser.problem("a\nb"), .controlCharacters)
        XCTAssertEqual(PairingUser.Problem.length.message, "Use a user of 1–64 characters")
        XCTAssertEqual(PairingUser.Problem.controlCharacters.message, "No control characters")
    }
}
