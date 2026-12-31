import Foundation
import ShinKit
import ShinModels

/// The `ConnectionEnsurer` of the app: the live connection of every open session, and the one path that makes a new
/// one (M92). One connect per session is in flight; a second call joins it and re-arms its reconnect bound (D9).
///
/// PW-D2 (#979): transports have typed roles (`EnsureRole`). A tab keeps its own transport. A computer's control
/// reads share one `.service` transport through counted leases (budget `LeasePolicy.channelBudget` per transport,
/// overflow opens the next one), bulk SFTP takes the `.transfer` transport, Remote Screen the `.screen` one. A shared
/// transport closes after its idle time once the last lease is returned (none in the background), and the pool
/// publishes each computer's `ServerReachability` for Home's header. `LivenessGovernor` gives every transport its
/// keepalive and drop time.
public actor ConnectionPool: ConnectionEnsurer {
    private let services: EnsureServices
    private let policy: EnsurePolicy
    private let leasePolicy: LeasePolicy
    private let slots: DialSlots
    private let wakes: CoalescedWakeClock
    private var live: [String: any ChainConnection] = [:]
    private var disconnectedByUser: Set<String> = []
    private var flights: [String: Flight] = [:]
    private var flightCount = 0
    private var liveListeners: [Int: AsyncStream<Set<String>>.Continuation] = [:]
    private var liveListenerCount = 0
    /// The cause of the last failed round of each connect that is going on (#740).
    private var retrying: [String: ConnectFailure] = [:]
    private var retryListeners: [Int: AsyncStream<[String: ConnectFailure]>.Continuation] = [:]

    // PW-D2: roles, leases, idle closes, reachability and liveness of live transports, by pool key.
    private var roles: [String: EnsureRole] = [:]
    private var exposed: [String: ReportingConnection] = [:]
    private var leases: [String: Int] = [:]
    /// Shared transports ensured without a lease (a long-lived tool object: an SFTP client, a persistent shell). They
    /// close when they end or are evicted, never on an idle timer, as before leases.
    private var pinned: Set<String> = []
    private var idleWakes: [String: CoalescedWakeClock.Token] = [:]
    private var reach: [String: ServerReachability] = [:]
    private var reachWakes: [String: CoalescedWakeClock.Token] = [:]
    private var reachListeners: [Int: AsyncStream<[String: ServerReachability]>.Continuation] = [:]
    private var governor: LivenessGovernor
    private var applied: [String: TransportLiveness] = [:]
    private var livenessChains: [String: Task<Void, Never>] = [:]
    /// Transports that were not probed after a network path change: the next use that is not a poll probes first.
    private var suspect: Set<String> = []
    private let stopPower = StopBox()

    public init(
        services: EnsureServices, policy: EnsurePolicy = EnsurePolicy(), leasePolicy: LeasePolicy = LeasePolicy(),
        power: (any PowerStateSource)? = nil, wakes: CoalescedWakeClock? = nil
    ) {
        self.services = services
        self.policy = policy
        self.leasePolicy = leasePolicy
        slots = DialSlots(limit: policy.maxDialsInFlight)
        self.wakes = wakes ?? CoalescedWakeClock(clock: services.clock)
        governor = LivenessGovernor(power: power?.current ?? .nominal)
        let lifecycle = services.lifecycle
        Task { [weak self] in
            for await phase in lifecycle.phases() {
                guard let self else { return }
                await self.phaseChanged(phase)
            }
        }
        stopPower.keep(power?.observe { [weak self] snapshot in
            guard let self else { return }
            Task { await self.powerChanged(snapshot) }
        })
    }

    deinit {
        stopPower.stop()
    }

    public func ensureConnected(_ target: EnsureTarget, intent: ConnectIntent, entry: EnsureEntry) async -> EnsureOutcome {
        guard target.role.isShared else { return await ensure(target, key: target.id, intent: intent, entry: entry) }
        // Held like a lease while it connects, then pinned: a long-lived tool object lives on it.
        let key = target.id
        leases[key, default: 0] += 1
        await cancelIdle(key)
        let outcome = await ensure(target, key: key, intent: intent, entry: entry)
        if case .connected = outcome { pinned.insert(key) }
        await releaseLease(key)
        return outcome
    }

    public func lease(_ target: EnsureTarget, intent: ConnectIntent, entry: EnsureEntry) async -> LeaseOutcome {
        guard target.role.isShared else {
            switch await ensure(target, key: target.id, intent: intent, entry: entry) {
            case .connected(let ensured): return .leased(ServiceLease(role: target.role, ensured: ensured, release: {}))
            case let other: return .unavailable(other)
            }
        }
        var slot = 1
        while (leases[target.role.key(slot: slot)] ?? 0) >= leasePolicy.channelBudget { slot += 1 }
        let key = target.role.key(slot: slot)
        leases[key, default: 0] += 1
        await cancelIdle(key)
        let outcome = await ensure(target, key: key, intent: intent, entry: entry)
        guard case .connected(let ensured) = outcome else {
            await releaseLease(key)
            return .unavailable(outcome)
        }
        return .leased(ServiceLease(role: target.role, ensured: ensured) { [weak self] in
            await self?.releaseLease(key)
        })
    }

    private func ensure(
        _ target: EnsureTarget, key: String, intent: ConnectIntent, entry: EnsureEntry
    ) async -> EnsureOutcome {
        if let held = await waitForFront(entry: entry) {
            return conclude(held, target, entry)
        }
        if disconnectedByUser.contains(key) {
            guard entry.overridesDisconnect else { return conclude(.userDisconnected, target, entry) }
            disconnectedByUser.remove(key)
        }
        if target.role.isShared, let current = live[key], current.plan != target.plan, flights[key] == nil {
            // One shared transport per (computer, plan): an edited route dials again.
            await drop(key, closing: true)
        }
        if let reused = await reuse(target, key: key, entry: entry) {
            return conclude(.connected(reused), target, entry)
        }
        while let flight = flights[key] {
            if flight.task.isCancelled {
                _ = await flight.task.value
                continue
            }
            guard flight.reach.widen(entry: entry, target: target, deadline: services.clock.uptime + policy.reconnectBound)
            else {
                _ = await flight.task.value
                continue
            }
            let outcome = await Self.join(flight.task)
            if intent == .interactive, flight.intent == .silent, !Task.isCancelled {
                switch outcome {
                case .needsUser, .cancelled: continue
                default: break
                }
            }
            return outcome
        }
        return await fly(target, key: key, intent: intent, entry: entry)
    }

    public func disconnect(_ targetID: String) async {
        disconnectedByUser.insert(targetID)
        flights[targetID]?.task.cancel()
        pinned.remove(targetID)
        guard live[targetID] != nil else { return }
        await drop(targetID, closing: true)
    }

    public func connectionEnded(_ targetID: String) async {
        pinned.remove(targetID)
        guard live[targetID] != nil else { return }
        let server = roles[targetID]?.serverID
        await drop(targetID, closing: true)
        if let server, !hasSharedLive(server) { setReach(server, nil) }
    }

    /// The live target ids the pool holds, now, and every later change. A surface (Home) shows a computer
    /// connected only while this set names its connection, so a dropped session flips it back at once (#732).
    public func liveUpdates() -> AsyncStream<Set<String>> {
        let (stream, continuation) = AsyncStream.makeStream(of: Set<String>.self)
        liveListenerCount += 1
        let key = liveListenerCount
        liveListeners[key] = continuation
        continuation.yield(Set(live.keys))
        continuation.onTermination = { [weak self] _ in
            guard let self else { return }
            Task { await self.removeLiveListener(key) }
        }
        return stream
    }

    /// The live target ids, for a one-shot read (#732 tests and diagnostics).
    public func liveTargets() -> Set<String> { Set(live.keys) }

    private func removeLiveListener(_ key: Int) { liveListeners[key] = nil }

    private func publishLive() {
        let ids = Set(live.keys)
        liveListeners.values.forEach { $0.yield(ids) }
    }

    /// The connects that failed a round and go on (D9), with that round's cause, now and at every change. A surface
    /// shows the cause while the retries run; an id leaves the map when its connect ends either way (#740).
    public func retryUpdates() -> AsyncStream<[String: ConnectFailure]> {
        let (stream, continuation) = AsyncStream.makeStream(of: [String: ConnectFailure].self)
        liveListenerCount += 1
        let key = liveListenerCount
        retryListeners[key] = continuation
        continuation.yield(retrying)
        continuation.onTermination = { [weak self] _ in
            guard let self else { return }
            Task { await self.removeRetryListener(key) }
        }
        return stream
    }

    private func removeRetryListener(_ key: Int) { retryListeners[key] = nil }

    private func setRetrying(_ id: String, _ failure: ConnectFailure?) {
        guard retrying[id] != failure else { return }
        retrying[id] = failure
        retryListeners.values.forEach { $0.yield(retrying) }
    }

    // MARK: - Leases and idle closes (PW-D2)

    /// Leases held on a shared target's first transport (tests and diagnostics).
    public func leaseCount(_ target: EnsureTarget) -> Int { leases[target.id] ?? 0 }

    private func releaseLease(_ key: String) async {
        let left = (leases[key] ?? 0) - 1
        leases[key] = left > 0 ? left : nil
        if left <= 0 { await armIdle(key) }
    }

    private func isIdle(_ key: String) -> Bool {
        live[key] != nil && leases[key] == nil && !pinned.contains(key) && flights[key] == nil
            && roles[key]?.isShared == true
    }

    private func armIdle(_ key: String) async {
        guard isIdle(key), idleWakes[key] == nil, let role = roles[key] else { return }
        let phase = await services.lifecycle.currentPhase()
        guard isIdle(key), idleWakes[key] == nil else { return }
        let idle = leasePolicy.idle(role, phase: phase)
        if idle <= .zero {
            await closeIdle(key)
            return
        }
        idleWakes[key] = await wakes.schedule(after: idle) { [weak self] in await self?.idleFired(key) }
    }

    private func idleFired(_ key: String) async {
        idleWakes[key] = nil
        await closeIdle(key)
    }

    private func cancelIdle(_ key: String) async {
        guard let token = idleWakes.removeValue(forKey: key) else { return }
        await wakes.cancel(token)
    }

    /// Closes an idle shared transport on purpose: its computer resumes rather than going down (#732).
    private func closeIdle(_ key: String) async {
        guard isIdle(key), let server = roles[key]?.serverID else { return }
        await cancelIdle(key)
        guard isIdle(key) else { return }
        await drop(key, closing: true)
        if !hasSharedLive(server) { markResuming(server) }
    }

    private func phaseChanged(_ phase: LifecyclePhase) async {
        guard governor.phase != phase else { return }
        governor.phase = phase
        await refreshLiveness(Array(live.keys))
        guard phase == .background else { return }
        for key in Array(live.keys) where isIdle(key) {
            await closeIdle(key)
        }
    }

    // MARK: - Reachability (#732, D7)

    /// Each computer's reachability from its shared transports. A computer that resumes longer than
    /// `LeasePolicy.resumingBound` has none: Home rechecks it.
    public func reachability() -> [String: ServerReachability] {
        expireStaleResuming()
        return reach
    }

    /// `reachability()` now and at every change.
    public func reachabilityUpdates() -> AsyncStream<[String: ServerReachability]> {
        let (stream, continuation) = AsyncStream.makeStream(of: [String: ServerReachability].self)
        liveListenerCount += 1
        let key = liveListenerCount
        reachListeners[key] = continuation
        expireStaleResuming()
        continuation.yield(reach)
        continuation.onTermination = { [weak self] _ in
            guard let self else { return }
            Task { await self.removeReachListener(key) }
        }
        return stream
    }

    private func removeReachListener(_ key: Int) { reachListeners[key] = nil }

    private func hasSharedLive(_ server: String) -> Bool {
        live.keys.contains { roles[$0]?.isShared == true && roles[$0]?.serverID == server }
    }

    private func setReach(_ server: String, _ value: ServerReachability?) {
        if let token = reachWakes.removeValue(forKey: server) {
            let wakes = wakes
            Task { await wakes.cancel(token) }
        }
        guard reach[server] != value else { return }
        reach[server] = value
        reachListeners.values.forEach { $0.yield(reach) }
    }

    private func markResuming(_ server: String) {
        let since = services.clock.wallTime
        setReach(server, .resuming(since: since))
        let bound = leasePolicy.resumingBound
        let wakes = wakes
        Task { [weak self] in
            let token = await wakes.schedule(after: bound) { [weak self] in
                await self?.resumingExpired(server, since: since)
            }
            await self?.keepReachWake(server, since: since, token: token)
        }
    }

    private func keepReachWake(_ server: String, since: Date, token: CoalescedWakeClock.Token) async {
        guard reach[server] == .resuming(since: since) else {
            await wakes.cancel(token)
            return
        }
        reachWakes[server] = token
    }

    private func resumingExpired(_ server: String, since: Date) {
        guard reach[server] == .resuming(since: since) else { return }
        reachWakes[server] = nil
        setReach(server, nil)
    }

    private func expireStaleResuming() {
        let now = services.clock.wallTime
        let bound = leasePolicy.resumingBound
        let limit = Double(bound.components.seconds) + Double(bound.components.attoseconds) / 1e18
        for (server, value) in reach {
            if case .resuming(let since) = value, now.timeIntervalSince(since) > limit { setReach(server, nil) }
        }
    }

    // MARK: - Liveness (D1, #860)

    /// The tab the person sees (its session id), or nil when no terminal is in front.
    public func setVisibleSession(_ sessionID: String?) async {
        guard governor.visibleSessionID != sessionID else { return }
        governor.visibleSessionID = sessionID
        await refreshLiveness(Array(live.keys))
    }

    public func powerChanged(_ power: PowerStateSnapshot) async {
        guard governor.power != power else { return }
        governor.power = power
        await refreshLiveness(Array(live.keys))
    }

    /// The network path changed (`NWPathMonitor`): a resuming computer goes neutral at once (D7), the visible tab is
    /// probed now and torn down when it does not answer within `LeasePolicy.pathProbeBound` (#860), and every other
    /// transport is suspect until its next use probes it.
    public func pathChanged() async {
        for (server, value) in reach {
            if case .resuming = value { setReach(server, nil) }
        }
        var visible: [String] = []
        for key in live.keys {
            guard let role = roles[key] else { continue }
            if governor.isVisible(role) { visible.append(key) } else { suspect.insert(key) }
        }
        await withTaskGroup(of: Void.self) { group in
            for key in visible {
                guard let connection = live[key] else { continue }
                group.addTask { await self.probeAfterPathChange(key, connection) }
            }
        }
    }

    public func isSuspect(_ key: String) -> Bool { suspect.contains(key) }

    private func probeAfterPathChange(_ key: String, _ connection: any ChainConnection) async {
        let alive: Bool
        if let control = connection as? any LivenessControl {
            alive = (try? await services.userWait.run(within: leasePolicy.pathProbeBound) {
                try await control.probeLiveness()
                return true
            }) ?? false
        } else {
            alive = await isAlive(connection, within: leasePolicy.pathProbeBound)
        }
        let trigger: [String: TraceValue] = ["trigger": .string("path")]
        if alive {
            services.trace.record(.passed(reason: EnsureStep.alive, data: trigger))
            return
        }
        services.trace.record(.stopped(.retry, reason: EnsureStep.probeFailed, data: trigger))
        guard let current = live[key], current as AnyObject === connection as AnyObject, flights[key] == nil else { return }
        await drop(key, closing: true)
    }

    private func refreshLiveness(_ keys: [String]) async {
        for key in keys { await refreshLiveness(key) }
    }

    /// Applies the governor's class to one transport. Applies run one after another per transport, each with the
    /// newest inputs, so a late apply never overwrites a newer one.
    private func refreshLiveness(_ key: String) async {
        guard live[key] is any LivenessControl else { return }
        let previous = livenessChains[key]
        let task = Task { [weak self] in
            await previous?.value
            await self?.applyCurrentLiveness(key)
        }
        livenessChains[key] = task
        await task.value
    }

    private func applyCurrentLiveness(_ key: String) async {
        guard let role = roles[key], let control = live[key] as? any LivenessControl else { return }
        let wanted = governor.liveness(for: role)
        guard applied[key] != wanted else { return }
        applied[key] = wanted
        await control.applyLiveness(wanted)
    }

    // MARK: - Transports

    /// What callers get for a live transport: a shared one reports a failed channel open so it is dropped (M3).
    private func handOut(_ key: String, _ connection: any ChainConnection) -> any ChainConnection {
        guard roles[key]?.isShared == true else { return connection }
        if let wrapper = exposed[key], wrapper.base as AnyObject === connection as AnyObject { return wrapper }
        let wrapper = ReportingConnection(base: connection) { [weak self] in
            await self?.transportFailed(key, connection)
        }
        exposed[key] = wrapper
        return wrapper
    }

    private func transportFailed(_ key: String, _ connection: any ChainConnection) async {
        guard let current = live[key], current as AnyObject === connection as AnyObject else { return }
        services.trace.record(.stopped(.retry, reason: EnsureStep.probeFailed, data: ["trigger": .string("read")]))
        let server = roles[key]?.serverID
        await drop(key, closing: true)
        if let server, !hasSharedLive(server) { setReach(server, nil) }
    }

    /// Forgets a live transport and closes it.
    private func drop(_ key: String, closing: Bool) async {
        guard let connection = live.removeValue(forKey: key) else { return }
        pinned.remove(key)
        roles[key] = nil
        exposed[key] = nil
        applied[key] = nil
        livenessChains[key] = nil
        suspect.remove(key)
        if let token = idleWakes.removeValue(forKey: key) { await wakes.cancel(token) }
        publishLive()
        if closing { await connection.close() }
    }

    private func fly(_ target: EnsureTarget, key: String, intent: ConnectIntent, entry: EnsureEntry) async -> EnsureOutcome {
        flightCount += 1
        let number = flightCount
        let reach = Reach(entry: entry, target: target, policy: policy, deadline: services.clock.uptime + policy.reconnectBound)
        let task = Task { [lifecycle = services.lifecycle] in
            let wentAway = Flag()
            let work = Task { await self.rounds(target, key: key, intent: intent, entry: entry, reach: reach) }
            let watcher = Task {
                for await phase in lifecycle.phases() where phase == .background {
                    wentAway.set()
                    work.cancel()
                    break
                }
            }
            let end = await Self.join(work)
            watcher.cancel()
            let final: EnsureEnd = wentAway.isSet && end.isCancelled ? .background : end
            let outcome = self.finish(final, target, key: key, entry, number: number)
            await self.refreshLiveness(key)
            await self.armIdle(key)
            return outcome
        }
        flights[key] = Flight(number: number, intent: intent, reach: reach, task: task)
        return await Self.join(task)
    }

    private func finish(
        _ end: EnsureEnd, _ target: EnsureTarget, key: String, _ entry: EnsureEntry, number: Int
    ) -> EnsureOutcome {
        if flights[key]?.number == number {
            flights[key] = nil
            setRetrying(key, nil)
        }
        var end = end
        if case .connected(let ensured) = end {
            live[key] = ensured.connection
            roles[key] = target.role
            publishLive()
            if let server = target.role.serverID { setReach(server, .live) }
            end = .connected(EnsuredConnection(
                connection: handOut(key, ensured.connection), attach: ensured.attach, reused: ensured.reused))
        } else if case .failed(let failure, _) = end, let server = target.role.serverID, !hasSharedLive(server) {
            setReach(server, .down(cause: failure))
        }
        return conclude(end, target, entry)
    }

    private func rounds(
        _ target: EnsureTarget, key: String, intent: ConnectIntent, entry: EnsureEntry, reach: Reach
    ) async -> EnsureEnd {
        if intent == .silent, let scope = await silentBlocker(target.plan) { return .needsUser(scope) }
        let trust = HostKeyTrust(records: services.knownHosts, prompt: services.hostKeyPrompt, intent: intent,
                                 userWait: services.userWait, clock: services.clock)
        let keys = PinnedHostKeys(pins: target.hostPins, trust: trust)
        let secrets = services.secrets(intent)
        var round = 0
        while true {
            round += 1
            let end: EnsureEnd
            switch await dialRound(target.plan, keys: keys, secrets: secrets) {
            case .connected(let connection):
                guard let attach = target.attach else {
                    return .connected(EnsuredConnection(connection: connection, attach: nil, reused: false))
                }
                switch await check(attach, on: connection, round: round) {
                case .present(let confirmed)?:
                    return .connected(EnsuredConnection(connection: connection, attach: confirmed, reused: false))
                case .gone?:
                    await connection.close()
                    return .targetGone(attach)
                case nil:
                    await connection.close()
                    end = .targetUnconfirmed(rounds: round)
                }
            case .needsUser(let scope):
                return .needsUser(scope)
            case .cancelled:
                return .cancelled
            case .failed(let failure):
                guard Self.retryable(failure) else { return .failed(failure, rounds: round) }
                end = .failed(failure, rounds: round)
            }
            if Task.isCancelled { return .cancelled }
            let now = services.clock.uptime
            guard let (bounded, deadline) = reach.goOn(after: round, now: now) else { return end }
            if case .failed(let failure, _) = end { setRetrying(key, failure) }
            var pause = policy.delay(after: round, capped: bounded)
            if bounded { pause = min(pause, deadline - now) }
            if case .targetUnconfirmed = end {
                services.trace.record(.stopped(.retry, reason: EnsureStep.hostWait, data: [
                    "trigger": .string(entry.code), "round": .int(round),
                ]))
            }
            do {
                try await services.clock.sleep(for: pause)
            } catch {
                return .cancelled
            }
        }
    }

    private func dialRound(_ plan: ConnectionPlan, keys: PinnedHostKeys, secrets: any HopSecrets) async -> ChainOutcome {
        var dial = 0
        while true {
            dial += 1
            let (outcome, timedOut) = await boundedDial(plan, keys: keys, secrets: secrets)
            guard case .failed(let failure) = outcome else { return outcome }
            let retrying = dial == 1 && failure.isTransient && !timedOut
            failure.record(into: services.trace, flow: .terminal, attempt: dial, retrying: retrying)
            if retrying { continue }
            return dial > 1 ? .failed(failure.markedRetried()) : outcome
        }
    }

    private func boundedDial(
        _ plan: ConnectionPlan, keys: PinnedHostKeys, secrets: any HopSecrets
    ) async -> (ChainOutcome, timedOut: Bool) {
        guard await slots.acquire() else { return (.cancelled, false) }
        let slotRelease = SlotRelease(slots)
        let handoff = Handoff()
        let connector = services.connector
        do {
            let outcome = try await services.userWait.run(within: policy.connectBound) {
                let outcome = await connector.connect(plan, hostKeys: keys, secrets: secrets)
                guard case .connected(let connection) = outcome else { return outcome }
                guard !Task.isCancelled, handoff.offer(connection) else {
                    await connection.close()
                    return .cancelled
                }
                return outcome
            }
            await slotRelease.releaseOnce()
            return (outcome, false)
        } catch is DeadlineExceeded {
            await slotRelease.releaseOnce()
            await handoff.abandon()?.close()
            return (.failed(ConnectFailure(hop: .target, stage: .session, cause: .timeout)), true)
        } catch {
            await slotRelease.releaseOnce()
            await handoff.abandon()?.close()
            return (.cancelled, false)
        }
    }

    private func check(_ attach: RemoteSessionTarget, on connection: any ChainConnection, round: Int) async -> TargetAnswer? {
        let checker = services.targetCheck
        return try? await services.userWait.run(within: policy.targetCheck(round: round)) {
            try await checker.check(attach, on: connection, round: round)
        }
    }

    private func reuse(_ target: EnsureTarget, key: String, entry: EnsureEntry) async -> EnsuredConnection? {
        guard let connection = live[key] else { return nil }
        let reused = EnsuredConnection(connection: handOut(key, connection), attach: target.attach, reused: true)
        // A return to the front reuses a live connection too, but only after the same probe a tap makes (#860):
        // the SSH socket may have died silently while the app was away, and handing back a dead connection would
        // leave the session frozen behind a fake green Connected dot. A poll does not probe: its read is the probe
        // (M3). A transport left suspect by a path change probes on any use but a poll.
        let wasSuspect = suspect.contains(key)
        guard entry == .tap || entry == .foreground || (wasSuspect && entry != .poll) else { return reused }
        if await isAlive(connection, within: policy.probeBound) {
            if live[key] as AnyObject === connection as AnyObject { suspect.remove(key) }
            services.trace.record(.passed(reason: EnsureStep.alive, data: ["trigger": .string(entry.code)]))
            return reused
        }
        services.trace.record(.stopped(.retry, reason: EnsureStep.probeFailed, data: ["trigger": .string(entry.code)]))
        if flights[key] == nil, live[key] as AnyObject === connection as AnyObject {
            await drop(key, closing: false)
        }
        await connection.close()
        return nil
    }

    private func isAlive(_ connection: any ChainConnection, within bound: Duration) async -> Bool {
        let answered = try? await services.userWait.run(within: bound) {
            let channel = try await connection.exec("true")
            let status = await channel.exitStatus()
            await channel.close()
            return status == 0
        }
        return answered ?? false
    }

    private func silentBlocker(_ plan: ConnectionPlan) async -> HopScope? {
        for hop in plan.hops {
            guard let credentialID = hop.credential.unlockID else { continue }
            let request = UnlockRequest(credentialID: credentialID, hop: hop.scope)
            if await services.gate.needsUser(request) != .no { return hop.scope }
        }
        return nil
    }

    private func waitForFront(entry: EnsureEntry) async -> EnsureEnd? {
        let lifecycle = services.lifecycle
        var phase = await lifecycle.currentPhase()
        if phase == .inactive {
            phase = (try? await services.userWait.run(within: policy.inactiveBound) {
                await Self.next(lifecycle) { $0 != .inactive }
            }) ?? .active
        }
        guard phase == .background else { return nil }
        guard entry == .tap else { return .background }
        services.trace.record(.stopped(.skip, reason: EnsureStep.deferred, data: [
            "trigger": .string(entry.code), "deferred": .string("resume"),
        ]))
        return await Self.next(lifecycle) { $0 == .active } == .active ? nil : .cancelled
    }

    private func conclude(_ end: EnsureEnd, _ target: EnsureTarget, _ entry: EnsureEntry) -> EnsureOutcome {
        let trigger: [String: TraceValue] = ["trigger": .string(entry.code)]
        switch end {
        case .connected(let ensured):
            services.trace.record(.passed(reason: EnsureStep.ensured, data: trigger.merging([
                "reused": .bool(ensured.reused),
            ]) { $1 }))
            return .connected(ensured)
        case .background:
            return stop(.background, .held(.background), trigger)
        case .userDisconnected:
            return stop(.userDisconnected, .held(.userDisconnected), trigger)
        case .needsUser(let scope):
            return stop(.needsUser, .needsUser(scope), trigger.merging(["hop": .string(scope.traceCode)]) { $1 })
        case .cancelled:
            return stop(.cancelled, .cancelled, trigger)
        case .targetGone(let attach):
            return stop(.targetGone, .targetGone(attach), trigger.merging(["mux": .string(attach.manager.rawValue)]) { $1 })
        case .targetUnconfirmed(let rounds):
            let failure = EnsureFailure(cause: .targetUnconfirmed, attach: target.attach, rounds: rounds)
            return stop(.targetUnconfirmed, .failed(failure), trigger.merging(["rounds": .int(rounds)]) { $1 })
        case .failed(let cause, let rounds):
            let failure = EnsureFailure(cause: .connect(cause), attach: target.attach, rounds: rounds)
            return stop(.failed, .failed(failure), trigger.merging([
                "cause": .string(cause.code), "rounds": .int(rounds),
            ]) { $1 })
        }
    }

    private func stop(_ reason: EnsureStop, _ outcome: EnsureOutcome, _ data: [String: TraceValue]) -> EnsureOutcome {
        services.trace.record(.stopped(reason.stop, reason: reason, data: data.merging([
            "held": .string(reason.rawValue),
        ]) { $1 }))
        return outcome
    }

    private static func retryable(_ failure: ConnectFailure) -> Bool {
        guard !failure.isLocal, !failure.isTransient else { return false }
        switch failure.cause {
        case .hostKeyChanged, .hostKeyUntrusted, .hostKeySignature, .authRejected, .outdatedAlgorithm, .sshMissing:
            return false
        default:
            return true
        }
    }

    private static func join<T: Sendable>(_ task: Task<T, Never>) async -> T {
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private static func next(
        _ lifecycle: any LifecyclePhaseSource, where accept: (LifecyclePhase) -> Bool
    ) async -> LifecyclePhase? {
        for await phase in lifecycle.phases() where accept(phase) { return phase }
        return nil
    }
}

enum EnsureEnd: Sendable {
    case connected(EnsuredConnection)
    case background
    case userDisconnected
    case needsUser(HopScope)
    case cancelled
    case targetGone(RemoteSessionTarget)
    case targetUnconfirmed(rounds: Int)
    case failed(ConnectFailure, rounds: Int)

    var isCancelled: Bool {
        if case .cancelled = self { return true }
        return false
    }
}

private struct Flight {
    let number: Int
    let intent: ConnectIntent
    let reach: Reach
    let task: Task<EnsureOutcome, Never>
}

private struct PinnedHostKeys: HopHostKeys {
    let pins: Set<String>?
    let trust: HostKeyTrust

    func verify(_ key: PresentedHostKey, for hop: Hop) async -> HostKeyVerdict {
        if hop.scope == .target, let pins, !pins.contains(key.fingerprint) { return .rejected(.hostKeyUntrusted) }
        return await trust.verify(key, for: hop)
    }

    func hostKeyAlgorithms(for hop: Hop) async -> [String] {
        await trust.hostKeyAlgorithms(for: hop)
    }
}

private actor DialSlots {
    private let limit: Int
    private var inUse = 0
    private var waiters: [(id: Int, continuation: CheckedContinuation<Bool, Never>)] = []
    private var nextID = 0

    init(limit: Int) {
        self.limit = max(1, limit)
    }

    func acquire() async -> Bool {
        if Task.isCancelled { return false }
        if inUse < limit {
            inUse += 1
            return true
        }
        nextID += 1
        let id = nextID
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(returning: false)
                    return
                }
                waiters.append((id, continuation))
            }
        } onCancel: {
            Task { await self.drop(id) }
        }
    }

    func release() {
        guard !waiters.isEmpty else {
            inUse = max(0, inUse - 1)
            return
        }
        waiters.removeFirst().continuation.resume(returning: true)
    }

    private func drop(_ id: Int) {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
        waiters.remove(at: index).continuation.resume(returning: false)
    }
}

