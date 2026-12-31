import Foundation
import ShinModels
import XCTest
@testable import Sessions

/// PS-1 (#608, audit #604 F-P0-4): hc commands for Windows keep a smart-quote value one PowerShell literal.
final class HcPowerShellQuoteTests: XCTestCase {
    func testConnectKeepsASmartQuoteSocketOneLiteral() throws {
        for name in PowerShellLexer.payloads {
            let socket = "/tmp/\(name)"
            let command = try HcProvider.connectCommand(windows: true, session: "default", socket: socket)
            assertOneLiteral(PowerShellLexer.decode(command), socket)
        }
    }

    func testEventAttachKeepsASmartQuoteDetachMarkerOneLiteral() {
        let target = RemoteSessionTarget(
            manager: .hc, name: "hc task", notificationEvent: "event",
            notificationBinary: String(repeating: "a", count: 64), hcWindows: true, displayName: "Project")
        for marker in PowerShellLexer.payloads {
            let command = RemoteShellStartupCommand.build(remoteTarget: target, hcDetachMarker: marker)
            assertOneLiteral(PowerShellLexer.decode(command), marker)
        }
    }
}
