import Foundation
import ShinL10n
import TerminalCore
import TerminalUI

/// Why a composer send was refused. The draft always survives a refusal.
public enum ComposerSendError: Error, Equatable, Sendable {
    case empty
    case markedText
    case controlCharacters
    case unsafeMultiline
    case connectionChanged
    case readOnly
    case uploadInProgress

    public var message: String {
        switch self {
        case .empty: return L10n.Terminal.composerEmpty
        case .markedText: return L10n.Terminal.composerMarked
        case .controlCharacters: return L10n.Terminal.composerControl
        case .unsafeMultiline:
            return L10n.Terminal.composerMultiline
        case .connectionChanged:
            return L10n.Terminal.composerConnectionChanged
        case .readOnly: return L10n.Terminal.composerNotConnected
        case .uploadInProgress: return L10n.Terminal.composerUploads
        }
    }
}

/// One image or file staged inside the composer: a local thumbnail chip that
/// uploads in the background, then contributes its remote reference to the
/// next send. The local bytes are shown immediately, so previewing never
/// waits on the network.
public struct ComposerStagedAttachment: Equatable, Identifiable, Sendable {
    public enum State: Equatable, Sendable {
        case uploading(progress: Double)
        case ready(remoteReference: String)
        case failed(message: String)
    }

    public let id: String
    public var displayName: String
    public var thumbnailData: Data?
    public var state: State

    public init(id: String, displayName: String, thumbnailData: Data? = nil,
                state: State = .uploading(progress: 0)) {
        self.id = id
        self.displayName = displayName
        self.thumbnailData = thumbnailData
        self.state = state
    }

    public var isUploading: Bool {
        if case .uploading = state { return true }
        return false
    }

    public var isReady: Bool {
        if case .ready = state { return true }
        return false
    }

    /// The text this chip contributes to the next send, once it is ready.
    public var remoteReference: String? {
        if case let .ready(reference) = state { return reference }
        return nil
    }
}

/// The bytes a send writes, or the reason it refused. Bracketed paste wraps
/// the text when the running program enabled it (DEC 2004); Return is
/// appended outside the brackets when asked for. Unfinished IME candidates
/// (marked text) and terminal control characters never leave the composer,
/// and a multiline draft is refused when the program did not enable
/// bracketed paste, so its line breaks cannot run commands by accident.
public enum ComposerEncoder {
    public static func encode(
        text: String, appendReturn: Bool, bracketedPaste: Bool, hasMarkedText: Bool
    ) -> Result<Data, ComposerSendError> {
        if hasMarkedText { return .failure(.markedText) }
        if text.isEmpty { return .failure(.empty) }
        if hasControlCharacters(text) { return .failure(.controlCharacters) }
        if !bracketedPaste, text.contains("\n") || text.contains("\r") {
            return .failure(.unsafeMultiline)
        }
        guard let bytes = try? PasteSafety.bytes(text: text, bracketed: bracketedPaste) else {
            return .failure(.controlCharacters)
        }
        var data = Data(bytes)
        if appendReturn { data.append(0x0D) }
        return .success(data)
    }

    static func hasControlCharacters(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x00 ... 0x08, 0x0B ... 0x1F, 0x7F ... 0x9F: return true
            default: return false
            }
        }
    }
}

/// Per-session composer drafts, in memory only. A draft belongs to the
/// session it was written in: dismissing, switching sessions, disconnecting
/// or reconnecting never moves it to another session, and only a successful
/// send clears it.
public final class ComposerDraftStore {
    private var drafts: [String: String] = [:]

    public init() {}

    public func draft(forSessionID sessionID: String) -> String {
        drafts[sessionID] ?? ""
    }

    public func setDraft(_ text: String, forSessionID sessionID: String) {
        if text.isEmpty {
            drafts.removeValue(forKey: sessionID)
        } else {
            drafts[sessionID] = text
        }
    }

    public func clearDraft(forSessionID sessionID: String) {
        drafts.removeValue(forKey: sessionID)
    }

    public func hasDraft(forSessionID sessionID: String) -> Bool {
        !(drafts[sessionID] ?? "").isEmpty
    }
}

/// One presented composer for one session on one connection. Sending checks
/// the connection token captured when the composer opened, so a reconnect
/// (or a session switch) refuses to write into the new connection and keeps
/// the draft instead.
public final class ComposerModel {
    public let sessionID: String
    public let connectionToken: String
    private let store: ComposerDraftStore
    /// The in-progress editor text. Setting it writes the draft through to
    /// the store (like the Dart composer's `onChanged`); while the composer
    /// is open the editor may hold an unfinished IME candidate that the
    /// store also reflects but that can never be sent.
    public var text: String {
        get { editorText }
        set {
            editorText = newValue
            store.setDraft(newValue, forSessionID: sessionID)
        }
    }

