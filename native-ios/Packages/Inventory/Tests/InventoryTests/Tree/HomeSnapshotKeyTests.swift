import ShinModels
import XCTest
@testable import Inventory

/// TF 235 (W1-3, #810): the canonical Home snapshot key. A session with a remote target is stored under
/// `target:<serverID>/<identity>` (so two hosts' `tmux:main` never collide and reopening an `hc` session with a new
/// open-session UUID still finds its snapshot); a bare shell falls back to `tab:<sessionID>`.
final class HomeSnapshotKeyTests: XCTestCase {
    func testTargetIdentityWinsOverSessionIdAndDisambiguatesHosts() {
        XCTAssertEqual(
            HomeSnapshotKey.resolve(serverID: "s1", targetIdentity: "hc:default:t2sh", sessionID: "uuid-a"),
            "target:s1/hc:default:t2sh")
        XCTAssertEqual(
            HomeSnapshotKey.resolve(serverID: "s2", targetIdentity: "hc:default:t2sh", sessionID: "uuid-b"),
            "target:s2/hc:default:t2sh")
        XCTAssertNotEqual(
            HomeSnapshotKey.resolve(serverID: "s1", targetIdentity: "tmux:main", sessionID: "uuid-a"),
            HomeSnapshotKey.resolve(serverID: "s2", targetIdentity: "tmux:main", sessionID: "uuid-b"),
            "two hosts' tmux:main must not share a key")
    }

    func testBareShellFallsBackToTheTabSessionID() {
        XCTAssertEqual(HomeSnapshotKey.resolve(serverID: "s1", targetIdentity: nil, sessionID: "uuid-a"), "tab:uuid-a")
        XCTAssertEqual(HomeSnapshotKey.resolve(serverID: "s1", targetIdentity: "", sessionID: "uuid-a"), "tab:uuid-a")
        XCTAssertEqual(HomeSnapshotKey.resolve(serverID: "s1", targetIdentity: "   ", sessionID: "uuid-a"), "tab:uuid-a")
    }

    func testResolveIsDeterministicForTheSameInputs() {
        let keys = (0..<64).map { _ in
            HomeSnapshotKey.resolve(serverID: "s1", targetIdentity: "hc:default:t2sh", sessionID: "uuid-a")
        }
        XCTAssertEqual(Set(keys), ["target:s1/hc:default:t2sh"])
        let shellKeys = (0..<64).map { _ in
            HomeSnapshotKey.resolve(serverID: "s1", targetIdentity: nil, sessionID: "uuid-a")
        }
        XCTAssertEqual(Set(shellKeys), ["tab:uuid-a"])
    }

    func testLegacyHelperExtractsTheBareSessionUUIDOnlyForTabKeys() {
        XCTAssertEqual(
            HomeSnapshotKey.legacySessionID(from: "tab:550e8400-e29b-41d4-a716-446655440000"),
            "550e8400-e29b-41d4-a716-446655440000")
        // A target key has no session UUID to fall back to; it is returned unchanged (never a fabricated id).
        XCTAssertEqual(HomeSnapshotKey.legacySessionID(from: "target:s1/hc:default:t2sh"), "target:s1/hc:default:t2sh")
        XCTAssertEqual(HomeSnapshotKey.legacySessionID(from: "550e8400-e29b-41d4-a716-446655440000"),
                       "550e8400-e29b-41d4-a716-446655440000")
    }

    func testTargetOverloadMatchesIdentityResolution() {
        let target = RemoteSessionTarget(manager: .hc, name: "t2sh", hcSpace: "Shinphony")
        XCTAssertEqual(
            HomeSnapshotKey.resolve(serverID: "s1", target: target, sessionID: "uuid-a"),
            HomeSnapshotKey.resolve(serverID: "s1", targetIdentity: target.identity, sessionID: "uuid-a"))
        XCTAssertEqual(HomeSnapshotKey.resolve(serverID: "s1", target: nil, sessionID: "uuid-a"), "tab:uuid-a")
    }
}