private final class Reach: @unchecked Sendable {
    private let lock = NSLock()
    private let policy: EnsurePolicy
    private var bounded = false
    private var maxRounds = 1
    private var deadline: Duration
    private var closed = false

    init(entry: EnsureEntry, target: EnsureTarget, policy: EnsurePolicy, deadline: Duration) {
        self.policy = policy
        self.deadline = deadline
        _ = widen(entry: entry, target: target, deadline: deadline)
    }

    func goOn(after round: Int, now: Duration) -> (bounded: Bool, deadline: Duration)? {
        lock.withLock {
            guard !closed, round < maxRounds, !bounded || now < deadline else {
                closed = true
                return nil
            }
            return (bounded, deadline)
        }
    }

    func widen(entry: EnsureEntry, target: EnsureTarget, deadline next: Duration) -> Bool {
        lock.withLock {
            guard !closed else { return false }
            // A return to the front and a poll get one round: neither is the person asking for this connection.
            guard entry != .foreground, entry != .poll else { return true }
            if target.attach == nil {
                maxRounds = max(maxRounds, policy.plainShellRounds)
            } else {
                bounded = true
                maxRounds = Int.max
            }
            deadline = max(deadline, next)
            return true
        }
    }
}

private final class Handoff: @unchecked Sendable {
    private let lock = NSLock()
    private var abandoned = false
    private var held: (any ChainConnection)?

