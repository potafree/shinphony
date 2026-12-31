import Foundation

extension L10n {
    /// App shell chrome (#906 PR 3).
    public enum Shell {
        public static var appearance: String { ShinL10n.tr("shell.appearance", fallback: "Appearance") }
        public static var emptyList: String {
            ShinL10n.tr(
                "shell.emptyList",
                fallback: "Computers and sessions appear here once you add a computer.")
        }
    }

    /// TerminalUI: accessibility, link actions, hardware keyboard commands, paste safety (#906 PR 3).
    public enum TerminalKit {
        public static var selectionStart: String {
            ShinL10n.tr(
                "terminalKit.selectionStart",
                fallback: "Selection start")
        }
        public static var selectionEnd: String { ShinL10n.tr("terminalKit.selectionEnd", fallback: "Selection end") }
        public static var keyEscape: String { ShinL10n.tr("terminalKit.keyEscape", fallback: "Escape") }
        public static var keyTab: String { ShinL10n.tr("terminalKit.keyTab", fallback: "Tab") }
        public static var keyControl: String { ShinL10n.tr("terminalKit.keyControl", fallback: "Control") }
        public static var keyOption: String { ShinL10n.tr("terminalKit.keyOption", fallback: "Option") }
        public static var keyLeft: String { ShinL10n.tr("terminalKit.keyLeft", fallback: "Left arrow") }
        public static var keyDown: String { ShinL10n.tr("terminalKit.keyDown", fallback: "Down arrow") }
        public static var keyUp: String { ShinL10n.tr("terminalKit.keyUp", fallback: "Up arrow") }
        public static var keyRight: String { ShinL10n.tr("terminalKit.keyRight", fallback: "Right arrow") }
        public static var keyReturn: String { ShinL10n.tr("terminalKit.keyReturn", fallback: "Return") }
        public static var terminal: String { ShinL10n.tr("terminalKit.terminal", fallback: "Terminal") }
        public static var terminalReady: String {
            ShinL10n.tr(
                "terminalKit.terminalReady",
                fallback: "Terminal ready")
        }
        public static var linkOpen: String { ShinL10n.tr("terminalKit.linkOpen", fallback: "Open") }
        public static var linkPreviewViaSsh: String {
            ShinL10n.tr(
                "terminalKit.linkPreviewViaSsh",
                fallback: "Preview via SSH")
        }
        public static var linkOpenInBrowser: String {
            ShinL10n.tr(
                "terminalKit.linkOpenInBrowser",
                fallback: "Open in Browser")
        }
        public static var linkCopy: String { ShinL10n.tr("terminalKit.linkCopy", fallback: "Copy link") }
        public static var linkShowInFiles: String {
            ShinL10n.tr(
                "terminalKit.linkShowInFiles",
                fallback: "Show in Files")
        }
        public static func openFileNamed(_ value: String) -> String {
            ShinL10n.trFormat(
                "terminalKit.openFileNamed",
                fallback: "Open file: %@",
                value)
        }
        public static func openLinkNamed(_ value: String) -> String {
            ShinL10n.trFormat(
                "terminalKit.openLinkNamed",
                fallback: "Open link: %@",
                value)
        }
        public static func charactersSelected(_ value: Int) -> String {
            ShinL10n.trFormat(
                "terminalKit.charactersSelected",
                fallback: "%lld characters selected",
                value)
        }
        public static var cmdSwitchSession: String {
            ShinL10n.tr(
                "terminalKit.cmdSwitchSession",
                fallback: "Switch Session")
        }
        public static var cmdPreviousSession: String {
            ShinL10n.tr(
                "terminalKit.cmdPreviousSession",
                fallback: "Previous Session")
        }
        public static var cmdNewSession: String { ShinL10n.tr("terminalKit.cmdNewSession", fallback: "New Session") }
        public static func cmdToolN(_ value: Int) -> String {
            ShinL10n.trFormat(
                "terminalKit.cmdToolN",
                fallback: "Tool %lld",
                value)
        }
        public static var cmdCloseSession: String {
            ShinL10n.tr(
                "terminalKit.cmdCloseSession",
                fallback: "Close Session")
        }
        public static var pasteMultipleTitle: String {
            ShinL10n.tr(
                "terminalKit.pasteMultipleTitle",
                fallback: "Paste multiple lines?")
        }
        public static var pasteAnyway: String { ShinL10n.tr("terminalKit.pasteAnyway", fallback: "Paste anyway") }
        public static func linesWillBeSent(_ value: Int) -> String {
            ShinL10n.trFormat(
                "terminalKit.linesWillBeSent",
                fallback: "%lld lines will be sent to the terminal.",
                value)
        }
    }

    /// ShinDesign components that carry their own accessibility text (#906 PR 3).
    public enum Design {
        public static var terminal: String { ShinL10n.tr("design.terminal", fallback: "Terminal") }
    }
}
