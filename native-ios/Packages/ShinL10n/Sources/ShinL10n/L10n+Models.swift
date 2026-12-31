import Foundation

extension L10n {
    /// Labels of the ShinModels settings and session types (#906 PR 2).
    public enum Models {
        public static var homeLayoutCards: String { ShinL10n.tr("models.homeLayout.cards", fallback: "Cards") }
        public static var homeLayoutList: String { ShinL10n.tr("models.homeLayout.list", fallback: "List") }
        public static var strategyReadAndBuffer: String {
            ShinL10n.tr("models.keepAlive.strategy.readAndBuffer", fallback: "Read + Keep Latest")
        }
        public static var strategyPauseReading: String {
            ShinL10n.tr("models.keepAlive.strategy.pauseReading", fallback: "Pause Reading")
        }
        public static var strategyReadAndDiscard: String {
            ShinL10n.tr("models.keepAlive.strategy.readAndDiscard", fallback: "Read + Discard")
        }
        public static var strategyReadAndBufferDetail: String {
            ShinL10n.tr("models.keepAlive.strategy.readAndBuffer.detail", fallback: "Keeps draining SSH output while the app is backgrounded.")
        }
        public static var strategyPauseReadingDetail: String {
            ShinL10n.tr("models.keepAlive.strategy.pauseReading.detail", fallback: "Pauses shell output reads in the background to reduce activity.")
        }
        public static var strategyReadAndDiscardDetail: String {
            ShinL10n.tr("models.keepAlive.strategy.readAndDiscard.detail", fallback: "Drains remote output while backgrounded without rendering it into terminal buffers.")
        }
        public static var scopeMostRecent: String {
            ShinL10n.tr("models.keepAlive.scope.mostRecent", fallback: "Most Recent")
        }
        public static var scopePinned: String {
            ShinL10n.tr("models.keepAlive.scope.pinned", fallback: "Pinned Sessions")
        }
        public static var scopeAll: String { ShinL10n.tr("models.keepAlive.scope.all", fallback: "All Active") }
        public static var scopeMostRecentDetail: String {
            ShinL10n.tr("models.keepAlive.scope.mostRecent.detail", fallback: "Only the most recently active SSH session is preserved.")
        }
        public static var scopePinnedDetail: String {
            ShinL10n.tr("models.keepAlive.scope.pinned.detail", fallback: "Only sessions pinned from the terminal bar are preserved.")
        }
        public static var scopeAllDetail: String {
            ShinL10n.tr("models.keepAlive.scope.all.detail", fallback: "Every active SSH session is preserved.")
        }
        public static var cursorBlock: String { ShinL10n.tr("models.cursor.block", fallback: "Block") }
        public static var cursorBar: String { ShinL10n.tr("models.cursor.bar", fallback: "Bar") }
        public static var cursorUnderline: String { ShinL10n.tr("models.cursor.underline", fallback: "Underline") }
        public static var paletteAutomatic: String { ShinL10n.tr("models.palette.automatic", fallback: "Automatic") }
        public static var terminalThemeSystem: String { ShinL10n.tr("models.terminalTheme.system", fallback: "System") }
        public static var terminalThemeDark: String { ShinL10n.tr("models.terminalTheme.dark", fallback: "Dark") }
        public static var terminalThemeLight: String { ShinL10n.tr("models.terminalTheme.light", fallback: "Light") }
        public static var terminalThemeGreen: String { ShinL10n.tr("models.terminalTheme.green", fallback: "Green") }
        public static var fontSystem: String { ShinL10n.tr("models.font.system", fallback: "System Monospace") }
        public static var keyPaste: String { ShinL10n.tr("models.key.paste", fallback: "Paste") }
        public static var keySwitcher: String { ShinL10n.tr("models.key.switcher", fallback: "Switcher") }
        public static var keyAttach: String { ShinL10n.tr("models.key.attach", fallback: "Attach") }
        public static var keyVoice: String { ShinL10n.tr("models.key.voice", fallback: "Voice") }
        public static var voiceEngineOpenAiCompatible: String {
            ShinL10n.tr("models.voice.engine.openAiCompatible", fallback: "OpenAI compatible")
        }
        public static var voiceEngineBailian: String {
            ShinL10n.tr("models.voice.engine.bailian", fallback: "Alibaba Bailian")
        }
        public static var voiceStyleRaw: String { ShinL10n.tr("models.voice.style.raw", fallback: "Original") }
        public static var voiceStylePolish: String { ShinL10n.tr("models.voice.style.polish", fallback: "Polish") }
        public static var voiceStyleAgent: String { ShinL10n.tr("models.voice.style.agent", fallback: "Agent prompt") }
        public static var voiceStyleEnglish: String {
            ShinL10n.tr("models.voice.style.english", fallback: "To English")
        }
        public static var voiceLanguageAuto: String { ShinL10n.tr("models.voice.language.auto", fallback: "Automatic") }
        public static var sessionHcDetach: String {
            ShinL10n.tr("models.session.hcDetach", fallback: "Ctrl+\\ to detach")
        }
        public static var sessionOneWindow: String { ShinL10n.tr("models.session.oneWindow", fallback: "1 window") }
        public static func sessionWindows(_ count: Int) -> String {
            ShinL10n.trFormat("models.session.windows", fallback: "%lld windows", count)
        }
        public static var sessionAttached: String { ShinL10n.tr("models.session.attached", fallback: "Attached") }
        public static var sessionDetached: String { ShinL10n.tr("models.session.detached", fallback: "Detached") }
    }
}

