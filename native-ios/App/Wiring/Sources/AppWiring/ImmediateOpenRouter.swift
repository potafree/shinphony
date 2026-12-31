import AppCore
import Foundation
import ServerUI
import ShinConnect

public enum TerminalEntryOrigin: Sendable, Equatable {
    case home, push, needsYou, quickSwitch

    public func landsAtBottom(alreadyMounted: Bool, isFollowingOutput: Bool) -> Bool {
        self != .quickSwitch || !alreadyMounted || isFollowingOutput
    }
}

/// #811: the Home/Sidebar tap router. A tap registers (or reuses) the session, pushes the terminal page at once and
/// runs the Local Network gate plus the connect behind it. Because the page is already up, a completed connect never
/// pushes again: a person who went back to Home stays there, with the row showing Connecting.
@MainActor
public final class ImmediateOpenRouter {
    public enum Destination: Equatable {
        case home
        case terminal(String)
    }

    public struct Dependencies {
        public var prepareOpen: @MainActor (OpenRequest) async -> OpenPreparation?
        public var prepareFocus: @MainActor (String) async -> OpenSession?
        public var prepareSwitchFocus: @MainActor (String) async -> OpenSession?
        public var gate: @MainActor (String) async -> ConnectionFailureModel?
        public var connectOpened: @MainActor (String, EnsureEntry) async -> Void
        public var disconnect: @MainActor (String) async -> Void
        public var close: @MainActor (String) async -> Void
        public var cancelPrepared: (@MainActor (String, Int, Bool) async -> Bool)?

        public init(
            prepareOpen: @MainActor @escaping (OpenRequest) async -> OpenPreparation?,
            prepareFocus: @MainActor @escaping (String) async -> OpenSession?,
            prepareSwitchFocus: (@MainActor (String) async -> OpenSession?)? = nil,
            gate: @MainActor @escaping (String) async -> ConnectionFailureModel?,
            connectOpened: @MainActor @escaping (String, EnsureEntry) async -> Void,
            disconnect: @MainActor @escaping (String) async -> Void,
            close: @MainActor @escaping (String) async -> Void,
            cancelPrepared: (@MainActor (String, Int, Bool) async -> Bool)? = nil
        ) {
            self.prepareOpen = prepareOpen
            self.prepareFocus = prepareFocus
            self.prepareSwitchFocus = prepareSwitchFocus ?? prepareFocus
            self.gate = gate
            self.connectOpened = connectOpened
            self.disconnect = disconnect
            self.close = close
            self.cancelPrepared = cancelPrepared
        }
    }

    /// Where the router last put the person. The coordinator's real navigation is `showTerminal`; this mirrors it.
    public private(set) var destination: Destination = .home
    /// A known destination being prepared, before the terminal page is presented.
    public private(set) var pendingFocusID: String?
    public private(set) var generation: UInt64 = 0
    public private(set) var entryOrigin: TerminalEntryOrigin = .home
    public var onNavigationChanged: @MainActor () -> Void = {}
    private var interactivePopPending = false
    private var popWaiters: [CheckedContinuation<Void, Never>] = []
    /// Called on the tap turn, before any network await, with the session to push.
    public var showTerminal: @MainActor (OpenSession) -> Void = { _ in }
    /// #818: fired right after `showTerminal` on every `tapOpen`/`tapFocus` presentation turn, so the coordinator
    /// can land the terminal at the bottom. It is never fired by a background connect that finishes later.
    public var onDidEnterTerminal: @MainActor (OpenSession) -> Void = { _ in }
    /// Called when the Local Network permission blocks the host, with the page to show.
    public var onGateBlocked: @MainActor (OpenSession, ConnectionFailureModel) -> Void = { _, _ in }
    /// Called when Cancel closes a session the router first opened and the person is taken back to Home.
    public var onDidReturnHomeFromCancel: @MainActor () -> Void = {}

    private struct Flight {
        let token: UUID
        let bindingGeneration: Int
        let closeOnCancel: Bool
        let task: Task<Void, Never>
    }

    private let dependencies: Dependencies
    /// The connect in flight per session; a second tap joins it instead of restarting the LAN probe from zero.
    private var connects: [String: Flight] = [:]

    public init(dependencies: Dependencies) {
        self.dependencies = dependencies
    }

    /// A Home/Sidebar row or card tap on a remote target (or a new plain shell).
    @discardableResult
    public func tapOpen(_ request: OpenRequest, host: String?,
                        origin: TerminalEntryOrigin = .home, intent: UInt64? = nil) async -> OpenSession? {
        let token = intent ?? beginNavigation()
        guard token == generation, let prepared = await dependencies.prepareOpen(request) else { return nil }
        return await finishPreparation(prepared.session, entry: request.entry, host: host, closeOnCancel: prepared.disposition == .created, origin: origin, token: token)
    }

    /// An explicit tap overrides an earlier Disconnect.
    @discardableResult
    public func tapFocus(_ id: String, host: String?, origin: TerminalEntryOrigin = .home,
                         entry: EnsureEntry = .tap, intent: UInt64? = nil) async -> OpenSession? {
        let token = intent ?? beginNavigation(focusing: id)
        guard token == generation else { return nil }
        pendingFocusID = id
        defer { if token == generation, pendingFocusID == id { pendingFocusID = nil } }
        let prepare = entry.overridesDisconnect ? dependencies.prepareFocus : dependencies.prepareSwitchFocus
        guard let session = await prepare(id) else { return nil }
        return await finishPreparation(session, entry: entry, host: host, closeOnCancel: false, origin: origin, token: token)
    }

