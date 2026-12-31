import Foundation
import ServerUI
import ShinConnect
import ShinKit
import XCTest

final class FailureLogicTests: XCTestCase {
    private func failure(_ cause: ConnectCause, hop: HopScope = .target, stage: ConnectStage = .session, retried: Bool = false) -> ConnectFailure {
        ConnectFailure(hop: hop, stage: stage, cause: cause, retried: retried)
    }

    func testChangedHostKeyFailureNamesTheCause() {
        let model = ConnectionFailureModel(failure: failure(.hostKeyChanged))
        XCTAssertEqual(model.failureClass, .hostKey)
        XCTAssertEqual(model.hopLabel, "Server")
        XCTAssertTrue(model.title.lowercased().contains("host key"), model.title)
        XCTAssertTrue(model.explanation.contains("changed"), model.explanation)
        XCTAssertTrue(model.nextStep.contains("Connection settings"), model.nextStep)
        XCTAssertFalse(model.offersRetry)
        XCTAssertFalse(model.explanation.contains("Could not finish"))
    }

    func testJumpHandshakeFailureNamesTheJumpHopAndCause() {
        let model = ConnectionFailureModel(failure: failure(.kexFailed, hop: .jump(index: 0)))
        XCTAssertEqual(model.failureClass, .network)
        XCTAssertEqual(model.hopLabel, "Jump host 1")
        XCTAssertEqual(model.code, "jump_kex_failed")
        XCTAssertTrue(model.explanation.contains("jump host"), model.explanation)
        XCTAssertTrue(model.explanation.contains("handshake"), model.explanation)
        XCTAssertFalse(model.title.contains("Could not finish"))
    }

    func testSecondJumpHopIsNamedByPosition() {
        let model = ConnectionFailureModel(failure: failure(.timeout, hop: .jump(index: 1)))
        XCTAssertEqual(model.hopLabel, "Jump host 2")
    }

    func testJumpHostWithoutItsPasswordIsToldSo() {
        let model = ConnectionFailureModel(failure: failure(.passwordUnavailable, hop: .jump(index: 0)))
        XCTAssertTrue(model.offersSetJumpPassword)
        XCTAssertTrue(model.title.lowercased().contains("jump"), model.title)
        XCTAssertTrue(model.explanation.contains("jump host needs its own password"), model.explanation)
        XCTAssertFalse(model.explanation.contains("saved password is not available") && model.hopLabel == "Server")
    }

    func testTargetPasswordUnavailableDoesNotBlameAJumpHost() {
        let model = ConnectionFailureModel(failure: failure(.passwordUnavailable))
        XCTAssertFalse(model.offersSetJumpPassword)
        XCTAssertFalse(model.explanation.contains("jump host needs"))
    }

    func testJumpKeyMissingIdentityProblemNamesTheJumpHost() {
        let model = ConnectionFailureModel(identityProblem: .jumpKeyMissing(index: 1))
        XCTAssertEqual(model.hopLabel, "Jump host 2")
        XCTAssertEqual(model.failureClass, .signIn)
        XCTAssertTrue(model.explanation.contains("jump host"), model.explanation)
        XCTAssertTrue(model.nextStep.contains("Connection settings"), model.nextStep)
    }

    func testTargetKeyMissingViaJumpSaysKeysAreNotBorrowed() {
        let model = ConnectionFailureModel(identityProblem: .targetKeyMissing(viaJump: true))
        XCTAssertTrue(model.explanation.lowercased().contains("jump"), model.explanation)
    }

    func testJumpTargetFailureUsesItsKindWording() {
        let jump = JumpTargetFailure(kind: .sshMissing, detail: nil)
        let model = ConnectionFailureModel(jumpTargetFailure: jump, jumpIndex: 0)
        XCTAssertEqual(model.hopLabel, "Jump host 1")
        XCTAssertEqual(model.code, "jump_ssh_missing")
        XCTAssertTrue(model.explanation.contains("SSH"), model.explanation)
        XCTAssertTrue(model.nextStep.contains("jump host"), model.nextStep)
    }

    func testAuthRejectedIsNotReportedAsLocalUnlock() {
        let model = ConnectionFailureModel(failure: failure(.authRejected))
        XCTAssertEqual(model.failureClass, .signIn)
        XCTAssertFalse(model.isLocal)
        XCTAssertFalse(model.explanation.contains("Face ID"))
    }

    func testUnlockCancelledIsLocalAndOffersRetry() {
        let model = ConnectionFailureModel(failure: failure(.unlockCancelled))
        XCTAssertEqual(model.failureClass, .onThisDevice)
        XCTAssertTrue(model.isLocal)
        XCTAssertTrue(model.offersRetry)
    }

