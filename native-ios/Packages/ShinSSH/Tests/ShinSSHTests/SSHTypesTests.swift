import Foundation
@testable import ShinSSH
import XCTest

/// Host-only checks that need no server.
final class SSHTypesTests: ShinSSHTestCase {
    /// Links and initialises the vendored libssh2 with the OpenSSL backend
    /// (this test also builds for iOS device and simulator).
    func testVendoredLibssh2UsesOpenSSL() {
        XCTAssertEqual(SSHSession.libraryVersion, "libssh2 1.11.1 (OpenSSL)")
    }

    #if os(macOS)
    /// Our fingerprint matches `ssh-keygen -l -E sha256` for the same key.
    func testHostKeyFingerprintMatchesSshKeygen() throws {
        let dir = try TestSSHD.makeTempDir("shinssh-fp")
        defer { try? FileManager.default.removeItem(at: dir) }
        let key = dir.appendingPathComponent("k")
        try TestSSHD.keygen(key)
        let pub = try String(contentsOf: key.appendingPathExtension("pub"), encoding: .utf8)
        let fields = pub.split(separator: " ")
        let blob = try XCTUnwrap(Data(base64Encoded: String(fields[1])))
        let line = try TestSSHD.runTool("/usr/bin/ssh-keygen", ["-l", "-E", "sha256", "-f", key.path + ".pub"])
        let expected = String(line.split(separator: " ")[1])

        let hostKey = SSHHostKey(blob: blob)
        XCTAssertEqual(hostKey.sha256Fingerprint, expected)
        XCTAssertEqual(hostKey.algorithm, "ssh-ed25519")
    }
    #endif

    func testMalformedHostKeyBlobHasUnknownAlgorithm() {
        XCTAssertEqual(SSHHostKey(blob: Data([0, 0])).algorithm, "unknown")
        XCTAssertEqual(SSHHostKey(blob: Data([0, 0, 0, 9, 0x61])).algorithm, "unknown")
    }

    func testLibssh2ErrorCodesMapToKinds() {
        func kind(_ code: Int32, _ phase: SSHError.Phase = .other) -> SSHError.Kind {
            SSHError.from(code: code, message: "", phase: phase).kind
        }
        XCTAssertEqual(kind(-18), .authentication) // AUTHENTICATION_FAILED
        XCTAssertEqual(kind(-19), .authentication) // PUBLICKEY_UNVERIFIED
        XCTAssertEqual(kind(-16), .privateKey) // FILE
        XCTAssertEqual(kind(-13), .network) // SOCKET_DISCONNECT
        XCTAssertEqual(kind(-9), .timeout) // TIMEOUT
        XCTAssertEqual(kind(-5), .handshake) // KEX_FAILURE
        XCTAssertEqual(kind(-22), .channel) // CHANNEL_REQUEST_DENIED
        XCTAssertEqual(kind(-1, .handshake), .handshake)
        XCTAssertEqual(kind(-1, .channel), .channel)
        XCTAssertEqual(kind(-1), .other)
    }
}
