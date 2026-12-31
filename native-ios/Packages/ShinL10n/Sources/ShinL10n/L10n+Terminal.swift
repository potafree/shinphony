import Foundation

extension L10n {
    /// Terminal page, selection, composer, helpers, voice, attachments, key bar and history strings (#906 PR 2).
    public enum Terminal {
        public static var copyAsOneLine: String {
            ShinL10n.tr("terminal.selection.copyAsOneLine", fallback: "Copy as One Line")
        }
        public static var selectionOpen: String { ShinL10n.tr("terminal.selection.open", fallback: "Open") }
        public static var cleanUpAndCopy: String {
            ShinL10n.tr("terminal.selection.cleanUpAndCopy", fallback: "Clean Up & Copy")
        }
        public static var cleanUpJoin: String { ShinL10n.tr("terminal.cleanUp.join", fallback: "Join paragraphs") }
        public static var cleanUpQuotes: String { ShinL10n.tr("terminal.cleanUp.quotes", fallback: "Remove > prefix") }
        public static var cleanUpLinks: String { ShinL10n.tr("terminal.cleanUp.links", fallback: "Repair split links") }
        public static var cleanUpApply: String { ShinL10n.tr("terminal.cleanUp.apply", fallback: "Apply to Preview") }
        public static var cleanUpRestore: String {
            ShinL10n.tr("terminal.cleanUp.restore", fallback: "Restore Original")
        }
        public static var cleanUpUndo: String { ShinL10n.tr("terminal.cleanUp.undo", fallback: "Undo Change") }
        public static var cleanUpPreview: String {
            ShinL10n.tr("terminal.cleanUp.preview", fallback: "Editable preview")
        }
        public static var cleanUpFooter: String {
            ShinL10n.tr("terminal.cleanUp.footer", fallback: "Cleanup runs on this device. Hard-wrapped text cannot always be restored exactly.")
        }
        public static var cleanUpReview: String {
            ShinL10n.tr("terminal.cleanUp.review", fallback: "Review links, commands and numbers before copying.")
        }
        public static var cleanUpTooLong: String {
            ShinL10n.tr("terminal.cleanUp.tooLong", fallback: "Select less text to apply cleanup (up to 64K characters).")
        }
        public static var cleanUpClipboardFailed: String {
            ShinL10n.tr("terminal.cleanUp.clipboardFailed", fallback: "Could not write to the clipboard. Your draft is still here.")
        }
        public static var customizeKeyBar: String {
            ShinL10n.tr("terminal.action.customizeKeyBar", fallback: "Customize Key Bar")
        }
        public static var sessionDetails: String { ShinL10n.tr("terminal.action.details", fallback: "Session Details") }
        public static var terminalAppearance: String {
            ShinL10n.tr("terminal.action.appearance", fallback: "Terminal Appearance")
        }
        public static var disconnect: String { ShinL10n.tr("terminal.action.disconnect", fallback: "Disconnect") }
        public static var closeSession: String { ShinL10n.tr("terminal.action.close", fallback: "Close Session") }
        public static var tool: String { ShinL10n.tr("terminal.topBar.tool", fallback: "Tool") }
        public static var hostMonitor: String { ShinL10n.tr("terminal.topBar.hostMonitor", fallback: "Host Monitor") }
        public static func returnTo(_ title: String) -> String {
            ShinL10n.trFormat("terminal.topBar.returnTo", fallback: "Return to %@", title)
        }
        public static var returnAndCloseHelper: String {
            ShinL10n.tr("terminal.topBar.returnAndClose", fallback: "Return & Close Helper Tab")
        }
        public static var titleHint: String {
            ShinL10n.tr("terminal.topBar.titleHint", fallback: "Shows your sessions")
        }
        public static var helperOne: String { ShinL10n.tr("terminal.helpers.one", fallback: "1 helper") }
        public static func helpers(_ count: Int) -> String {
            ShinL10n.trFormat("terminal.helpers.count", fallback: "%lld helpers", count)
        }
        public static func helpersWorking(_ count: Int) -> String {
            ShinL10n.trFormat("terminal.helpers.working", fallback: "%lld working", count)
        }
        public static func helpersNeedYou(_ count: Int) -> String {
            ShinL10n.trFormat("terminal.helpers.needsYou", fallback: "%lld needs you", count)
        }
        public static var helpersTitle: String { ShinL10n.tr("terminal.helpers.title", fallback: "Helpers") }
        public static func helpersFinished(_ count: Int) -> String {
            ShinL10n.trFormat("terminal.helpers.finished", fallback: "Helpers (%lld finished)", count)
        }
        public static func helpersMenu(_ count: Int) -> String {
            ShinL10n.trFormat("terminal.helpers.menu", fallback: "Helpers (%lld)", count)
        }
        public static var siblingHelpers: String {
            ShinL10n.tr("terminal.helpers.siblings", fallback: "Sibling Helpers")
        }
        public static var helpersHint: String {
            ShinL10n.tr("terminal.helpers.hint", fallback: "Inspects child terminals")
        }
        public static func helpersLarge(_ count: Int) -> String {
            ShinL10n.trFormat("terminal.helpers.large", fallback: "Helpers: %lld", count)
        }
        public static func returnToParent(_ title: String) -> String {
            ShinL10n.trFormat("terminal.helpers.returnToParent", fallback: "Return to parent session, %@", title)
        }
        public static var siblingOneNeedsYou: String {
            ShinL10n.tr("terminal.helpers.siblingOne", fallback: "1 sibling helper needs you")
        }
        public static func siblingsNeedYou(_ count: Int) -> String {
            ShinL10n.trFormat("terminal.helpers.siblingCount", fallback: "%lld sibling helpers need you", count)
        }
        public static var siblingHint: String {
            ShinL10n.tr("terminal.helpers.siblingHint", fallback: "Long press shows sibling helpers")
        }
        public static var keyUpArrow: String { ShinL10n.tr("terminal.key.upArrow", fallback: "Up arrow") }
        public static var keyDownArrow: String { ShinL10n.tr("terminal.key.downArrow", fallback: "Down arrow") }
        public static var keyLeftArrow: String { ShinL10n.tr("terminal.key.leftArrow", fallback: "Left arrow") }
        public static var keyRightArrow: String { ShinL10n.tr("terminal.key.rightArrow", fallback: "Right arrow") }
        public static var keyEscape: String { ShinL10n.tr("terminal.key.escape", fallback: "Escape") }
        public static var hideKeyboard: String {
            ShinL10n.tr("terminal.keyBar.hideKeyboard", fallback: "Hide keyboard")
        }
        public static var showKeyboard: String {
            ShinL10n.tr("terminal.keyBar.showKeyboard", fallback: "Show keyboard")
        }
        public static var compose: String { ShinL10n.tr("terminal.keyBar.compose", fallback: "Compose") }
        public static var customizeKeyBarHint: String {
            ShinL10n.tr("terminal.keyBar.customize", fallback: "Customize key bar")
        }
        public static var switcherButton: String {
            ShinL10n.tr("terminal.keyBar.switcher", fallback: "Switch session")
        }
        public static var switcherButtonHint: String {
            ShinL10n.tr("terminal.keyBar.switcherHint", fallback: "Tap to switch sessions, or hold and drag up to scrub.")
        }
        public static var switcherNeedsYouOne: String {
            ShinL10n.tr("terminal.keyBar.switcherNeedsYouOne", fallback: "1 session needs you")
        }
        public static func switcherNeedsYouCount(_ count: Int) -> String {
            ShinL10n.trFormat("terminal.keyBar.switcherNeedsYouCount", fallback: "%lld sessions need you", count)
        }
        public static var modifierOnce: String {
            ShinL10n.tr("terminal.keyBar.modifierOnce", fallback: "On for the next key")
        }
        public static var modifierLocked: String { ShinL10n.tr("terminal.keyBar.modifierLocked", fallback: "Locked") }
        public static var composerPlaceholder: String {
            ShinL10n.tr("terminal.composer.placeholder", fallback: "Write a prompt…")
        }
        public static var composerAttach: String {
            ShinL10n.tr("terminal.composer.attach", fallback: "Attach image or file")
        }
        public static var sendWithReturn: String {
            ShinL10n.tr("terminal.composer.sendWithReturn", fallback: "Send with Return")
        }
        public static var bannerSignIn: String { ShinL10n.tr("terminal.banner.signIn", fallback: "Sign in to connect") }
        public static var bannerSignInAction: String {
            ShinL10n.tr("terminal.banner.signInAction", fallback: "Sign In")
        }
        public static var bannerDisconnected: String {
            ShinL10n.tr("terminal.banner.disconnected", fallback: "Disconnected")
        }
        public static var bannerNotConnected: String {
            ShinL10n.tr("terminal.banner.notConnected", fallback: "Not connected")
        }
        public static var bannerConnecting: String {
            ShinL10n.tr("terminal.banner.connecting", fallback: "Connecting…")
        }
        public static var bannerReconnecting: String {
            ShinL10n.tr("terminal.banner.reconnecting", fallback: "Reconnecting…")
        }
        public static func bannerConnectingTo(_ host: String) -> String {
            ShinL10n.trFormat("terminal.banner.connectingTo", fallback: "Connecting to %@…", host)
        }
        public static func bannerReconnectingTo(_ host: String) -> String {
            ShinL10n.trFormat("terminal.banner.reconnectingTo", fallback: "Reconnecting to %@…", host)
        }
        public static var bannerCouldNotConnect: String {
            ShinL10n.tr("terminal.banner.couldNotConnect", fallback: "Couldn't connect")
        }
        public static var bannerNoAnswer: String {
            ShinL10n.tr("terminal.banner.noAnswer", fallback: "The computer did not answer")
        }
        public static var bannerSessionEnded: String {
            ShinL10n.tr("terminal.banner.sessionEnded", fallback: "This session ended on the computer")
        }
        public static var bannerIdentity: String {
            ShinL10n.tr("terminal.banner.identity", fallback: "Sign-in settings are incomplete")
        }
        public static var bannerServerMissing: String {
            ShinL10n.tr("terminal.banner.serverMissing", fallback: "This computer was removed")
        }
        public static var bannerLink: String {
            ShinL10n.tr("terminal.banner.link", fallback: "Couldn't open the terminal")
        }
        public static var bannerLost: String { ShinL10n.tr("terminal.banner.lost", fallback: "Connection lost") }
        public static var inspectHelpers: String {
            ShinL10n.tr("terminal.page.inspectHelpers", fallback: "Inspect Helpers")
        }
        public static var returnToParentCommand: String {
            ShinL10n.tr("terminal.page.returnToParent", fallback: "Return to Parent")
        }
        public static var lastSnapshot: String { ShinL10n.tr("terminal.page.lastSnapshot", fallback: "Last snapshot") }
        public static func lastSnapshotAge(_ age: String) -> String {
            ShinL10n.trFormat("terminal.page.lastSnapshotAge", fallback: "Last snapshot · %@", age)
        }
        public static func minutesAgo(_ count: Int) -> String {
            ShinL10n.trFormat("terminal.page.minutesAgo", fallback: "%lldm ago", count)
        }
        public static func hoursAgo(_ count: Int) -> String {
            ShinL10n.trFormat("terminal.page.hoursAgo", fallback: "%lldh ago", count)
        }
        public static func daysAgo(_ count: Int) -> String {
            ShinL10n.trFormat("terminal.page.daysAgo", fallback: "%lldd ago", count)
        }
        public static var syncing: String { ShinL10n.tr("terminal.page.syncing", fallback: "Syncing…") }
        public static func syncingMegabytes(_ megabytes: Double) -> String {
            ShinL10n.trFormat("terminal.page.syncingMB", fallback: "Syncing… %.1f MB", megabytes)
        }
        public static var noTextToInsert: String {
            ShinL10n.tr("terminal.page.noText", fallback: "There is no text to insert.")
        }
        public static var notConnectedTextKept: String {
            ShinL10n.tr("terminal.page.notConnectedKept", fallback: "The session is not connected. Your text is still here.")
        }
        public static var toolTerminal: String { ShinL10n.tr("terminal.tool.terminal", fallback: "Terminal") }
        public static var toolFiles: String { ShinL10n.tr("terminal.tool.files", fallback: "Files") }
        public static var statusConnected: String { ShinL10n.tr("terminal.status.connected", fallback: "Connected") }
        public static var statusConnecting: String { ShinL10n.tr("terminal.status.connecting", fallback: "Connecting") }
        public static var statusReconnecting: String {
            ShinL10n.tr("terminal.status.reconnecting", fallback: "Reconnecting")
        }
        public static var statusNeedsYou: String { ShinL10n.tr("terminal.status.needsYou", fallback: "Needs you") }
        public static var statusFailed: String { ShinL10n.tr("terminal.status.failed", fallback: "Failed") }
        public static var statusDisconnected: String {
            ShinL10n.tr("terminal.status.disconnected", fallback: "Disconnected")
        }
        public static var toolUnavailable: String {
            ShinL10n.tr("terminal.tool.unavailable", fallback: "Not available in this build yet.")
        }
        public static var copyLastOutput: String {
            ShinL10n.tr("terminal.output.copyLast", fallback: "Copy last command output")
        }
        public static var previousOutput: String {
            ShinL10n.tr("terminal.output.previous", fallback: "Previous command output")
        }
        public static var nextOutput: String { ShinL10n.tr("terminal.output.next", fallback: "Next command output") }
        public static var copyWholeBuffer: String {
            ShinL10n.tr("terminal.output.copyBuffer", fallback: "Copy whole buffer")
        }
        public static var outputSetupMenu: String {
            ShinL10n.tr("terminal.output.setup", fallback: "Command output setup…")
        }
        public static var outputMenu: String { ShinL10n.tr("terminal.output.menu", fallback: "Command output") }
        public static var outputSetupTitle: String {
            ShinL10n.tr("terminal.output.setupTitle", fallback: "Command Output Shortcuts")
        }
        public static var outputSetupBody: String {
            ShinL10n.tr("terminal.output.setupBody", fallback: "Shinphony uses OSC 133 shell markers to copy and jump between command outputs. This shell has not sent any markers yet. Add the matching snippet on the server, then open a new terminal tab.")
        }
        public static var outputSetupBash: String {
            ShinL10n.tr("terminal.output.setupBash", fallback: "Bash requires version 4.4 or later. tmux passthrough is enabled automatically for Shinphony sessions.")
        }
        public static var bashSetupCopied: String {
            ShinL10n.tr("terminal.output.bashCopied", fallback: "Bash setup copied")
        }
        public static var zshSetupCopied: String {
            ShinL10n.tr("terminal.output.zshCopied", fallback: "Zsh setup copied")
        }
        public static var copySetupSnippet: String {
            ShinL10n.tr("terminal.output.copySnippet", fallback: "Copy setup snippet")
        }
        public static func copySetupSnippetFor(_ shell: String) -> String {
            ShinL10n.trFormat("terminal.output.copySnippetFor", fallback: "Copy %@ setup snippet", shell)
        }
        public static func attachmentPreview(_ name: String) -> String {
            ShinL10n.trFormat("terminal.attachment.preview", fallback: "Preview %@", name)
        }
        public static func attachmentRemove(_ name: String) -> String {
            ShinL10n.trFormat("terminal.attachment.remove", fallback: "Remove %@", name)
        }
        public static var attachmentUploading: String {
            ShinL10n.tr("terminal.attachment.uploading", fallback: "Uploading")
        }
        public static var attachmentReady: String { ShinL10n.tr("terminal.attachment.ready", fallback: "Ready") }
        public static func attachmentPreviewOf(_ name: String) -> String {
            ShinL10n.trFormat("terminal.attachment.previewOf", fallback: "Preview of %@", name)
        }
        public static var composerEmpty: String {
            ShinL10n.tr("terminal.composer.empty", fallback: "Write something first.")
        }
        public static var composerMarked: String {
            ShinL10n.tr("terminal.composer.marked", fallback: "Finish choosing your input text first.")
        }
        public static var composerControl: String {
            ShinL10n.tr("terminal.composer.control", fallback: "Remove terminal control characters before sending.")
        }
        public static var composerMultiline: String {
            ShinL10n.tr("terminal.composer.multiline", fallback: "This terminal does not support protected multiline paste. Send one line at a time.")
        }
        public static var composerConnectionChanged: String {
            ShinL10n.tr("terminal.composer.connectionChanged", fallback: "Connection changed. Your draft is kept; reopen Compose after reconnecting.")
        }
        public static var composerNotConnected: String {
            ShinL10n.tr("terminal.composer.notConnected", fallback: "This session is not connected. Your draft is kept.")
        }
        public static var composerUploads: String {
            ShinL10n.tr("terminal.composer.uploads", fallback: "Wait for uploads to finish before sending.")
        }
        public static var openTerminalToRespond: String {
            ShinL10n.tr("terminal.helperAction.openToRespond", fallback: "Open Terminal to Respond")
        }
        public static var openTerminal: String { ShinL10n.tr("terminal.helperAction.open", fallback: "Open Terminal") }
        public static var copyOutput: String {
            ShinL10n.tr("terminal.helperAction.copyOutput", fallback: "Copy Output")
        }
        public static var newSessionInFolder: String {
            ShinL10n.tr("terminal.helperAction.newSession", fallback: "New Session in Folder")
        }
        public static var sendEllipsis: String { ShinL10n.tr("terminal.helperAction.send", fallback: "Send…") }
        public static var interrupt: String { ShinL10n.tr("terminal.helperAction.interrupt", fallback: "Interrupt") }
        public static var killHelper: String { ShinL10n.tr("terminal.helperAction.kill", fallback: "Kill Helper…") }
        public static var removeRecord: String {
            ShinL10n.tr("terminal.helperAction.removeRecord", fallback: "Remove Record")
        }
        public static var moreActions: String { ShinL10n.tr("terminal.helperAction.more", fallback: "More Actions") }
        public static func helperExitedCode(_ code: Int) -> String {
            ShinL10n.trFormat("terminal.helperStatus.exited", fallback: "Exited (%lld)", code)
        }
        public static var helperKilled: String { ShinL10n.tr("terminal.helperStatus.killed", fallback: "Killed") }
        public static var helperLost: String { ShinL10n.tr("terminal.helperStatus.lost", fallback: "Lost") }
        public static var helperExited: String { ShinL10n.tr("terminal.helperStatus.exitedPlain", fallback: "Exited") }
        public static var helperNeedsYou: String {
            ShinL10n.tr("terminal.helperStatus.needsYou", fallback: "Needs you")
        }
        public static var helperError: String { ShinL10n.tr("terminal.helperStatus.error", fallback: "Error") }
        public static var helperWorking: String { ShinL10n.tr("terminal.helperStatus.working", fallback: "Working") }
        public static var helperDone: String { ShinL10n.tr("terminal.helperStatus.done", fallback: "Done") }
        public static var helperIdle: String { ShinL10n.tr("terminal.helperStatus.idle", fallback: "Idle") }
        public static func childOfLower(_ parent: String) -> String {
            ShinL10n.trFormat("terminal.helperStrip.childOf", fallback: "child of %@", parent)
        }
        public static var hideFinished: String {
            ShinL10n.tr("terminal.helperStrip.hideFinished", fallback: "Hide Finished")
        }
        public static func finishedCount(_ count: Int) -> String {
            ShinL10n.trFormat("terminal.helperStrip.finished", fallback: "Finished (%lld)", count)
        }
        public static var live: String { ShinL10n.tr("terminal.helpersSheet.live", fallback: "Live") }
        public static var helpersEmpty: String {
            ShinL10n.tr("terminal.helpersSheet.empty", fallback: "No helpers right now. Helpers started with hc run --parent appear here.")
        }
        public static func childOf(_ parent: String) -> String {
            ShinL10n.trFormat("terminal.helpersSheet.childOf", fallback: "Child of %@", parent)
        }
        public static func onMachine(_ machine: String) -> String {
            ShinL10n.trFormat("terminal.helpersSheet.on", fallback: "on %@", machine)
        }
        public static func turn(_ turn: Int) -> String {
            ShinL10n.trFormat("terminal.helpersSheet.turn", fallback: "turn %lld", turn)
        }
        public static func ranFor(_ duration: String) -> String {
            ShinL10n.trFormat("terminal.helpersSheet.ranFor", fallback: "Ran for %@", duration)
        }
        public static var loadingOutput: String {
            ShinL10n.tr("terminal.helpersSheet.loading", fallback: "Loading output…")
        }
        public static var noOutputYet: String {
            ShinL10n.tr("terminal.helpersSheet.noOutput", fallback: "No output yet")
        }
        public static func peerDisconnected(_ peer: String) -> String {
            ShinL10n.trFormat("terminal.helpersSheet.peerDown", fallback: "Peer machine '%@' is currently disconnected from herdr-core.", peer)
        }
        public static func helperTitleNeedsYou(_ title: String) -> String {
            ShinL10n.trFormat("terminal.helpersSheet.needsYou", fallback: "%@ needs you", title)
        }
        public static func messageHelper(_ title: String) -> String {
            ShinL10n.trFormat("terminal.helpersSheet.message", fallback: "Message %@…", title)
        }
        public static var sendUnavailable: String {
            ShinL10n.tr("terminal.helpersSheet.sendUnavailable", fallback: "Sending is not available.")
        }
        public static func sentTo(_ title: String) -> String {
            ShinL10n.trFormat("terminal.helpersSheet.sentTo", fallback: "Sent to %@", title)
        }
        public static func titleStopped(_ title: String) -> String {
            ShinL10n.trFormat("terminal.helpersSheet.stopped", fallback: "%@ stopped", title)
        }
        public static func titleExited(_ title: String) -> String {
            ShinL10n.trFormat("terminal.helpersSheet.exited", fallback: "%@ exited", title)
        }
        public static func titleStillWorking(_ title: String) -> String {
            ShinL10n.trFormat("terminal.helpersSheet.stillWorking", fallback: "%@ is still working", title)
        }
        public static func interruptSent(_ title: String) -> String {
            ShinL10n.trFormat("terminal.helpersSheet.interruptSent", fallback: "Interrupt sent to %@", title)
        }
        public static func titleWaiting(_ title: String) -> String {
            ShinL10n.trFormat("terminal.helpersSheet.waiting", fallback: "%@ is waiting on a prompt", title)
        }
        public static func killTitle(_ title: String) -> String {
            ShinL10n.trFormat("terminal.helpersSheet.killTitle", fallback: "Kill %@?", title)
        }
        public static func killMessage(_ address: String) -> String {
            ShinL10n.trFormat("terminal.helpersSheet.killMessage", fallback: "Running work in %@ will be terminated.", address)
        }
        public static var kill: String { ShinL10n.tr("terminal.helpersSheet.kill", fallback: "Kill") }
        public static func killedTitle(_ title: String) -> String {
            ShinL10n.trFormat("terminal.helpersSheet.killed", fallback: "Killed %@", title)
        }
        public static func removedTitle(_ title: String) -> String {
            ShinL10n.trFormat("terminal.helpersSheet.removed", fallback: "Removed %@", title)
        }
        public static var previousHelper: String {
            ShinL10n.tr("terminal.helpersSheet.previous", fallback: "Previous Helper")
        }
        public static var nextHelper: String { ShinL10n.tr("terminal.helpersSheet.next", fallback: "Next Helper") }
        public static var openInTerminal: String {
            ShinL10n.tr("terminal.helpersSheet.openInTerminal", fallback: "Open in Terminal")
        }
        public static func helperIndex(_ index: Int) -> String {
            ShinL10n.trFormat("terminal.helpersSheet.helperIndex", fallback: "Helper %lld", index)
        }
        public static var latest: String { ShinL10n.tr("terminal.peek.latest", fallback: "Latest") }
        public static var helperOutput: String { ShinL10n.tr("terminal.peek.output", fallback: "Helper output") }
        public static var jumpToLatest: String { ShinL10n.tr("terminal.peek.jump", fallback: "Jump to latest output") }
        public static var showingLiveScreen: String {
            ShinL10n.tr("terminal.peek.live", fallback: "Showing live screen")
        }
        public static var quickSendWaiting: String {
            ShinL10n.tr("terminal.quickSend.waiting", fallback: "This helper is waiting on a prompt. Open Terminal to respond, or send anyway.")
        }
        public static var message: String { ShinL10n.tr("terminal.quickSend.message", fallback: "Message") }
        public static var messageThisHelper: String {
            ShinL10n.tr("terminal.quickSend.placeholder", fallback: "Message this helper…")
        }
        public static var cancelMessage: String { ShinL10n.tr("terminal.quickSend.cancel", fallback: "Cancel Message") }
        public static var sendAnyway: String { ShinL10n.tr("terminal.quickSend.sendAnyway", fallback: "Send Anyway") }
        public static var voiceSessionGone: String {
            ShinL10n.tr("terminal.voice.sessionGone", fallback: "The session is no longer open. Your text is still here.")
        }
        public static var voiceCancel: String { ShinL10n.tr("terminal.voice.cancel", fallback: "Cancel voice input") }
        public static var voiceFinish: String { ShinL10n.tr("terminal.voice.finish", fallback: "Finish voice input") }
        public static func voiceRecording(_ hint: String) -> String {
            ShinL10n.trFormat("terminal.voice.recording", fallback: "Recording. %@", hint)
        }
        public static var transcribing: String { ShinL10n.tr("terminal.voice.transcribing", fallback: "Transcribing…") }
        public static func applyingStyle(_ style: String) -> String {
            ShinL10n.trFormat("terminal.voice.applying", fallback: "Applying %@…", style)
        }
        public static var releaseToCancel: String {
            ShinL10n.tr("terminal.voice.releaseCancel", fallback: "Release to cancel")
        }
        public static var tapToFinish: String {
            ShinL10n.tr("terminal.voice.tapToFinish", fallback: "Tap the microphone to finish")
        }
        public static var releaseToFinish: String {
            ShinL10n.tr("terminal.voice.releaseFinish", fallback: "Release to finish · slide up to cancel")
        }
        public static var voiceInput: String { ShinL10n.tr("terminal.voice.input", fallback: "Voice input") }
        public static var voiceInputHint: String {
            ShinL10n.tr("terminal.voice.inputHint", fallback: "Tap to start dictating; tap again to finish, or hold to talk.")
        }
        public static var stopVoiceInput: String { ShinL10n.tr("terminal.voice.stop", fallback: "Stop voice input") }
        public static var insert: String { ShinL10n.tr("terminal.voice.insert", fallback: "Insert") }
        public static var insertAndEnter: String {
            ShinL10n.tr("terminal.voice.insertEnter", fallback: "Insert & Enter")
        }
        public static var voiceInputTitle: String { ShinL10n.tr("terminal.voice.title", fallback: "Voice Input") }
        public static var discard: String { ShinL10n.tr("terminal.voice.discard", fallback: "Discard") }
        public static var transcript: String { ShinL10n.tr("terminal.voice.transcript", fallback: "Transcript") }
        public static func insertInto(_ target: String) -> String {
            ShinL10n.trFormat("terminal.voice.insertInto", fallback: "Insert into %@", target)
        }
        public static var style: String { ShinL10n.tr("terminal.voice.style", fallback: "Style") }
        public static func styleTimedOut(_ style: String) -> String {
            ShinL10n.trFormat("terminal.voice.timedOut", fallback: "%@ timed out. Try again, or edit the original.", style)
        }
        public static func couldNotApply(_ style: String) -> String {
            ShinL10n.trFormat("terminal.voice.couldNotApply", fallback: "Could not apply %@.", style)
        }
        public static var couldNotInsert: String {
            ShinL10n.tr("terminal.voice.couldNotInsert", fallback: "Could not insert. Your text is still here.")
        }
        public static var theComputer: String { ShinL10n.tr("terminal.attach.theComputer", fallback: "the computer") }
        public static var clipboardNoImage: String {
            ShinL10n.tr("terminal.attach.noImage", fallback: "Clipboard has no image")
        }
        public static var uploadCancelledSession: String {
            ShinL10n.tr("terminal.attach.sessionChanged", fallback: "Upload cancelled because the session changed")
        }
        public static var pasteImage: String {
            ShinL10n.tr("terminal.attach.pasteImage", fallback: "Paste clipboard image")
        }
        public static var pasteImageDetail: String {
            ShinL10n.tr("terminal.attach.pasteImageDetail", fallback: "Use the image on the clipboard")
        }
        public static var choosePhotos: String {
            ShinL10n.tr("terminal.attach.photos", fallback: "Choose photos or videos")
        }
        public static var choosePhotosDetail: String {
            ShinL10n.tr("terminal.attach.photosDetail", fallback: "Up to 9 photos or videos")
        }
        public static var editImage: String { ShinL10n.tr("terminal.attach.edit", fallback: "Edit an image") }
        public static var editImageDetail: String {
            ShinL10n.tr("terminal.attach.editDetail", fallback: "Crop or mark up one image, then upload")
        }
        public static var chooseFiles: String { ShinL10n.tr("terminal.attach.files", fallback: "Choose files") }
        public static var chooseFilesDetail: String {
            ShinL10n.tr("terminal.attach.filesDetail", fallback: "Select one or more local files")
        }
        public static var uploaded: String { ShinL10n.tr("terminal.attach.uploaded", fallback: "Uploaded") }
        public static func uploadedFiles(_ count: Int) -> String {
            ShinL10n.trFormat("terminal.attach.uploadedFiles", fallback: "Uploaded %lld files", count)
        }
        public static var uploadFailed: String { ShinL10n.tr("terminal.attach.failed", fallback: "Upload failed") }
        public static func uploadedPartial(_ completed: Int, _ total: Int) -> String {
            ShinL10n.trFormat("terminal.attach.partial", fallback: "Uploaded %1$lld of %2$lld", completed, total)
        }
        public static var uploadCancelled: String {
            ShinL10n.tr("terminal.attach.cancelled", fallback: "Upload cancelled")
        }
        public static var attachTitle: String { ShinL10n.tr("terminal.attach.title", fallback: "Attach to Terminal") }
        public static var attachFooter: String {
            ShinL10n.tr("terminal.attach.footer", fallback: "Uploads to the current remote directory and inserts a reference.")
        }
        public static var sizeSmaller: String { ShinL10n.tr("terminal.attach.smaller", fallback: "Smaller") }
        public static var sizeOriginal: String { ShinL10n.tr("terminal.attach.original", fallback: "Original") }
        public static var sizeTitle: String { ShinL10n.tr("terminal.attach.sizeTitle", fallback: "Photo & Video Size") }
        public static var sizeLabel: String {
            ShinL10n.tr("terminal.attach.sizeLabel", fallback: "Photo and video size")
        }
        public static var sizeFooter: String {
            ShinL10n.tr("terminal.attach.sizeFooter", fallback: "The reference is inserted without pressing Enter, so you can add instructions before sending.")
        }
        public static var sizeSmallerDetail: String {
            ShinL10n.tr("terminal.attach.smallerDetail", fallback: "Photos as JPEG ≤ 2560 px, videos 1080p, screenshots stay PNG. Location removed.")
        }
        public static var sizeOriginalDetail: String {
            ShinL10n.tr("terminal.attach.originalDetail", fallback: "Exactly what you picked, location included.")
        }
        public static var cancelUpload: String {
            ShinL10n.tr("terminal.attach.cancelUpload", fallback: "Cancel upload")
        }
        public static var imageRejected: String {
            ShinL10n.tr("terminal.attach.rejected", fallback: "Choose one still image, up to 16 MB")
        }
        public static var imageUnreadable: String {
            ShinL10n.tr("terminal.attach.unreadable", fallback: "Cannot edit this image. Use a still PNG, JPEG or HEIC, up to 16 MB and 8 megapixels. You can still upload the original with Choose files.")
        }
        public static var cropFrame: String { ShinL10n.tr("terminal.image.cropFrame", fallback: "Crop frame") }
        public static var inkRed: String { ShinL10n.tr("terminal.image.red", fallback: "Red") }
        public static var inkBlack: String { ShinL10n.tr("terminal.image.black", fallback: "Black") }
        public static var inkWhite: String { ShinL10n.tr("terminal.image.white", fallback: "White") }
        public static var inkAmber: String { ShinL10n.tr("terminal.image.amber", fallback: "Amber") }
        public static var strokeThin: String { ShinL10n.tr("terminal.image.thin", fallback: "Thin") }
        public static var strokeMedium: String { ShinL10n.tr("terminal.image.medium", fallback: "Medium") }
        public static var strokeThick: String { ShinL10n.tr("terminal.image.thick", fallback: "Thick") }
        public static var toolCrop: String { ShinL10n.tr("terminal.image.crop", fallback: "Crop") }
        public static var toolDraw: String { ShinL10n.tr("terminal.image.draw", fallback: "Draw") }
        public static var toolCover: String { ShinL10n.tr("terminal.image.cover", fallback: "Cover") }
        public static var toolArrow: String { ShinL10n.tr("terminal.image.arrow", fallback: "Arrow") }
        public static var toolBox: String { ShinL10n.tr("terminal.image.box", fallback: "Box") }
        public static var cropHint: String {
            ShinL10n.tr("terminal.image.cropHint", fallback: "Drag the frame edges to crop")
        }
        public static var drawHint: String {
            ShinL10n.tr("terminal.image.drawHint", fallback: "Draw directly on the image")
        }
        public static var coverHint: String {
            ShinL10n.tr("terminal.image.coverHint", fallback: "Drag over anything private to hide it")
        }
        public static var arrowHint: String {
            ShinL10n.tr("terminal.image.arrowHint", fallback: "Drag to place an arrow")
        }
        public static var boxHint: String { ShinL10n.tr("terminal.image.boxHint", fallback: "Drag to draw a box") }
        public static var editImageTitle: String { ShinL10n.tr("terminal.image.title", fallback: "Edit Image") }
        public static func uploadsEdited(_ host: String) -> String {
            ShinL10n.trFormat("terminal.image.uploadsTo", fallback: "Uploads the edited image to %@", host)
        }
        public static var image: String { ShinL10n.tr("terminal.image.image", fallback: "Image") }
        public static var prepareFailed: String {
            ShinL10n.tr("terminal.image.prepareFailed", fallback: "Could not prepare the edited image. Try again, or upload the original with Choose files.")
        }
        public static var strokeWidth: String { ShinL10n.tr("terminal.image.strokeWidth", fallback: "Stroke width") }
        public static var newCustomAction: String { ShinL10n.tr("terminal.custom.new", fallback: "New Custom Action") }
        public static var editCustomAction: String {
            ShinL10n.tr("terminal.custom.edit", fallback: "Edit Custom Action")
        }
        public static var textToSend: String { ShinL10n.tr("terminal.custom.textToSend", fallback: "Text to send") }
        public static var actionType: String { ShinL10n.tr("terminal.custom.type", fallback: "Action type") }
        public static var typeLabel: String { ShinL10n.tr("terminal.custom.typeShort", fallback: "Type") }
        public static var typeText: String { ShinL10n.tr("terminal.custom.text", fallback: "Text") }
        public static var typeShortcut: String { ShinL10n.tr("terminal.custom.shortcut", fallback: "Shortcut") }
        public static var checkThis: String { ShinL10n.tr("terminal.custom.checkThis", fallback: "Check this") }
        public static var appendReturn: String {
            ShinL10n.tr("terminal.custom.appendReturn", fallback: "Append Return")
        }
        public static var key: String { ShinL10n.tr("terminal.custom.key", fallback: "Key") }
        public static func shortcutKeyLabel(_ key: String) -> String {
            ShinL10n.trFormat("terminal.custom.shortcutKey", fallback: "Shortcut key, %@", key)
        }
        public static var pasteWhenPressed: String {
            ShinL10n.tr("terminal.custom.pasteHint", fallback: "Paste clipboard text when pressed")
        }
        public static var customMissing: String {
            ShinL10n.tr("terminal.custom.missing", fallback: "This custom action no longer exists.")
        }
        public static var nameRequired: String {
            ShinL10n.tr("terminal.custom.nameRequired", fallback: "Name is required.")
        }
        public static func nameTooLong(_ max: Int) -> String {
            ShinL10n.trFormat("terminal.custom.nameTooLong", fallback: "Name must be %lld characters or fewer.", max)
        }
        public static var enterText: String {
            ShinL10n.tr("terminal.custom.enterText", fallback: "Enter text to send.")
        }
        public static func customLimit(_ max: Int) -> String {
            ShinL10n.trFormat("terminal.custom.limit", fallback: "Custom action limit reached (%lld).", max)
        }
        public static func toolbarFull(_ max: Int) -> String {
            ShinL10n.trFormat("terminal.custom.full", fallback: "Toolbar is full (%1$lld/%1$lld). Remove a key first.", max)
        }
        public static var pinnedRight: String {
            ShinL10n.tr("terminal.keyBarSettings.pinnedRight", fallback: "Pinned Right")
        }
        public static var pinnedRightFooter: String {
            ShinL10n.tr("terminal.keyBarSettings.pinnedRightFooter", fallback: "Up to 3 keys stay pinned on the right. Drag handles to reorder or move between Pinned Right and Active keys.")
        }
        public static var activeKeys: String { ShinL10n.tr("terminal.keyBarSettings.active", fallback: "Active keys") }
        public static var availableKeys: String {
            ShinL10n.tr("terminal.keyBarSettings.available", fallback: "Available keys")
        }
        public static var customActions: String {
            ShinL10n.tr("terminal.keyBarSettings.custom", fallback: "Custom actions")
        }
        public static var keyBar: String { ShinL10n.tr("terminal.keyBarSettings.title", fallback: "Key Bar") }
        public static var addCustomAction: String {
            ShinL10n.tr("terminal.keyBarSettings.addCustom", fallback: "Add custom action")
        }
        public static func toolbarItems(_ count: Int, _ max: Int) -> String {
            ShinL10n.trFormat("terminal.keyBarSettings.count", fallback: "%1$lld/%2$lld toolbar items", count, max)
        }
        public static var customNoneYet: String {
            ShinL10n.tr("terminal.keyBarSettings.noneYet", fallback: "None yet. Use + to add a macro, shortcut or paste action.")
        }
        public static var required: String { ShinL10n.tr("terminal.keyBarSettings.required", fallback: "Required") }
        public static var resetToolbar: String {
            ShinL10n.tr("terminal.keyBarSettings.reset", fallback: "Reset Toolbar Layout")
        }
        public static var loadOlderHistory: String {
            ShinL10n.tr("terminal.history.loadOlder", fallback: "Load older history")
        }
        public static var backToLiveTitle: String {
            ShinL10n.tr("terminal.history.backToLive", fallback: "Back to Live")
        }
        public static var scrollbackHistory: String {
            ShinL10n.tr("terminal.history.title", fallback: "Scrollback history")
        }
        public static var backToLiveNewOutput: String {
            ShinL10n.tr("terminal.history.backToLiveNew", fallback: "Back to live, new output")
        }
        public static var backToLive: String {
            ShinL10n.tr("terminal.history.backToLiveA11y", fallback: "Back to live")
        }
        public static var loadingOlderHistory: String {
            ShinL10n.tr("terminal.history.loadingOlder", fallback: "Loading older history")
        }
    }
}
