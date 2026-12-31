import Foundation
import ShinModels
import XCTest
@testable import OnboardingUI

/// Port of `flutter_test/home_sessions_test.dart` › the home import dialog cases (moved from NR-98):
/// the import plan the start flow's Import SSH Config sheet returns. Saving is NR-99.
final class OpenSshImportTests: XCTestCase {
    // Dart: 'home import dialog includes OpenSSH sample and imports it'
    func testTheSampleImportsOneComputer() {
        XCTAssertTrue(OpenSshImport.sampleConfig.contains("Host prod"))
        XCTAssertTrue(OpenSshImport.sampleConfig.contains("ProxyJump bastion.example.com"))
        XCTAssertTrue(OpenSshImport.sampleConfig.contains("RemoteCommand cd /srv/app"))
        let plan = OpenSshImport.plan(OpenSshImport.sampleConfig, existing: [])
        XCTAssertEqual(plan.profiles.count, 1)
        let prod = plan.profiles[0]
        XCTAssertEqual(prod.name, "prod")
        // The built-in sample uses a documentation-only address (RFC 5737).
        XCTAssertEqual(prod.host, "192.0.2.10")
        XCTAssertEqual(prod.username, "deploy")
        XCTAssertEqual(prod.identityFile, "~/.ssh/id_ed25519")
        XCTAssertEqual(prod.authMethod, .sshKey)
        XCTAssertEqual(prod.jumpChain.map(\.displayAddress), ["bastion.example.com"])
        XCTAssertEqual(prod.workspacePath, "/srv/app")
        XCTAssertEqual(plan.message, "Imported 1 profile")
    }

    // Dart: 'home import dialog saves every concrete Host alias'
    func testEveryConcreteHostAliasThenAnUpdateKeepsIds() {
        let first = OpenSshImport.plan("""
        Host prod prod-short *.internal !blocked
          HostName 192.0.2.2
          User deploy
          Port 2200
          IdentityFile ~/.ssh/prod
          ProxyJump bastion.example.com
          RemoteCommand cd /srv/prod

        Host staging qa-host
          User qa
        """, existing: [])
        XCTAssertEqual(first.message, "Imported 4 profiles")
        XCTAssertEqual(first.profiles.map(\.name), ["prod", "prod-short", "staging", "qa-host"])
        let prod = first.profiles[0]
        XCTAssertEqual(prod.host, "192.0.2.2")
        XCTAssertEqual(prod.username, "deploy")
        XCTAssertEqual(prod.port, 2200)
        XCTAssertEqual(prod.identityFile, "~/.ssh/prod")
        XCTAssertEqual(prod.workspacePath, "/srv/prod")
        XCTAssertEqual(prod.jumpChain.map(\.displayAddress), ["bastion.example.com"])
        XCTAssertEqual(first.profiles[1].host, "192.0.2.2")
        XCTAssertEqual(first.profiles[2].host, "staging")
        XCTAssertEqual(first.profiles[3].host, "qa-host")

        let second = OpenSshImport.plan("""
        Host prod prod-short *.internal !blocked
          HostName 192.0.2.2
          User deploy
          Port 2200
          IdentityFile ~/.ssh/prod_new
          RemoteCommand cd /srv/prod-new

        Host staging qa-host
          User qa
        """, existing: first.profiles)
        XCTAssertEqual(second.message, "Updated 4 profiles")
        XCTAssertEqual(second.profiles.count, 4)
        XCTAssertEqual(second.profiles[0].id, prod.id)
        XCTAssertEqual(second.profiles[0].identityFile, "~/.ssh/prod_new")
        XCTAssertEqual(second.profiles[0].workspacePath, "/srv/prod-new")
    }

    func testMessagesForNothingAndMixed() {
        XCTAssertEqual(OpenSshImport.plan("# nothing", existing: []).message, "No valid SSH profiles found")
        let one = OpenSshImport.plan("Host a\n  User u\n", existing: [])
        let mixed = OpenSshImport.plan("Host a\n  User u\nHost b\n  User u\n", existing: one.profiles)
        XCTAssertEqual(mixed.message, "Imported 1 profile, updated 1 profile")
    }
}
