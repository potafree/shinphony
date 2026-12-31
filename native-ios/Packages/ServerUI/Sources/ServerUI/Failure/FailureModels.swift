import Foundation
import ShinConnect
import ShinKit
import ShinL10n

public enum ConnectionFailureClass: String, Sendable, Hashable, CaseIterable {
    case hostKey
    case signIn
    case network
    case onThisDevice
    case afterSignIn

    public var label: String {
        switch self {
        case .hostKey: L10n.Server.classHostKey
        case .signIn: L10n.Server.classSignIn
        case .network: L10n.Server.classNetwork
        case .onThisDevice: L10n.Server.classOnThisDevice
        case .afterSignIn: L10n.Server.classAfterSignIn
        }
    }
}

public enum FailurePrimaryAction: String, Sendable, Hashable, CaseIterable {
    case retry
    case reviewHostKey
    case editSignIn
    case setJumpPassword
    case chooseJumpHostKey
    case chooseServerKey

    public var title: String {
        switch self {
        case .retry: L10n.Common.retry
        case .reviewHostKey: L10n.Server.actionReviewHostKey
        case .editSignIn: L10n.Server.actionEditSignIn
        case .setJumpPassword: L10n.Server.actionSetJumpPassword
        case .chooseJumpHostKey: L10n.Server.actionChooseJumpHostKey
        case .chooseServerKey: L10n.Server.actionChooseServerKey
        }
    }

    public var accessibilityIdentifier: String {
        switch self {
        case .retry: "failure-page.retry"
        case .reviewHostKey: "failure-page.review-host-key"
        case .editSignIn: "failure-page.edit-sign-in"
        case .setJumpPassword: "failure-page.set-jump-password"
        case .chooseJumpHostKey: "failure-page.choose-jump-host-key"
        case .chooseServerKey: "failure-page.choose-server-key"
        }
    }
}

public struct ConnectionFailureModel: Sendable, Hashable {
    public let title: String
    public let explanation: String
    public let nextStep: String
    public let hopLabel: String
    public let failureClass: ConnectionFailureClass
    public let code: String
    public let isLocal: Bool
    public let offersRetry: Bool
    public let offersSetJumpPassword: Bool
    public let primaryAction: FailurePrimaryAction?
    public let showsRetriedNote: Bool
    public let diagnosticsSummary: String

    public init(
        title: String,
        explanation: String,
        nextStep: String,
        hopLabel: String,
        failureClass: ConnectionFailureClass,
        code: String,
        isLocal: Bool,
        offersRetry: Bool,
        offersSetJumpPassword: Bool = false,
        primaryAction: FailurePrimaryAction? = nil,
        showsRetriedNote: Bool = false,
        diagnosticsSummary: String = ""
    ) {
        self.title = title
        self.explanation = explanation
        self.nextStep = nextStep
        self.hopLabel = hopLabel
        self.failureClass = failureClass
        self.code = code
        self.isLocal = isLocal
        self.offersRetry = offersRetry
        self.offersSetJumpPassword = offersSetJumpPassword
        self.primaryAction = primaryAction
        self.showsRetriedNote = showsRetriedNote
        self.diagnosticsSummary = diagnosticsSummary
    }

    public static var notificationsNotAllowed: ConnectionFailureModel {
        var summary = SafeDiagnosticSummary()
        summary.recordEvent(area: "notifications", state: "notAllowed")
        return ConnectionFailureModel(
            title: L10n.Server.failNotificationsTitle,
            explanation: L10n.Server.failNotificationsBody,
            nextStep: L10n.Server.failNotificationsNext,
            hopLabel: L10n.Server.thisDevice,
            failureClass: .onThisDevice,
            code: "notifications_not_allowed",
            isLocal: true,
            offersRetry: false,
            diagnosticsSummary: summary.summary(platform: "iOS", buildMode: "debug"))
    }

