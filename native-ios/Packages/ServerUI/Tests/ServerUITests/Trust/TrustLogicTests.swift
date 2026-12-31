import Foundation
import ServerUI
import ShinConnect
import ShinKit
import ShinStore
import XCTest

final class TrustLogicTests: XCTestCase {
    private func question(change: HostKeyChange = .firstSeen, hop: HopScope = .target) -> HostKeyQuestion {
        HostKeyQuestion(
            host: "192.0.2.10", port: 2222, hop: hop, algorithm: "ssh-ed25519",
            fingerprint: "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA",
            change: change)
    }

    func testHostKeyFirstSeenOffersTrust() {
        let model = HostKeyConfirmationModel(question: question(), note: .none)
        XCTAssertEqual(model.kind, .firstSeen)
        XCTAssertTrue(model.showsTrustButton)
        XCTAssertEqual(model.address, "192.0.2.10:2222")
        XCTAssertEqual(model.hopLabel, "Server")
        XCTAssertNil(model.previousFingerprint)
        XCTAssertEqual(model.fingerprint, "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA")
    }

    func testHostKeyChangedIsRefusedWithoutTrustButton() {
        let model = HostKeyConfirmationModel(
            question: question(change: .replaces(previousFingerprint: "SHA256:BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB")),
            note: .none)
        XCTAssertEqual(model.kind, .changedRefused)
        XCTAssertFalse(model.showsTrustButton)
        XCTAssertEqual(model.previousFingerprint, "SHA256:BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB")
        XCTAssertTrue(model.explanation.contains("changed"))
    }

    // MARK: - #733: a known host that shows a new key type

    func testHostKeyNewTypeNamesThePreviousTypeAndFingerprintAndOffersTrust() {
        let model = HostKeyConfirmationModel(
            question: question(change: .newType(previousAlgorithm: "ssh-ed25519",
                                                previousFingerprint: "SHA256:BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB")),
            note: .none)
        XCTAssertEqual(model.kind, .newType)
        XCTAssertTrue(model.showsTrustButton, "a new key type is never trusted without a tap")
        XCTAssertEqual(model.previousAlgorithm, "ssh-ed25519")
        XCTAssertEqual(model.previousFingerprint, "SHA256:BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB")
        XCTAssertEqual(model.fingerprint, "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA")
        XCTAssertEqual(model.title, "Host Key Type Changed")
        XCTAssertTrue(model.explanation.contains("another key type"), model.explanation)
        XCTAssertEqual(model.noteText, "")
    }

    func testBrandNewHostKeepsTheFirstSeenCopy() {
        let model = HostKeyConfirmationModel(question: question(), note: .none)
        XCTAssertEqual(model.kind, .firstSeen)
        XCTAssertNil(model.previousAlgorithm)
        XCTAssertNil(model.previousFingerprint)
        XCTAssertEqual(model.title, "Trust Host Key")
    }

    func testUnreadableKnownHostsKindAddsNoteAndStillOffersTrust() {
        let model = HostKeyConfirmationModel(question: question(), note: .recordsUnreadable)
        XCTAssertEqual(model.kind, .recordsUnreadable)
        XCTAssertTrue(model.showsTrustButton)
        XCTAssertTrue(model.noteText.contains("could not be read"))
    }

    func testJumpHopLabelNamesTheJumpHost() {
        let model = HostKeyConfirmationModel(question: question(hop: .jump(index: 0)), note: .none)
        XCTAssertEqual(model.hopLabel, "Jump host 1")
        let second = HostKeyConfirmationModel(question: question(hop: .jump(index: 1)), note: .none)
        XCTAssertEqual(second.hopLabel, "Jump host 2")
    }

    func testLocalUnlockKindsOfferExplicitRetry() {
        for cause in [ConnectCause.unlockCancelled, .unlockUnavailable, .unlockInterrupted, .passwordUnavailable] {
            let feedback = PasswordFeedback(cause: cause, hop: .target)
            XCTAssertTrue(feedback.offersRetry, "\(cause)")
            XCTAssertTrue(feedback.isLocal, "\(cause)")
            XCTAssertFalse(feedback.message.contains("refused the password"), "\(cause)")
        }
    }

    func testJumpPasswordUnavailableSaysJumpHostAndOffersToSetIt() {
        let feedback = PasswordFeedback(cause: .passwordUnavailable, hop: .jump(index: 0))
        XCTAssertTrue(feedback.message.contains("jump"))
        XCTAssertTrue(feedback.offersRetry)
        XCTAssertTrue(feedback.offersSettingJumpPassword)
        let target = PasswordFeedback(cause: .passwordUnavailable, hop: .target)
        XCTAssertFalse(target.offersSettingJumpPassword)
        XCTAssertFalse(target.message.contains("jump"))
    }

