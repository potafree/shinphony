import ShinConnect
@testable import ShinConnectSSH
import ShinSSH
import XCTest

/// #728: the dial hands the hop's trusted key types to libssh2 as its host-key preference.
final class SSHHopDialerConfigurationTests: XCTestCase {
    func testTheHopsTrustedKeyTypesReachTheSSHConfiguration() {
        let dialer = SSHHopDialer(connectTimeout: .seconds(10), keepaliveInterval: nil, signer: { _ in nil })
        let configuration = dialer.configuration(host: "127.0.0.1", port: 22, hostKeyAlgorithms: ["ssh-ed25519"])
        XCTAssertEqual(configuration.host, "127.0.0.1")
        XCTAssertEqual(configuration.port, 22)
        XCTAssertEqual(configuration.connectTimeout, .seconds(10))
        XCTAssertNil(configuration.keepaliveInterval)
        XCTAssertEqual(configuration.hostKeyAlgorithms, ["ssh-ed25519"])
    }
}
