import Foundation
import ShinConnect
import ShinKit
import ShinModels

extension OpenSessionRegistry {
    /// Once per process: loads the kept trace, records the launch, follows the entitlement and restores the saved
    /// sessions, connecting the one in front without prompting (U4). `connectRestored: false` only loads them: the
    /// launch shows Home first and connects with `connectRestored()` afterwards, because that connect can wait 10 s
    /// for the entitlement and then for keychain and Face ID (#716).
    public func start(connectRestored: Bool = true) async {
        guard !started else { return }
        started = true
        await services.traceLifecycle.load()
        services.traceLifecycle.recordLaunch()
        let access = services.access
        Task { [weak self] in
            for await value in await access.changes() {
                guard let self else { return }
                await self.accessChanged(value)
            }
        }
        _ = await restore(connect: connectRestored)
    }

    /// Follows the app's one lifecycle source until the task is cancelled.
    public func run(_ lifecycle: any LifecyclePhaseSource) async {
        for await phase in lifecycle.phases() { await phaseChanged(phase) }
    }

    /// `inactive` alone (a system sheet, Face ID, the app switcher) is neither a move to the background nor a return
    /// (M99); only `background` followed by `active` is a return.
    public func phaseChanged(_ phase: LifecyclePhase) async {
        switch phase {
        case .inactive:
            if !inBackground, departure == nil { departure = await connectedDeparture() }
        case .background:
            await enterBackground()
        case .active:
            if inBackground { await enterForeground() } else { departure = nil }
        }
    }

    /// The background settings changed.
    public func settingsChanged() async {
        let settings = await services.settings.backgroundSettings()
        if !settings.reconnectOnReturn {
            for index in entries.indices { entries[index].session.reconnectOnForeground = false }
            await stopReturnRecovery()
        }
        await applyBackgroundPolicy()
    }

    /// A saved server changed: a reconnect the app started by itself was made from the old one and is dropped.
    public func serversChanged() async {
        entries.map(\.session.id).forEach(endSwitch)
        if let servers = await services.servers.servers() {
            var invalidated = false
            for index in entries.indices {
                guard let profile = entries[index].successfulProfile,
                      servers.first(where: { $0.id == profile.id }) != profile else { continue }
                entries[index].successfulProfile = nil
                entries[index].session.invalidateBindingProfile()
                invalidated = true
            }
            if invalidated { changed() }
        }
        await stopReturnRecovery()
    }

    /// Sets what each session does with its output and holds background time while a session in scope is connected
    /// (U16). Does nothing while the app is in front.
    func applyBackgroundPolicy() async {
        guard inBackground else { return }
        let cycle = backgroundCycle
        let settings = await services.settings.backgroundSettings()
        guard inBackground, cycle == backgroundCycle else { return }
        let up = entries.map(\.session).filter { $0.status == .connected }
        let kept: [String]
        switch settings.scope {
        case .mostRecent: kept = mostRecent(up).map { [$0] } ?? []
        case .pinned: kept = up.filter(\.isPinnedForBackground).map(\.id)
        case .all: kept = up.map(\.id)
        }
        preservedIDs = kept
        let keptMode: OutputMode =
            switch settings.strategy {
            case .readAndBuffer: .keepLatest
            case .pauseReading: .paused
            case .readAndDiscard: .discard
            }
        for entry in entries {
            await entry.live.setOutputMode(kept.contains(entry.session.id) ? keptMode : .paused)
        }
        guard inBackground, cycle == backgroundCycle else { return }
        if kept.isEmpty {
            guard holdsBackgroundTask else { return }
            holdsBackgroundTask = false
            graceTimer?.cancel()
            graceTimer = nil
            await services.background.end()
            return
        }
        guard !holdsBackgroundTask, expiredCycle != cycle else { return }
        holdsBackgroundTask = true
        let granted = await services.background.begin { [weak self] in
            guard let self else { return }
            Task { await self.graceEnded(cycle) }
        }
        guard inBackground, cycle == backgroundCycle else { return }
        guard granted else {
            holdsBackgroundTask = false
            await graceEnded(cycle)
            return
        }
        let clock = services.clock
        let grace = policy.backgroundGrace
        graceTimer = Task { [weak self] in
            guard (try? await clock.sleep(for: grace)) != nil else { return }
            await self?.graceEnded(cycle)
        }
        // The one deadline of this cycle; the expiry warning is scheduled from it (M9).
        await services.background.graceBegan(
            BackgroundGrace(keptSessionIDs: kept, duration: grace, notificationsEnabled: settings.notificationsEnabled))
    }

    /// A kept session ended by itself during the grace. When nothing in scope is left connected, the grace has
    /// nothing more to do: it ends now, so the background task is not held to the deadline (#979 PW-C2).
    func keptSessionEnded(_ id: String) async {
        guard inBackground, holdsBackgroundTask, preservedIDs.contains(id) else { return }
        let stillUp = preservedIDs.contains { kept in session(kept)?.status == .connected }
        guard !stillUp else { return }
        await graceEnded(backgroundCycle)
    }

    private func connectedDeparture() async -> Departure? {
        guard let id = activeID, let leaving = session(id), leaving.status == .connected,
            let profile = await savedServer(leaving.serverID)
        else { return nil }
        return Departure(id: id, profile: profile, target: leaving.target?.identity)
    }

