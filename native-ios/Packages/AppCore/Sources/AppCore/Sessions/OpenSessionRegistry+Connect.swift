import Foundation
import ShinConnect
import ShinKit
import ShinModels
import ShinTrace

extension OpenSessionRegistry {
    /// The one place that asks the `ConnectionEnsurer` for a session's connection (M92). A second caller joins the
    /// connect in flight; a person's call that joined a silent one which needs them runs again so it may prompt.
    func connect(_ id: String, intent: ConnectIntent, entry: EnsureEntry) async {
        while true {
            guard let index = index(id) else { return }
            if inBackground {
                if deferred[id]?.intent != .interactive || intent == .interactive {
                    deferred[id] = Deferred(intent: intent, entry: entry)
                }
                return
            }
            if let flight = entries[index].flight, flight.epoch == entries[index].epoch, !flight.task.isCancelled {
                let waits = intent == .interactive && flight.intent == .silent
                if waits { entries[index].interactiveWaiters += 1 }
                await flight.task.value
                if waits, let after = self.index(id) { entries[after].interactiveWaiters -= 1 }
                if let after = self.index(id), entries[after].flight?.number == flight.number {
                    entries[after].flight = nil
                }
                guard intent == .interactive, let after = self.index(id) else { return }
                let current = entries[after].session
                guard current.status != .connected else { return }
                if current.userDisconnected, !entry.overridesDisconnect { return }
                if flight.intent == .silent || flight.task.isCancelled || entries[after].epoch != flight.epoch {
                    continue
                }
                return
            }
            if entries[index].session.status == .connected, entry == .switchTo || entry == .restore { return }
            flightCount += 1
            let number = flightCount
            let epoch = entries[index].epoch
            let task = Task { await self.fly(id, intent: intent, entry: entry, epoch: epoch, number: number) }
            entries[index].flight = Flight(number: number, epoch: epoch, intent: intent, entry: entry, task: task)
            await task.value
            if let after = self.index(id), entries[after].flight?.number == number { entries[after].flight = nil }
            return
        }
    }

    /// The multiplexer entitlement changed. Sessions that lost their target to a free tier take it back when Pro is
    /// known; a connected plain shell is the person's and stays.
    public func accessChanged(_ access: Tri) {
        guard access == .yes else { return }
        var returned = false
        for index in entries.indices {
            let session = entries[index].session
            guard session.formerCause == TargetLoss.proRequired.rawValue, let target = session.formerTarget,
                session.target == nil, !isUp(session.status), holder(of: target, serverID: session.serverID) == nil
            else { continue }
            takeBack(index, target: target)
            returned = true
        }
        if returned { changed() }
    }

    func linkEnded(_ id: String, _ end: LinkEnd) async {
        guard let index = index(id), entries[index].session.status == .connected else { return }
        guard await !entries[index].live.hasLink, let index = self.index(id),
            entries[index].session.status == .connected
        else { return }
        entries[index].session.status = .disconnected
        entries[index].session.failure = nil
        if end == .detached { entries[index].session.userDisconnected = true }
        var recover = false
        if end == .closed {
            if inBackground {
                if preservedIDs.contains(id) || returning?.id == id { entries[index].session.reconnectOnForeground = true }
            } else if returnID == id, activeID == id, let returnUntil, services.clock.uptime <= returnUntil {
                recover = true
            }
        }
        if returnID == id { returnID = nil }
        changed()
        let ensureID = entries[index].ensureID
        switch end {
        case .closed: await services.ensurer.connectionEnded(ensureID)
        case .detached: await services.ensurer.disconnect(ensureID)
        }
        await keptSessionEnded(id)
        if recover { await connect(id, intent: .silent, entry: .foreground) }
    }

    private func current(_ id: String, _ epoch: Int) -> Int? {
        guard let index = index(id), entries[index].epoch == epoch else { return nil }
        return index
    }

    @discardableResult
    private func update(_ id: String, _ epoch: Int, _ body: (inout OpenSession) -> Void) -> Bool {
        guard let index = current(id, epoch) else { return false }
        body(&entries[index].session)
        changed()
        return true
    }

    private func markProbeSlow(_ id: String, epoch: Int, status: SessionStatus) {
        guard let index = current(id, epoch), entries[index].session.status == .connected else { return }
        entries[index].session.status = status
        entries[index].session.failure = nil
        changed()
    }

