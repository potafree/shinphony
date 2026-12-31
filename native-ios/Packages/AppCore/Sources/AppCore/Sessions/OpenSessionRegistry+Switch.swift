import Foundation
import ShinConnect
import ShinKit
import ShinModels

extension OpenSessionRegistry {
    public func switchTarget(of id: String, to target: RemoteSessionTarget) async -> TargetSwitchResult {
        guard let asking = session(id), target.isValid else { return Self.notSwitched }
        var shared = switchRequests.first { request in
            request.serverID == asking.serverID && SessionTargets.same(request.target, target) && isLive(request)
        }
        if let shared, awaitedSwitch[id] === shared { return await follow(shared, from: id) }
        endSwitch(of: id)
        if let stale = shared, !isLive(stale) { shared = nil }
        if let index = holder(of: target, serverID: asking.serverID),
            entries[index].session.id != id || entries[index].session.status == .connected
        {
            let holderID = entries[index].session.id
            await focus(holderID)
            return TargetSwitchResult(succeeded: true, sessionID: holderID, reused: true)
        }
        if let shared {
            awaitedSwitch[id] = shared
            return await follow(shared, from: id)
        }
        switchCount += 1
        let request = SwitchRequest(
            number: switchCount, ownerID: id, generation: switchGeneration[id, default: 0], serverID: asking.serverID,
            target: target)
        switchRequests.append(request)
        awaitedSwitch[id] = request
        if let index = index(id) {
            entries[index].session.pendingTarget = target
            entries[index].session.inputLocked = true
            publish()
        }
        let number = request.number
        request.task = Task { await self.prepare(number) }
        return await follow(request, from: id)
    }

    public func cancelTargetSwitch(of id: String) {
        endSwitch(of: id)
    }

    /// Ends what the session is waiting for. A preparation it owns is cancelled; whatever that still opens is closed
    /// and installs nothing.
    func endSwitch(of id: String) {
        if let request = awaitedSwitch.removeValue(forKey: id), request.ownerID == id {
            request.cancelled = true
            switchRequests.removeAll { $0 === request }
            let ensurer = services.ensurer
            let ensureID = request.ensureID
            Task { await ensurer.connectionEnded(ensureID) }
        }
        switchGeneration[id, default: 0] += 1
        unlock(id)
    }

    private static let notSwitched = TargetSwitchResult(succeeded: false, sessionID: nil, reused: false)

    private func isLive(_ request: SwitchRequest) -> Bool {
        !request.cancelled && switchGeneration[request.ownerID, default: 0] == request.generation
    }

    private func unlock(_ id: String) {
        guard let index = index(id), entries[index].session.pendingTarget != nil || entries[index].session.inputLocked
        else { return }
        entries[index].session.pendingTarget = nil
        entries[index].session.inputLocked = false
        publish()
    }

    private func follow(_ request: SwitchRequest, from id: String) async -> TargetSwitchResult {
        let generation = switchGeneration[id, default: 0]
        let result = await request.task?.value ?? Self.notSwitched
        switchRequests.removeAll { $0 === request }
        if awaitedSwitch[id] === request { awaitedSwitch[id] = nil }
        guard !request.cancelled, switchGeneration[id, default: 0] == generation else { return Self.notSwitched }
        if result.succeeded, let shown = result.sessionID { await focus(shown) }
        return result
    }

    private func draftKey(_ session: OpenSession, _ target: RemoteSessionTarget?) -> String {
        "\(session.serverID):\(target?.withoutNotification().identity ?? "shell:\(session.id)")"
    }

    /// Connects the new target beside the session's connection and replaces it only when the new one is ready.
    private func prepare(_ number: Int) async -> TargetSwitchResult {
        guard let request = switchRequests.first(where: { $0.number == number }) else { return Self.notSwitched }
        let id = request.ownerID
        defer { if isLive(request) { unlock(id) } }
        guard let before = session(id), let server = await savedServer(before.serverID), isLive(request),
            let plan = try? ConnectionPlan(profile: server)
        else { return Self.notSwitched }
        let access = await services.access.current()
        guard isLive(request), TargetAccess.decide(access, waited: true) == .attach else { return Self.notSwitched }
        let pins = await services.servers.hostPins(serverID: server.id)
        let target = EnsureTarget(id: request.ensureID, plan: plan, attach: request.target, hostPins: pins)
        let outcome = await services.ensurer.ensureConnected(target, intent: .interactive, entry: .tap)
        guard case let .connected(ensured) = outcome else { return Self.notSwitched }
        guard isLive(request), let index = index(id) else {
            await discard(ensured, request)
            return Self.notSwitched
        }
        let live = entries[index].live
        var next = entries[index].session
        let confirmed = (ensured.attach ?? request.target).withoutNotification()
        next.target = confirmed
        if let held = holder(of: confirmed, serverID: next.serverID, except: id) {
            let holderID = entries[held].session.id
            await discard(ensured, request)
            return TargetSwitchResult(succeeded: true, sessionID: holderID, reused: true)
        }
        let size = await live.size
        guard let source = try? await services.sources.makeSource(on: ensured, for: next, size: size), isLive(request),
            let index = self.index(id), holder(of: confirmed, serverID: next.serverID, except: id) == nil
        else {
            await discard(ensured, request)
            return Self.notSwitched
        }
        entries[index].epoch += 1
        let epoch = entries[index].epoch
        let oldEnsureID = entries[index].ensureID
        entries[index].ensureID = request.ensureID
        let attempt = await live.beginAttempt()
        guard let index = self.index(id), entries[index].epoch == epoch, await live.attach(source, attempt: attempt),
            let index = self.index(id), entries[index].epoch == epoch
        else {
            await discard(ensured, request)
            await services.ensurer.connectionEnded(oldEnsureID)
            return Self.notSwitched
        }
        let old = entries[index].session
        drafts[draftKey(old, old.target)] = old.draft.isEmpty ? nil : old.draft
        entries[index].session.draft = drafts.removeValue(forKey: draftKey(old, confirmed)) ?? ""
        entries[index].session.target = confirmed
        if entries[index].session.bindingGeneration != old.bindingGeneration {
            entries[index].initialOpenGeneration = nil
            entries[index].session.title = SessionTargets.uniqueTitle(
                taken: entries.filter { $0.session.id != id }.map(\.session.title), serverName: server.name,
                preferred: confirmed.title, target: confirmed)
            entries[index].session.hasCustomTitle = false
        }
        entries[index].session.status = .connected
        entries[index].session.failure = nil
        entries[index].session.userDisconnected = false
        entries[index].session.markBindingConnected()
        entries[index].successfulProfile = server
        entries[index].session.reconnectOnForeground = false
        entries[index].session.formerTitle = nil
        entries[index].session.formerHasCustomTitle = nil
        entries[index].session.formerTarget = nil
        entries[index].session.formerCause = nil
        entries[index].session.pendingTarget = nil
        entries[index].session.inputLocked = false
        changed()
        await services.ensurer.connectionEnded(oldEnsureID)
        return TargetSwitchResult(succeeded: true, sessionID: id, reused: false)
    }

    private func discard(_ ensured: EnsuredConnection, _ request: SwitchRequest) async {
        await ensured.connection.close()
        await services.ensurer.connectionEnded(request.ensureID)
    }
}
