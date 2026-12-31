import ShinModels

/// Positive evidence from the most recent accepted inventory read of one saved computer.
public struct ServerDiscoveryProof: Equatable, Sendable {
    public let succeededManagers: Set<RemoteSessionManager>
    public let liveTargets: [RemoteSessionTarget]
    public let hostCoreID: String?
    public let connectedHcPeers: Set<String>
    public let hcTreeEpoch: UInt64?

    public init(succeededManagers: Set<RemoteSessionManager>, liveTargets: [RemoteSessionTarget],
                hostCoreID: String? = nil, connectedHcPeers: Set<String> = [], hcTreeEpoch: UInt64? = nil) {
        self.succeededManagers = succeededManagers
        self.liveTargets = liveTargets.filter { !$0.isHcFinished }
        self.hostCoreID = hostCoreID
        self.connectedHcPeers = connectedHcPeers
        self.hcTreeEpoch = hcTreeEpoch
    }
}

public enum DeadSessionPruner {
    public static func deadIDs(sessions: [OpenSession], visibleSessionID: String?,
                               discoveryProofs: [String: ServerDiscoveryProof],
                               treeStore: HerdrTreeStore) -> Set<String> {
        Set(sessions.filter { session in
            guard canPrune(session, visibleSessionID: visibleSessionID) else { return false }
            guard let target = session.target else { return true }
            if session.failure == .targetGone || session.remoteEndConfirmed { return true }
            // An unconsumed notification is a route to resolve at attach time, not an inventory identity.
            guard target.notificationEvent == nil, target.notificationBinary == nil else { return false }
            if target.isHcFinished { return true }
            // M91/M93: only a successful read of this provider can establish absence.
            guard let proof = discoveryProofs[session.serverID],
                  proof.succeededManagers.contains(target.manager) else { return false }
            if target.manager == .hc {
                return isDeadHc(target, serverID: session.serverID, proof: proof, treeStore: treeStore)
            }
            return !proof.liveTargets.contains { matchesLiveTarget(target, $0) }
        }.map(\.id))
    }

    /// Also used by the registry immediately before removing a candidate.
    static func canPrune(_ session: OpenSession, visibleSessionID: String?) -> Bool {
        guard session.id != visibleSessionID, !session.isPlaceholder, session.pendingTarget == nil else { return false }
        // A fallback shell retains a multiplexer binding for later recovery (M93).
        guard session.target != nil || session.formerTarget == nil else { return false }
        switch session.status {
        case .connected, .connecting, .reconnecting, .needsUser: return false
        case .disconnected, .failed: return true
        }
    }

    /// Older tmux/byobu bindings may only carry a name or part of an incarnation.
    private static func matchesLiveTarget(_ saved: RemoteSessionTarget, _ live: RemoteSessionTarget) -> Bool {
        guard saved.manager == live.manager else { return false }
        guard saved.manager == .tmux || saved.manager == .byobu else { return saved.sameIdentity(live) }
        guard let sessionID = saved.sessionId, let serverPID = saved.serverPid else {
            return saved.name == live.name
        }
        guard sessionID == live.sessionId, serverPID == live.serverPid else { return false }
        if let savedCreated = saved.sessionCreated, let liveCreated = live.sessionCreated {
            return savedCreated == liveCreated
        }
        return true
    }

    private static func isDeadHc(_ target: RemoteSessionTarget, serverID: String,
                                 proof: ServerDiscoveryProof, treeStore: HerdrTreeStore) -> Bool {
        guard RemoteSessionTarget.isValidHcAddress(target.name),
              let record = treeStore.livenessSnapshot(for: target, serverID: serverID),
              !record.snapshot.isStale, record.source != .attachCheck,
              let remoteCore = record.scope.coreID else { return false }
        let row = record.snapshot.rows.first { $0.address == target.name }
        if row == nil, let peer = target.hcMachinePrefix {
            // The hub can answer while a peer is unreachable. Its peer state must describe this list.
            guard proof.connectedHcPeers.contains(peer),
                  proof.hcTreeEpoch == nil || proof.hcTreeEpoch == record.snapshot.epoch else { return false }
        }
        if let savedCore = target.hcCoreId {
            if savedCore != remoteCore { return true }
        } else {
            guard proof.hostCoreID == remoteCore else { return false }
        }
        guard let row else { return true }
        let remoteTarget = record.snapshot.entries[target.name]?.target
        if row.state == "finished" || remoteTarget?.isHcFinished == true { return true }
        if let savedCreated = target.hcCreatedMs, savedCreated > 0,
           let remoteCreated = remoteTarget?.hcCreatedMs, savedCreated != remoteCreated { return true }
        return false
    }
}
