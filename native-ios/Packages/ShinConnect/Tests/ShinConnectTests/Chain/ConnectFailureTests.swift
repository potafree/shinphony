import ShinConnect
import ShinKit
import ShinKitTesting
import ShinTrace
import XCTest

final class ConnectFailureTests: XCTestCase {
    private func target(_ cause: ConnectCause, _ stage: ConnectStage = .session) -> ConnectFailure {
        ConnectFailure(hop: .target, stage: stage, cause: cause)
    }

    private func jump(_ cause: ConnectCause, index: Int = 0) -> ConnectFailure {
        ConnectFailure(hop: .jump(index: index), stage: .session, cause: cause)
    }

    func testSocketErrorsNameDnsRefusedResetUnreachable() {
        XCTAssertEqual(ConnectCause.socket(errno: nil, message: "Failed host lookup: 'nope.invalid'"), .dns)
        XCTAssertEqual(ConnectCause.socket(errno: 8, message: "nodename nor servname provided"), .dns)
        XCTAssertEqual(ConnectCause.socket(errno: 61, message: "refused"), .refused)
        XCTAssertEqual(ConnectCause.socket(errno: 111, message: "refused"), .refused)
        XCTAssertEqual(ConnectCause.socket(errno: 54, message: "reset"), .reset)
        XCTAssertEqual(ConnectCause.socket(errno: 104, message: "reset"), .reset)
        XCTAssertEqual(ConnectCause.socket(errno: 65, message: "no route"), .unreachable)
        XCTAssertEqual(ConnectCause.socket(errno: 60, message: "x"), .timeout)
        XCTAssertEqual(ConnectCause.socket(errno: 9999, message: "x"), .unreachable)
    }

    func testABareOSErrorFromConnectIsClassifiedToo() {
        let cause = ConnectCause.socket(errno: 54, message: "Connection reset by peer")
        XCTAssertEqual(cause, .reset)
        XCTAssertEqual(target(cause).code, "reset")
        XCTAssertTrue(target(cause).isTransient)
        XCTAssertEqual(ConnectCause.socket(errno: nil, message: "Connection reset by peer"), .reset)
    }

    func testTheJumpStagePrefixesTheCode() {
        XCTAssertEqual(jump(.reset).code, "jump_reset")
        XCTAssertEqual(jump(.kexFailed, index: 1).code, "jump_kex_failed")
        XCTAssertEqual(ConnectFailure(hop: .jump(index: 0), stage: .channel, cause: .channelRefused).code,
                       "channel_refused")
        XCTAssertEqual(target(.reset).code, "reset")
    }

    func testJumpHostSshFailuresAreJumpCauses() {
        let failure = JumpTargetFailure(kind: .connectionRefused, detail: .readable("d")).connectFailure(jumpIndex: 0)
        XCTAssertEqual(failure.code, "jump_refused")
        XCTAssertEqual(failure.hop, .jump(index: 0))
        XCTAssertEqual(JumpTargetFailureKind.allCases.map(\.cause),
                       [.sshMissing, .authRejected, .hostKeyUntrusted, .dns, .refused, .unreachable, .other])
    }

    func testOnlyTransientCausesBeforeSignIn() {
        XCTAssertTrue(target(.timeout).isTransient)
        XCTAssertTrue(jump(.kexFailed).isTransient)
        XCTAssertTrue(target(.closed).isTransient)
        XCTAssertTrue(target(.reset).isTransient)
        XCTAssertFalse(target(.authTimeout).isTransient)
        XCTAssertFalse(target(.authRejected).isTransient)
        XCTAssertFalse(target(.hostKeyChanged).isTransient)
        XCTAssertFalse(target(.unlockCancelled).isTransient)
        XCTAssertFalse(target(.refused).isTransient)
        XCTAssertFalse(target(.reset, .channel).isTransient)
        XCTAssertFalse(target(.timeout, .sftp).isTransient)
    }

