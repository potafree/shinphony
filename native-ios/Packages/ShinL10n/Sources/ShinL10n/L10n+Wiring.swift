import Foundation

extension L10n {
    /// App shell wiring (`AppWiring`, `App/`): failure pages, sheets, detail rows and errors on screen (#952).
    public enum Wiring {
        public static var discoveryUnreachable: String { ShinL10n.tr("wiring.discovery.unreachable", fallback: "Can't reach this computer. Open it to retry.") }
        public static var discoveryUnreadable: String { ShinL10n.tr("wiring.discovery.unreadable", fallback: "Can't read the sessions on this computer.") }
        public static var localNetworkOff: String { ShinL10n.tr("wiring.localNetwork.off", fallback: "Local Network access is off") }
        public static var localNetworkNextStep: String { ShinL10n.tr("wiring.localNetwork.nextStep", fallback: "Allow Shinphony under Settings > Privacy & Security > Local Network.") }
        public static var thisDevice: String { ShinL10n.tr("wiring.thisDevice", fallback: "This device") }
        public static func putUnavailableOnFederated(_ machine: String) -> String {
            ShinL10n.trFormat("wiring.put.unavailableFederated", fallback: "%1$@ does not support sending files to its terminals yet. Update herdr on %1$@.", machine)
        }
        public static func putTooLargeOnFederated(_ machine: String) -> String {
            ShinL10n.trFormat("wiring.put.tooLargeFederated", fallback: "Files over 8 MB cannot be sent to a terminal on %@.", machine)
        }
        public static var putTooLarge: String { ShinL10n.tr("wiring.put.tooLarge", fallback: "Files over 8 MB cannot be sent to this terminal.") }
        public static var putUnsupported: String { ShinL10n.tr("wiring.put.unsupported", fallback: "This terminal cannot receive files.") }
        public static var putFinished: String { ShinL10n.tr("wiring.put.finished", fallback: "That terminal has finished.") }
        public static var putNotFound: String { ShinL10n.tr("wiring.put.notFound", fallback: "That terminal no longer exists.") }
        public static var putMachineUnknown: String { ShinL10n.tr("wiring.put.machineUnknown", fallback: "That computer is not connected to herdr.") }
        public static var computerNoLongerSaved: String { ShinL10n.tr("wiring.computerNoLongerSaved", fallback: "This computer is no longer saved.") }
        public static var setupCancelledPasswordStays: String { ShinL10n.tr("wiring.keySetup.cancelled", fallback: "Setup cancelled. Password login stays on for this computer.") }
        public static var faceIdCancelledPasswordStays: String { ShinL10n.tr("wiring.keySetup.faceIdCancelled", fallback: "Face ID was cancelled. Password login stays on; retry when ready.") }
        public static var keySetupNotFinished: String { ShinL10n.tr("wiring.keySetup.notFinished", fallback: "Device key setup did not finish. Password login stays on for this computer.") }
        public static var keyCreateFailed: String { ShinL10n.tr("wiring.keySetup.createFailed", fallback: "Couldn't create a device key on this device. Password login still works.") }
        public static var keyUseFailed: String { ShinL10n.tr("wiring.keySetup.useFailed", fallback: "Couldn't use the device key on this device. Password login still works.") }
        public static func consentAddKey(_ file: String) -> String {
            ShinL10n.trFormat("wiring.keySetup.consent", fallback: "Shinphony will add this device's key to %@:", file)
        }
        public static var consentDefaultFile: String { ShinL10n.tr("wiring.keySetup.consentDefaultFile", fallback: "the computer's authorized keys") }
        public static var consentPasswordChoice: String { ShinL10n.tr("wiring.keySetup.passwordChoice", fallback: "Choose what happens to the saved password once the key works.") }
        public static var loginPassword: String { ShinL10n.tr("wiring.login.password", fallback: "Password") }
        public static var loginDeviceKey: String { ShinL10n.tr("wiring.login.deviceKey", fallback: "Device key") }
        public static var loginSshKey: String { ShinL10n.tr("wiring.login.sshKey", fallback: "SSH key") }
        public static var importedKey: String { ShinL10n.tr("wiring.key.imported", fallback: "Imported key") }
        public static var noSecureEnclave: String { ShinL10n.tr("wiring.deviceKey.noSecureEnclave", fallback: "This device has no Secure Enclave, so it can't keep a device key. Password login stays available for this computer.") }
        public static var noPasscode: String { ShinL10n.tr("wiring.deviceKey.noPasscode", fallback: "Set a passcode on this device to keep a device key. Password login stays available for this computer.") }
        public static func biometricNotSetUp(_ name: String) -> String {
            ShinL10n.trFormat("wiring.deviceKey.biometricNotSetUp", fallback: "%1$@ isn't set up on this device, so this key can't ask for it. Turn this off, or set up %1$@ in iOS Settings.", name)
        }
        public static var passwordNotStored: String { ShinL10n.tr("wiring.book.passwordNotStored", fallback: "Could not save the password in the keychain. Nothing was saved; try again.") }
        public static var computerNotSaved: String { ShinL10n.tr("wiring.book.computerNotSaved", fallback: "Could not save this computer. Try again.") }
        public static var hookCheckOff: String { ShinL10n.tr("wiring.hook.checkOff", fallback: "Hook check is off in this build.") }
        public static var hookSetupComplete: String { ShinL10n.tr("wiring.hook.setupComplete", fallback: "Setup complete") }
        public static var credentialsUnreadableKeyStays: String { ShinL10n.tr("wiring.revoke.credentialsUnreadable", fallback: "Saved credentials could not be read. The key stays on this device and on the computer.") }
        public static var removalCancelledKeyStays: String { ShinL10n.tr("wiring.revoke.cancelled", fallback: "Removal cancelled. The key stays on this device and on the computer.") }
        public static var keyUseFailedNothingChanged: String { ShinL10n.tr("wiring.revoke.keyUseFailed", fallback: "Couldn't use the device key on this device. Nothing was changed on the computer.") }
        public static var credentialsUnreadableNothingChanged: String { ShinL10n.tr("wiring.revoke.credentialsNothingChanged", fallback: "Saved credentials could not be read. Nothing was changed.") }
        public static var routeJumpHost: String { ShinL10n.tr("wiring.route.jumpHost", fallback: "a jump host") }
        public static var routeComputer: String { ShinL10n.tr("wiring.route.computer", fallback: "the computer") }
        public static func routePasswordRejected(_ place: String) -> String {
            ShinL10n.trFormat("wiring.route.passwordRejected", fallback: "The password was not accepted by %@.", place)
        }
        public static func routeHostKeyChanged(_ place: String) -> String {
            ShinL10n.trFormat("wiring.route.hostKeyChanged", fallback: "The host key of %@ changed. Nothing was changed.", place)
        }
        public static func routeHostKeyUntrusted(_ place: String) -> String {
            ShinL10n.trFormat("wiring.route.hostKeyUntrusted", fallback: "The host key of %@ was not trusted. Nothing was changed.", place)
        }
        public static var routeCancelled: String { ShinL10n.tr("wiring.route.cancelled", fallback: "Cancelled. Nothing was changed.") }
        public static func routeUnreachable(_ place: String, _ code: String) -> String {
            ShinL10n.trFormat("wiring.route.unreachable", fallback: "Could not reach %1$@ (%2$@).", place, code)
        }
        public static func keyNameThisDevice(_ computer: String) -> String {
            ShinL10n.trFormat("wiring.keyName.thisDevice", fallback: "%@ · This device", computer)
        }
        public static var pairingNotSaved: String { ShinL10n.tr("wiring.pairing.notSaved", fallback: "Could not save this computer. Retry the same pairing.") }
        public static var approvalCancelled: String { ShinL10n.tr("wiring.pairing.approvalCancelled", fallback: "Approval cancelled. No new public key request was sent.") }
        public static var scanPairingCodeAgain: String { ShinL10n.tr("wiring.pairing.scanAgain", fallback: "Scan the pairing code again.") }
        public static var jumpHostFailed: String { ShinL10n.tr("wiring.pairing.jumpFailed", fallback: "The jump host connection failed.") }
        public static var hostKeyMismatch: String { ShinL10n.tr("wiring.pairing.hostKeyMismatch", fallback: "This computer's host key does not match the pairing code. Nothing was saved.") }
        public static var newKeyRejected: String { ShinL10n.tr("wiring.pairing.keyRejected", fallback: "The computer did not accept the new key. Try again.") }
        public static var faceIdCancelledTryAgain: String { ShinL10n.tr("wiring.pairing.faceIdCancelled", fallback: "Face ID was cancelled. Try again.") }
        public static var keyLoginUnchecked: String { ShinL10n.tr("wiring.pairing.keyLoginUnchecked", fallback: "The key login could not be checked. Try again.") }
        public static var connectionTimedOut: String { ShinL10n.tr("wiring.pairing.timedOut", fallback: "The connection timed out before this computer answered.") }
        public static var connectionDropped: String { ShinL10n.tr("wiring.pairing.dropped", fallback: "The connection dropped before key login finished.") }
        public static var couldNotReachComputer: String { ShinL10n.tr("wiring.pairing.unreachable", fallback: "Could not reach this computer.") }
        public static var checkNameAddressPort: String { ShinL10n.tr("wiring.pairing.checkAddress", fallback: "Check the name, address and port, then try again.") }
        public static var lastOutputOtherScreen: String { ShinL10n.tr("wiring.lastOutput.otherScreen", fallback: "Last output is not available while a full-screen program is open.") }
        public static var lastOutputNoMarks: String { ShinL10n.tr("wiring.lastOutput.noMarks", fallback: "Last output needs a shell that marks its prompts.") }
        public static var moshHcRex: String { ShinL10n.tr("wiring.mosh.hcRex", fallback: "hc and Rex targets require an SSH profile without Mosh.") }
        public static func moshUnsupportedTarget(_ manager: String) -> String {
            ShinL10n.trFormat("wiring.mosh.unsupportedTarget", fallback: "%@ targets are not supported over Mosh.", manager)
        }
        public static func moshJumpHost(_ jump: String) -> String {
            ShinL10n.trFormat("wiring.mosh.jumpHost", fallback: "Mosh cannot be used with jump-host SSH through %@. Switch to direct SSH or ProxyJump without Mosh.", jump)
        }
        public static func pairingListUnreadableCode(_ code: String) -> String {
            ShinL10n.trFormat("wiring.paired.unreadableCode", fallback: "The pairing list could not be read (%@).", code)
        }
        public static var pairingListUnreadable: String { ShinL10n.tr("wiring.paired.unreadable", fallback: "The pairing list could not be read.") }
        public static var notificationsOffInBuild: String { ShinL10n.tr("wiring.paired.notificationsOff", fallback: "Notifications are off in this build.") }
        public static var keyImportFailed: String { ShinL10n.tr("wiring.keyImport.failed", fallback: "The key could not be saved on this device. Try again.") }
        public static var gitRemoteTimedOut: String { ShinL10n.tr("wiring.git.remoteTimedOut", fallback: "The remote did not answer in time.") }
        public static func tmuxWindowFailed(_ session: String, _ exit: Int) -> String {
            ShinL10n.trFormat("wiring.tmux.windowFailed", fallback: "tmux could not open a window in %1$@ (exit %2$lld).", session, exit)
        }
        public static var detailHost: String { ShinL10n.tr("wiring.details.host", fallback: "Host") }
        public static var detailPort: String { ShinL10n.tr("wiring.details.port", fallback: "Port") }
        public static var detailUser: String { ShinL10n.tr("wiring.details.user", fallback: "User") }
        public static var detailAuthentication: String { ShinL10n.tr("wiring.details.auth", fallback: "Authentication") }
        public static var detailJumpChain: String { ShinL10n.tr("wiring.details.jumpChain", fallback: "Jump Chain") }
        public static var detailTransport: String { ShinL10n.tr("wiring.details.transport", fallback: "Transport") }
        public static var detailWorkspace: String { ShinL10n.tr("wiring.details.workspace", fallback: "Workspace") }
        public static var detailSession: String { ShinL10n.tr("wiring.details.session", fallback: "Session") }
        public static var authDeviceKeySE: String { ShinL10n.tr("wiring.details.authDeviceKey", fallback: "Device Key (Secure Enclave)") }
        public static var authStoredSshKey: String { ShinL10n.tr("wiring.details.authStoredKey", fallback: "Stored SSH Key") }
        public static func authSshKeyFile(_ file: String) -> String {
            ShinL10n.trFormat("wiring.details.authKeyFile", fallback: "SSH Key (%@)", file)
        }
        public static var authSshKey: String { ShinL10n.tr("wiring.details.authKey", fallback: "SSH Key") }
        public static var authPasswordFaceId: String { ShinL10n.tr("wiring.details.authPasswordFaceId", fallback: "Password (Face ID protected)") }
        public static var jumpDirect: String { ShinL10n.tr("wiring.details.direct", fallback: "Direct") }
        public static var transportJumpSsh: String { ShinL10n.tr("wiring.details.jumpSsh", fallback: "SSH (jump host ssh)") }
        public static var statusNeedsAuthorization: String { ShinL10n.tr("wiring.status.needsAuth", fallback: "Needs authorization") }
        public static var showSessions: String { ShinL10n.tr("wiring.cmd.showSessions", fallback: "Show Sessions") }
    }
}
