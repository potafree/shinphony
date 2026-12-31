import Foundation
@testable import ShinSSH
import XCTest

/// #728: a host whose key is already trusted must be asked for that key's algorithm first, as OpenSSH does.
final class HostKeyPreferenceTests: ShinSSHTestCase {
    /// libssh2 1.11.1's own host-key order puts ECDSA before ed25519, which is why a server with both keys showed the
    /// app its ECDSA key while Dart (dartssh2) had trusted the ed25519 one.
    func testLibssh2DefaultOrderPutsECDSABeforeEd25519() throws {
        let supported = SSHSession.supportedHostKeyAlgorithms
        let ecdsa = try XCTUnwrap(supported.firstIndex(of: "ecdsa-sha2-nistp256"))
        let ed25519 = try XCTUnwrap(supported.firstIndex(of: "ssh-ed25519"))
        XCTAssertLessThan(ecdsa, ed25519, "libssh2 order: \(supported)")
        print("libssh2 host-key order: \(supported.joined(separator: ","))")
    }

    func testTheTrustedTypeComesFirstThenTheRestInLibssh2Order() {
        let supported = ["ecdsa-sha2-nistp256", "ssh-ed25519", "rsa-sha2-512", "rsa-sha2-256", "ssh-rsa"]
        XCTAssertEqual(SSHConfiguration.hostKeyMethodPreference(preferring: ["ssh-ed25519"], supported: supported),
                       "ssh-ed25519,ecdsa-sha2-nistp256,rsa-sha2-512,rsa-sha2-256,ssh-rsa")
    }

    func testAnRSAKeyPrefersTheRSASignatureMethodsInLibssh2Order() {
        let supported = ["ecdsa-sha2-nistp256", "ssh-ed25519", "rsa-sha2-512", "rsa-sha2-256", "ssh-rsa"]
        XCTAssertEqual(SSHConfiguration.hostKeyMethodPreference(preferring: ["ssh-rsa"], supported: supported),
                       "rsa-sha2-512,rsa-sha2-256,ssh-rsa,ecdsa-sha2-nistp256,ssh-ed25519")
        XCTAssertEqual(SSHConfiguration.hostKeyMethodPreference(preferring: ["rsa-sha2-256"], supported: supported),
                       "rsa-sha2-512,rsa-sha2-256,ssh-rsa,ecdsa-sha2-nistp256,ssh-ed25519")
    }

    func testNoKnownOrUnsupportedTypeLeavesLibssh2sOrderAlone() {
        let supported = ["ecdsa-sha2-nistp256", "ssh-ed25519"]
        XCTAssertNil(SSHConfiguration.hostKeyMethodPreference(preferring: [], supported: supported))
        XCTAssertNil(SSHConfiguration.hostKeyMethodPreference(preferring: ["ssh-dss", ""], supported: supported))
    }

    func testSeveralTrustedTypesKeepTheirOrderWithoutDuplicates() {
        let supported = ["ecdsa-sha2-nistp256", "ssh-ed25519", "rsa-sha2-512"]
        XCTAssertEqual(
            SSHConfiguration.hostKeyMethodPreference(
                preferring: ["ssh-ed25519", "ecdsa-sha2-nistp256", "ssh-ed25519"], supported: supported),
            "ssh-ed25519,ecdsa-sha2-nistp256,rsa-sha2-512")
    }

    func testConfigurationDefaultsToNoPreference() {
        XCTAssertEqual(SSHConfiguration(host: "target.example").hostKeyAlgorithms, [])
    }
}

#if os(macOS)
/// Real handshakes against a loopback server that holds an ed25519 and an ECDSA host key.
final class HostKeyNegotiationTests: ShinSSHTestCase {
    private var sshd: TestSSHD!

    override func setUpWithError() throws {
        sshd = try TestSSHD(options: TestSSHD.Options(extraHostKeys: ["ecdsa"]))
    }

    override func tearDown() {
        sshd?.stop()
        sshd = nil
    }

    private func presented(preferring algorithms: [String]) async throws -> SSHHostKey {
        let session = SSHSession(configuration: SSHConfiguration(
            host: "127.0.0.1", port: sshd.port, connectTimeout: .seconds(10), keepaliveInterval: nil,
            hostKeyAlgorithms: algorithms))
        let key = try await session.connect { _ in true }
        await session.close()
        return key
    }

    /// Without a preference libssh2 negotiates ECDSA: the bug's precondition, kept visible.
    func testWithoutAPreferenceTheServerShowsItsECDSAKey() async throws {
        let key = try await presented(preferring: [])
        XCTAssertEqual(key.algorithm, "ecdsa-sha2-nistp256")
        XCTAssertEqual(key.sha256Fingerprint, sshd.extraHostFingerprints["ecdsa-sha2-nistp256"])
    }

    func testATrustedEd25519HostNegotiatesEd25519Again() async throws {
        let key = try await presented(preferring: ["ssh-ed25519"])
        XCTAssertEqual(key.algorithm, "ssh-ed25519")
        XCTAssertEqual(key.sha256Fingerprint, sshd.hostFingerprint)
    }

    func testATrustedECDSAHostStillNegotiatesECDSA() async throws {
        let key = try await presented(preferring: ["ecdsa-sha2-nistp256"])
        XCTAssertEqual(key.algorithm, "ecdsa-sha2-nistp256")
    }
}

/// The bench's macOS sshd (ed25519, ecdsa, rsa, dsa host keys) on 127.0.0.1:22. Handshake only: the key is
/// refused, so no credential is sent. Opt-in: SHINPHONY_BENCH_HOSTKEY=1.
final class BenchHostKeyNegotiationTests: ShinSSHTestCase {
    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHINPHONY_BENCH_HOSTKEY"] == "1",
                          "bench: set SHINPHONY_BENCH_HOSTKEY=1 (macOS sshd on 127.0.0.1:22)")
    }

    private func presented(preferring algorithms: [String]) async throws -> SSHHostKey {
        let session = SSHSession(configuration: SSHConfiguration(
            host: "127.0.0.1", port: 22, connectTimeout: .seconds(10), keepaliveInterval: nil,
            hostKeyAlgorithms: algorithms))
        let box = KeyBox()
        do {
            try await session.connect { key in box.set(key); return false }
        } catch SSHError.hostKeyRejected {}
        await session.close()
        return try XCTUnwrap(box.key)
    }

    private func benchFingerprint(_ file: String) throws -> String {
        let line = try TestSSHD.runTool("/usr/bin/ssh-keygen", ["-l", "-E", "sha256", "-f", file])
        return String(line.split(separator: " ")[1])
    }

    func testAnEd25519OnlyBookGetsTheBenchsEd25519Key() async throws {
        let key = try await presented(preferring: ["ssh-ed25519"])
        XCTAssertEqual(key.algorithm, "ssh-ed25519")
        XCTAssertEqual(key.sha256Fingerprint, try benchFingerprint("/etc/ssh/ssh_host_ed25519_key.pub"))
    }

    func testWithoutAPreferenceTheBenchShowsItsECDSAKey() async throws {
        let key = try await presented(preferring: [])
        XCTAssertEqual(key.algorithm, "ecdsa-sha2-nistp256")
        XCTAssertEqual(key.sha256Fingerprint, try benchFingerprint("/etc/ssh/ssh_host_ecdsa_key.pub"))
    }
}

private final class KeyBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: SSHHostKey?
    var key: SSHHostKey? { lock.withLock { stored } }
    func set(_ key: SSHHostKey) { lock.withLock { stored = key } }
}
#endif
