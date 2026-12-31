import Foundation
import ShinPairing
import XCTest
@testable import OnboardingUI

final class PairingFlowModelTests: XCTestCase {
    private func candidate() -> PairingCandidate {
        PairingCandidate(name: "Studio", username: "yuki", address: "studio.local", port: 22,
                         pins: ["SHA256:abc"], sasCode: "749286")
    }

    func testInstallToScanToConfirmToConnectedNextAndBack() {
        let model = PairingFlowModel()
        XCTAssertEqual(model.step, .install)
        XCTAssertTrue(model.goToScan())
        XCTAssertEqual(model.step, .scan)
        XCTAssertTrue(model.begin(candidate: candidate(), entry: .scan))
        XCTAssertEqual(model.step, .confirm)
        XCTAssertEqual(model.candidate?.name, "Studio")
        XCTAssertTrue(model.succeed(ConnectedComputer(id: "s1", name: "Studio", username: "yuki", address: "studio.local", port: 22)))
        XCTAssertEqual(model.step, .connected)
        XCTAssertTrue(model.back())
        XCTAssertEqual(model.step, .confirm)
        XCTAssertTrue(model.back())
        XCTAssertEqual(model.step, .scan)
        XCTAssertTrue(model.back())
        XCTAssertEqual(model.step, .install)
        XCTAssertFalse(model.back())
    }

    func testInstallToPastePickAndBack() {
        let model = PairingFlowModel()
        XCTAssertTrue(model.goToPastePick())
        XCTAssertEqual(model.step, .pastePick)
        XCTAssertTrue(model.back())
        XCTAssertEqual(model.step, .install)
    }

    func testInvalidTransitionsAreRefused() {
        let model = PairingFlowModel()
        XCTAssertFalse(model.begin(candidate: candidate(), entry: .scan))
        XCTAssertFalse(model.succeed(ConnectedComputer(id: "s1", name: "S", username: "u", address: "h", port: 22)))
        XCTAssertFalse(model.openNotificationSettings())
        XCTAssertEqual(model.step, .install)
    }

    func testErrorStateStaysOnTheStepAndClearsOnSuccess() {
        let model = PairingFlowModel()
        _ = model.goToScan()
        model.fail(message: "This pairing code is not valid.", diagnostic: nil)
        XCTAssertEqual(model.step, .scan)
        XCTAssertEqual(model.errorMessage, "This pairing code is not valid.")
        XCTAssertTrue(model.begin(candidate: candidate(), entry: .scan))
        XCTAssertNil(model.errorMessage)
    }

    func testNotificationSettingsReturnGoesBackToConnectedFlowM32() {
        let model = PairingFlowModel()
        _ = model.goToScan()
        _ = model.begin(candidate: candidate(), entry: .scan)
        _ = model.succeed(ConnectedComputer(id: "s1", name: "Studio", username: "yuki", address: "studio.local", port: 22))
        XCTAssertTrue(model.openNotificationSettings())
        XCTAssertEqual(model.step, .notificationHandoff)
        XCTAssertTrue(model.returnFromNotificationSettings())
        XCTAssertEqual(model.step, .connected)
    }

    func testWindowsCommandSwitchStartsOnGivenPlatform() {
        let posix = PairingFlowModel()
        XCTAssertEqual(posix.installCommand, PairingFlowModel.posixInstallCommand)
        posix.windowsCommand = true
        XCTAssertEqual(posix.installCommand, PairingFlowModel.windowsInstallCommand)
        let windowsFirst = PairingFlowModel(startsWithWindowsCommand: true)
        XCTAssertEqual(windowsFirst.installCommand, PairingFlowModel.windowsInstallCommand)
        XCTAssertTrue(PairingFlowModel.posixInstallCommand.contains("shinphony.app/pair"))
        XCTAssertTrue(PairingFlowModel.windowsInstallCommand.contains("pair.ps1"))
    }

    func testPairIntentDropsNotificationButtonAndStartedFlagSticks() {
        let withIntent = PairingFlowModel(pairNotificationRequested: true)
        XCTAssertFalse(withIntent.showsNotificationButton)
        let normal = PairingFlowModel()
        XCTAssertTrue(normal.showsNotificationButton)
        normal.markNotificationsStarted()
        XCTAssertTrue(normal.notificationsStarted)
        XCTAssertFalse(normal.showsNotificationButton)
    }

