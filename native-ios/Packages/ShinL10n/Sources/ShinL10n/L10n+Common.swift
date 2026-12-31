import Foundation

extension L10n.Common {
    public static var retry: String { ShinL10n.tr("common.retry", fallback: "Retry") }
    public static var tryAgain: String { ShinL10n.tr("common.tryAgain", fallback: "Try again") }
    public static var reconnect: String { ShinL10n.tr("common.reconnect", fallback: "Reconnect") }
    public static var connect: String { ShinL10n.tr("common.connect", fallback: "Connect") }
    public static var send: String { ShinL10n.tr("common.send", fallback: "Send") }
    public static var save: String { ShinL10n.tr("common.save", fallback: "Save") }
    public static var rename: String { ShinL10n.tr("common.rename", fallback: "Rename") }
    public static var refresh: String { ShinL10n.tr("common.refresh", fallback: "Refresh") }
    public static var remove: String { ShinL10n.tr("common.remove", fallback: "Remove") }
    public static var reset: String { ShinL10n.tr("common.reset", fallback: "Reset") }
    public static var edit: String { ShinL10n.tr("common.edit", fallback: "Edit") }
    public static var delete: String { ShinL10n.tr("common.delete", fallback: "Delete") }
    public static var add: String { ShinL10n.tr("common.add", fallback: "Add") }
    public static var copy: String { ShinL10n.tr("common.copy", fallback: "Copy") }
    public static var copied: String { ShinL10n.tr("common.copied", fallback: "Copied") }
    public static var paste: String { ShinL10n.tr("common.paste", fallback: "Paste") }
    public static var selectAll: String { ShinL10n.tr("common.selectAll", fallback: "Select All") }
    public static var preview: String { ShinL10n.tr("common.preview", fallback: "Preview") }
    public static var share: String { ShinL10n.tr("common.share", fallback: "Share") }
    public static var undo: String { ShinL10n.tr("common.undo", fallback: "Undo") }
    public static var redo: String { ShinL10n.tr("common.redo", fallback: "Redo") }
    public static var later: String { ShinL10n.tr("common.later", fallback: "Later") }
    public static var notNow: String { ShinL10n.tr("common.notNow", fallback: "Not now") }
    public static var ok: String { ShinL10n.tr("common.ok", fallback: "OK") }
    public static var back: String { ShinL10n.tr("common.back", fallback: "Back") }
    public static var more: String { ShinL10n.tr("common.more", fallback: "More") }
    public static var search: String { ShinL10n.tr("common.search", fallback: "Search") }
    public static var name: String { ShinL10n.tr("common.name", fallback: "Name") }
    public static var optional: String { ShinL10n.tr("common.optional", fallback: "Optional") }
    public static var none: String { ShinL10n.tr("common.none", fallback: "None") }
    public static var loading: String { ShinL10n.tr("common.loading", fallback: "Loading…") }
    public static var next: String { ShinL10n.tr("common.next", fallback: "Next") }
    public static var continueAction: String { ShinL10n.tr("common.continue", fallback: "Continue") }
    public static var openSettings: String { ShinL10n.tr("common.openSettings", fallback: "Open Settings") }
    public static var justNow: String { ShinL10n.tr("common.justNow", fallback: "Just now") }
    public static func itemSelected(_ title: String) -> String {
        ShinL10n.trFormat("common.itemSelected", fallback: "%@, selected", title)
    }
}
