import ShinConnect
import ShinConnectSSH
import ShinKit
import ShinSSH
import XCTest

final class SSHErrorMappingTests: XCTestCase {
    private func failure(_ error: SSHError, _ hop: HopScope = .target, _ phase: SSHPhase = .handshake) -> ConnectFailure {
        ConnectFailure(sshError: error, hop: hop, phase: phase)
    }

    func testInterruptedCausesHostKeysAuthAndFaceID() {
        XCTAssertEqual(failure(.disconnected(code: -13, message: "closed by server")).code, "closed")
        XCTAssertEqual(failure(.disconnected(code: -43, message: "recv")).code, "reset")
        XCTAssertEqual(failure(.timedOut, .target, .authentication).code, "auth_timeout")
        XCTAssertEqual(failure(.timedOut).code, "timeout")
        XCTAssertEqual(failure(.handshakeFailed(code: -5, message: "kex"), .jump(index: 0)).code, "jump_kex_failed")
        XCTAssertEqual(failure(.hostKeyRejected(SSHHostKey(blob: Data()))).code, "host_key_untrusted")
        XCTAssertEqual(failure(.authenticationFailed(code: -18, message: "denied"), .jump(index: 0), .authentication).code,
                       "jump_auth_rejected")
        XCTAssertEqual(failure(.resolveFailed(host: "nope.invalid", message: "x")).code, "dns")
        XCTAssertEqual(failure(.connectFailed(errno: 61, message: "refused")).code, "refused")
        let signer = failure(.signerFailed(message: "Face ID cancelled"), .target, .authentication)
        XCTAssertEqual(signer.cause, .signerFailed)
        XCTAssertTrue(signer.isLocal)
        for local in [SSHError.passphraseRequired, .passphraseIncorrect, .invalidPrivateKey(code: -16, message: "x")] {
            XCTAssertEqual(failure(local, .jump(index: 1), .authentication).cause, .privateKey)
            XCTAssertTrue(failure(local, .jump(index: 1), .authentication).isLocal)
        }
        XCTAssertEqual(failure(.outdatedSignatureAlgorithm(algorithm: "ssh-rsa"), .target, .authentication).cause,
                       .outdatedAlgorithm)
        XCTAssertEqual(failure(.libssh2(code: -1, message: "x")).cause, .other)
        XCTAssertEqual(ConnectFailure(hop: .target, stage: .session, cause: ConnectCause(unlock: .cancelled)!).code,
                       "face_id_cancelled")
    }

    func testChannelAndSftpStages() {
        let channel = failure(.channelFailed(code: -22, message: "administratively prohibited"), .target, .channel)
        XCTAssertEqual(channel.code, "channel_refused")
        XCTAssertEqual(channel.stage, .channel)
        XCTAssertEqual(failure(.closed, .target, .channel), ConnectFailure(hop: .target, stage: .channel, cause: .closed))
        XCTAssertEqual(ConnectFailure(hop: .target, stage: .sftp, cause: ConnectCause(sftpStatus: 3, message: "Permission denied")).code,
                       "sftp_permission")
        XCTAssertEqual(ConnectFailure(hop: .target, stage: .sftp, cause: ConnectCause(sftpStatus: 4, message: "Failure")).code,
                       "sftp_failed")
    }

    func testEverySSHErrorKindHasACause() {
        let samples: [SSHError] = [
            .resolveFailed(host: "h", message: "m"), .connectFailed(errno: 65, message: "m"), .timedOut,
            .handshakeFailed(code: -5, message: "m"), .hostKeyRejected(SSHHostKey(blob: Data())),
            .authenticationFailed(code: -18, message: "m"), .invalidPrivateKey(code: -16, message: "m"),
            .passphraseRequired, .passphraseIncorrect, .outdatedSignatureAlgorithm(algorithm: "ssh-rsa"),
            .responderFailed(message: "m"), .signerFailed(message: "m"), .channelFailed(code: -22, message: "m"),
            .disconnected(code: -13, message: "m"), .closed,
        ]
        for error in samples {
            XCTAssertNotEqual(failure(error).cause, .other, "\(error)")
            XCTAssertEqual(failure(error).isLocal, error.isLocal, "\(error)")
        }
    }
}