    public init(failure: ConnectFailure) {
        let hopLabel = Self.hopLabel(for: failure.hop)
        let who = Self.who(for: failure.hop)
        let capitalizedWho = Self.capitalized(who)
        let isJump: Bool
        switch failure.hop {
        case .target: isJump = false
        case .jump: isJump = true
        }
        let busy = L10n.Server.busyNote

        if isJump, failure.cause == .passwordUnavailable {
            self.init(
                title: L10n.Server.failJumpPasswordTitle,
                explanation: L10n.Server.failJumpPasswordBody,
                nextStep: L10n.Server.failJumpPasswordNext,
                hopLabel: hopLabel,
                failureClass: .signIn,
                code: failure.code,
                isLocal: true,
                offersRetry: true,
                offersSetJumpPassword: true,
                primaryAction: .setJumpPassword,
                showsRetriedNote: failure.retried,
                diagnosticsSummary: Self.summaryText(for: failure))
            return
        }

        let title: String
        let explanation: String
        let nextStep: String
        let failureClass: ConnectionFailureClass
        let offersRetry: Bool
        switch failure.cause {
        case .dns:
            title = L10n.Server.failNameNotFoundTitle
            explanation = L10n.Server.failNameNotFoundBody(capitalizedWho)
            nextStep = L10n.Server.failNameNotFoundNext
            failureClass = .network
            offersRetry = true
        case .refused:
            title = L10n.Server.failRefusedTitle
            explanation = L10n.Server.failRefusedBody(capitalizedWho)
            nextStep = L10n.Server.failRefusedNext
            failureClass = .network
            offersRetry = true
        case .unreachable:
            title = L10n.Server.failCannotReachTitle(who)
            explanation = L10n.Server.failCannotReachBody(who)
            nextStep = L10n.Server.failCannotReachNext
            failureClass = .network
            offersRetry = true
        case .reset:
            title = L10n.Server.failResetTitle
            explanation = L10n.Server.failResetBody(capitalizedWho, busy)
            nextStep = L10n.Server.retryInAMoment
            failureClass = .network
            offersRetry = true
        case .closed:
            title = L10n.Server.failClosedTitle
            explanation = L10n.Server.failClosedBody(capitalizedWho, busy)
            nextStep = L10n.Server.retryInAMoment
            failureClass = .network
            offersRetry = true
        case .kexFailed:
            title = L10n.Server.failHandshakeTitle
            explanation = L10n.Server.failHandshakeBody(who, busy)
            nextStep = L10n.Server.failHandshakeNext
            failureClass = .network
            offersRetry = true
        case .timeout:
            title = L10n.Server.failTimeoutTitle
            explanation = L10n.Server.failTimeoutBody(capitalizedWho)
            nextStep = L10n.Server.failTimeoutNext
            failureClass = .network
            offersRetry = true
        case .authTimeout:
            title = L10n.Server.failAuthTimeoutTitle
            explanation = L10n.Server.failAuthTimeoutBody(who)
            nextStep = L10n.Server.retryWhenReady
            failureClass = .signIn
            offersRetry = true
        case .hostKeyChanged:
            title = L10n.Server.failHostKeyChangedTitle
            explanation = L10n.Server.failHostKeyChangedBody(who)
            nextStep = L10n.Server.failHostKeyChangedNext
            failureClass = .hostKey
            offersRetry = false
        case .hostKeyUntrusted:
            title = L10n.Server.failHostKeyUntrustedTitle
            explanation = L10n.Server.failHostKeyUntrustedBody(who)
            nextStep = L10n.Server.failHostKeyUntrustedNext
            failureClass = .hostKey
            offersRetry = false
        case .hostKeySignature:
            title = L10n.Server.failSignatureTitle
            explanation = L10n.Server.failSignatureBody(who)
            nextStep = L10n.Server.failSignatureNext
            failureClass = .hostKey
            offersRetry = false
        case .authRejected:
            title = L10n.Server.failAuthRejectedTitle
            explanation = L10n.Server.failAuthRejectedBody(capitalizedWho)
            nextStep = L10n.Server.failAuthRejectedNext(who)
            failureClass = .signIn
            offersRetry = false
        case .outdatedAlgorithm:
            title = L10n.Server.failOutdatedTitle
            explanation = L10n.Server.failOutdatedBody(capitalizedWho)
            nextStep = L10n.Server.failOutdatedNext
            failureClass = .signIn
            offersRetry = false
        case .unlockCancelled:
            title = isJump ? L10n.Server.failUnlockCancelledJumpTitle : L10n.Server.failUnlockCancelledTitle
            explanation = L10n.Server.failUnlockCancelledBody
            nextStep = L10n.Server.retryWhenReady
            failureClass = .onThisDevice
            offersRetry = true
        case .unlockUnavailable:
            title = L10n.Server.failUnlockUnavailableTitle
            explanation = L10n.Server.failUnlockUnavailableBody
            nextStep = L10n.Server.failUnlockUnavailableNext
            failureClass = .onThisDevice
            offersRetry = true
        case .unlockInterrupted:
            title = L10n.Server.failUnlockUnfinishedTitle
            explanation = L10n.Server.failUnlockUnfinishedBody
            nextStep = L10n.Server.failUnlockUnfinishedNext
            failureClass = .onThisDevice
            offersRetry = true
        case .passwordUnavailable:
            title = L10n.Server.failSavedPasswordTitle
            explanation = L10n.Server.failSavedPasswordBody
            nextStep = L10n.Server.failSavedPasswordNext
            failureClass = .signIn
            offersRetry = true
        case .keyUnavailable:
            title = L10n.Server.failKeyUnavailableTitle
            explanation = L10n.Server.failKeyUnavailableBody(who)
            nextStep = L10n.Server.chooseAnotherKey
            failureClass = .signIn
            offersRetry = true
        case .privateKey:
            title = L10n.Server.failKeyUnusableTitle
            explanation = L10n.Server.failKeyUnusableBody(who)
            nextStep = L10n.Server.chooseAnotherKey
            failureClass = .signIn
            offersRetry = false
        case .signerFailed:
            title = L10n.Server.failSigningTitle
            explanation = L10n.Server.failSigningBody(who)
            nextStep = L10n.Server.unlockAndRetry
            failureClass = .signIn
            offersRetry = true
        case .sshMissing:
            title = L10n.Server.failSshMissingTitle
            explanation = isJump
                ? L10n.Server.failSshMissingJumpBody
                : L10n.Server.failSshMissingBody
            nextStep = isJump
                ? L10n.Server.installOpenSshOnJump
                : L10n.Server.checkSshSetup
            failureClass = .signIn
            offersRetry = false
        case .channelRefused:
            title = L10n.Server.failChannelTitle
            explanation = L10n.Server.failChannelBody(capitalizedWho)
            nextStep = L10n.Server.retryRepeatCheck
            failureClass = .afterSignIn
            offersRetry = false
        case .sftpPermission:
            title = L10n.Server.failPermissionTitle
            explanation = L10n.Server.failPermissionBody
            nextStep = L10n.Server.failPermissionNext
            failureClass = .afterSignIn
            offersRetry = false
        case .sftpMissing:
            title = L10n.Server.failNoFolderTitle
            explanation = L10n.Server.failNoFolderBody
            nextStep = L10n.Server.failNoFolderNext
            failureClass = .afterSignIn
            offersRetry = false
        case .sftpNoSpace:
            title = L10n.Server.failDiskFullTitle
            explanation = L10n.Server.failDiskFullBody
            nextStep = L10n.Server.failDiskFullNext
            failureClass = .afterSignIn
            offersRetry = false
        case .sftpFailed:
            title = L10n.Server.failTransferTitle
            explanation = L10n.Server.failTransferBody
            nextStep = L10n.Server.retryRepeatCheck
            failureClass = .afterSignIn
            offersRetry = false
        case .local:
            title = L10n.Server.failDeviceTitle
            explanation = L10n.Server.failDeviceBody
            nextStep = L10n.Server.unlockAndRetry
            failureClass = .onThisDevice
            offersRetry = true
        case .other:
            title = L10n.Server.failGenericTitle
            explanation = L10n.Server.failGenericBody(who)
            nextStep = L10n.Server.retryWhenReady
            failureClass = .afterSignIn
            offersRetry = false
        }

        let primaryAction: FailurePrimaryAction
        switch failureClass {
        case .hostKey: primaryAction = .reviewHostKey
        case .signIn: primaryAction = .editSignIn
        case .network, .onThisDevice, .afterSignIn: primaryAction = .retry
        }
        self.init(
            title: title,
            explanation: explanation,
            nextStep: nextStep,
            hopLabel: hopLabel,
            failureClass: failureClass,
            code: failure.code,
            isLocal: failure.isLocal,
            offersRetry: primaryAction == .retry,
            primaryAction: primaryAction,
            showsRetriedNote: failure.retried,
            diagnosticsSummary: Self.summaryText(for: failure))
    }

