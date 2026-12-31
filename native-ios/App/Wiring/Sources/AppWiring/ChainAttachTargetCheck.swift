import AppCore
import Foundation
import Sessions
import ShinConnect
import ShinModels

public enum AttachTargetUnreadable: Error, Equatable, Sendable {
    case status(Int32?)
    case malformed
}

/// The registry owns the saved computer ID of interactive ensure roles. Carry it through the existing
/// ensure call to the attach check, whose protocol only exposes the underlying connection.
public actor ScopedAttachServer {
    private weak var registry: OpenSessionRegistry?
    @TaskLocal static var serverID: String?

    public init() {}
    public func bind(_ registry: OpenSessionRegistry) { self.registry = registry }

    func resolve(_ target: EnsureTarget) async -> String? {
        if let serverID = target.role.serverID { return serverID }
        guard case let .interactive(sessionID) = target.role, let registry else { return nil }
        let snapshot = await registry.snapshot()
        // In-place attach switches have temporary ensure IDs of the form ownerID~generation.
        let owner = sessionID.split(separator: "~", maxSplits: 1).first.map(String.init) ?? sessionID
        return snapshot.session(sessionID)?.serverID ?? snapshot.session(owner)?.serverID
    }
}

/// Asks the host whether an hc terminal is still listed. Only a readable list counts; an empty, failed or malformed
/// answer throws and is never taken as gone (D8). Other managers are confirmed by their own source.
/// #913 (OD-2): the same answer seeds the helpers badge of every hc page on that host, with 0 extra commands.
public struct ChainAttachTargetCheck: AttachTargetCheck {
    private let seeds: HerdrHelperSeedStore?

    public init(seeds: HerdrHelperSeedStore? = .shared) {
        self.seeds = seeds
    }

    public func check(_ target: RemoteSessionTarget, on connection: any ChainConnection, round: Int) async throws -> TargetAnswer {
        try await check(target, on: connection, round: round, serverID: ScopedAttachServer.serverID)
    }

    public func check(_ target: RemoteSessionTarget, on connection: any ChainConnection, round: Int,
                      serverID: String?) async throws -> TargetAnswer {
        guard target.manager == .hc else { return .present(target) }
        let epoch = seeds?.treeStore.beginEpoch()
        var didRead = false
        defer {
            if !didRead, let seeds, let epoch {
                seeds.treeStore.markStale(for: target, serverID: serverID ?? seeds.serverID(for: connection.plan),
                                          startedEpoch: epoch)
            }
        }
        let command = try HcProvider.listCommand(windows: target.hcWindows, session: target.hcSession, socket: target.hcSocket)
        let result = try await ChainExec.run(command, on: connection)
        guard result.status == 0 else { throw AttachTargetUnreadable.status(result.status) }
        guard let object = try? JSONSerialization.jsonObject(with: Data(result.output.utf8)) as? [String: Any],
              let rows = HerdrTreeList.rows(object)
        else { throw AttachTargetUnreadable.malformed }
        didRead = true
        if let seeds, let epoch {
            seeds.treeStore.record(rows: rows, for: target, serverID: serverID ?? seeds.serverID(for: connection.plan),
                                   source: .attachCheck, startedEpoch: epoch, entries: HerdrTreeList.entries(object, for: target))
        }
        guard let row = rows.first(where: { $0.address == target.name }) else { return .gone }
        if row.state == "finished" { return .gone }
        // A rich response can also carry an incarnation. A reused address must not
        // silently attach the old holder to the replacement.
        if let created = target.hcCreatedMs,
           let remote = HerdrTreeList.entries(object, for: target).first(where: { $0.target.name == target.name }),
           let remoteCreated = remote.target.hcCreatedMs, remoteCreated != created {
            return .gone
        }
        return .present(target)
    }
}
