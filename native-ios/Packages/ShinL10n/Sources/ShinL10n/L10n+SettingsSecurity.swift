import Foundation

extension L10n.Settings {
    /// Security, Face ID, Hook host and paired devices pages (#906 PR 2).
    public enum Security {
        public static var sshLogin: String { ShinL10n.tr("settings.security.sshLogin", fallback: "SSH login") }
        public static var notSupported: String {
            ShinL10n.tr("settings.security.notSupported", fallback: "Not supported")
        }
        public static var cleanupPending: String {
            ShinL10n.tr("settings.security.cleanupPending", fallback: "Cleanup pending")
        }
        public static var ready: String { ShinL10n.tr("settings.security.ready", fallback: "Ready") }
        public static var notSetUp: String { ShinL10n.tr("settings.security.notSetUp", fallback: "Not set up") }
        public static var hostRemoved: String {
            ShinL10n.tr("settings.security.hostRemoved", fallback: "This host is no longer saved.")
        }
        public static var addHostFirst: String {
            ShinL10n.tr("settings.security.addHostFirst", fallback: "Add a host first, then set up notifications for it on that host’s page.")
        }
        public static var hook: String { ShinL10n.tr("settings.security.hook", fallback: "Hook") }
        public static var installHook: String { ShinL10n.tr("settings.security.installHook", fallback: "Install Hook") }
        public static var updateHook: String { ShinL10n.tr("settings.security.updateHook", fallback: "Update Hook") }
        public static var checkHook: String { ShinL10n.tr("settings.security.checkHook", fallback: "Check Hook") }
        public static var hookCheckFailed: String {
            ShinL10n.tr("settings.security.hookCheckFailed", fallback: "Could not check Hook. Retry the check; nothing was installed.")
        }
        public static func hookValue(_ status: String) -> String {
            ShinL10n.trFormat("settings.security.hookValue", fallback: "Hook, %@", status)
        }
        public static var taskNotifications: String {
            ShinL10n.tr("settings.security.taskNotifications", fallback: "Task notifications")
        }
        public static func installOn(_ host: String) -> String {
            ShinL10n.trFormat("settings.security.installOn", fallback: "Install Hook on %@?", host)
        }
        public static var install: String { ShinL10n.tr("settings.security.install", fallback: "Install") }
        public static var hookInstalled: String {
            ShinL10n.tr("settings.security.hookInstalled", fallback: "Hook is installed on this computer and checked again independently. Nothing else changes.")
        }
        public static var noOtherPairings: String {
            ShinL10n.tr("settings.security.noOtherPairings", fallback: "No other pairings on this computer. Pair another device from its notification settings and it will appear here.")
        }
        public static var pairedDevices: String {
            ShinL10n.tr("settings.security.pairedDevices", fallback: "Paired devices")
        }
        public static var pad: String { ShinL10n.tr("settings.security.pad", fallback: "iPad") }
        public static var phone: String { ShinL10n.tr("settings.security.phone", fallback: "Phone") }
        public static func notificationsValue(_ value: String) -> String {
            ShinL10n.trFormat("settings.security.notificationsValue", fallback: "Notifications, %@", value)
        }
        public static var notifications: String {
            ShinL10n.tr("settings.security.notifications", fallback: "Notifications")
        }
        public static var everyConnection: String {
            ShinL10n.tr("settings.security.everyConnection", fallback: "Every connection")
        }
        public static var oncePerUnlock: String {
            ShinL10n.tr("settings.security.oncePerUnlock", fallback: "Once per unlock")
        }
        public static var keepWhileOpen: String {
            ShinL10n.tr("settings.security.keepWhileOpen", fallback: "Keep unlocked while Shinphony is running")
        }
        public static var keepUnlocked: String {
            ShinL10n.tr("settings.security.keepUnlocked", fallback: "Keep unlocked")
        }
        public static var everyConnectionDetail: String {
            ShinL10n.tr("settings.security.everyConnection.detail", fallback: "Asks for each new connection. An open terminal does not ask again.")
        }
        public static func oncePerUnlockDetail(_ device: String) -> String {
            ShinL10n.trFormat("settings.security.oncePerUnlock.detail", fallback: "Asks once until this %1$@ locks or Shinphony stays in the background longer than the timeout.", device)
        }
        public static func keepWhileOpenDetail(_ device: String) -> String {
            ShinL10n.trFormat("settings.security.keepWhileOpen.detail", fallback: "Asks once for the time you choose, even after this %1$@ locks. Anyone who unlocks this %1$@ in that time can connect with your keys.", device)
        }
        public static var restartNote: String {
            ShinL10n.tr("settings.security.restartNote", fallback: "Asks again after Shinphony restarts or iOS closes it in the background.")
        }
        public static func changeNote(_ device: String) -> String {
            ShinL10n.trFormat("settings.security.changeNote", fallback: "Changed in this update: one Face ID now covers your SSH keys until this %@ locks or Shinphony stays in the background longer than the timeout.", device)
        }
        public static var oneMinute: String { ShinL10n.tr("settings.security.oneMinute", fallback: "1 minute") }
        public static func minutes(_ count: Int) -> String {
            ShinL10n.trFormat("settings.security.minutes", fallback: "%lld minutes", count)
        }
        public static var oneHour: String { ShinL10n.tr("settings.security.oneHour", fallback: "1 hour") }
        public static func hours(_ count: Int) -> String {
            ShinL10n.trFormat("settings.security.hours", fallback: "%lld hours", count)
        }
        public static func riskNote(_ kind: String, _ device: String) -> String {
            ShinL10n.trFormat("settings.security.riskNote", fallback: "Without %1$@, anyone holding your unlocked %2$@ can open Shinphony and connect with your keys. Device keys never leave this %2$@. For more protection, turn this on, or lock the app with iOS (touch and hold the icon › Require %1$@).", kind, device)
        }
        public static func policyFooter(_ note: String, _ kind: String) -> String {
            ShinL10n.trFormat("settings.security.policyFooter", fallback: "%1$@ A key’s own page can always ask for that key alone. Passwords saved with %2$@ ask each time.", note, kind)
        }
        public static var security: String { ShinL10n.tr("settings.security.title", fallback: "Security") }
        public static var trustedComputers: String {
            ShinL10n.tr("settings.security.trustedComputers", fallback: "Trusted computers")
        }
        public static var privacy: String { ShinL10n.tr("settings.security.privacy", fallback: "Privacy") }
        public static func requireFor(_ kind: String) -> String {
            ShinL10n.trFormat("settings.security.requireFor", fallback: "Require %@ for SSH keys", kind)
        }
        public static var askBeforeKey: String {
            ShinL10n.tr("settings.security.askBeforeKey", fallback: "Ask before an SSH key is used.")
        }
        public static var askAgain: String { ShinL10n.tr("settings.security.askAgain", fallback: "Ask again") }
        public static var stayUnlockedInBackground: String {
            ShinL10n.tr("settings.security.stayUnlocked", fallback: "Stay unlocked in the background")
        }
        public static var keepUnlockedFor: String {
            ShinL10n.tr("settings.security.keepUnlockedFor", fallback: "Keep unlocked for")
        }
        public static var knownHosts: String { ShinL10n.tr("settings.security.knownHosts", fallback: "Known Hosts") }
        public static var workspacePreviews: String {
            ShinL10n.tr("settings.security.workspacePreviews", fallback: "Workspace previews")
        }
        public static var privateSnapshotsHidden: String {
            ShinL10n.tr("settings.security.privateSnapshots", fallback: "Private snapshots stay hidden when this is off.")
        }
    }
}