    public init(jumpTargetFailure: JumpTargetFailure, jumpIndex: Int) {
        let base = ConnectionFailureModel(failure: jumpTargetFailure.connectFailure(jumpIndex: jumpIndex))
        let title: String
        let explanation: String
        let nextStep: String
        switch jumpTargetFailure.kind {
        case .sshMissing:
            title = L10n.Server.jumpSshMissingTitle
            explanation = L10n.Server.jumpSshMissingBody
            nextStep = L10n.Server.installOpenSshOnJump
        case .authenticationRefused:
            title = L10n.Server.jumpAuthTitle
            explanation = L10n.Server.jumpAuthBody
            nextStep = L10n.Server.jumpAuthNext
        case .hostKey:
            title = L10n.Server.jumpHostKeyTitle
            explanation = L10n.Server.jumpHostKeyBody
            nextStep = L10n.Server.jumpHostKeyNext
        case .unresolved:
            title = L10n.Server.jumpNameTitle
            explanation = L10n.Server.jumpNameBody
            nextStep = L10n.Server.jumpNameNext
        case .connectionRefused:
            title = L10n.Server.jumpRefusedTitle
            explanation = L10n.Server.jumpRefusedBody
            nextStep = L10n.Server.jumpRefusedNext
        case .unreachable:
            title = L10n.Server.jumpUnreachableTitle
            explanation = L10n.Server.jumpUnreachableBody
            nextStep = L10n.Server.jumpUnreachableNext
        case .unknown:
            title = L10n.Server.jumpCouldNotReachTitle
            explanation = L10n.Server.jumpCouldNotReachBody
            nextStep = L10n.Server.jumpCouldNotReachNext
        }
        self.init(
            title: title,
            explanation: explanation,
            nextStep: nextStep,
            hopLabel: base.hopLabel,
            failureClass: base.failureClass == .hostKey ? .hostKey : base.failureClass,
            code: base.code,
            isLocal: false,
            offersRetry: base.offersRetry,
            primaryAction: base.primaryAction,
            showsRetriedNote: base.showsRetriedNote,
            diagnosticsSummary: base.diagnosticsSummary)
    }

