import Foundation

extension L10n.Terminal {
    public static var quickSwitch: String { ShinL10n.tr("terminal.reader.quickSwitch", fallback: "Quick Switch Sessions") }
    public static var readMessage: String { ShinL10n.tr("terminal.reader.readMessage", fallback: "Read Message") }
    public static var formatted: String { ShinL10n.tr("terminal.reader.formatted", fallback: "Formatted") }
    public static var raw: String { ShinL10n.tr("terminal.reader.raw", fallback: "Raw") }
    public static var copyBody: String { ShinL10n.tr("terminal.reader.copyBody", fallback: "Copy Body") }
    public static var copyOriginal: String { ShinL10n.tr("terminal.reader.copyOriginal", fallback: "Copy Original") }
    public static var reachDetails: String { ShinL10n.tr("terminal.reader.reachDetails", fallback: "Contact instructions") }
    public static var incompleteSource: String { ShinL10n.tr("terminal.reader.incompleteSource", fallback: "Source is incomplete") }
    public static var helperContext: String { ShinL10n.tr("terminal.reader.helperContext", fallback: "Helper Context & Tree") }
    public static var currentActivity: String { ShinL10n.tr("terminal.reader.currentActivity", fallback: "Current Activity") }
    public static var peek: String { ShinL10n.tr("terminal.reader.peek", fallback: "Peek") }
    public static var returnParent: String { ShinL10n.tr("terminal.reader.returnParent", fallback: "Return to Parent") }
    public static var siblings: String { ShinL10n.tr("terminal.reader.siblings", fallback: "Siblings") }
}