    func testReviewValidationBlocksSpacesBadPortAndLongName() {
        XCTAssertNotNil(PairingReviewValidator.addressProblem("bad host.local"))
        XCTAssertNotNil(PairingReviewValidator.addressProblem("a/b"))
        XCTAssertNotNil(PairingReviewValidator.addressProblem(""))
        XCTAssertNil(PairingReviewValidator.addressProblem("studio.local"))
        XCTAssertNotNil(PairingReviewValidator.portProblem("0"))
        XCTAssertNotNil(PairingReviewValidator.portProblem("70000"))
        XCTAssertNil(PairingReviewValidator.portProblem("22"))
        XCTAssertNotNil(PairingReviewValidator.nameProblem(String(repeating: "a", count: 81)))
        XCTAssertNil(PairingReviewValidator.nameProblem("Studio"))
    }

    func testUserValidationAndPlainComputerDomain() {
        XCTAssertEqual(PairingReviewValidator.userProblem(""), "Use a user of 1–64 characters")
        XCTAssertEqual(PairingReviewValidator.userProblem("a\tb"), "No control characters")
        XCTAssertNil(PairingReviewValidator.userProblem("yuki"))
        XCTAssertEqual(PairingUser.plainUser("STUDIO\\yuki", computerNames: ["Studio"]), "yuki")
        XCTAssertEqual(PairingUser.plainUser("CORP\\yuki", computerNames: ["Studio"]), "CORP\\yuki")
    }

    func testUpdateSasCodePreservesCandidateFields() {
        let model = PairingFlowModel()
        _ = model.goToScan()
        let initial = PairingCandidate(name: "Studio", username: "yuki", address: "studio.local", port: 2222,
                                       pins: ["SHA256:abc", "SHA256:def"], sasCode: nil)
        XCTAssertTrue(model.begin(candidate: initial, entry: .scan))
        XCTAssertNil(model.candidate?.sasCode)

        model.updateSasCode("749286")
        XCTAssertEqual(model.candidate?.sasCode, "749286")
        XCTAssertEqual(model.candidate?.groupedSasCode, "749 286")
        XCTAssertEqual(model.candidate?.name, "Studio")
        XCTAssertEqual(model.candidate?.username, "yuki")
        XCTAssertEqual(model.candidate?.address, "studio.local")
        XCTAssertEqual(model.candidate?.port, 2222)
        XCTAssertEqual(model.candidate?.pins, ["SHA256:abc", "SHA256:def"])
    }
}

final class PairingLinkParserTests: XCTestCase {
    private let now: Int64 = 1_700_000_000_000

    private func b64url(_ bytes: [UInt8]) -> String {
        Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private func link(expires: Int64, host: String = "ssh-pair", scheme: String = "shinphony") -> String {
        let json = "{\"v\":1,\"id\":\"\(b64url((0..<16).map { UInt8($0) }))\",\"secret\":\"\(b64url((0..<32).map { UInt8($0 * 3) }))\",\"expires\":\(expires),\"mode\":\"qr\",\"helloHash\":\"\(b64url((0..<32).map { UInt8($0 * 7) }))\"}"
        return "\(scheme)://\(host)#\(b64url(Array(json.utf8)))"
    }

    func testValidShinphonySshPairLinkParses() {
        switch PairingLinkParser.parse(link(expires: now + 60_000), nowMilliseconds: now) {
        case .success(let invitation):
            XCTAssertEqual(invitation.mode, .qr)
        case .failure(let error):
            XCTFail("valid link rejected: \(error)")
        }
    }

    func testWrongSchemeOrHostIsAnInvalidLinkWithClearMessage() {
        // Wrong host on a shinphony:// link is a bad link; a foreign scheme is not a pairing code at all.
        switch PairingLinkParser.parse(link(expires: now + 60_000, host: "other"), nowMilliseconds: now) {
        case .success: XCTFail("bad link accepted")
        case .failure(let error):
            XCTAssertEqual(error, .invalidInvitation(.badLink))
            let message = PairingLinkParser.message(for: error)
            XCTAssertTrue(message.contains("not valid"), message)
            XCTAssertTrue(message.contains("."), message)
        }
        switch PairingLinkParser.parse(link(expires: now + 60_000, scheme: "https"), nowMilliseconds: now) {
        case .success: XCTFail("foreign-scheme link accepted")
        case .failure(let error):
            XCTAssertTrue(PairingLinkParser.message(for: error).contains("not valid"))
        }
    }

    func testMalformedAndExpiredLinksAreRejected() {
        switch PairingLinkParser.parse("shinphony://ssh-pair#not-base64-json!!!", nowMilliseconds: now) {
        case .success: XCTFail("malformed accepted")
        case .failure(let error): XCTAssertEqual(error, .invalidInvitation(.badLink))
        }
        switch PairingLinkParser.parse("not a link at all", nowMilliseconds: now) {
        case .success: XCTFail("garbage accepted")
        case .failure: break
        }
        switch PairingLinkParser.parse(link(expires: now - 1_000), nowMilliseconds: now) {
        case .success: XCTFail("expired accepted")
        case .failure(let error): XCTAssertEqual(error, .invalidInvitation(.expired))
        }
    }
}

final class PairingErrorMessageTests: XCTestCase {
    private let codes = [
        "untrusted_pairing_helper", "release_download_failed", "invalid_release_origin",
        "invalid_release_target", "release_too_large", "release_manifest_too_large",
        "release_expired_or_downgraded", "artifact_mismatch", "unsupported_platform"
    ]