    public init(identityProblem: IdentityProblem) {
        switch identityProblem {
        case let .jumpKeyMissing(index):
            self.init(
                title: L10n.Server.failJumpKeyTitle,
                explanation: L10n.Server.failJumpKeyBody(index + 1),
                nextStep: L10n.Server.failJumpKeyNext,
                hopLabel: L10n.Server.hopJumpHost(index + 1),
                failureClass: .signIn,
                code: "jump_key_missing",
                isLocal: true,
                offersRetry: false,
                primaryAction: .chooseJumpHostKey,
                diagnosticsSummary: SafeDiagnosticSummary().summary(platform: "iOS", buildMode: "debug"))
        case let .targetKeyMissing(viaJump):
            self.init(
                title: L10n.Server.failServerKeyTitle,
                explanation: viaJump
                    ? L10n.Server.failServerKeyViaJumpBody
                    : L10n.Server.failServerKeyBody,
                nextStep: L10n.Server.failServerKeyNext,
                hopLabel: L10n.Server.hopServer,
                failureClass: .signIn,
                code: "target_key_missing",
                isLocal: true,
                offersRetry: false,
                primaryAction: .chooseServerKey,
                diagnosticsSummary: SafeDiagnosticSummary().summary(platform: "iOS", buildMode: "debug"))
        }
    }