    func testEveryCauseNamesItselfNeverTheGenericSentence() {
        let codes = ConnectCause.allCases.map(\.code)
        XCTAssertEqual(Set(codes).count, codes.count)
        XCTAssertFalse(codes.contains(""))
        let classified: [ConnectCause] = [
            .socket(errno: nil, message: "Failed host lookup: 'x'"), .socket(errno: 61, message: "refused"),
            .socket(errno: 54, message: "reset"), .socket(errno: 65, message: "no route"),
            ConnectCause(unlock: .cancelled)!, ConnectCause(unlock: .unavailable)!,
            ConnectCause(unlock: .interrupted)!, ConnectCause(sftpStatus: 3, message: "Permission denied"),
        ] + JumpTargetFailureKind.allCases.filter { $0 != .unknown }.map(\.cause)
        XCTAssertFalse(classified.contains(.other))
    }

    func testFaceIDReadsAsFaceID() {
        XCTAssertNil(ConnectCause(unlock: .unlocked))
        XCTAssertEqual(ConnectCause(unlock: .cancelled), .unlockCancelled)
        XCTAssertEqual(ConnectCause(unlock: .unavailable), .unlockUnavailable)
        XCTAssertEqual(ConnectCause(unlock: .interrupted), .unlockInterrupted)
        for hop in [HopScope.target, .jump(index: 0)] {
            let failure = ConnectFailure(hop: hop, stage: .session, cause: .unlockCancelled)
            XCTAssertEqual(failure.code, "face_id_cancelled")
            XCTAssertTrue(failure.isLocal)
            XCTAssertNotEqual(failure.cause, .authRejected)
        }
        XCTAssertFalse(target(.authRejected).isLocal)
    }

    func testJumpStageCausesSayJumpHost() {
        let failure = jump(.kexFailed)
        XCTAssertTrue(failure.isJump)
        XCTAssertEqual(failure.traceStage, "jump")
        XCTAssertFalse(target(.kexFailed).isJump)
        XCTAssertEqual(target(.kexFailed).traceStage, "target")
        XCTAssertEqual(target(.sftpFailed, .sftp).traceStage, "sftp")
        XCTAssertEqual(ConnectFailure(hop: .jump(index: 0), stage: .channel, cause: .channelRefused).traceStage,
                       "channel")
    }

    func testARetriedFailureSaysItWasRetried() {
        let failure = target(.reset)
        XCTAssertFalse(failure.retried)
        let retried = failure.markedRetried()
        XCTAssertTrue(retried.retried)
        XCTAssertEqual(retried.cause, failure.cause)
        XCTAssertEqual(retried.hop, failure.hop)
        XCTAssertNotEqual(retried, failure)
    }

    func testChannelSftpStatusCodes() {
        XCTAssertEqual(ConnectCause(sftpStatus: 3, message: "Permission denied"), .sftpPermission)
        XCTAssertEqual(ConnectCause(sftpStatus: 2, message: "No such file"), .sftpMissing)
        XCTAssertEqual(ConnectCause(sftpStatus: 4, message: "Failure"), .sftpFailed)
        XCTAssertEqual(ConnectCause(sftpStatus: 4, message: "No space left on device"), .sftpNoSpace)
    }

    func testOneRecordPerFailureWithFlowStageCauseAttempt() {
        let sink = RecordingTraceSink()
        jump(.kexFailed).record(into: sink, flow: .hookPage, attempt: 1, retrying: true)
        target(.authRejected).record(into: sink, flow: .terminal, attempt: 2, retrying: false)
        XCTAssertEqual(sink.entries, [
            .stopped(.retry, reason: ConnectTraceReason.sshFailed, data: [
                "flow": .string("hook_page"), "stage": .string("jump"), "cause": .string("jump_kex_failed"),
                "attempt": .int(1),
            ]),
            .stopped(.fail, reason: ConnectTraceReason.sshFailed, data: [
                "flow": .string("terminal"), "stage": .string("target"), "cause": .string("auth_rejected"),
                "attempt": .int(2),
            ]),
        ])
    }

    func testEveryTraceReasonIsInShinTracesList() {
        let known = Set(TapReason.allCases.map(\.rawValue))
        for reason in ConnectTraceReason.allCases {
            XCTAssertTrue(known.contains("\(reason.step.rawValue).\(reason.code)"), "\(reason)")
        }
        XCTAssertEqual(ConnectFlow.allCases.map(\.code),
                       ["terminal", "picker", "hook_page", "notification_setup", "upload", "other"])
    }
}
