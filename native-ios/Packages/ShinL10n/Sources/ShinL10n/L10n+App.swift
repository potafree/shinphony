import Foundation

extension L10n {
    /// App shell: Home menus, alerts and sheets wired in the app target (#906 PR 2).
    public enum App {
        public static var editComputer: String { ShinL10n.tr("app.menu.editComputer", fallback: "Edit Computer") }
        public static var duplicateComputer: String {
            ShinL10n.tr("app.menu.duplicateComputer", fallback: "Duplicate Computer")
        }
        public static var deleteComputer: String { ShinL10n.tr("app.menu.deleteComputer", fallback: "Delete Computer") }
        public static var newSession: String { ShinL10n.tr("app.menu.newSession", fallback: "New Session") }
        public static var addComputer: String { ShinL10n.tr("app.menu.addComputer", fallback: "Add Computer") }
        public static var addManually: String { ShinL10n.tr("app.menu.addManually", fallback: "Add Manually") }
        public static var importSshConfig: String {
            ShinL10n.tr("app.menu.importSshConfig", fallback: "Import SSH Config")
        }
        public static var importKey: String { ShinL10n.tr("app.menu.importKey", fallback: "Import Key") }
        public static var deviceKeyLogin: String {
            ShinL10n.tr("app.menu.deviceKeyLogin", fallback: "Device Key Login")
        }
        public static var hookSetup: String { ShinL10n.tr("app.menu.hookSetup", fallback: "Hook Setup") }
        public static var connectionDetails: String {
            ShinL10n.tr("app.menu.connectionDetails", fallback: "Connection Details")
        }
        public static var hostMonitor: String { ShinL10n.tr("app.menu.hostMonitor", fallback: "Host Monitor") }
        public static var remoteScreen: String { ShinL10n.tr("app.menu.remoteScreen", fallback: "Remote screen") }
        public static var remoteScreenSetup: String {
            ShinL10n.tr("app.menu.remoteScreenSetup", fallback: "Remote screen setup")
        }
        public static var computerOptions: String {
            ShinL10n.tr("app.menu.computerOptions", fallback: "Computer options")
        }
        public static func pinFailed(_ host: String) -> String {
            ShinL10n.trFormat("app.pinFailed", fallback: "Could not update pin state on %@.", host)
        }
        public static var takeoverTitle: String {
            ShinL10n.tr("app.takeover.title", fallback: "Open this Rex block here?")
        }
        public static var takeoverBody: String {
            ShinL10n.tr("app.takeover.body", fallback: "The block moves to this device. Where it is shown now, it stops following.")
        }
        public static var openHere: String { ShinL10n.tr("app.takeover.open", fallback: "Open Here") }
        public static var terminalOpenFailed: String {
            ShinL10n.tr("app.terminalOpenFailed", fallback: "Could not open the terminal")
        }
        public static var copyLastOutput: String { ShinL10n.tr("app.copyLastOutput", fallback: "Copy Last Output") }
        public static var moshFailed: String { ShinL10n.tr("app.moshFailed", fallback: "Mosh connection failed") }
        public static var keyNotSaved: String { ShinL10n.tr("app.keyNotSaved", fallback: "Key not saved") }
        public static func cantReach(_ name: String) -> String {
            ShinL10n.trFormat("app.cantReach", fallback: "Can't reach %@", name)
        }
        public static var statusConnecting: String { ShinL10n.tr("app.status.connecting", fallback: "Connecting") }
        public static var statusReconnecting: String {
            ShinL10n.tr("app.status.reconnecting", fallback: "Reconnecting")
        }
        public static var statusOffline: String { ShinL10n.tr("app.status.offline", fallback: "Offline") }
        public static func exited(_ code: Int) -> String {
            ShinL10n.trFormat("app.exited", fallback: "Exited (%lld)", code)
        }
        public static var newSessionSameDirectory: String {
            ShinL10n.tr("app.history.newSessionSameDir", fallback: "New session in same directory")
        }
        public static var newSessionLower: String { ShinL10n.tr("app.history.newSession", fallback: "New session") }
        public static var historyLoading: String {
            ShinL10n.tr("app.history.loading", fallback: "Loading session history…")
        }
        public static var historyEmpty: String {
            ShinL10n.tr("app.history.empty", fallback: "No saved output for this session.")
        }
        public static func historyFailed(_ name: String) -> String {
            ShinL10n.trFormat("app.history.failed", fallback: "Could not load session history from %@.", name)
        }
        public static var connectionDetailsLower: String {
            ShinL10n.tr("app.connectionDetailsLower", fallback: "Connection details")
        }
        public static var hookSetupLower: String { ShinL10n.tr("app.hookSetupLower", fallback: "Hook setup") }
        public static var sendKeyTitle: String { ShinL10n.tr("app.sendKey.title", fallback: "Send this public key?") }
        public static func sendKeyBody(_ key: String) -> String {
            ShinL10n.trFormat("app.sendKey.body", fallback: "Your computer adds this key to its authorized keys:\n\n%@", key)
        }
        public static var someNotSaved: String {
            ShinL10n.tr("app.someNotSaved", fallback: "Some computers were not saved")
        }
        public static var notificationsOff: String {
            ShinL10n.tr("app.push.off", fallback: "Notifications are off in this build")
        }
        public static var noNotificationLane: String {
            ShinL10n.tr("app.push.noLane", fallback: "This build has no valid notification lane.")
        }
        public static var changeFaceId: String {
            ShinL10n.tr("app.faceId.change", fallback: "Change the Face ID settings")
        }
        public static var pairedDevices: String { ShinL10n.tr("app.paired.title", fallback: "Paired Devices") }
        public static var addComputerFirst: String {
            ShinL10n.tr("app.paired.addFirst", fallback: "Add a computer first.")
        }
        public static var chooseComputer: String { ShinL10n.tr("app.paired.choose", fallback: "Choose a computer.") }
        public static var addPhoneKey: String { ShinL10n.tr("app.deviceKey.title", fallback: "Add this device's key?") }
        public static var addKeyKeepPassword: String {
            ShinL10n.tr("app.deviceKey.keepPassword", fallback: "Add Key, Keep Password Protected")
        }
        public static var addKeyRemovePassword: String {
            ShinL10n.tr("app.deviceKey.removePassword", fallback: "Add Key, Remove Password")
        }
        public static var addKey: String { ShinL10n.tr("app.deviceKey.add", fallback: "Add Key") }
        public static var faceIdNotSaved: String {
            ShinL10n.tr("app.faceId.notSaved", fallback: "The Face ID setting was not saved. Try again.")
        }
        public static var deviceKeyNotRemoved: String {
            ShinL10n.tr("app.deviceKey.notRemoved", fallback: "The device key could not be removed. Try again.")
        }
        public static var deviceKeyNotChanged: String {
            ShinL10n.tr("app.deviceKey.notChanged", fallback: "Device key not changed")
        }
        public static func openingTool(_ tool: String) -> String {
            ShinL10n.trFormat("app.tool.opening", fallback: "Opening %@…", tool)
        }
        public static func toolUnavailable(_ tool: String) -> String {
            ShinL10n.trFormat("app.tool.unavailable", fallback: "%@ is not available for this session.", tool)
        }
        public static var attach: String { ShinL10n.tr("app.attach", fallback: "Attach image or file") }
        public static var attachConnectFirst: String {
            ShinL10n.tr("app.attach.connectFirst", fallback: "Connect the session before attaching files.")
        }
        public static var uploadCancelled: String {
            ShinL10n.tr("app.upload.cancelled", fallback: "The upload was cancelled.")
        }
        public static var notReady: String { ShinL10n.tr("app.notReady", fallback: "The app is not ready.") }
        public static func uploadUnreachable(_ name: String) -> String {
            ShinL10n.trFormat("app.upload.unreachable", fallback: "Could not reach %@ for the upload.", name)
        }
        public static var largeVideoTitle: String {
            ShinL10n.tr("app.upload.largeTitle", fallback: "Upload this large video?")
        }
        public static func largeVideoBody(_ size: String) -> String {
            ShinL10n.trFormat("app.upload.largeBody", fallback: "This video is about %@. Uploading can use a lot of mobile data.", size)
        }
        public static var upload: String { ShinL10n.tr("app.upload", fallback: "Upload") }
        public static func screenTitle(_ name: String) -> String {
            ShinL10n.trFormat("app.screen.title", fallback: "%@ · Screen", name)
        }
        public static var screenClosed: String {
            ShinL10n.tr("app.screen.closed", fallback: "The remote screen session is no longer open.")
        }
        public static func screenNoRoute(_ name: String) -> String {
            ShinL10n.trFormat("app.screen.noRoute", fallback: "Could not build an SSH route for %@.", name)
        }
        public static var unlockTurnOn: String {
            ShinL10n.tr("app.unlock.turnOn", fallback: "Turn on Face ID for saved keys")
        }
        public static var unlockKeep: String { ShinL10n.tr("app.unlock.keep", fallback: "Keep saved keys unlocked") }
        public static var unlockKey: String { ShinL10n.tr("app.unlock.key", fallback: "Unlock the saved key") }
        public static func keyPassphrase(_ user: String, _ host: String) -> String {
            ShinL10n.trFormat("app.passphrase", fallback: "Key passphrase for %1$@@%2$@", user, host)
        }
        // #958: terminal file links that cannot open on this computer.
        public static var linkRemoteJumpTitle: String {
            ShinL10n.tr("app.link.remoteJumpTitle", fallback: "This path may be on another machine")
        }
        public static func linkRemoteJumpMessage(_ computer: String) -> String {
            ShinL10n.trFormat(
                "app.link.remoteJumpMessage",
                fallback: "The terminal has moved on to another machine, so this path is not opened on %@.", computer)
        }
        public static func linkBrowseFilesOn(_ computer: String) -> String {
            ShinL10n.trFormat("app.link.browseFilesOn", fallback: "Browse Files on %@…", computer)
        }
        public static var linkFederatedTitle: String {
            ShinL10n.tr("app.link.federatedTitle", fallback: "Preview unavailable")
        }
        public static func linkFederatedMessage(machine: String, hub: String) -> String {
            ShinL10n.trFormat(
                "app.link.federatedMessage",
                fallback: "This terminal runs on %1$@ via %2$@. Direct file preview is unavailable because %1$@ is not connected directly in Shinphony.",
                machine, hub)
        }
        /// The Files / Git banner of an unpaired federated terminal.
        public static func filesFederatedBanner(hub: String, machine: String) -> String {
            ShinL10n.trFormat(
                "app.files.federatedBanner", fallback: "Showing %1$@ — this terminal runs on %2$@", hub, machine)
        }
    }
}
