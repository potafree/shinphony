import Foundation
import ShinModels

extension RexTarget {
    /// The saved form of this pane (port of the Rex fields of Dart
    /// `RemoteSessionTarget`).
    public var remoteSessionTarget: RemoteSessionTarget {
        RemoteSessionTarget(manager: .rex, name: block, isAttached: isAttached, observedAt: observedAt,
                            rexInstanceId: instanceId, rexSessionId: sessionId, rexSocket: socket,
                            rexSessionLabel: sessionLabel, displayName: displayName)
    }

    /// A saved Rex pane; nil for every other manager.
    public init?(_ saved: RemoteSessionTarget) {
        guard saved.manager == .rex else { return nil }
        self.init(block: saved.name, socket: saved.rexSocket, instanceId: saved.rexInstanceId,
                  sessionId: saved.rexSessionId, sessionLabel: saved.rexSessionLabel,
                  displayName: saved.displayName, isAttached: saved.isAttached, observedAt: saved.observedAt)
    }
}

extension RexProvider {
    static let maxSessions = 128
    static let maxTargets = 256
    static let viewBatch = 4

    /// Every terminal pane Rex shows on this host. A session Rex refuses to
    /// show is skipped; when none can be shown the failure keeps Rex's own
    /// code as `cause`.
    public static func listTargets(_ control: RexControl, server: RexServerStatus,
                                   now: Date = Date()) async throws -> [RexTarget] {
        guard let rows = try await control.call("session.list")["sessions"] as? [Any],
              rows.count <= maxSessions else {
            throw RexFailure("session_limit")
        }
        let ids = rows.map { ($0 as? [String: Any])?["session_id"] as? String }
        var found: [RexTarget] = []
        var shown = 0
        var cause: String?
        for start in stride(from: 0, to: ids.count, by: viewBatch) {
            let batch = Array(ids[start..<min(start + viewBatch, ids.count)])
            let results = await withTaskGroup(of: (Int, Result<[RexTarget], Error>?).self) { group in
                for (index, id) in batch.enumerated() {
                    group.addTask {
                        guard let id else { return (index, nil) }
                        do {
                            let view = try await readView(control, session: id)
                            return (index, .success(try targets(view: view, socket: server.socket,
                                                                instance: server.instance, host: server.host,
                                                                now: now)))
                        } catch {
                            return (index, .failure(error))
                        }
                    }
                }
                var ordered = [Result<[RexTarget], Error>?](repeating: nil, count: batch.count)
                for await (index, result) in group { ordered[index] = result }
                return ordered
            }
            for result in results {
                switch result {
                case .success(let targets)?:
                    shown += 1
                    found += targets
                case .failure(let failure as RexFailure)?:
                    cause = failure.code
                default:
                    break
                }
            }
            if found.count > maxTargets { throw RexFailure("block_limit") }
        }
        if !ids.isEmpty && shown == 0 { throw RexFailure("view_unavailable", cause: cause) }
        return found
    }
}

/// Paces Rex discovery for the tree poll: one read per `interval`; a host
/// whose Rex failed is asked again only after `failureBackoff`.
public final class RexDiscoveryPace: @unchecked Sendable {
    public static let interval: TimeInterval = 30
    public static let failureBackoff: TimeInterval = 300

    private let clock: @Sendable () -> Date
    private let lock = NSLock()
    private var next: Date?
    private var last: Result<[RexTarget], Error>?

    public init(clock: @escaping @Sendable () -> Date = { Date() }) {
        self.clock = clock
    }

    public func load(_ fetch: () async throws -> [RexTarget]) async throws -> [RexTarget] {
        let now = clock()
        let cached: Result<[RexTarget], Error>? = lock.withLock {
            guard let next, now < next else { return nil }
            return last
        }
        if let cached { return try cached.get() }
        do {
            let targets = try await fetch()
            lock.withLock {
                last = .success(targets)
                next = now.addingTimeInterval(Self.interval)
            }
            return targets
        } catch {
            lock.withLock {
                last = .failure(error)
                next = now.addingTimeInterval(Self.failureBackoff)
            }
            throw error
        }
    }
}