    private func fly(_ id: String, intent: ConnectIntent, entry: EnsureEntry, epoch: Int, number: Int) async {
        var probeGrace: Task<Void, Never>?
        defer {
            probeGrace?.cancel()
            if let after = self.index(id), entries[after].flight?.number == number {
                entries[after].flight = nil
                entries[after].initialOpenGeneration = nil
            }
        }
        guard let start = current(id, epoch) else { return }
        let live = entries[start].live
        let wasConnected = entries[start].session.status == .connected
        guard let servers = await services.servers.servers() else { return }
        guard let server = servers.first(where: { $0.id == session(id)?.serverID }) else {
            if wasConnected, current(id, epoch) != nil { await live.detach() }
            update(id, epoch) {
                $0.status = .failed
                $0.failure = .serverMissing
            }
            return
        }
        let attempt = await live.beginAttempt()
        if !wasConnected {
            guard update(id, epoch, {
                $0.status = entry == .foreground ? .reconnecting : .connecting
                $0.failure = nil
            }) else { return }
        } else {
            let clock = services.clock
            let grace = policy.foregroundProbeGrace
            let slowStatus: SessionStatus = entry == .foreground ? .reconnecting : .connecting
            probeGrace = Task { [weak self] in
                guard (try? await clock.sleep(for: grace)) != nil else { return }
                await self?.markProbeSlow(id, epoch: epoch, status: slowStatus)
            }
        }
        guard await admitTarget(id, server: server, entry: entry, epoch: epoch) else {
            if wasConnected, current(id, epoch) != nil { await live.detach() }
            return
        }
        let plan: ConnectionPlan
        do {
            plan = try ConnectionPlan(profile: server)
        } catch {
            if wasConnected, current(id, epoch) != nil { await live.detach() }
            update(id, epoch) {
                $0.status = .failed
                $0.failure = .identity(error)
            }
            return
        }
        let pins = await services.servers.hostPins(serverID: server.id)
        let rounds = 3
        for round in 1...rounds {
            guard let index = current(id, epoch) else { return }
            let asked = entries[index].session
            let ensureID = entries[index].ensureID
            let target = EnsureTarget(id: ensureID, plan: plan, attach: asked.target, hostPins: pins)
            let outcome = await services.ensurer.ensureConnected(target, intent: intent, entry: entry)
            probeGrace?.cancel()
            probeGrace = nil
            guard case let .connected(ensured) = outcome else {
                if wasConnected, current(id, epoch) != nil { await live.detach() }
                if intent == .silent, handsOver(outcome), let index = current(id, epoch), entries[index].interactiveWaiters > 0 {
                    // #944: a tap's interactive connect joined this silent one and runs next (it may ask for Face ID):
                    // the page keeps "Connecting" instead of flashing a failure while Face ID comes up.
                    update(id, epoch) {
                        $0.status = .connecting
                        $0.failure = nil
                    }
                    return
                }
                show(outcome, on: id, epoch: epoch)
                return
            }
            guard current(id, epoch) != nil else {
                await giveBack(ensured, id: id, ensureID: ensureID)
                return
            }
            // #944: only a session that was connected keeps its link. One that was down (failed, needs you,
            // disconnected) gets a fresh source even on a reused connection: a link kept from before is not proof
            // its stream still runs, and a Retry must never show Connected over it.
            if ensured.reused, wasConnected, await live.hasLink {
                if let index = current(id, epoch) { entries[index].successfulProfile = server }
                update(id, epoch) {
                    $0.status = .connected
                    $0.markBindingConnected()
                }
                return
            }
            var confirmed = asked
            confirmed.target = confirmedTarget(ensured.attach, asked: asked)
            do {
                let size = await live.size
                let source = try await services.sources.makeSource(on: ensured, for: confirmed, size: size)
                guard current(id, epoch) != nil, await live.attach(source, attempt: attempt) else {
                    await giveBack(ensured, id: id, ensureID: ensureID)
                    return
                }
                if let index = current(id, epoch) { entries[index].successfulProfile = server }
                let linked = update(id, epoch) {
                    $0.status = .connected
                    $0.failure = nil
                    $0.userDisconnected = false
                    $0.reconnectOnForeground = false
                    $0.target = confirmed.target
                    $0.markBindingConnected()
                }
                if !linked {
                    await live.detach()
                    await giveBack(ensured, id: id, ensureID: ensureID)
                }
                return
            } catch {
                await live.detach()
                await ensured.connection.close()
                await services.ensurer.connectionEnded(ensureID)
                update(id, epoch) {
                    $0.status = round == rounds ? .failed : .reconnecting
                    $0.failure = round == rounds ? .link : nil
                }
            }
        }
    }

