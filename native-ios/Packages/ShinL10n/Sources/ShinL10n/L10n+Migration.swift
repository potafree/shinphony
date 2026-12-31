import Foundation

extension L10n {
    /// "Could not read saved computers" recovery pages (#906 PR 3).
    public enum Migration {
        public static var paused: String { ShinL10n.tr("migration.paused", fallback: "Paused") }
        public static var unreadableTitle: String {
            ShinL10n.tr(
                "migration.unreadableTitle",
                fallback: "Could not read saved computers")
        }
        public static var unreadableMessage: String {
            ShinL10n.tr(
                "migration.unreadableMessage",
                fallback: "Your data has not been deleted.")
        }
        public static func unreadableDetail(_ value: String) -> String {
            ShinL10n.trFormat(
                "migration.unreadableDetail",
                fallback: "Nothing was changed on this %@. You can add a computer and keep using Shinphony, or send a diagnostic report.",
                value)
        }
        public static var sendDiagnostics: String {
            ShinL10n.tr(
                "migration.sendDiagnostics",
                fallback: "Send diagnostics")
        }
        public static var addAComputer: String { ShinL10n.tr("migration.addAComputer", fallback: "Add a computer") }
        public static var recoveryListTitle: String {
            ShinL10n.tr(
                "migration.recoveryListTitle",
                fallback: "Saved data needs attention")
        }
        public static var recoveryListSubtitle: String {
            ShinL10n.tr(
                "migration.recoveryListSubtitle",
                fallback: "Some saved data could not be read. Nothing was deleted.")
        }
        public static var itemRepairTitle: String {
            ShinL10n.tr(
                "migration.itemRepairTitle",
                fallback: "Needs repair")
        }
        public static var itemPasswordTitle: String {
            ShinL10n.tr(
                "migration.itemPasswordTitle",
                fallback: "Saved password needs to be re-entered")
        }
        public static var itemKeyTitle: String { ShinL10n.tr("migration.itemKeyTitle", fallback: "Needs re-import") }
        public static var itemDeviceKeyTitle: String {
            ShinL10n.tr(
                "migration.itemDeviceKeyTitle",
                fallback: "This computer needs to be paired again")
        }
        public static var itemKnownHostsTitle: String {
            ShinL10n.tr(
                "migration.itemKnownHostsTitle",
                fallback: "Previously trusted host keys could not be read")
        }
        public static var itemNotificationsTitle: String {
            ShinL10n.tr(
                "migration.itemNotificationsTitle",
                fallback: "Notifications need to be set up again")
        }
        public static var itemSecurityTitle: String {
            ShinL10n.tr(
                "migration.itemSecurityTitle",
                fallback: "Security settings reset to ask every connection")
        }
        public static var itemJournalTitle: String {
            ShinL10n.tr(
                "migration.itemJournalTitle",
                fallback: "Saved credentials are paused")
        }
        public static var itemRepairMessage: String {
            ShinL10n.tr(
                "migration.itemRepairMessage",
                fallback: "This saved computer could not be read. Your data has not been deleted.")
        }
        public static var itemPasswordMessage: String {
            ShinL10n.tr(
                "migration.itemPasswordMessage",
                fallback: "Connect to enter your password again. Nothing was deleted.")
        }
        public static var itemKeyMessage: String {
            ShinL10n.tr(
                "migration.itemKeyMessage",
                fallback: "This private key could not be read. Re-import it to use it again.")
        }
        public static func itemDeviceKeyMessage(_ value: String) -> String {
            ShinL10n.trFormat(
                "migration.itemDeviceKeyMessage",
                fallback: "The device key on this %@ could not be read. Pair this computer again from its page.",
                value)
        }
        public static var itemKnownHostsMessage: String {
            ShinL10n.tr(
                "migration.itemKnownHostsMessage",
                fallback: "The next connection will ask you to confirm the host key again.")
        }
        public static func itemNotificationsMessage(_ value: String) -> String {
            ShinL10n.trFormat(
                "migration.itemNotificationsMessage",
                fallback: "Saved notification credentials could not be read. Set up notifications for this %@ again.",
                value)
        }
        public static var itemSecurityMessage: String {
            ShinL10n.tr(
                "migration.itemSecurityMessage",
                fallback: "Face ID settings could not be read, so Shinphony now asks on every connection.")
        }
        public static var itemJournalMessage: String {
            ShinL10n.tr(
                "migration.itemJournalMessage",
                fallback: "An unfinished security record could not be read. Saved passwords and keys are blocked until this is resolved.")
        }
    }
}
