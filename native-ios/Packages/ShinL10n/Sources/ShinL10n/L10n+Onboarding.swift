import Foundation

extension L10n {
    /// Welcome, Getting Started and the pairing sheets (#906 PR 2).
    public enum Onboarding {
        public static var pairComputer: String { ShinL10n.tr("onboarding.pairComputer", fallback: "Pair a Computer") }
        public static var sshInstead: String { ShinL10n.tr("onboarding.sshInstead", fallback: "Connect with SSH instead") }
        public static var howItWorks: String { ShinL10n.tr("onboarding.howItWorks", fallback: "How it works") }
        public static var howItWorksOpensWebsite: String {
            ShinL10n.tr("onboarding.howItWorksHint", fallback: "How it works, opens the website")
        }
        public static func heroBody(_ device: String) -> String {
            ShinL10n.trFormat("onboarding.heroBody", fallback: "Pair this %@ with your computer to answer your agents, follow tasks and pick up any session from anywhere.", device)
        }
        public static var heroTitle: String { ShinL10n.tr("onboarding.heroTitle", fallback: "Every computer, in your pocket") }
        public static var lessThanADay: String { ShinL10n.tr("onboarding.left.lessThanDay", fallback: "less than a day") }
        public static var oneDay: String { ShinL10n.tr("onboarding.left.oneDay", fallback: "1 day") }
        public static func days(_ n: Int) -> String {
            ShinL10n.trFormat("onboarding.left.days", fallback: "%lld days", n)
        }
        public static var startSession: String { ShinL10n.tr("onboarding.startSession", fallback: "Start a session") }
        public static var featureNeedsYou: String { ShinL10n.tr("onboarding.feature.needsYou", fallback: "Needs you") }
        public static var featureNeedsYouBody: String {
            ShinL10n.tr("onboarding.feature.needsYouBody", fallback: "When an agent asks, you answer here.")
        }
        public static var featureLiveActivity: String { ShinL10n.tr("onboarding.feature.live", fallback: "Live Activity") }
        public static var featureLiveActivityBody: String {
            ShinL10n.tr("onboarding.feature.liveBody", fallback: "Follow a task from the Lock Screen.")
        }
        public static var featureEverySession: String { ShinL10n.tr("onboarding.feature.sessions", fallback: "Every session") }
        public static var featureEverySessionBody: String {
            ShinL10n.tr("onboarding.feature.sessionsBody", fallback: "Projects, agents and terminals in one tree.")
        }
        public static var youAreConnected: String { ShinL10n.tr("onboarding.connected.sheet", fallback: "You’re connected") }
        public static var turnOnTaskNotifications: String {
            ShinL10n.tr("onboarding.turnOnTaskNotifications", fallback: "Turn on task notifications")
        }
        public static var done: String { ShinL10n.tr("onboarding.done", fallback: "Done") }
        public static var importSshConfig: String { ShinL10n.tr("onboarding.import.title", fallback: "Import SSH Config") }
        public static var importAction: String { ShinL10n.tr("onboarding.import.action", fallback: "Import") }
        public static var openSshConfig: String { ShinL10n.tr("onboarding.import.field", fallback: "OpenSSH config") }
        public static var pasteFromClipboard: String {
            ShinL10n.tr("onboarding.pasteFromClipboard", fallback: "Paste from clipboard")
        }
        public static var chooseFile: String { ShinL10n.tr("onboarding.import.chooseFile", fallback: "Choose file") }
        public static var importFooter: String {
            ShinL10n.tr("onboarding.import.footer", fallback: "Every Host alias becomes a computer: HostName, User, Port, IdentityFile, ProxyJump and the folder from RemoteCommand cd. Wildcard and ! patterns are skipped; a computer already saved with the same name, address, user and port is updated.")
        }
        public static var importNoHosts: String { ShinL10n.tr("onboarding.import.none", fallback: "No Host entries yet") }
        public static var importOneComputer: String { ShinL10n.tr("onboarding.import.one", fallback: "1 computer to import") }
        public static func importComputers(_ n: Int) -> String {
            ShinL10n.trFormat("onboarding.import.many", fallback: "%lld computers to import", n)
        }
        public static var clipboardNoText: String {
            ShinL10n.tr("onboarding.import.noText", fallback: "The clipboard has no text")
        }
        public static var fileUnreadable: String {
            ShinL10n.tr("onboarding.import.unreadable", fallback: "That file could not be read as text")
        }
        public static var oneProfile: String { ShinL10n.tr("onboarding.profile.one", fallback: "1 profile") }
        public static func profiles(_ n: Int) -> String {
            ShinL10n.trFormat("onboarding.profile.many", fallback: "%lld profiles", n)
        }
        public static var noValidProfiles: String {
            ShinL10n.tr("onboarding.import.noProfiles", fallback: "No valid SSH profiles found")
        }
        public static func importUpdated(_ count: String) -> String {
            ShinL10n.trFormat("onboarding.import.updated", fallback: "Updated %@", count)
        }
        public static func importImported(_ count: String) -> String {
            ShinL10n.trFormat("onboarding.import.imported", fallback: "Imported %@", count)
        }
        public static func importBoth(_ added: String, _ updated: String) -> String {
            ShinL10n.trFormat("onboarding.import.both", fallback: "Imported %1$@, updated %2$@", added, updated)
        }
        public static func pillCount(_ done: Int, _ total: Int) -> String {
            ShinL10n.trFormat("onboarding.pill.count", fallback: "%1$lld of %2$lld done", done, total)
        }
        public static func pillNext(_ title: String) -> String {
            ShinL10n.trFormat("onboarding.pill.next", fallback: "Next step: %@", title)
        }
        public static var pillDismiss: String { ShinL10n.tr("onboarding.pill.dismiss", fallback: "Dismiss next step") }
        public static var gsServerTitle: String { ShinL10n.tr("onboarding.gs.server", fallback: "Add your computer") }
        public static var gsServerBody: String {
            ShinL10n.tr("onboarding.gs.serverBody", fallback: "Run one line on it, then scan the code it shows.")
        }
        public static var gsServerAction: String { ShinL10n.tr("onboarding.gs.serverAction", fallback: "Add computer") }
        public static var gsConnectBody: String {
            ShinL10n.tr("onboarding.gs.connectBody", fallback: "Open it and accept its host key once.")
        }
        public static var gsSecureTitle: String { ShinL10n.tr("onboarding.gs.secure", fallback: "Secure your login") }
        public static var gsSecureBody: String {
            ShinL10n.tr("onboarding.gs.secureBody", fallback: "Use Face ID and a private key that stays in this device’s hardware.")
        }
        public static var gsSecureAction: String { ShinL10n.tr("onboarding.gs.secureAction", fallback: "Set up secure login") }
        public static var gsSessionTitle: String { ShinL10n.tr("onboarding.gs.session", fallback: "Open a session") }
        public static var gsSessionBody: String {
            ShinL10n.tr("onboarding.gs.sessionBody", fallback: "Pick up an herdr-core, tmux or Rex session where you left it.")
        }
        public static var gsNotificationsTitle: String {
            ShinL10n.tr("onboarding.gs.notif", fallback: "Get task notifications")
        }
        public static var gsNotificationsBody: String {
            ShinL10n.tr("onboarding.gs.notifBody", fallback: "Know when Codex or Claude Code finishes or needs you.")
        }
        public static var gsSetUp: String { ShinL10n.tr("onboarding.gs.setUp", fallback: "Set up") }
        public static var gsLiveTitle: String { ShinL10n.tr("onboarding.gs.live", fallback: "Follow on the Lock Screen") }
        public static var gsLiveBody: String {
            ShinL10n.tr("onboarding.gs.liveBody", fallback: "A Live Activity shows what your computer is doing.")
        }
        public static var inlineStep1: String { ShinL10n.tr("onboarding.inline.step1", fallback: "Step 1 · Install the Hook") }
        public static var inlineStep1Body: String {
            ShinL10n.tr("onboarding.inline.step1Body", fallback: "Run this on your computer. It shows a pairing code when ready.")
        }
        public static var inlineStep2: String { ShinL10n.tr("onboarding.inline.step2", fallback: "Step 2 · Scan or paste") }
        public static var inlineStep2Body: String {
            ShinL10n.tr("onboarding.inline.step2Body", fallback: "Scan the code it shows, choose a screenshot, or paste its pairing link.")
        }
        public static var scanCode: String { ShinL10n.tr("onboarding.scanCode", fallback: "Scan code") }
        public static var pasteLink: String { ShinL10n.tr("onboarding.pasteLink", fallback: "Paste link") }
        public static var copyCommand: String { ShinL10n.tr("onboarding.copyCommand", fallback: "Copy command") }
        public static var installCommand: String { ShinL10n.tr("onboarding.installCommand", fallback: "Install command") }
        public static var address: String { ShinL10n.tr("onboarding.address", fallback: "Address") }
        public static var port: String { ShinL10n.tr("onboarding.port", fallback: "Port") }
        public static var user: String { ShinL10n.tr("onboarding.user", fallback: "User") }
        public static func confirmationCode(_ code: String) -> String {
            ShinL10n.trFormat("onboarding.sas", fallback: "Confirmation code %@", code)
        }
        public static func allowThis(_ device: String) -> String {
            ShinL10n.trFormat("onboarding.allowThis", fallback: "Allow this %@", device)
        }
        public static var saveAndVerifyLater: String { ShinL10n.tr("onboarding.saveLater", fallback: "Save and verify later") }
        public static var confirmComputer: String { ShinL10n.tr("onboarding.confirmComputer", fallback: "Confirm computer") }
        public static func confirmBody(_ device: String) -> String {
            ShinL10n.trFormat("onboarding.confirmBody", fallback: "Check this is the computer you added, then allow this %@ to sign in.", device)
        }
        public static var fingerprintCopied: String {
            ShinL10n.tr("onboarding.fingerprintCopied", fallback: "Fingerprint copied")
        }
        public static var computer: String { ShinL10n.tr("onboarding.computer", fallback: "Computer") }
        public static func fingerprintValue(_ pins: String) -> String {
            ShinL10n.trFormat("onboarding.fingerprintValue", fallback: "SSH host fingerprint, %@", pins)
        }
        public static var copiesFingerprint: String {
            ShinL10n.tr("onboarding.copiesFingerprint", fallback: "Copies the fingerprint")
        }
        public static var sshHostFingerprint: String {
            ShinL10n.tr("onboarding.fingerprint", fallback: "SSH host fingerprint")
        }
        public static var tapToCopy: String { ShinL10n.tr("onboarding.tapToCopy", fallback: "Tap to copy.") }
        public static var confirmOnComputer: String {
            ShinL10n.tr("onboarding.confirmOnComputer", fallback: "Confirm on your computer")
        }
        public static var typeCode: String {
            ShinL10n.tr("onboarding.typeCode", fallback: "Type this code on your computer. Stop if it does not match.")
        }
        public static func isReady(_ name: String) -> String {
            ShinL10n.trFormat("onboarding.isReady", fallback: "%@ is ready", name)
        }
        public static var turnOnNotifications: String {
            ShinL10n.tr("onboarding.turnOnNotifications", fallback: "Turn on notifications")
        }
        public static var openTerminal: String { ShinL10n.tr("onboarding.openTerminal", fallback: "Open terminal") }
        public static var connected: String { ShinL10n.tr("onboarding.connected", fallback: "Connected") }
        public static var openNotificationSettings: String {
            ShinL10n.tr("onboarding.openNotificationSettings", fallback: "Open notification settings")
        }
        public static var notifications: String { ShinL10n.tr("onboarding.notifications", fallback: "Notifications") }
        public static var notificationsReturn: String {
            ShinL10n.tr("onboarding.notificationsReturn", fallback: "Turn on notifications for this computer, then come back here to finish. You will return to this pairing flow when you are done.")
        }
        public static var errNoSecureEnclave: String {
            ShinL10n.tr("onboarding.err.noEnclave", fallback: "This device cannot create a secure key. Add the computer with a password or an SSH key instead.")
        }
        public static var errUnknown: String {
            ShinL10n.tr("onboarding.err.unknown", fallback: "Pairing did not finish. Pair again from a fresh command on the computer, and remove the new key there if one was added.")
        }
        public static func errUntrustedHelper(_ device: String) -> String {
            ShinL10n.trFormat("onboarding.err.untrusted", fallback: "This computer’s Shinphony helper is not from a release Shinphony signed. Update Shinphony on this %@, install the helper again on the computer, then pair once more.", device)
        }
        public static func errDownload(_ device: String) -> String {
            ShinL10n.trFormat("onboarding.err.download", fallback: "The signed helper details could not be downloaded. Check this %@’s connection, then pair again.", device)
        }
        public static func errOrigin(_ device: String) -> String {
            ShinL10n.trFormat("onboarding.err.origin", fallback: "The signed helper details could not be verified. Check this %@’s connection, then pair again.", device)
        }
        public static var errTarget: String {
            ShinL10n.tr("onboarding.err.target", fallback: "The signed helper details did not describe a usable release, so nothing was accepted. Pair again from a fresh command.")
        }
        public static func errTooLarge(_ device: String) -> String {
            ShinL10n.trFormat("onboarding.err.tooLarge", fallback: "The signed helper details were larger than this %@ accepts, so nothing was accepted. Pair again from a fresh command.", device)
        }
        public static func errExpired(_ device: String) -> String {
            ShinL10n.trFormat("onboarding.err.expired", fallback: "This %@ needs a newer Shinphony before it can pair. Update the app, then pair again.", device)
        }
        public static var errMismatch: String {
            ShinL10n.tr("onboarding.err.mismatch", fallback: "The helper details did not match the signed release, so nothing was accepted. Pair again from a fresh command.")
        }
        public static func errPlatform(_ device: String) -> String {
            ShinL10n.trFormat("onboarding.err.platform", fallback: "This computer’s platform is not part of the signed release. Update Shinphony on this %@ and the helper on the computer, then pair again.", device)
        }
        public static var errUnlock: String { ShinL10n.tr("onboarding.err.unlock", fallback: "Unlock your device and retry.") }
        public static var validationName: String {
            ShinL10n.tr("onboarding.v.name", fallback: "Use a name of 1–80 characters")
        }
        public static var validationEnterAddress: String { ShinL10n.tr("onboarding.v.address", fallback: "Enter an address") }
        public static var validationAddressLength: String {
            ShinL10n.tr("onboarding.v.addressLength", fallback: "Use up to 253 characters")
        }
        public static var validationAddressChars: String {
            ShinL10n.tr("onboarding.v.addressChars", fallback: "No spaces, / or @")
        }
        public static var validationPort: String { ShinL10n.tr("onboarding.v.port", fallback: "Use a port from 1 to 65535") }
        public static var copyLinkFirst: String {
            ShinL10n.tr("onboarding.copyLinkFirst", fallback: "Copy a Shinphony pairing link first. Run the command on the computer, then copy its link.")
        }
        public static var noCodeInImage: String {
            ShinL10n.tr("onboarding.noCodeInImage", fallback: "No pairing code was found in that image. Choose a clearer picture, or paste the link.")
        }
        public static var step1of2: String { ShinL10n.tr("onboarding.step1of2", fallback: "Step 1 of 2 · Install the Hook") }
        public static var installBody: String {
            ShinL10n.tr("onboarding.installBody", fallback: "Run this on the computer you want to add. It shows a pairing code when it is ready.")
        }
        public static var step2of2Scan: String {
            ShinL10n.tr("onboarding.step2of2scan", fallback: "Step 2 of 2 · Scan or paste the code")
        }
        public static var cameraDenied: String {
            ShinL10n.tr("onboarding.cameraDenied", fallback: "Allow camera access in Settings.")
        }
        public static var cameraUnavailable: String {
            ShinL10n.tr("onboarding.cameraUnavailable", fallback: "Camera not available. Choose a photo or paste a link.")
        }
        public static var pointCamera: String {
            ShinL10n.tr("onboarding.pointCamera", fallback: "Point the camera at the code on your computer.")
        }
        public static var choosePhoto: String { ShinL10n.tr("onboarding.choosePhoto", fallback: "Choose photo") }
        public static var scanOrPaste: String { ShinL10n.tr("onboarding.scanOrPaste", fallback: "Scan or paste") }
        public static var step2of2Paste: String {
            ShinL10n.tr("onboarding.step2of2paste", fallback: "Step 2 of 2 · Paste or pick the code")
        }
        public static var pairingLink: String { ShinL10n.tr("onboarding.pairingLink", fallback: "Pairing link") }
        public static var usePastedLink: String { ShinL10n.tr("onboarding.usePastedLink", fallback: "Use pasted link") }
        public static var chooseCodeImage: String { ShinL10n.tr("onboarding.chooseCodeImage", fallback: "Choose code image") }
        public static var pasteALink: String { ShinL10n.tr("onboarding.pasteALink", fallback: "Paste a link") }
        public static var pasteBody: String {
            ShinL10n.tr("onboarding.pasteBody", fallback: "Paste the link the computer shows, or choose a picture of its code.")
        }
        public static var linkInvalid: String {
            ShinL10n.tr("onboarding.link.invalid", fallback: "This pairing link is not valid. Run the command on the computer again and copy the new link.")
        }
        public static var linkExpired: String {
            ShinL10n.tr("onboarding.link.expired", fallback: "This pairing code has expired. Run the command on the computer again, then scan the new code.")
        }
        public static var codeInvalid: String {
            ShinL10n.tr("onboarding.link.badCode", fallback: "This pairing code is not valid. Scan the code again, or paste the whole link.")
        }
        public static func step(_ number: String, _ text: String) -> String {
            ShinL10n.trFormat("onboarding.step", fallback: "Step %1$@ · %2$@", number, text)
        }
        public static var computerOS: String { ShinL10n.tr("onboarding.os", fallback: "Computer operating system") }
        public static var cannotSaveYet: String {
            ShinL10n.tr("onboarding.cannotSave", fallback: "This computer cannot be saved for later yet. Try pairing again.")
        }
    }
}