    /// The outcomes of a silent connect an interactive one retries at once (they need the person or may pass now).
    private func handsOver(_ outcome: EnsureOutcome) -> Bool {
        switch outcome {
        case .needsUser, .failed, .cancelled: true
        case .connected, .held, .targetGone: false
        }
    }

    /// The target as the host confirmed it, without the one-shot push event (D10). Kept as asked when the host named
    /// one that another session of the server already holds (D13).
    private func confirmedTarget(_ attach: RemoteSessionTarget?, asked: OpenSession) -> RemoteSessionTarget? {
        guard let attach = attach?.withoutNotification() else { return asked.target?.withoutNotification() }
        if holder(of: attach, serverID: asked.serverID, except: asked.id) != nil { return asked.target?.withoutNotification() }
        return attach
    }

    /// A connection that arrived for a connect that is no longer wanted.
    private func giveBack(_ ensured: EnsuredConnection, id: String, ensureID: String) async {
        await ensured.connection.close()
        if index(id) == nil { await services.ensurer.connectionEnded(ensureID) }
    }

    private func show(_ outcome: EnsureOutcome, on id: String, epoch: Int) {
        update(id, epoch) { session in
            session.failure = nil
            switch outcome {
            case .connected: break
            case let .needsUser(scope): session.status = .needsUser(scope)
            case .cancelled, .held(.background): session.status = .disconnected
            case .held(.userDisconnected):
                session.status = .disconnected
                session.userDisconnected = true
            case .targetGone:
                session.status = .failed
                session.failure = .targetGone
            case let .failed(failure):
                session.status = .failed
                switch failure.cause {
                case let .connect(cause): session.failure = .connect(cause)
                case .targetUnconfirmed: session.failure = .targetUnconfirmed
                }
            }
        }
    }

    /// False when this connect ends here. A target is dropped only on a known free tier, and never by a return to
    /// the front; while the entitlement is not known the connect waits for it, bounded, and then attaches (M91).
    private func admitTarget(_ id: String, server: ServerProfile, entry: EnsureEntry, epoch: Int) async -> Bool {
        guard let index = current(id, epoch) else { return false }
        guard entries[index].session.target != nil else { return true }
        var access = await services.access.current()
        if TargetAccess.decide(access, waited: false) == .wait {
            let started = services.clock.uptime
            access = await awaitEntitlement()
            let data: [String: TraceValue] = [
                "access": .string(name(access)), "ms": .int(Int((services.clock.uptime - started) / .milliseconds(1))),
            ]
            let event = traceEventID(nil, salt: "tab:\(id)")
            services.trace.record(
                access == .unknown
                    ? .stopped(.skip, reason: SessionTraceReason.entitlementWait, event: event, data: data)
                    : .passed(reason: SessionTraceReason.entitlementWait, event: event, data: data))
        }
        guard let index = current(id, epoch) else { return false }
        guard TargetAccess.decide(access, waited: true) == .drop else { return true }
        if entry == .foreground {
            update(id, epoch) { $0.status = .disconnected }
            return false
        }
        dropTarget(index, serverName: server.name, cause: .proRequired)
        changed()
        return true
    }

    private func awaitEntitlement() async -> Tri {
        let access = services.access
        let clock = services.clock
        let limit = policy.entitlementWait
        let known = await withTaskGroup(of: Tri?.self) { group in
            group.addTask {
                for await value in await access.changes() where value != .unknown { return value }
                return nil
            }
            group.addTask {
                try? await clock.sleep(for: limit)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        if let known { return known }
        return await access.current()
    }

    private func name(_ access: Tri) -> String {
        switch access {
        case .yes: "yes"
        case .no: "no"
        case .unknown: "unknown"
        }
    }
}