    func testEveryCodeIsOneSentenceWithNextStepAndNeverTheCode() {
        for code in codes {
            let described = PairingErrorMessage.describe(code)
            XCTAssertFalse(described.message.contains(code), code)
            XCTAssertFalse(described.message.contains("_"), code)
            XCTAssertGreaterThan(described.message.components(separatedBy: ". ").count, 1, code)
        }
    }

    func testReleaseFailuresKeepAllowlistedSummaryNames() {
        XCTAssertEqual(PairingErrorMessage.diagnostic(forCode: "untrusted_pairing_helper"), .untrustedHelper)
        XCTAssertEqual(PairingErrorMessage.diagnostic(forCode: "artifact_mismatch"), .unverifiedRelease)
        XCTAssertEqual(PairingErrorMessage.diagnostic(forCode: "release_expired_or_downgraded"), .expiredRelease)
        XCTAssertEqual(PairingErrorMessage.diagnostic(forCode: "unsupported_platform"), .unsupportedPlatform)
    }

    func testSentenceAlreadyWrittenForUserPassesThrough() {
        let described = PairingErrorMessage.describe("The host does not match the scanned code")
        XCTAssertEqual(described.message, "The host does not match the scanned code")
        XCTAssertNil(described.diagnostic)
    }

    func testUnknownCodeStillGetsNextStepNotTheCode() {
        let described = PairingErrorMessage.describe("ssh_pair_something_new")
        XCTAssertFalse(described.message.contains("ssh_pair_something_new"))
        XCTAssertTrue(described.message.contains("Pair again"))
        XCTAssertNil(described.diagnostic)
    }

    func testPlatformRefusalKeepsItsOwnLine() {
        let described = PairingErrorMessage.describe(error: PairingPlatformError(code: "biometry_cancelled", message: nil))
        XCTAssertEqual(described.message, "Unlock your device and retry.")
        let withMessage = PairingErrorMessage.describe(error: PairingPlatformError(code: "x", message: "Face ID said no. Try again."))
        XCTAssertEqual(withMessage.message, "Face ID said no. Try again.")
    }

    func testNoSecureEnclaveSentenceAndSummaryNamesNoCodeHashOrPath() {
        let described = PairingErrorMessage.describe(error: PairingPlatformError(code: "secure_enclave_unavailable", message: nil))
        XCTAssertEqual(described.message, PairingErrorMessage.noSecureEnclaveMessage)
        XCTAssertEqual(described.diagnostic, .noSecureEnclave)
        for diagnostic in PairingDiagnostic.allCases {
            XCTAssertFalse(diagnostic.summaryName.contains("_"), diagnostic.summaryName)
            XCTAssertFalse(diagnostic.summaryName.contains("/"), diagnostic.summaryName)
            XCTAssertFalse(diagnostic.summaryName.contains(":"), diagnostic.summaryName)
        }
    }

    func testURLErrorUsesOnlyCleanLocalizedDescriptionWithoutRawDebugInfo() {
        let error = URLError(.timedOut, userInfo: [
            NSLocalizedDescriptionKey: "请求超时。",
            NSURLErrorFailingURLStringErrorKey: "https://notify.potafree.net/production/v1/ssh-pair/phone",
            NSUnderlyingErrorKey: NSError(domain: "kCFErrorDomainCFNetwork", code: -1001),
        ])
        let described = PairingErrorMessage.describe(error: error)
        XCTAssertEqual(described.message, "请求超时。")
        XCTAssertNil(described.diagnostic)
        XCTAssertFalse(described.message.contains("Error Domain="))
        XCTAssertFalse(described.message.contains("UserInfo="))
        XCTAssertFalse(described.message.contains("notify.potafree.net"))
        XCTAssertFalse(described.message.contains("https://"))
        XCTAssertFalse(described.message.contains("0x"))
    }