    private static func summaryText(for failure: ConnectFailure) -> String {
        var summary = SafeDiagnosticSummary()
        summary.record(failure, attempt: 1)
        return summary.summary(platform: "iOS", buildMode: "debug")
    }

    private static func hopLabel(for hop: HopScope) -> String {
        switch hop {
        case .target: L10n.Server.hopServer
        case let .jump(index): L10n.Server.hopJumpHost(index + 1)
        }
    }

    private static func who(for hop: HopScope) -> String {
        switch hop {
        case .target: L10n.Server.whoServer
        case .jump: L10n.Server.whoJumpHost
        }
    }

    private static func capitalized(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.uppercased() + text.dropFirst()
    }
}

public struct SafeDiagnosticSummary: Sendable, Hashable {
    private struct SSHEvent: Sendable, Hashable {
        let attempt: Int
        let stage: String
        let role: String
    }

    private struct DiagnosticEvent: Sendable, Hashable {
        let area: String
        let state: String
    }

    private var sshEvents: [SSHEvent] = []
    private var events: [DiagnosticEvent] = []

    public init() {}

    public mutating func record(_ failure: ConnectFailure, attempt: Int) {
        let role: String
        switch failure.hop {
        case .target: role = "target"
        case .jump: role = "jump"
        }
        sshEvents.append(SSHEvent(attempt: attempt, stage: failure.stage.rawValue, role: role))
        if sshEvents.count > 12 { sshEvents.removeFirst(sshEvents.count - 12) }
    }

    public mutating func recordEvent(area: String, state: String) {
        events.append(DiagnosticEvent(area: area, state: state))
        if events.count > 12 { events.removeFirst(events.count - 12) }
    }

    public mutating func clear() {
        sshEvents.removeAll()
        events.removeAll()
    }

    public func summary(platform: String, buildMode: String) -> String {
        func quoted(_ text: String) -> String {
            let escaped = text
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
                .replacingOccurrences(of: "\n", with: "\\n")
            return "\"\(escaped)\""
        }
        var lines: [String] = []
        lines.append("{")
        lines.append("  \"format\": \"shinphony-support-v1\",")
        lines.append("  \"platform\": \(quoted(platform)),")
        lines.append("  \"buildMode\": \(quoted(buildMode)),")
        if sshEvents.isEmpty {
            lines.append("  \"sshAttempts\": [],")
        } else {
            lines.append("  \"sshAttempts\": [")
            for (index, event) in sshEvents.enumerated() {
                lines.append("    {")
                lines.append("      \"attempt\": \(event.attempt),")
                lines.append("      \"stage\": \(quoted(event.stage)),")
                lines.append("      \"role\": \(quoted(event.role))")
                lines.append(index == sshEvents.count - 1 ? "    }" : "    },")
            }
            lines.append("  ],")
        }
        if events.isEmpty {
            lines.append("  \"events\": [],")
        } else {
            lines.append("  \"events\": [")
            for (index, event) in events.enumerated() {
                lines.append("    {")
                lines.append("      \"area\": \(quoted(event.area)),")
                lines.append("      \"state\": \(quoted(event.state))")
                lines.append(index == events.count - 1 ? "    }" : "    },")
            }
            lines.append("  ],")
        }
        lines.append("  \"pairingFailures\": [],")
        lines.append("  \"hookChecks\": [],")
        lines.append("  \"liveActivity\": []")
        lines.append("}")
        return lines.joined(separator: "\n")
    }
}