    func testEveryCauseHasAClassHopAndNextStep() {
        for cause in ConnectCause.allCases {
            for hop in [HopScope.target, HopScope.jump(index: 0)] {
                let model = ConnectionFailureModel(failure: failure(cause, hop: hop))
                XCTAssertFalse(model.title.isEmpty, "\(cause)")
                XCTAssertFalse(model.explanation.isEmpty, "\(cause)")
                XCTAssertFalse(model.nextStep.isEmpty, "\(cause)")
                XCTAssertFalse(model.hopLabel.isEmpty, "\(cause)")
            }
        }
        XCTAssertEqual(Set(ConnectionFailureClass.allCases.map { $0.rawValue }).count, 5)
    }

    func testNotificationsNotAllowedSaysSo() {
        let model = ConnectionFailureModel.notificationsNotAllowed
        XCTAssertTrue(model.title.contains("Notifications are not allowed"), model.title)
        XCTAssertTrue(model.nextStep.contains("iOS Settings"), model.nextStep)
        XCTAssertFalse(model.explanation.contains("Check your network"))
        XCTAssertFalse(model.offersRetry)
    }

    func testRetriedFailureSaysItWasRetriedOnce() {
        let model = ConnectionFailureModel(failure: failure(.timeout, retried: true))
        XCTAssertTrue(model.showsRetriedNote)
        let fresh = ConnectionFailureModel(failure: failure(.timeout))
        XCTAssertFalse(fresh.showsRetriedNote)
    }

    func testDiagnosticsSummaryContainsNoHostUserOrPath() {
        let exampleHost = "192.0.2.10"
        let exampleUser = "alice"
        let examplePath = "/Users/alice/.ssh/id_ed25519"
        var summary = SafeDiagnosticSummary()
        summary.record(failure(.hostKeyChanged, hop: .jump(index: 0)), attempt: 1)
        let text = summary.summary(platform: "iOS", buildMode: "debug")
        XCTAssertFalse(text.contains(exampleHost), text)
        XCTAssertFalse(text.contains(exampleUser), text)
        XCTAssertFalse(text.contains(examplePath), text)
        XCTAssertTrue(text.contains("jump"), text)
    }

    func testSSHStageSummaryContainsOnlyFixedCategoriesAndClears() {
        var summary = SafeDiagnosticSummary()
        summary.record(failure(.unlockCancelled, hop: .jump(index: 0)), attempt: 1)
        let text = summary.summary(platform: "iOS", buildMode: "debug")
        XCTAssertTrue(text.contains("\"attempt\": 1"), text)
        XCTAssertTrue(text.contains("jump"), text)
        XCTAssertFalse(text.contains("never-contact.invalid"), text)
        XCTAssertFalse(text.contains("password_cancelled"), text)
        summary.clear()
        XCTAssertFalse(summary.summary(platform: "iOS", buildMode: "debug").contains("unlock"))
    }

    func testDiagnosticsSummaryIsBounded() {
        var summary = SafeDiagnosticSummary()
        for attempt in 1...20 {
            summary.record(failure(.timeout), attempt: attempt)
        }
        let text = summary.summary(platform: "iOS", buildMode: "debug")
        XCTAssertEqual(text.components(separatedBy: "\"attempt\"").count - 1, 12, text)
    }

    func testPrimaryActionPerClass() {
        XCTAssertEqual(ConnectionFailureModel(failure: failure(.hostKeyChanged)).primaryAction, .reviewHostKey)
        XCTAssertEqual(ConnectionFailureModel(failure: failure(.hostKeyUntrusted)).primaryAction, .reviewHostKey)
        XCTAssertEqual(ConnectionFailureModel(failure: failure(.authRejected)).primaryAction, .editSignIn)
        XCTAssertEqual(ConnectionFailureModel(failure: failure(.dns)).primaryAction, .retry)
        XCTAssertEqual(ConnectionFailureModel(failure: failure(.unlockCancelled)).primaryAction, .retry)
        XCTAssertEqual(ConnectionFailureModel(failure: failure(.channelRefused, stage: .channel)).primaryAction, .retry)
        XCTAssertEqual(ConnectionFailureModel(failure: failure(.passwordUnavailable, hop: .jump(index: 0))).primaryAction, .setJumpPassword)
        XCTAssertEqual(ConnectionFailureModel(identityProblem: .jumpKeyMissing(index: 0)).primaryAction, .chooseJumpHostKey)
        XCTAssertEqual(ConnectionFailureModel(identityProblem: .targetKeyMissing(viaJump: true)).primaryAction, .chooseServerKey)
        XCTAssertNil(ConnectionFailureModel.notificationsNotAllowed.primaryAction)
        XCTAssertEqual(FailurePrimaryAction.reviewHostKey.title, "Review host key")
        XCTAssertEqual(FailurePrimaryAction.editSignIn.title, "Edit sign-in")
        XCTAssertEqual(FailurePrimaryAction.setJumpPassword.title, "Set jump host password")
        XCTAssertEqual(FailurePrimaryAction.chooseJumpHostKey.title, "Choose jump host key")
    }
}