    func offer(_ connection: any ChainConnection) -> Bool {
        lock.withLock {
            guard !abandoned else { return false }
            held = connection
            return true
        }
    }

    func abandon() -> (any ChainConnection)? {
        lock.withLock {
            abandoned = true
            defer { held = nil }
            return held
        }
    }
}

private final class SlotRelease: @unchecked Sendable {
    private let lock = NSLock()
    private var released = false
    private let slots: DialSlots

    init(_ slots: DialSlots) {
        self.slots = slots
    }

    func releaseOnce() async {
        let shouldRelease = lock.withLock { () -> Bool in
            guard !released else { return false }
            released = true
            return true
        }
        if shouldRelease { await slots.release() }
    }
}

private final class StopBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stopper: (@Sendable () -> Void)?

    func keep(_ stop: (@Sendable () -> Void)?) {
        lock.withLock { stopper = stop }
    }

    func stop() {
        let stop = lock.withLock { () -> (@Sendable () -> Void)? in
            defer { stopper = nil }
            return stopper
        }
        stop?()
    }
}

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var raised = false

    var isSet: Bool { lock.withLock { raised } }

    func set() {
        lock.withLock { raised = true }
    }
}

extension HopCredential {
    var unlockID: String? {
        switch self {
        case .password(let credentialID): credentialID
        case .storedKey(let keyID): keyID
        case .identityFile, .jumpHostLogin: nil
        }
    }
}

extension HopScope {
    var traceCode: String {
        switch self {
        case .target: "target"
        case .jump(let index): "jump\(index)"
        }
    }
}
