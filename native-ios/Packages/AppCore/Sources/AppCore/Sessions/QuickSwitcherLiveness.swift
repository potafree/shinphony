import Foundation
import ShinModels

/// Rail eligibility is computed from existing registry and accepted passive evidence only.
public enum QuickSwitcherLiveness: Equatable, Sendable {
    case activeTransport
    case verifiedLiveRemote
    case activeInRun
    case confirmedEnded
    case unavailable

    public var isEligible: Bool {
        switch self {
        case .activeTransport, .verifiedLiveRemote, .activeInRun: true
        case .confirmedEnded, .unavailable: false
        }
    }

    public static func evaluate(_ session: OpenSession, serverIDs: Set<String>,
                                treeStore: HerdrTreeStore,
                                verifiedTargets: [RemoteSessionTarget] = []) -> Self {
        guard !session.isPlaceholder, !session.userDisconnected, serverIDs.contains(session.serverID),
              !session.inputLocked, !session.bindingProfileInvalid else { return .unavailable }
        if session.remoteEndConfirmed { return .confirmedEnded }
        switch session.failure {
        case .targetGone: return .confirmedEnded
        case .serverMissing, .identity: return .unavailable
        default: break
        }
        var verified = false
        if let target = session.target {
            if target.isHcFinished { return .confirmedEnded }
            if target.manager == .hc,
               let evidence = treeStore.livenessSnapshot(for: target, serverID: session.serverID),
               !evidence.snapshot.isStale, evidence.source != .attachCheck {
                if let saved = target.hcCoreId, let remote = evidence.scope.coreID, saved != remote {
                    return .confirmedEnded
                }
                if let saved = target.hcCoreId, saved == evidence.scope.coreID,
                   let created = target.hcCreatedMs, created > 0,
                   let entry = evidence.snapshot.entries[target.name]?.target,
                   entry.hcCoreId == saved, let remoteCreated = entry.hcCreatedMs {
                    if created != remoteCreated { return .confirmedEnded }
                    if entry.isHcFinished || evidence.snapshot.rows.contains(where: {
                        $0.address == target.name && $0.state == "finished"
                    }) { return .confirmedEnded }
                    verified = evidence.snapshot.rows.contains { $0.address == target.name && $0.isLive }
                }
            } else if target.manager != .hc {
                let hasIncarnation: Bool
                switch target.manager {
                case .tmux:
                    hasIncarnation = target.sessionId != nil && target.serverPid != nil && target.sessionCreated != nil
                case .rex:
                    hasIncarnation = target.rexInstanceId != nil && target.rexSessionId != nil
                default:
                    hasIncarnation = false
                }
                verified = hasIncarnation && verifiedTargets.contains { $0.identity == target.identity }
            }
        }
        switch session.status {
        case .connected, .connecting, .reconnecting: return .activeTransport
        default: break
        }
        if verified { return .verifiedLiveRemote }
        // A disconnected raw shell cannot be reattached to its previous process.
        if session.didConnectInRun, session.target != nil { return .activeInRun }
        return .unavailable
    }
}