    /// The rail supplies an atomic registry preparation and a presentation-scoped validity check.
    @discardableResult
    public func quickSwitch(host: String?, intent: UInt64,
                            prepare: () async -> OpenSession?, permitsCommit: () -> Bool) async -> OpenSession? {
        guard !Task.isCancelled, intent == generation, !interactivePopPending, permitsCommit(),
              let session = await prepare() else { return nil }
        guard !Task.isCancelled, intent == generation, !interactivePopPending, permitsCommit() else { return nil }
        entryOrigin = .quickSwitch
        present(session, entry: .switchTo, host: host, closeOnCancel: false)
        return session
    }

    @discardableResult
    public func beginNavigation(focusing sessionID: String? = nil) -> UInt64 {
        generation &+= 1
        pendingFocusID = sessionID
        onNavigationChanged()
        return generation
    }

    public func isCurrent(_ id: String, generation token: UInt64) -> Bool {
        generation == token && destination == .terminal(id)
    }

    public func beginInteractivePop() { interactivePopPending = true }

    public func endInteractivePop() {
        interactivePopPending = false
        let pending = popWaiters
        popWaiters.removeAll()
        for waiter in pending { waiter.resume() }
    }

    /// The person left the terminal page for Home. Earlier preparations cannot present.
    public func didReturnHome() {
        beginNavigation()
        destination = .home
    }

    /// A return closes a local child only when the parent presentation finishes and still owns the navigation.
    public func returnToParent(childID: String, prepare: () async -> OpenSession?,
                               arrived: (String) async -> Bool, close: (String) async -> Void) async {
        guard let parent = await prepare(), parent.id != childID else { return }
        let token = generation
        guard isCurrent(parent.id, generation: token), await arrived(parent.id),
              isCurrent(parent.id, generation: token) else { return }
        await close(childID)
    }

    private func finishPreparation(_ session: OpenSession, entry: EnsureEntry, host: String?, closeOnCancel: Bool,
                                   origin: TerminalEntryOrigin, token: UInt64) async -> OpenSession? {
        await waitForPopOutcome()
        guard token == generation else {
            // The registry may already have prepared a connecting row. Finish that connect without presenting.
            if session.status != .connected, !session.userDisconnected || entry.overridesDisconnect {
                startConnect(session, entry: entry, host: host, closeOnCancel: closeOnCancel)
            }
            return nil
        }
        entryOrigin = origin
        present(session, entry: entry, host: host, closeOnCancel: closeOnCancel)
        return session
    }

    private func waitForPopOutcome() async {
        while interactivePopPending {
            await withCheckedContinuation { popWaiters.append($0) }
        }
    }

    /// The Cancel on the connecting status line: disconnect, and close a session this router first opened.
    public func cancelConnect(_ id: String) async {
        guard let flight = connects.removeValue(forKey: id) else {
            await dependencies.disconnect(id)
            return
        }
        flight.task.cancel()
        let navigation = generation
        let closed: Bool
        if let cancel = dependencies.cancelPrepared {
            closed = await cancel(id, flight.bindingGeneration, flight.closeOnCancel)
        } else {
            await dependencies.disconnect(id)
            closed = flight.closeOnCancel
            if closed { await dependencies.close(id) }
        }
        if closed, isCurrent(id, generation: navigation) {
            didReturnHome()
            onDidReturnHomeFromCancel()
        }
    }

    /// Waits for every background connect (tests and shutdown).
    public func settle() async {
        let flights = Array(connects.values)
        for flight in flights { await flight.task.value }
    }

    private func present(_ session: OpenSession, entry: EnsureEntry, host: String?, closeOnCancel: Bool) {
        destination = .terminal(session.id)
        showTerminal(session)
        onDidEnterTerminal(session)
        if session.status == .connected || (session.userDisconnected && !entry.overridesDisconnect) {
            connects.removeValue(forKey: session.id)?.task.cancel()
            return
        }
        startConnect(session, entry: entry, host: host, closeOnCancel: closeOnCancel)
    }

    private func startConnect(_ session: OpenSession, entry: EnsureEntry, host: String?, closeOnCancel: Bool) {
        let id = session.id
        // Join only the same binding. A replacement never inherits the initial close right.
        if let flight = connects[id] {
            if flight.bindingGeneration == session.bindingGeneration { return }
            flight.task.cancel()
        }
        let token = UUID()
        let task = Task { [weak self] in
            guard let self, !Task.isCancelled, connects[id]?.token == token else { return }
            let blocked = if let host { await dependencies.gate(host) } else { nil as ConnectionFailureModel? }
            guard !Task.isCancelled, connects[id]?.token == token else { return }
            if let blocked {
                await dependencies.disconnect(id)
                await waitForPopOutcome()
                guard !Task.isCancelled, connects[id]?.token == token else { return }
                if destination == .terminal(id) { onGateBlocked(session, blocked) }
                clearFlight(id, token: token)
                return
            }
            await dependencies.connectOpened(id, entry)
            clearFlight(id, token: token)
        }
        connects[id] = Flight(token: token, bindingGeneration: session.bindingGeneration,
                              closeOnCancel: closeOnCancel, task: task)
    }

    /// Clears the flight only when it is still the one the task started with, so a cancel/reopen is not clobbered.
    private func clearFlight(_ id: String, token: UUID) {
        guard connects[id]?.token == token else { return }
        connects[id] = nil
    }
}