    public var editorText = ""

    /// The staged attachment tray. Chips are local-first: a picked image shows
    /// here at once while its bytes upload, and only the ready ones contribute
    /// their remote reference to a send.
    public private(set) var stagedAttachments: [ComposerStagedAttachment] = []

    public init(store: ComposerDraftStore, sessionID: String, connectionToken: String) {
        self.store = store
        self.sessionID = sessionID
        self.connectionToken = connectionToken
        editorText = store.draft(forSessionID: sessionID)
    }

    /// Dismiss without sending: the editor text becomes the saved draft.
    public func dismiss() {
        store.setDraft(editorText, forSessionID: sessionID)
    }

    public func saveDraft() {
        dismiss()
    }

    public func stageAttachment(id: String, displayName: String, thumbnailData: Data? = nil) {
        stagedAttachments.append(ComposerStagedAttachment(
            id: id, displayName: displayName, thumbnailData: thumbnailData))
    }

    public func updateStagedAttachmentProgress(id: String, progress: Double) {
        guard let index = stagedAttachments.firstIndex(where: { $0.id == id }),
              stagedAttachments[index].isUploading else { return }
        stagedAttachments[index].state = .uploading(progress: min(max(progress, 0), 1))
    }

    public func completeStagedAttachment(id: String, remoteReference: String) {
        guard let index = stagedAttachments.firstIndex(where: { $0.id == id }) else { return }
        stagedAttachments[index].state = .ready(remoteReference: remoteReference)
    }

    public func failStagedAttachment(id: String, message: String) {
        guard let index = stagedAttachments.firstIndex(where: { $0.id == id }) else { return }
        stagedAttachments[index].state = .failed(message: message)
    }

    public func removeStagedAttachment(id: String) {
        stagedAttachments.removeAll { $0.id == id }
    }

    public func clearStagedAttachments() {
        stagedAttachments.removeAll()
    }

    /// Carries finished chips across a model rebuild (a reconnect rotates the
    /// connection token while the composer is hidden).
    public func restoreStagedAttachments(_ attachments: [ComposerStagedAttachment]) {
        stagedAttachments = attachments
    }

    /// The draft plus every ready remote reference, space-separated (or alone
    /// when the draft is empty). A newline would be refused on a program that
    /// did not enable bracketed paste, so the reference stays one line.
    static func composedText(draft: String, references: [String]) -> String {
        guard !references.isEmpty else { return draft }
        let joined = references.joined(separator: " ")
        guard !draft.isEmpty else { return joined }
        return draft.hasSuffix(" ") ? draft + joined : draft + " " + joined
    }

    /// Sends `editorText` when the connection is still the one the composer
    /// opened on; a successful send clears this session's draft only.
    public func send(
        hasMarkedText: Bool, bracketedPaste: Bool, currentConnectionToken: String, isReadOnly: Bool
    ) -> Result<Data, ComposerSendError> {
        send(appendReturn: false, hasMarkedText: hasMarkedText, bracketedPaste: bracketedPaste,
             currentConnectionToken: currentConnectionToken, isReadOnly: isReadOnly)
    }

    /// `send` with the Return toggle applied by the caller.
    public func send(
        appendReturn: Bool, hasMarkedText: Bool, bracketedPaste: Bool,
        currentConnectionToken: String, isReadOnly: Bool
    ) -> Result<Data, ComposerSendError> {
        guard currentConnectionToken == connectionToken else {
            store.setDraft(editorText, forSessionID: sessionID)
            return .failure(.connectionChanged)
        }
        guard !isReadOnly else {
            store.setDraft(editorText, forSessionID: sessionID)
            return .failure(.readOnly)
        }
        // Never send a reference whose upload has not finished: the remote
        // path would not exist yet.
        guard !stagedAttachments.contains(where: \.isUploading) else {
            store.setDraft(editorText, forSessionID: sessionID)
            return .failure(.uploadInProgress)
        }
        let outgoing = Self.composedText(
            draft: editorText, references: stagedAttachments.compactMap(\.remoteReference))
        switch ComposerEncoder.encode(
            text: outgoing, appendReturn: appendReturn, bracketedPaste: bracketedPaste,
            hasMarkedText: hasMarkedText) {
        case let .success(data):
            store.clearDraft(forSessionID: sessionID)
            editorText = ""
            stagedAttachments.removeAll()
            return .success(data)
        case let .failure(error):
            store.setDraft(editorText, forSessionID: sessionID)
            return .failure(error)
        }
    }
}
