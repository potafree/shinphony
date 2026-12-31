import Foundation
import ShinKit
import ShinModels
import ShinTrace

public enum EntryReadOutcome: Sendable, Equatable {
    case read
    case noInventory
    case failed
}

public func entryReadMetadataWouldPrompt(_ server: ServerProfile) -> Bool {
    if server.protectedPasswordRef != nil || server.passwordRemoved { return true }
    return server.jumpChain.contains { $0.protectedPasswordRef != nil || $0.passwordRemoved }
}

public actor HomeEntryReads {
    public typealias Read = @Sendable (ServerProfile) async throws -> EntryReadOutcome
    public typealias WouldPrompt = @Sendable (ServerProfile) async throws -> Bool

    public static let spacing: Duration = .seconds(30)
    public static let afterFailure: Duration = .seconds(300)

    private let read: Read
    private let wouldPrompt: WouldPrompt
    private let clock: any AppClock
    private let trace: TapTrace?

    private var readAt: [String: Date] = [:]
    private var failed: Set<String> = []
    private var inFlight: Set<String> = []
    private var entryGeneration = 0

    public init(
        read: @escaping Read,
        wouldPrompt: @escaping WouldPrompt,
        clock: any AppClock,
        trace: TapTrace? = nil
    ) {
        self.read = read
        self.wouldPrompt = wouldPrompt
        self.clock = clock
        self.trace = trace
    }

    public func enter(_ servers: [ServerProfile]) async {
        entryGeneration += 1
        let generation = entryGeneration
        await withTaskGroup(of: Void.self) { group in
            for server in servers {
                group.addTask { await self.readOne(server, generation: generation) }
            }
        }
    }

    public func leave() {
        entryGeneration += 1
    }

    private func readOne(_ server: ServerProfile, generation: Int) async {
        let id = server.id
        if inFlight.contains(id) {
            record(id, outcome: .skip, result: "in_flight")
            return
        }
        if let last = readAt[id] {
            let wait = failed.contains(id) ? Self.afterFailure : Self.spacing
            let parts = wait.components
            let waitSeconds = Double(parts.seconds) + Double(parts.attoseconds) / 1e18
            if clock.wallTime.timeIntervalSince(last) < waitSeconds {
                record(id, outcome: .skip, result: "paced")
                return
            }
        }
        inFlight.insert(id)
        defer { inFlight.remove(id) }

        let prompt: Bool
        do {
            prompt = try await wouldPrompt(server)
        } catch {
            prompt = true
        }
        if prompt {
            record(id, outcome: .skip, result: "needs_prompt")
            return
        }
        if generation != entryGeneration {
            record(id, outcome: .skip, result: "cancelled")
            return
        }

        readAt[id] = clock.wallTime
        let outcome: EntryReadOutcome
        do {
            outcome = try await read(server)
        } catch {
            outcome = .failed
        }
        if outcome == .failed {
            failed.insert(id)
        } else {
            failed.remove(id)
        }
        record(
            id,
            outcome: outcome == .failed ? .fail : .ok,
            result: outcome == .failed ? "failed" : (outcome == .read ? "read" : "no_inventory")
        )
    }

    private func record(_ hostId: String, outcome: TraceOutcome, result: String) {
        trace?.record(
            .rowEntryRead,
            outcome: outcome,
            event: traceEventID(nil, salt: "entry:\(hostId)"),
            data: ["result": .string(result)]
        )
    }
}
