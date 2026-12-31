import AppCore
import AppCoreTesting
import Foundation
import Sessions
import TerminalCore
import TerminalUI
import XCTest
@testable import TerminalScreen

/// #958 PR C (F5): the OSC 7 directory stays where it was, and the host it names is tracked so a nested `ssh` that
/// reports its own OSC 7 is seen as a jump to another machine (never compared against `ServerProfile.host`).
@MainActor
final class TerminalDirectoryHostTests: XCTestCase {
    private func bridge() async throws -> TerminalSessionBridge {
        let bridge = TerminalSessionBridge(controller: try makeController(), traits: TerminalSourceTraits(manager: nil))
        bridge.attach(RecordingSessionTerminal()) { _ in }
        await bridge.flush()
        return bridge
    }

    private func osc7(_ bridge: TerminalSessionBridge, _ value: String) {
        bridge.controller.feed(Data("\u{1B}]7;\(value)\u{7}".utf8))
    }

    func testOSC7HostIsLowercasedAndLocalhostOrEmptyIsNone() {
        XCTAssertEqual(TerminalDirectory.osc7Host("file://Demo-host.local/srv/app"), "demo-host.local")
        XCTAssertNil(TerminalDirectory.osc7Host("file://localhost/srv/app"))
        XCTAssertNil(TerminalDirectory.osc7Host("file:///srv/app"))
        XCTAssertNil(TerminalDirectory.osc7Host("/srv/app"))
        XCTAssertNil(TerminalDirectory.osc7Host("not a url"))
    }

    func testTheFirstHostIsTheBaselineAndADifferentLaterHostIsAMismatch() async throws {
        let bridge = try await bridge()
        osc7(bridge, "file://demo-host/Users/me/repo")
        XCTAssertEqual(bridge.currentDirectory, "/Users/me/repo")
        XCTAssertEqual(bridge.initialOsc7Host, "demo-host")
        XCTAssertEqual(bridge.currentOsc7Host, "demo-host")
        XCTAssertFalse(bridge.hasOsc7HostMismatch)

        osc7(bridge, "file://devbox/home/me/work")
        XCTAssertEqual(bridge.currentDirectory, "/home/me/work", "the directory is still recorded")
        XCTAssertEqual(bridge.currentOsc7Host, "devbox")
        XCTAssertTrue(bridge.hasOsc7HostMismatch, "a nested ssh that emits OSC 7 is a remote jump")

        osc7(bridge, "file://DEMO-HOST/Users/me/repo")
        XCTAssertFalse(bridge.hasOsc7HostMismatch, "back on the first host after exit")
        XCTAssertEqual(bridge.initialOsc7Host, "demo-host")
    }

    func testHostlessReportsNeverSetTheBaselineOrAMismatch() async throws {
        let bridge = try await bridge()
        osc7(bridge, "file:///srv/a")
        osc7(bridge, "file://localhost/srv/b")
        XCTAssertEqual(bridge.currentDirectory, "/srv/b")
        XCTAssertNil(bridge.initialOsc7Host)
        XCTAssertFalse(bridge.hasOsc7HostMismatch)
        osc7(bridge, "file://box/srv/c")
        XCTAssertEqual(bridge.initialOsc7Host, "box")
        XCTAssertFalse(bridge.hasOsc7HostMismatch)
        osc7(bridge, "file:///srv/d")
        XCTAssertFalse(bridge.hasOsc7HostMismatch, "a hostless report says nothing about the machine")
    }
}
