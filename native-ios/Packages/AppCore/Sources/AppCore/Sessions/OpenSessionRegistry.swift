import Foundation
import ShinConnect
import ShinKit
import ShinModels
import ShinTrace

/// The app's `SessionRegistry`. Every change of the open sessions happens here, one at a time; each session's
/// terminal stream runs on its own `LiveSession`.
public actor OpenSessionRegistry: SessionRegistry {
    struct Flight {
        let number: Int
        let epoch: Int
        let intent: ConnectIntent
        let entry: EnsureEntry
        let task: Task<Void, Never>
    }

    /// The session in front when the app left, with what its connection was made from.
    struct Departure {
        let id: String
        let profile: ServerProfile
        let target: String?
    }

    /// A connect asked for while the app was in the background; it runs when the app is in front again.
    struct Deferred {
        let intent: ConnectIntent
        let entry: EnsureEntry
    }

    struct Entry {
        var session: OpenSession
        let live: LiveSession
        /// Raised by a disconnect, a close and a move to the background: a connect that started before is late.
        var epoch = 0
        var flight: Flight?
        /// The name of this session's connection at the `ConnectionEnsurer`. A target switch prepares the next
        /// connection under a new name beside the old one, and the session takes that name when it commits.
        var ensureID: String
        /// Interactive connects (a tap, Retry) waiting on a silent flight of this session. While one waits, the silent
        /// flight's "needs you" or failure is not shown: the interactive connect runs at once and may prompt (#944).
        var interactiveWaiters = 0
        var successfulProfile: ServerProfile?
        var initialOpenGeneration: Int?
    }

    /// One preparation of a target switch. Sessions that ask for the same target share it.
    final class SwitchRequest {
        let number: Int
        let ownerID: String
        let generation: Int
        let serverID: String
        let target: RemoteSessionTarget
        let ensureID: String
        var cancelled = false
        var task: Task<TargetSwitchResult, Never>?

        init(number: Int, ownerID: String, generation: Int, serverID: String, target: RemoteSessionTarget) {
            self.number = number
            self.ownerID = ownerID
            self.generation = generation
            self.serverID = serverID
            self.target = target
            ensureID = "\(ownerID)~\(number)"
        }
    }

    let services: SessionServices
    let policy: SessionPolicy
    var entries: [Entry] = []
    private var retryCauses: [String: ConnectFailure] = [:]
    var activeID: String?
    var previousID: String?
    var visibleSessionID: String?
    var loaded = false
    var flightCount = 0
    var started = false
    var inBackground = false
    var backgroundCycle = 0
    var expiredCycle = 0
    var departure: Departure?
    var returning: Departure?
    var returnID: String?
    var returnUntil: Duration?
    var preservedIDs: [String] = []
    var holdsBackgroundTask = false
    var graceTimer: Task<Void, Never>?
    var deferred: [String: Deferred] = [:]
    var switchCount = 0
    var switchRequests: [SwitchRequest] = []
    var awaitedSwitch: [String: SwitchRequest] = [:]
    var switchGeneration: [String: Int] = [:]
    var drafts: [String: String] = [:]
    var chipTimer: Task<Void, Never>?
    var chipCount = 0
    private var listeners: [Int: AsyncStream<RegistrySnapshot>.Continuation] = [:]
    private var listenerCount = 0
    private var pendingLayout: TerminalWorkspaceLayout?
    private var saver: Task<Void, Never>?
    private var tabExtras: [String: [String: ShinModels.JSONValue]] = [:]
    private var layoutExtras: [String: ShinModels.JSONValue] = [:]

    public init(services: SessionServices, policy: SessionPolicy = SessionPolicy()) {
        self.services = services
        self.policy = policy
    }

    public func snapshot() -> RegistrySnapshot {
        RegistrySnapshot(sessions: entries.map(\.session), activeID: activeID, previousID: previousID)
    }

    /// Record confirmed remote-end evidence for the binding; pruning is a separate decision.
    public func recordRailRemoteEnds(_ bindings: [String: Int]) {
        var updated = false
        for (id, generation) in bindings {
            guard let index = index(id), entries[index].session.bindingGeneration == generation,
                  !entries[index].session.remoteEndConfirmed else { continue }
            entries[index].session.markRemoteEndConfirmed()
            updated = true
        }
        if updated { publish() }
    }

    /// Record accepted rich read facts in the durable holder. Reading the store inside the actor
    /// uses its latest accepted epoch even when callbacks were delivered out of order.
    public func refreshDisplayFacts(serverID: String, treeStore: HerdrTreeStore) {
        var updated = false
        for index in entries.indices {
            let session = entries[index].session
            guard session.serverID == serverID, var saved = session.target, saved.hasHcIdentity,
                  let record = treeStore.livenessSnapshot(for: saved, serverID: serverID),
                  !record.snapshot.isStale, record.scope.coreID == saved.hcCoreId,
                  let live = record.snapshot.entries[saved.name]?.target,
                  SessionDisplayTitle.sameVerifiedHCBinding(saved, live) else { continue }
            if live.hcNameKnown { saved.hcName = live.hcName }
            saved.hcTitle = live.hcTitle
            saved.hcRawTitle = live.hcRawTitle
            saved.hcSpace = live.hcSpace
            saved.directory = live.directory
            saved.agent = live.agent
            saved.displayName = live.displayName
            if saved != session.target {
                entries[index].session.target = saved
                updated = true
            }
        }
        if updated { changed() }
    }

    public func updates() -> AsyncStream<RegistrySnapshot> {
        let (stream, continuation) = AsyncStream.makeStream(of: RegistrySnapshot.self)
        listenerCount += 1
        let key = listenerCount
        listeners[key] = continuation
        continuation.yield(snapshot())
        continuation.onTermination = { [weak self] _ in
            guard let self else { return }
            Task { await self.removeListener(key) }
        }
        return stream
    }

    /// Opens `request` and, with `focus`, connects it; the answer is the session as it stands after that connect.
    public func open(_ request: OpenRequest) async -> OpenSession? {
        guard let server = await savedServer(request.serverID) else { return nil }
        let id: String
        if let target = request.target {
            guard target.isValid else { return nil }
            if let index = holder(of: target, serverID: server.id) {
                id = entries[index].session.id
                if !isUp(entries[index].session.status) { entries[index].session.target = target }
            } else if let index = formerHolder(of: target, serverID: server.id) {
                id = entries[index].session.id
                takeBack(index, target: target, customTitle: request.customTitle)
            } else {
                id = create(server: server, target: target, preferredTitle: target.title, customTitle: request.customTitle)
            }
        } else {
            id = create(server: server, target: nil, preferredTitle: nil, customTitle: request.customTitle)
        }
        if request.focus {
            bringToFront(id)
            changed()
            await connect(id, intent: .interactive, entry: request.entry)
        } else {
            changed()
        }
        return session(id)
    }

    /// Registers or reuses the session for `request` and puts it in front in `.connecting` at once. The connect is
    /// left to `connectOpened`, so a tap can push the terminal page before any network call runs.
    public func prepareOpen(_ request: OpenRequest) async -> OpenSession? {
        await prepareOpenWithDisposition(request)?.session
    }

    /// The disposition is decided with the holder lookup in the same actor turn.
    public func prepareOpenWithDisposition(_ request: OpenRequest) async -> OpenPreparation? {
        guard let server = await savedServer(request.serverID) else { return nil }
        let id: String
        let disposition: OpenPreparation.Disposition
        if let target = request.target {
            guard target.isValid else { return nil }
            if let index = holder(of: target, serverID: server.id) {
                disposition = .reused
                id = entries[index].session.id
                if !isUp(entries[index].session.status) { entries[index].session.target = target }
            } else if let index = formerHolder(of: target, serverID: server.id) {
                disposition = .restored
                id = entries[index].session.id
                takeBack(index, target: target, customTitle: request.customTitle)
            } else {
                disposition = .created
                id = create(server: server, target: target, preferredTitle: target.title, customTitle: request.customTitle)
            }
        } else {
            disposition = .created
            id = create(server: server, target: nil, preferredTitle: nil, customTitle: request.customTitle)
        }
        if request.focus {
            bringToFront(id)
            markConnecting(id, overridesDisconnect: request.entry.overridesDisconnect)
            if disposition == .created, let index = index(id) {
                entries[index].initialOpenGeneration = entries[index].session.bindingGeneration
            }
        }
        changed()
        return session(id).map { OpenPreparation(session: $0, disposition: disposition) }
    }

    /// Puts an open session in front in `.connecting` at once, for `connectOpened` to build afterwards. A session
    /// that is already connected keeps its state. With `overridesDisconnect` (an explicit tap) a session the person
    /// disconnected is cleared and connects again; without it such a session stays down.
    public func prepareFocus(_ id: String, overridesDisconnect: Bool) async -> OpenSession? {
        guard index(id) != nil else { return nil }
        bringToFront(id)
        markConnecting(id, overridesDisconnect: overridesDisconnect)
        changed()
        return session(id)
    }

    /// Revalidate both bindings and passive liveness in the same actor turn as focus.
    public func prepareQuickSwitch(sourceID: String, sourceGeneration: Int,
                                   destinationID: String, destinationGeneration: Int,
                                   serverIDs: Set<String>, treeStore: HerdrTreeStore,
                                   verifiedTargets: [RemoteSessionTarget] = []) -> OpenSession? {
        guard !Task.isCancelled, sourceID != destinationID,
              activeID == sourceID || visibleSessionID == sourceID,
              let source = session(sourceID), source.bindingGeneration == sourceGeneration,
              !source.isPlaceholder,
              let destination = session(destinationID), destination.bindingGeneration == destinationGeneration,
              QuickSwitcherLiveness.evaluate(destination, serverIDs: serverIDs, treeStore: treeStore,
                                             verifiedTargets: verifiedTargets).isEligible, !Task.isCancelled else { return nil }
        bringToFront(destinationID)
        markConnecting(destinationID, overridesDisconnect: false)
        changed()
        return session(destinationID)
    }

    /// Builds the connection `prepareOpen` / `prepareFocus` prepared. The one `connect` path joins a flight already
    /// in the air, so repeated taps share it.
    public func connectOpened(_ id: String, entry: EnsureEntry) async {
        await connect(id, intent: .interactive, entry: entry)
    }

    /// The immediate half of a tap: `.connecting` and no failure, unless the session is already up. A session the
    /// person disconnected stays down unless this entry overrides the Disconnect (`overridesDisconnect`), in which
    /// case it is cleared and reconnects.
    private func markConnecting(_ id: String, overridesDisconnect: Bool) {
        guard let index = index(id), entries[index].session.status != .connected else { return }
        if entries[index].session.userDisconnected {
            guard overridesDisconnect else { return }
            entries[index].session.userDisconnected = false
        }
        entries[index].session.status = .connecting
        entries[index].session.failure = nil
    }

    public func focus(_ id: String) async {
        guard let index = index(id) else { return }
        bringToFront(id)
        changed()
        guard entries[index].session.status != .connected else { return }
        await connect(id, intent: .interactive, entry: .switchTo)
    }

    public func retry(_ id: String) async {
        if let index = index(id) { entries[index].initialOpenGeneration = nil }
        await connect(id, intent: .interactive, entry: .retry)
    }

    /// Cancel owns only the binding prepared for that flight. Closing removes the entry before any suspension.
    public func cancelPreparedOpen(_ id: String, bindingGeneration: Int, closeIfConnecting: Bool) async -> Bool {
        guard let index = index(id), entries[index].session.bindingGeneration == bindingGeneration else { return false }
        let ownsInitialFlight = entries[index].initialOpenGeneration == bindingGeneration
        entries[index].initialOpenGeneration = nil
        if closeIfConnecting && ownsInitialFlight && entries[index].session.status == .connecting {
            await close(id)
            return true
        }
        await disconnect(id)
        return false
    }

    public func disconnect(_ id: String) async {
        guard let index = index(id) else { return }
        entries[index].flight?.task.cancel()
        entries[index].flight = nil
        entries[index].initialOpenGeneration = nil
        entries[index].epoch += 1
        entries[index].session.status = .disconnected
        entries[index].session.failure = nil
        entries[index].session.userDisconnected = true
        entries[index].session.reconnectOnForeground = false
        deferred[id] = nil
        if returnID == id { returnID = nil }
        let live = entries[index].live
        let ensureID = entries[index].ensureID
        changed()
        await live.invalidate()
        await live.detach()
        await services.ensurer.disconnect(ensureID)
    }

    public func close(_ id: String) async {
        guard let entry = removeEntry(id) else { return }
        changed()
        await closeEntry(entry)
    }

    /// A decision made outside the actor can race with a tap or a reconnect. Recheck protection and
    /// remove the entire eligible batch before the first suspension, then persist the resulting layout once.
    @discardableResult
    public func pruneDeadSessions(_ ids: Set<String>, expectedBindingGenerations: [String: Int] = [:],
                                  expectedFocusGenerations: [String: Int] = [:]) async -> Set<String> {
        var removed: [Entry] = []
        for id in entries.map(\.session.id) where ids.contains(id) {
            guard let index = index(id),
                  DeadSessionPruner.canPrune(entries[index].session, visibleSessionID: visibleSessionID)
            else { continue }
            if let expected = expectedBindingGenerations[id],
               entries[index].session.bindingGeneration != expected { continue }
            if let expected = expectedFocusGenerations[id],
               entries[index].session.focusGeneration != expected { continue }
            // A new connect flight can exist before it has updated the session status.
            if let flight = entries[index].flight, !flight.task.isCancelled { continue }
            if let entry = removeEntry(id) { removed.append(entry) }
        }
        guard !removed.isEmpty else { return [] }
        changed()
        for entry in removed { await closeEntry(entry) }
        return Set(removed.map(\.session.id))
    }

    private func removeEntry(_ id: String) -> Entry? {
        guard let index = index(id) else { return nil }
        endSwitch(of: id)
        switchGeneration[id] = nil
        let entry = entries.remove(at: index)
        entry.flight?.task.cancel()
        tabExtras[id] = nil
        deferred[id] = nil
        retryCauses[entry.ensureID] = nil
        if returnID == id { returnID = nil }
        if activeID == id {
            activeID = entries.isEmpty ? nil : entries[min(index, entries.count - 1)].session.id
            if let activeID { touch(activeID) }
        }
        if previousID == id || previousID == activeID { previousID = nil }
        return entry
    }

    private func closeEntry(_ entry: Entry) async {
        await entry.live.invalidate()
        await entry.live.close()
        await services.ensurer.disconnect(entry.ensureID)
    }

    public func rename(_ id: String, to title: String) -> Bool {
        guard let index = index(id), let trimmed = SessionTitleSanitizer.sanitize(title) else { return false }
        guard trimmed != entries[index].session.title || entries[index].session.hasCustomTitle != true else { return true }
        entries[index].session.title = trimmed
        entries[index].session.hasCustomTitle = true
        changed()
        return true
    }

    public func clearCustomTitle(_ id: String) -> Bool {
        guard let index = index(id), entries[index].session.hasCustomTitle == true else { return false }
        entries[index].session.hasCustomTitle = false
        changed()
        return true
    }

    public func duplicate(_ id: String) async -> OpenSession? {
        guard let original = session(id) else { return nil }
        if original.target != nil {
            await focus(id)
            return session(id)
        }
        guard let server = await savedServer(original.serverID), session(id) != nil else { return nil }
        let copy = create(server: server, target: nil, preferredTitle: "\(original.title) Copy")
        bringToFront(copy)
        changed()
        await connect(copy, intent: .interactive, entry: .restore)
        return session(copy)
    }

    public func reorder(from source: Int, to destination: Int) {
        guard entries.indices.contains(source), (0...entries.count).contains(destination) else { return }
        let entry = entries.remove(at: source)
        entries.insert(entry, at: min(destination > source ? destination - 1 : destination, entries.count))
        changed()
    }

    public func move(_ id: String, by offset: Int) {
        guard let index = index(id) else { return }
        let target = min(max(index + offset, 0), entries.count - 1)
        guard target != index else { return }
        let entry = entries.remove(at: index)
        entries.insert(entry, at: target)
        changed()
    }

    public func setPinnedForBackground(_ id: String, _ pinned: Bool) async {
        guard let index = index(id), entries[index].session.isPinnedForBackground != pinned else { return }
        entries[index].session.isPinnedForBackground = pinned
        changed()
        await applyBackgroundPolicy()
    }

    public func setDraft(_ id: String, _ text: String) {
        guard let index = index(id), entries[index].session.draft != text else { return }
        entries[index].session.draft = text
        publish()
    }

    /// PW-D5 (#979): updates every open session's foreground visibility so hidden Mosh sessions quiesce idle UDP
    /// heartbeats and unquiesce when shown again.
    public func setVisibleSession(_ id: String?) async {
        visibleSessionID = id
        for entry in entries {
            await entry.live.setForegroundVisible(!inBackground && entry.session.id == visibleSessionID)
        }
    }

    public func terminal(of id: String) -> (any SessionTerminal)? {
        index(id).map { entries[$0].live }
    }

    /// Reads the saved sessions once the saved servers are known (U4). False while they are not: nothing is restored
    /// and nothing is saved until then. With `connect` the session in front is connected without prompting.
    public func restore(connect: Bool) async -> Bool {
        if !loaded {
            guard let servers = await services.servers.servers() else { return false }
            let layout = await services.workspace.loadWorkspace()
            if !loaded { adopt(layout, servers: servers) }
        }
        if connect { await connectRestored() }
        return true
    }

    /// Connects the session in front as a restore: silent, so it never prompts.
    public func connectRestored() async {
        guard let activeID else { return }
        await connect(activeID, intent: .silent, entry: .restore)
    }

    /// Returns once every change so far is in the store.
    public func flushPersistence() async {
        while let saver { await saver.value }
    }

    func index(_ id: String) -> Int? {
        entries.firstIndex { $0.session.id == id }
    }

    func session(_ id: String) -> OpenSession? {
        index(id).map { entries[$0].session }
    }

    func isUp(_ status: SessionStatus) -> Bool {
        status == .connected || status == .connecting || status == .reconnecting
    }

    func holder(of target: RemoteSessionTarget, serverID: String, except id: String? = nil) -> Int? {
        entries.firstIndex { entry in
            entry.session.serverID == serverID && entry.session.id != id
                && entry.session.target.map { SessionTargets.same($0, target) } == true
        }
    }

    func savedServer(_ id: String) async -> ServerProfile? {
        await services.servers.servers()?.first { $0.id == id }
    }

    /// Tells the listeners and saves the layout.
    func changed() {
        applyRetryCauses()
        publish()
        persist()
    }

    /// The connects that failed a round and go on, by ensure id (`ConnectionPool.retryUpdates()`), so a session that
    /// is connecting can say why it is taking long (#740). Nothing is saved: it lasts as long as the connect.
    public func connectRetrying(_ causes: [String: ConnectFailure]) {
        retryCauses = causes
        if applyRetryCauses() { publish() }
    }

    /// Only a session that is connecting carries a cause.
    @discardableResult
    private func applyRetryCauses() -> Bool {
        var changed = false
        for index in entries.indices {
            let status = entries[index].session.status
            let cause = status == .connecting || status == .reconnecting ? retryCauses[entries[index].ensureID] : nil
            if entries[index].session.retrying != cause {
                entries[index].session.retrying = cause
                changed = true
            }
        }
        return changed
    }

    func publish() {
        let current = snapshot()
        listeners.values.forEach { $0.yield(current) }
    }

    /// The session loses its target and is a plain shell from now on. It keeps what it was called and, when the
    /// target can be attached again later, the target itself, so opening it again takes this session back.
    func dropTarget(_ index: Int, serverName: String, cause: TargetLoss, lost given: RemoteSessionTarget? = nil) {
        let id = entries[index].session.id
        let lost = given ?? entries[index].session.target
        entries[index].session.target = nil
        if let durable = SessionTargets.durable(lost) {
            entries[index].session.formerTarget = durable
            entries[index].session.formerCause = cause.rawValue
        }
        if lost != nil, entries[index].session.hasCustomTitle == true || !SessionTargets.isShellTitle(entries[index].session.title, serverName: serverName) {
            if entries[index].session.formerTitle == nil {
                entries[index].session.formerTitle = entries[index].session.title
                entries[index].session.formerHasCustomTitle = entries[index].session.hasCustomTitle
            }
            entries[index].session.hasCustomTitle = false
            let others = entries.filter { $0.session.id != id }.map(\.session.title)
            entries[index].session.title = SessionTargets.uniqueTitle(taken: others, serverName: serverName)
        }
        var data: [String: TraceValue] = ["cause": .string(cause.rawValue)]
        if let lost {
            data["mux"] = .string(lost.manager.rawValue)
            if lost.hasHcIdentity { data["address"] = .string(lost.name) }
            if lost.notificationEvent != nil { data["push"] = .bool(true) }
        }
        services.trace.record(
            .stopped(.fail, reason: SessionTraceReason.targetDropped, event: traceEventID(nil, salt: "tab:\(id)"), data: data))
    }

    func takeBack(_ index: Int, target: RemoteSessionTarget, customTitle: String? = nil) {
        var resumed = target
        if let former = entries[index].session.formerTarget, former.hcNameKnown, !resumed.hcNameKnown,
           SessionDisplayTitle.sameVerifiedHCBinding(former, resumed) {
            resumed.hcName = former.hcName
        }
        entries[index].session.target = resumed
        if let clean = SessionTitleSanitizer.sanitize(customTitle) {
            entries[index].session.title = clean
            entries[index].session.hasCustomTitle = true
        } else if let formerTitle = entries[index].session.formerTitle {
            entries[index].session.title = formerTitle
            entries[index].session.hasCustomTitle = entries[index].session.formerHasCustomTitle
        }
        entries[index].session.formerTitle = nil
        entries[index].session.formerHasCustomTitle = nil
        entries[index].session.formerTarget = nil
        entries[index].session.formerCause = nil
    }

    private func removeListener(_ key: Int) {
        listeners[key] = nil
    }

    private func formerHolder(of target: RemoteSessionTarget, serverID: String) -> Int? {
        entries.firstIndex { entry in
            entry.session.serverID == serverID && entry.session.target == nil && !isUp(entry.session.status)
                && entry.session.formerTarget.map { SessionTargets.same($0, target) } == true
        }
    }

    private func create(
        server: ServerProfile, target: RemoteSessionTarget?, preferredTitle: String?,
        customTitle: String? = nil
    ) -> String {
        let id = services.newSessionID()
        let cleaned = SessionTitleSanitizer.sanitize(customTitle)
        let title: String
        let hasCustom: Bool
        if let cleaned {
            title = cleaned
            hasCustom = true
        } else {
            title = SessionTargets.uniqueTitle(
                taken: entries.map(\.session.title), serverName: server.name, preferred: preferredTitle, target: target)
            hasCustom = false
        }
        entries.append(Entry(session: OpenSession(id: id, serverID: server.id, title: title, target: target, hasCustomTitle: hasCustom), live: makeLive(id), ensureID: id))
        if activeID == nil { activeID = id }
        return id
    }

    private func makeLive(_ id: String) -> LiveSession {
        LiveSession(id: id, clock: services.clock, policy: policy) { [weak self] end in
            await self?.linkEnded(id, end)
        }
    }

    private func bringToFront(_ id: String) {
        if let index = index(id) { entries[index].session.focusGeneration += 1 }
        if activeID != id {
            previousID = activeID
            activeID = id
            returnID = nil
        }
        touch(id)
    }

    private func touch(_ id: String) {
        guard let index = index(id) else { return }
        entries[index].session.lastOpenedAt = services.clock.wallTime
    }

    private func adopt(_ layout: TerminalWorkspaceLayout?, servers: [ServerProfile]) {
        var rewritten = false
        var merged: [String: String] = [:]
        for tab in layout?.tabs ?? [] {
            guard let server = servers.first(where: { $0.id == tab.serverId }), index(tab.id) == nil else { continue }
            let target = SessionTargets.durable(tab.remoteTarget)
            if let target, let held = holder(of: target, serverID: server.id) {
                merged[tab.id] = entries[held].session.id
                rewritten = true
                continue
            }
            let session = OpenSession(
                id: tab.id, serverID: tab.serverId, title: tab.title.trimmingCharacters(in: .whitespacesAndNewlines),
                target: target, isPinnedForBackground: tab.isPinnedForBackground,
                lastOpenedAt: tab.lastOpenedAt ?? Date(timeIntervalSince1970: 0), lastMode: tab.lastMode,
                isPlaceholder: tab.isPlaceholder, showOnHome: tab.showOnHome, formerTitle: tab.formerTitle,
                formerTarget: tab.formerTarget, formerCause: tab.formerCause,
                hasCustomTitle: tab.hasCustomTitle, formerHasCustomTitle: tab.formerHasCustomTitle)
            entries.append(Entry(session: session, live: makeLive(tab.id), ensureID: tab.id))
            tabExtras[tab.id] = tab.unknownFields
            if tab.lostTarget || (tab.remoteTarget != nil && target == nil) {
                dropTarget(entries.count - 1, serverName: server.name, cause: .restoredPushTarget, lost: tab.remoteTarget)
                rewritten = true
            }
        }
        layoutExtras = layout?.unknownFields ?? [:]
        let wanted = layout?.activeSessionId.map { merged[$0] ?? $0 }
        if activeID == nil { activeID = wanted.flatMap { index($0) == nil ? nil : $0 } ?? entries.first?.session.id }
        loaded = true
        publish()
        if rewritten { persist() }
    }

    private func layout() -> TerminalWorkspaceLayout {
        let tabs = entries.map { entry -> TerminalWorkspaceTabState in
            let session = entry.session
            let durable = SessionTargets.durable(session.target)
            return TerminalWorkspaceTabState(
                id: session.id, serverId: session.serverID, title: session.title, hasCustomTitle: session.hasCustomTitle,
                isPinnedForBackground: session.isPinnedForBackground, remoteTarget: durable, lastMode: session.lastMode,
                lastOpenedAt: session.lastOpenedAt, isPlaceholder: session.isPlaceholder, showOnHome: session.showOnHome,
                formerTitle: session.formerTitle, formerHasCustomTitle: session.formerHasCustomTitle, formerTarget: session.formerTarget, formerCause: session.formerCause,
                lostTarget: session.target != nil && durable == nil, unknownFields: tabExtras[session.id] ?? [:])
        }
        return TerminalWorkspaceLayout(tabs: tabs, activeSessionId: activeID, unknownFields: layoutExtras)
    }

    private func persist() {
        guard loaded else { return }
        pendingLayout = layout()
        guard saver == nil else { return }
        saver = Task { await self.save() }
    }

    private func save() async {
        while let next = pendingLayout {
            pendingLayout = nil
            await services.workspace.saveWorkspace(next)
        }
        saver = nil
    }
}
