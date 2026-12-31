import Foundation
import ShinL10n

public struct RexCreateRequest: Equatable, Sendable {
    public var name: String
    /// Names this create in the new window's label, so a retry finds the
    /// session it already made instead of making a second one.
    public var operationId: String
    public var directory: String?

    public init(name: String, operationId: String, directory: String? = nil) {
        self.name = name
        self.operationId = operationId
        self.directory = directory
    }

    public var marker: String { "shinphony.operation:\(operationId)" }
}

/// Why a create did not return a pane. `uncertain` means the request may
/// have reached Rex.
public struct RexCreateFailure: Error, Equatable, Sendable {
    public let message: String
    public let uncertain: Bool

    public init(_ message: String, uncertain: Bool) {
        self.message = message
        self.uncertain = uncertain
    }

    static var ambiguous: RexCreateFailure { RexCreateFailure(L10n.Logic.rexAmbiguous, uncertain: true) }
    static var mayHaveCompleted: RexCreateFailure { RexCreateFailure(L10n.Logic.rexMayHaveCompleted, uncertain: true) }

    static func timeout(sent: Bool) -> RexCreateFailure {
        sent
            ? RexCreateFailure(L10n.Logic.rexCreateTimedOut, uncertain: true)
            : RexCreateFailure(L10n.Logic.rexCheckDirectoryTimedOut, uncertain: false)
    }

    static func lost(sent: Bool) -> RexCreateFailure {
        sent
            ? RexCreateFailure(L10n.Logic.rexReplyLost, uncertain: true)
            : RexCreateFailure(L10n.Logic.rexCannotCheckServer, uncertain: false)
    }
}

extension RexProvider {
    public static let shellFlavor = "com.superlogical.terminal.shell"

    /// Creates one Rex session with one shell pane, or returns the pane an
    /// earlier attempt of the same operation made. `markSent` runs just
    /// before `session.create` is sent.
    public static func create(_ request: RexCreateRequest, control: RexControl, server: RexServerStatus,
                              markSent: () async -> Void) async throws -> RexTarget {
        var sent = false
        do {
            if let existing = try one(try await operationTargets(request, control: control, server: server)) {
                return existing
            }
            await markSent()
            sent = true
            var block: [String: Any] = ["flavor": shellFlavor]
            if let directory = request.directory, !directory.isEmpty { block["options"] = ["cwd": directory] }
            let result = try await control.call("session.create", [
                "label": request.name,
                "initial_windows": [["window_label": request.marker, "layout": ["block": block]]],
            ])
            guard let session = result["session_id"] as? String else { throw RexFailure("invalid_response") }
            let view = try await readView(control, session: session)
            if let target = try one(try targets(view: view, socket: server.socket, instance: server.instance,
                                                host: server.host)) {
                return target
            }
            throw RexCreateFailure.mayHaveCompleted
        } catch let failure as RexCreateFailure {
            throw failure
        } catch let failure as RexFailure where failure.code == "timeout" {
            throw RexCreateFailure.timeout(sent: sent)
        } catch {
            throw RexCreateFailure.lost(sent: sent)
        }
    }

    static func operationTargets(_ request: RexCreateRequest, control: RexControl,
                                 server: RexServerStatus) async throws -> [RexTarget] {
        guard let rows = try await control.call("session.list")["sessions"] as? [Any],
              rows.count <= maxSessions else {
            throw RexFailure("session_limit")
        }
        var matches: [RexTarget] = []
        for case let row as [String: Any] in rows {
            guard row["label"] as? String == request.name, let id = row["session_id"] as? String else { continue }
            let view = try await readView(control, session: id)
            let windows = view["windows"] as? [Any] ?? []
            guard windows.contains(where: { ($0 as? [String: Any])?["label"] as? String == request.marker }) else {
                continue
            }
            matches += try targets(view: view, socket: server.socket, instance: server.instance, host: server.host)
        }
        return matches
    }

    static func one(_ targets: [RexTarget]) throws -> RexTarget? {
        guard targets.count <= 1 else { throw RexCreateFailure.ambiguous }
        return targets.first
    }
}
