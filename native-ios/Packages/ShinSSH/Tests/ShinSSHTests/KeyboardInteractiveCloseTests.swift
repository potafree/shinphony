import Foundation
@testable import ShinSSH
import XCTest

#if os(macOS)

/// SH-1 (#611): a keyboard-interactive prompt waiting for the user does not hold the session queue against close.
final class KeyboardInteractiveCloseTests: ShinSSHTestCase {
    func testClosingWhileAPromptWaitsCompletesWithinOneSecond() async throws {
        let sshd = try TestSSHD(options: TestSSHD.Options(keyboardInteractive: [[("Password: ", "example-password")]]))
        defer { sshd.stop() }
        let session = SSHSession(configuration: SSHConfiguration(host: "127.0.0.1", port: sshd.port,
                                                                 connectTimeout: .seconds(10)))
        let expected = sshd.hostFingerprint
        try await session.connect { $0.sha256Fingerprint == expected }
        let asked = Locked(false)
        let auth = Task {
            try await session.authenticate(username: TestSSHD.user) { challenge in
                asked.set(true)
                try await Task.sleep(for: .seconds(8))
                return challenge.prompts.map { _ in "example-password" }
            }
        }
        let deadline = Date().addingTimeInterval(5)
        while !asked.get() && Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(asked.get(), "the prompt never reached the responder")
        let closedAt = Date()
        await session.close()
        XCTAssertLessThanOrEqual(Date().timeIntervalSince(closedAt), 1.0)
        do {
            _ = try await auth.value
            XCTFail("authenticated on a closed session")
        } catch {}
        XCTAssertFalse(sshd.events().contains { $0.contains("ok=true") })
    }
}

#endif
