import Foundation
import ShinConnect
import ShinModels
import XCTest

/// PS-1 (#608, audit #604 F-P0-5; Dart flutter_test/jump_host_option_injection_test.dart): a host or user that ssh
/// could read as an option never reaches the jump host's command line, and every ssh and ssh-keyscan command ends
/// its options with `--` before the destination.
final class JumpHostOptionInjectionTests: XCTestCase {
    private func target(host: String = "workstation.example", username: String? = "u") -> JumpHostTarget {
        JumpHostTarget(host: host, port: 2222, username: username, jumpName: "J")
    }

    private let builders: [(JumpHostTarget) throws -> String] = [
        { try $0.shellCommand() },
        { try $0.shellCommand(startupCommand: "tmux attach") },
        { try $0.sidebandCommand("true") },
        { try $0.sftpCommand() },
        { try $0.forwardCommand(host: "db.example", port: 5432) },
        { try $0.unixForwardCommand(path: "/tmp/s", tool: .netcat) },
        { try $0.keyscanCommand() },
    ]

    func testEverySshAndKeyscanCommandHasDashDashBeforeTheDestination() throws {
        let t = target()
        for build in builders {
            let command = try build(t)
            let words = command.split(separator: " ").map(String.init)
            let dash = try XCTUnwrap(words.firstIndex(of: "--"), command)
            XCTAssertTrue([t.shellDestination, "workstation.example"].contains(words[dash + 1]), command)
            XCTAssertEqual(words.lastIndex(of: "--"), dash, "no second -- after the destination: \(command)")
        }
        XCTAssertTrue(try t.sftpCommand().hasSuffix(" -s -- u@workstation.example sftp"))
        XCTAssertTrue(try t.sidebandCommand("true").hasSuffix(" -p 2222 -- u@workstation.example 'true'"))
    }

    func testAHostOrUserSshCouldReadAsAnOptionIsRefused() {
        let bad = ["-oProxyCommand=touch /tmp/x", "-x", "a b", "a\tb", "a\nb", "a\u{0}b", "a\u{7f}b", "a\u{85}b"]
        for value in bad {
            // A plain space is a legal Windows account name (TF 161), quoted as one word; a host never has one.
            var targets = [target(host: value)]
            if value != "a b" { targets.append(target(username: value)) }
            for t in targets {
                XCTAssertNotNil(JumpHostTarget.destinationProblem(host: t.host, username: t.username), value)
                for build in builders {
                    XCTAssertThrowsError(try build(t), value) { error in
                        XCTAssertTrue(error is JumpHostTargetUnsupported, "\(error)")
                    }
                }
            }
        }
    }

    func testOrdinaryHostsAndUsersAreAccepted() throws {
        for t in [target(), target(username: nil), target(username: ""), target(host: "fe80::1"),
                  target(host: "192.0.2.2", username: #"DESKTOP-EXAMPLE1\alex"#),
                  target(host: "host-1.example", username: "a-b"), target(username: "First Last")] {
            XCTAssertNil(JumpHostTarget.destinationProblem(host: t.host, username: t.username))
            for build in builders { XCTAssertFalse(try build(t).isEmpty) }
        }
    }
}
