import Foundation
import ShinConnect
import ShinKit
import ShinModels

/// The open sessions of the app. One remote target of one server is held by at most one open session (D13), and
/// every call that shows a session connects it through the one `ConnectionEnsurer` (M92).
///
/// Calls that may prompt the person (Face ID, password, host key): `open` with focus, `focus`, `retry` and
/// `switchTarget`. Nothing else prompts; a return to the front and a workspace restore are silent.
public protocol SessionRegistry: Sendable {
    func snapshot() async -> RegistrySnapshot

    /// The current snapshot first, then one after every change.
    func updates() async -> AsyncStream<RegistrySnapshot>

    /// Opens `request`. A target that is already open answers its session and brings it to the front; a session that
    /// lost this target takes it back. With `focus` the session is connected. Nil when the server is not saved or the
    /// target is not valid.
    func open(_ request: OpenRequest) async -> OpenSession?

    /// Opens `request` without connecting it: the session is registered or reused and put in front in `.connecting`,
    /// and the answer comes back before the slow LAN probe, SSH handshake and attach run. Nil when the server is not
    /// saved or the target is not valid. Follow with `connectOpened` to build the connection.
    func prepareOpen(_ request: OpenRequest) async -> OpenSession?

    /// Brings the session to the front in `.connecting`, before its connect runs. A connected session is left as it
    /// stands. With `overridesDisconnect` (an explicit tap) a session the person disconnected is cleared and connects
    /// again; without it such a session stays down. Nil when the session is not open. Follow with `connectOpened`.
    func prepareFocus(_ id: String, overridesDisconnect: Bool) async -> OpenSession?

    /// Runs the connect that `prepareOpen` / `prepareFocus` prepared. A connect already in flight is joined, so a
    /// second tap never starts a second one.
    func connectOpened(_ id: String, entry: EnsureEntry) async

    /// Brings the session to the front. A session that dropped is connected again; one the person disconnected stays
    /// down until `retry`.
    func focus(_ id: String) async

    /// The person chose Retry or Reconnect.
    func retry(_ id: String) async

    /// The person disconnected the session. It stays open and keeps its target.
    func disconnect(_ id: String) async

    func close(_ id: String) async

    /// False when the title is empty or unchanged.
    func rename(_ id: String, to title: String) async -> Bool

    /// A second plain shell on the same server. A session with a target answers itself: a target is open once (D13).
    func duplicate(_ id: String) async -> OpenSession?

    /// Moves the session at `source` so that it sits before the session now at `destination`.
    func reorder(from source: Int, to destination: Int) async

    func move(_ id: String, by offset: Int) async

    func setPinnedForBackground(_ id: String, _ pinned: Bool) async

    func setDraft(_ id: String, _ text: String) async

    /// Points the session at another remote session of its server. The new connection is prepared beside the old one
    /// and replaces it only when it is ready; a failed or cancelled switch leaves the session as it was. A target
    /// that is already open brings its session to the front instead.
    func switchTarget(of id: String, to target: RemoteSessionTarget) async -> TargetSwitchResult

    func cancelTargetSwitch(of id: String) async

    /// Offers `helper` as a chip on the session.
    func showHelperChip(on id: String, helper: RemoteSessionTarget) async

    /// Opens the session's helper chip as its own session and clears the chip.
    func openHelperChip(of id: String) async -> OpenSession?

    func dismissHelperChip(of id: String) async

    /// The terminal stream of the session, or nil when it is not open.
    func terminal(of id: String) async -> (any SessionTerminal)?
}

public extension SessionRegistry {
    /// Brings the session to the front in `.connecting` without overriding a Disconnect (a silent return).
    func prepareFocus(_ id: String) async -> OpenSession? {
        await prepareFocus(id, overridesDisconnect: false)
    }
}

/// One piece of a session's terminal output.
public enum TerminalOutput: Sendable, Equatable {
    case bytes(Data)
    /// Output was dropped while the app was in the background: this many bytes are missing before what follows.
    case gap(droppedBytes: Int)
}

/// The terminal stream of one open session. Every call runs on the session's own serial context, in call order.
public protocol SessionTerminal: Sendable {
    /// The session's output from now on. One consumer at a time; a new call ends the stream of the one before.
    func output() async -> AsyncStream<TerminalOutput>

    /// What the person typed or pasted. Plain text is coalesced for a few milliseconds; control bytes go at once.
    func send(_ text: String) async

    /// Bytes the app produced for the person's gesture (mouse reports, key sequences). Not transformed, not held.
    func sendControl(_ data: Data) async

    /// The terminal engine's answer to a query in the output. Dropped when the remote answers queries itself (M96).
    func sendReply(_ data: Data) async

    func resize(columns: Int, rows: Int) async

    /// Rewrites what the person types before it is sent (nil: as typed). Control bytes and replies are not rewritten.
    func setInputTransform(_ transform: (@Sendable (String) -> String)?) async
}