    private func mostRecent(_ sessions: [OpenSession]) -> String? {
        if let front = sessions.first(where: { $0.id == activeID }) { return front.id }
        return sessions.enumerated().max { ($0.element.lastOpenedAt, $0.offset) < ($1.element.lastOpenedAt, $1.offset) }?
            .element.id
    }

    private func enterBackground() async {
        guard !inBackground else { return }
        inBackground = true
        backgroundCycle += 1
        returnID = nil
        returnUntil = nil
        let leaving = departure
        departure = nil
        let stopped = stopFlights(marking: true) { _ in true }
        entries.map(\.session.id).forEach(endSwitch)
        await services.traceLifecycle.flush()
        for live in stopped { await live.invalidate() }
        for entry in entries {
            guard inBackground else { break }
            await entry.live.setForegroundVisible(false)
        }
        if let leaving {
            returning = leaving
        } else {
            returning = await connectedDeparture()
        }
        await applyBackgroundPolicy()
    }

    /// The background time is over: the sessions the app kept are disconnected in their order, then the rest, and
    /// the kept ones are marked to come back at the next return. Nothing is left to die with the suspended process.
    private func graceEnded(_ cycle: Int) async {
        guard inBackground, cycle == backgroundCycle, expiredCycle != cycle else { return }
        expiredCycle = cycle
        graceTimer?.cancel()
        graceTimer = nil
        let kept = preservedIDs
        let marked = Set(kept + [returning?.id].compactMap { $0 })
        var down: [(ensureID: String, live: LiveSession)] = []
        for id in kept + entries.map(\.session.id).filter({ !kept.contains($0) }) {
            guard let index = index(id), entries[index].session.status == .connected else { continue }
            entries[index].epoch += 1
            entries[index].session.status = .disconnected
            entries[index].session.failure = nil
            entries[index].session.reconnectOnForeground = marked.contains(id)
            down.append((entries[index].ensureID, entries[index].live))
        }
        if !down.isEmpty { changed() }
        for item in down {
            guard inBackground, cycle == backgroundCycle else { return }
            await item.live.invalidate()
            await item.live.detach()
            await services.ensurer.connectionEnded(item.ensureID)
        }
        guard inBackground, cycle == backgroundCycle, holdsBackgroundTask else { return }
        holdsBackgroundTask = false
        await services.background.end()
    }

    private func enterForeground() async {
        inBackground = false
        graceTimer?.cancel()
        graceTimer = nil
        let held = holdsBackgroundTask
        holdsBackgroundTask = false
        preservedIDs = []
        let left = returning
        returning = nil
        let lives = entries.map(\.live)
        if held { await services.background.end() }
        await services.background.returnedToForeground()
        for live in lives { await live.setOutputMode(.live) }
        for entry in entries {
            await entry.live.setForegroundVisible(!inBackground && entry.session.id == visibleSessionID)
        }
        let settings = await services.settings.backgroundSettings()
        var profile: ServerProfile?
        if let left, let serverID = session(left.id)?.serverID { profile = await savedServer(serverID) }
        guard !inBackground else { return }
        let waiting = deferred
        deferred = [:]
        var front: String?
        if let left, settings.reconnectOnReturn, left.id == activeID, let now = session(left.id), !now.userDisconnected,
            now.target?.identity == left.target, profile == left.profile
        {
            front = left.id
        }
        var plan: [(id: String, intent: ConnectIntent, entry: EnsureEntry)] = []
        var unmarked = false
        for index in entries.indices {
            let id = entries[index].session.id
            let marked = entries[index].session.reconnectOnForeground
            if marked {
                entries[index].session.reconnectOnForeground = false
                unmarked = true
            }
            if let asked = waiting[id] {
                plan.append((id, asked.intent, asked.entry))
            } else if settings.reconnectOnReturn, marked || id == front {
                plan.append((id, .silent, .foreground))
            }
        }
        if unmarked { publish() }
        if let front {
            returnID = front
            returnUntil = services.clock.uptime + policy.returnWindow
        }
        for item in plan {
            Task { await self.connect(item.id, intent: item.intent, entry: item.entry) }
        }
    }

    private func stopReturnRecovery() async {
        returnID = nil
        let stopped = stopFlights(marking: false) { $0.entry == .foreground }
        for live in stopped { await live.invalidate() }
    }

    /// Makes the matching connects in flight late: whatever they bring is closed and installs nothing.
    private func stopFlights(marking: Bool, where matches: (Flight) -> Bool) -> [LiveSession] {
        var stopped: [LiveSession] = []
        for index in entries.indices {
            guard let flight = entries[index].flight, flight.epoch == entries[index].epoch, matches(flight) else { continue }
            flight.task.cancel()
            entries[index].flight = nil
            entries[index].epoch += 1
            if entries[index].session.status == .connecting || entries[index].session.status == .reconnecting {
                entries[index].session.status = .disconnected
            }
            if marking { entries[index].session.reconnectOnForeground = true }
            stopped.append(entries[index].live)
        }
        if !stopped.isEmpty { changed() }
        return stopped
    }
}
