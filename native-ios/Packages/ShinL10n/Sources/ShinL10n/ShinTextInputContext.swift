import Foundation

/// Stable `UIResponder.textInputContextIdentifier` buckets (#906 §2.2). iOS remembers the keyboard language per
/// identifier, so each role keeps its own (English in the terminal, Pinyin in the composer). The identifiers name a
/// role, never a tab or session, so the memory carries over to new tabs and launches.
public enum ShinTextInputContext: String, CaseIterable, Sendable {
    /// Raw shell and TUI input.
    case terminalShell = "net.potafree.shinphony.input.terminal"
    /// Natural-language prompts and answers to agents (composer, quick send, question panel, voice edit).
    case agentPrompt = "net.potafree.shinphony.input.prompt"
    /// The remote desktop keyboard bridge (the remote host may run its own IME).
    case remoteScreen = "net.potafree.shinphony.input.remote-screen"
    /// Display names and search queries.
    case searchAndNaming = "net.potafree.shinphony.input.general"
    /// ASCII endpoints, users, ports, paths and URLs.
    case technicalIdentifier = "net.potafree.shinphony.input.ascii"
    /// Source code and config files.
    case codeEditor = "net.potafree.shinphony.input.code"
}
