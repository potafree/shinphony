import Foundation

extension L10n {
    /// Question panel and the notification permission prompt (#906 PR 3).
    public enum Notify {
        public static var title: String { ShinL10n.tr("notify.title", fallback: "Notifications") }
        public static var yourAnswer: String { ShinL10n.tr("notify.yourAnswer", fallback: "Your answer") }
        public static var yourOwnAnswer: String { ShinL10n.tr("notify.yourOwnAnswer", fallback: "Your own answer") }
        public static func reconnectingTo(_ value: String) -> String {
            ShinL10n.trFormat(
                "notify.reconnectingTo",
                fallback: "Reconnecting to %@…",
                value)
        }
        public static var unlockToAnswer: String {
            ShinL10n.tr(
                "notify.unlockToAnswer",
                fallback: "Unlock to answer.")
        }
        public static var notConnected: String { ShinL10n.tr("notify.notConnected", fallback: "Not connected.") }
        public static var unlock: String { ShinL10n.tr("notify.unlock", fallback: "Unlock") }
        public static func answerTypedInto(_ value: String) -> String {
            ShinL10n.trFormat(
                "notify.answerTypedInto",
                fallback: "Your answer is typed into %@.",
                value)
        }
        public static var answerInTerminal: String {
            ShinL10n.tr(
                "notify.answerInTerminal",
                fallback: "Answer it in the terminal.")
        }
        public static var question: String { ShinL10n.tr("notify.question", fallback: "Question") }
        public static var typeAnAnswer: String { ShinL10n.tr("notify.typeAnAnswer", fallback: "Type an answer") }
        public static var stayClose: String { ShinL10n.tr("notify.stayClose", fallback: "Stay close to your agents") }
        public static var promptBody: String {
            ShinL10n.tr(
                "notify.promptBody",
                fallback: "Shinphony tells you when an agent needs you or finishes a long task. You can change this later in Settings.")
        }
        public static var allowNotifications: String {
            ShinL10n.tr(
                "notify.allowNotifications",
                fallback: "Allow Notifications")
        }
        public static var notNow: String { ShinL10n.tr("notify.notNow", fallback: "Not Now") }
    }
}