    func testBridgedNSURLErrorWithDebugDumpFallsBackToUnknownMessage() {
        let clean = NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut, userInfo: [
            NSLocalizedDescriptionKey: "请求超时。",
            NSURLErrorFailingURLStringErrorKey: "https://notify.potafree.net/production/v1/ssh-pair/phone",
        ])
        XCTAssertEqual(PairingErrorMessage.describe(error: clean).message, "请求超时。")

        let rawDump = NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut, userInfo: [
            NSLocalizedDescriptionKey: "Error Domain=NSURLErrorDomain Code=-1001 https://notify.potafree.net/x",
        ])
        let rawDescribed = PairingErrorMessage.describe(error: rawDump)
        XCTAssertEqual(rawDescribed.message, PairingErrorMessage.unknownCodeMessage)
        XCTAssertNil(rawDescribed.diagnostic)

        let empty = NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut, userInfo: [
            NSLocalizedDescriptionKey: "   ",
        ])
        XCTAssertEqual(PairingErrorMessage.describe(error: empty).message, PairingErrorMessage.unknownCodeMessage)
    }

    func testUnknownNSErrorOrNonLocalizedErrorNeverDumpsDebugDescription() {
        let arbitrary = NSError(domain: "TestDomain", code: 42, userInfo: [
            "url": "https://notify.potafree.net/production/v1/ssh-pair/phone",
            NSUnderlyingErrorKey: NSError(domain: "Inner", code: 1),
        ])
        let described = PairingErrorMessage.describe(error: arbitrary)
        XCTAssertEqual(described.message, PairingErrorMessage.unknownCodeMessage)
        XCTAssertNil(described.diagnostic)
        XCTAssertFalse(described.message.contains("Error Domain="))
        XCTAssertFalse(described.message.contains("UserInfo="))
        XCTAssertFalse(described.message.contains("notify.potafree.net"))
        XCTAssertFalse(described.message.contains("0x"))

        enum RawTestError: Error { case opaqueTokenFailure }
        let raw = PairingErrorMessage.describe(error: RawTestError.opaqueTokenFailure)
        XCTAssertEqual(raw.message, PairingErrorMessage.unknownCodeMessage)
        XCTAssertNil(raw.diagnostic)
        XCTAssertFalse(raw.message.contains("opaqueTokenFailure"))
    }

    func testLocalizedErrorWithDebugDumpFallsBackToUnknownMessage() {
        struct LeakyLocalizedError: LocalizedError {
            let errorDescription: String?
        }
        let samples = [
            "Error Domain=NSURLErrorDomain Code=-1001",
            "UserInfo={foo=bar}",
            "Failed reaching https://notify.potafree.net/production/v1/ssh-pair/phone",
            "Failed reaching http://192.0.2.1/pair",
            "Underlying 0x600003a1b2c0 failed",
        ]
        for sample in samples {
            let described = PairingErrorMessage.describe(error: LeakyLocalizedError(errorDescription: sample))
            XCTAssertEqual(described.message, PairingErrorMessage.unknownCodeMessage, sample)
            XCTAssertNil(described.diagnostic, sample)
        }
    }

    func testBareURLErrorFallsBackToUnknownMessage() {
        let described = PairingErrorMessage.describe(error: URLError(.timedOut))
        XCTAssertEqual(described.message, PairingErrorMessage.unknownCodeMessage)
        XCTAssertNil(described.diagnostic)
        XCTAssertFalse(described.message.contains("NSURLErrorDomain"))
        XCTAssertFalse(described.message.contains("-1001"))

        let cfError = NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut, userInfo: [
            NSLocalizedDescriptionKey: "The operation couldn't be completed. (kCFErrorDomainCFNetwork error -1001.)",
        ])
        let cfDescribed = PairingErrorMessage.describe(error: cfError)
        XCTAssertEqual(cfDescribed.message, PairingErrorMessage.unknownCodeMessage)
        XCTAssertNil(cfDescribed.diagnostic)
    }
}