    func testAuthRejectedIsNotReportedAsALocalUnlock() {
        let feedback = PasswordFeedback(cause: .authRejected, hop: .target)
        XCTAssertFalse(feedback.isLocal)
        XCTAssertTrue(feedback.message.contains("refused"))
        XCTAssertFalse(feedback.message.contains("saved password"))
    }

    func testPasswordFeedbackClearsOnSuccess() {
        var state = PasswordFeedbackState()
        state.markFailed(PasswordFeedback(cause: .unlockCancelled, hop: .target))
        XCTAssertNotNil(state.error)
        XCTAssertTrue(state.offersRetry)
        state.markSucceeded()
        XCTAssertNil(state.error)
        XCTAssertFalse(state.offersRetry)
    }

    func testLockedSecretIsAskedAgainOnceAndThenExplained() async {
        var calls = 0
        let outcome = await SecretLoadRetry.load {
            calls += 1
            return nil
        }
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(outcome, .explained)
    }

    func testSecretThatArrivesOnTheRetryIsReady() async {
        var calls = 0
        let outcome = await SecretLoadRetry.load {
            calls += 1
            return calls == 1 ? nil : "unlocked"
        }
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(outcome, .ready("unlocked"))
    }

    func testFailingSecretReadIsExplainedNotThrown() async {
        var calls = 0
        let outcome = await SecretLoadRetry.load {
            calls += 1
            throw TrustTestError.boom
        }
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(outcome, .explained)
    }

    func testKeyboardInteractiveDraftsKeepOrderEchoAndLabels() {
        let drafts = KeyboardInteractiveDrafts.make([
            (text: "Password: ", echo: false),
            (text: "Verification code:", echo: true),
            (text: "  OTP  ", echo: false),
        ])
        XCTAssertEqual(drafts.map(\.label), ["Password", "Verification code", "OTP"])
        XCTAssertEqual(drafts.map(\.isSecret), [true, false, true])
        XCTAssertEqual(KeyboardInteractiveDrafts.answers(["pw", "123", "999"]), ["pw", "123", "999"])
    }

    func testKnownHostsRowsAreSortedByHostThenPort() {
        let entries = [
            KnownHostEntry(host: "b.example", port: 22, keyType: "ssh-ed25519", fingerprint: "SHA256:b", trustedAt: "2026-12-10T00:00:00Z"),
            KnownHostEntry(host: "a.example", port: 2222, keyType: "ssh-rsa", fingerprint: "SHA256:a22", trustedAt: "2026-12-11T00:00:00Z"),
            KnownHostEntry(host: "a.example", port: 22, keyType: "ssh-ed25519", fingerprint: "SHA256:a", trustedAt: "2026-12-09T00:00:00Z"),
        ]
        let rows = KnownHostsListModel(entries: entries).rows
        XCTAssertEqual(rows.map(\.title), ["a.example:22", "a.example:2222", "b.example:22"])
        XCTAssertEqual(rows.first?.fingerprint, "SHA256:a")
        XCTAssertEqual(rows.first?.keyType, "ssh-ed25519")
        XCTAssertEqual(rows.first?.formattedTrustedAt, "Dec 9, 2026")
        XCTAssertEqual(KnownHostRow.formattedTrustedAt("2026-12-18T10:15:00Z"), "Dec 18, 2026")
        XCTAssertEqual(KnownHostRow.formattedTrustedAt("2026-12-18T10:15:00.250Z"), "Dec 18, 2026")
        XCTAssertEqual(KnownHostRow.formattedTrustedAt("2026-12-11"), "Dec 11, 2026")
        XCTAssertEqual(KnownHostRow.formattedTrustedAt("Dec 18, 2026"), "Dec 18, 2026")
        XCTAssertTrue(KnownHostsListModel(entries: []).rows.isEmpty)
    }

    func testWrappedFingerprintSplitsIntoBalancedLines() {
        let fingerprint = "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"
        let wrapped = HostKeyFingerprintText.wrapped(fingerprint)
        let lines = wrapped.components(separatedBy: "\n")
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines.map(\.count), [25, 25])
        XCTAssertEqual(lines.joined(), fingerprint)
        let short = HostKeyFingerprintText.wrapped("SHA256:abc")
        XCTAssertEqual(short, "SHA256:abc")
    }

    func testPasswordEntryModelTitlesAndSubmitGate() {
        let use = PasswordEntryModel(protectOnly: false)
        XCTAssertEqual(use.title, "Use password")
        XCTAssertEqual(use.actionLabel, "Verify password")
        XCTAssertFalse(use.canSubmit(""))
        XCTAssertTrue(use.canSubmit("x"))
        XCTAssertTrue(use.showsSaveToggle)
        let protect = PasswordEntryModel(protectOnly: true)
        XCTAssertEqual(protect.title, "Protect password")
        XCTAssertEqual(protect.actionLabel, "Verify and protect")
        XCTAssertFalse(protect.showsSaveToggle)
        XCTAssertEqual(protect.compactActionLabel, "Verify")
    }
}

private enum TrustTestError: Error {
    case boom
}