extension L10n {
    /// Agent states and computer tree labels from Inventory (#906 PR 2).
    public enum Inventory {
        public static var working: String { ShinL10n.tr("inventory.state.working", fallback: "Working") }
        public static var done: String { ShinL10n.tr("inventory.state.done", fallback: "Done") }
        public static var needsYou: String { ShinL10n.tr("inventory.state.needsYou", fallback: "Needs you") }
        public static var failed: String { ShinL10n.tr("inventory.state.failed", fallback: "Failed") }
        public static var idle: String { ShinL10n.tr("inventory.state.idle", fallback: "Idle") }
        public static var active: String { ShinL10n.tr("inventory.state.active", fallback: "Active") }
        public static var quiet: String { ShinL10n.tr("inventory.state.quiet", fallback: "Quiet") }
        public static var question: String { ShinL10n.tr("inventory.state.question", fallback: "Question") }
        public static var approval: String { ShinL10n.tr("inventory.state.approval", fallback: "Approval") }
        public static var error: String { ShinL10n.tr("inventory.state.error", fallback: "Error") }
        public static var helperOne: String { ShinL10n.tr("inventory.helpers.one", fallback: "1 helper") }
        public static func helpers(_ count: Int) -> String {
            ShinL10n.trFormat("inventory.helpers.count", fallback: "%lld helpers", count)
        }
        public static func helperOneWorking(_ working: Int) -> String {
            ShinL10n.trFormat("inventory.helpers.oneWorking", fallback: "1 helper · %lld working", working)
        }
        public static func helpersWorking(_ count: Int, _ working: Int) -> String {
            ShinL10n.trFormat("inventory.helpers.countWorking", fallback: "%1$lld helpers · %2$lld working", count, working)
        }
        public static func exitedCode(_ code: Int) -> String {
            ShinL10n.trFormat("inventory.exited.code", fallback: "Exited (%lld)", code)
        }
        public static var killed: String { ShinL10n.tr("inventory.exited.killed", fallback: "Killed") }
        public static var signaled: String { ShinL10n.tr("inventory.exited.signaled", fallback: "Signaled") }
        public static var lost: String { ShinL10n.tr("inventory.exited.lost", fallback: "Lost") }
        public static var stopped: String { ShinL10n.tr("inventory.exited.stopped", fallback: "Stopped") }
        public static var exited: String { ShinL10n.tr("inventory.exited.exited", fallback: "Exited") }
        public static var unread: String { ShinL10n.tr("inventory.semantics.unread", fallback: "unread") }
        public static var inTab: String { ShinL10n.tr("inventory.semantics.inTab", fallback: "in a tab") }
        public static var tapToConnect: String {
            ShinL10n.tr("inventory.machine.tapToConnect", fallback: "Not connected · Tap to connect")
        }
        public static var notConnected: String {
            ShinL10n.tr("inventory.machine.notConnected", fallback: "Not connected")
        }
        public static var oneTabConnected: String {
            ShinL10n.tr("inventory.machine.oneTabConnected", fallback: "1 tab · Connected")
        }
        public static func tabsConnected(_ count: Int) -> String {
            ShinL10n.trFormat("inventory.machine.tabsConnected", fallback: "%lld tabs · Connected", count)
        }
        public static func window(_ index: Int) -> String {
            ShinL10n.trFormat("inventory.tree.window", fallback: "Window %lld", index)
        }
        public static func pane(_ index: Int) -> String {
            ShinL10n.trFormat("inventory.tree.pane", fallback: "Pane %lld", index)
        }
        public static var pinned: String { ShinL10n.tr("inventory.tree.pinned", fallback: "Pinned") }
        public static func rexSession(_ suffix: String) -> String {
            ShinL10n.trFormat("inventory.tree.rexSession", fallback: "session %@", suffix)
        }
        public static var shells: String { ShinL10n.tr("inventory.tree.shells", fallback: "Shells") }
        public static var anAgent: String { ShinL10n.tr("inventory.needsYou.anAgent", fallback: "An agent") }
        public static var rexProgram: String {
            ShinL10n.tr("inventory.needsYou.rexProgram", fallback: "A program in Rex")
        }
        public static func agentsNeedYou(_ count: Int) -> String {
            ShinL10n.trFormat("inventory.needsYou.agents", fallback: "%lld agents need you", count)
        }
        public static func subjectNeedsYou(_ subject: String) -> String {
            ShinL10n.trFormat("inventory.needsYou.subject", fallback: "%@ needs you", subject)
        }
        public static func sectionQuiet(_ count: Int) -> String {
            ShinL10n.trFormat("inventory.section.quiet", fallback: "Quiet (%lld)", count)
        }
        public static var agent: String { ShinL10n.tr("inventory.agent.generic", fallback: "Agent") }
        public static var other: String { ShinL10n.tr("inventory.group.other", fallback: "Other") }
        public static var notSeenRecently: String {
            ShinL10n.tr("inventory.hostNote.notSeenRecently", fallback: "Not seen recently")
        }
        public static var updatingHook: String {
            ShinL10n.tr("inventory.hostNote.updating", fallback: "Updating Hook…")
        }
        public static var hookOutdated: String {
            ShinL10n.tr("inventory.hostNote.hookOutdated", fallback: "Update Shinphony Hook on this computer to see its agents here")
        }
        public static var waitingFirstReport: String {
            ShinL10n.tr("inventory.hostNote.waiting", fallback: "Waiting for the first report")
        }
        public static var taskCompleted: String { ShinL10n.tr("inventory.push.completed", fallback: "Task completed") }
        public static var taskFailed: String { ShinL10n.tr("inventory.push.failed", fallback: "Task failed") }
        public static var taskNeedsAttention: String {
            ShinL10n.tr("inventory.push.attention", fallback: "Task needs your attention")
        }
        public static func otherTerminals(_ count: Int) -> String {
            ShinL10n.trFormat("inventory.tree.otherTerminals", fallback: "Other terminals (%lld)", count)
        }
        public static func older(_ count: Int) -> String {
            ShinL10n.trFormat("inventory.tree.older", fallback: "Older (%lld)", count)
        }
        public static var taskSessionGone: String {
            ShinL10n.tr("inventory.push.sessionGone", fallback: "That task’s session isn’t open any more.")
        }
        public static var fromNotifications: String {
            ShinL10n.tr("inventory.push.fromNotifications", fallback: "From notifications")
        }
        public static func spokenQuestion(_ headline: String, _ question: String) -> String {
            ShinL10n.trFormat("inventory.needsYou.spoken", fallback: "%1$@: %2$@", headline, question)
        }
    }
}
