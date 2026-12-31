import Foundation

extension L10n {
    /// Computer editor, host key trust, password, SSH keys and connection failure pages (#906 PR 3).
    public enum Server {
        public static var classHostKey: String { ShinL10n.tr("server.classHostKey", fallback: "Host key") }
        public static var classSignIn: String { ShinL10n.tr("server.classSignIn", fallback: "Sign-in") }
        public static var classNetwork: String { ShinL10n.tr("server.classNetwork", fallback: "Network") }
        public static var classOnThisDevice: String {
            ShinL10n.tr(
                "server.classOnThisDevice",
                fallback: "On this device")
        }
        public static var classAfterSignIn: String {
            ShinL10n.tr(
                "server.classAfterSignIn",
                fallback: "After sign-in")
        }
        public static var actionReviewHostKey: String {
            ShinL10n.tr(
                "server.actionReviewHostKey",
                fallback: "Review host key")
        }
        public static var actionEditSignIn: String {
            ShinL10n.tr(
                "server.actionEditSignIn",
                fallback: "Edit sign-in")
        }
        public static var actionSetJumpPassword: String {
            ShinL10n.tr(
                "server.actionSetJumpPassword",
                fallback: "Set jump host password")
        }
        public static var actionChooseJumpHostKey: String {
            ShinL10n.tr(
                "server.actionChooseJumpHostKey",
                fallback: "Choose jump host key")
        }
        public static var actionChooseServerKey: String {
            ShinL10n.tr(
                "server.actionChooseServerKey",
                fallback: "Choose server key")
        }
        public static var whoServer: String { ShinL10n.tr("server.whoServer", fallback: "the server") }
        public static var whoJumpHost: String { ShinL10n.tr("server.whoJumpHost", fallback: "the jump host") }
        public static var hopServer: String { ShinL10n.tr("server.hopServer", fallback: "Server") }
        public static func hopJumpHost(_ value: Int) -> String {
            ShinL10n.trFormat(
                "server.hopJumpHost",
                fallback: "Jump host %lld",
                value)
        }
        public static var busyNote: String {
            ShinL10n.tr(
                "server.busyNote",
                fallback: " It may be limiting new connections; retry in a moment.")
        }
        public static var thisDevice: String { ShinL10n.tr("server.thisDevice", fallback: "This device") }
        public static var failNotificationsTitle: String {
            ShinL10n.tr(
                "server.failNotificationsTitle",
                fallback: "Notifications are not allowed")
        }
        public static var failNotificationsBody: String {
            ShinL10n.tr(
                "server.failNotificationsBody",
                fallback: "Notifications are not allowed for Shinphony, so setup cannot finish.")
        }
        public static var failNotificationsNext: String {
            ShinL10n.tr(
                "server.failNotificationsNext",
                fallback: "Enable notifications in iOS Settings, then try again.")
        }
        public static var failJumpPasswordTitle: String {
            ShinL10n.tr(
                "server.failJumpPasswordTitle",
                fallback: "Jump host needs its password")
        }
        public static var failJumpPasswordBody: String {
            ShinL10n.tr(
                "server.failJumpPasswordBody",
                fallback: "The jump host needs its own password, and the saved jump password is not available on this device. Unlock this device, or set the jump host's password, then retry.")
        }
        public static var failJumpPasswordNext: String {
            ShinL10n.tr(
                "server.failJumpPasswordNext",
                fallback: "Set the jump host's own password, then connect again. The server's password is never used for a jump host.")
        }
        public static var failNameNotFoundTitle: String {
            ShinL10n.tr(
                "server.failNameNotFoundTitle",
                fallback: "Name not found")
        }
        public static var failNameNotFoundNext: String {
            ShinL10n.tr(
                "server.failNameNotFoundNext",
                fallback: "Check the address and this device's network, then retry.")
        }
        public static var failRefusedTitle: String {
            ShinL10n.tr(
                "server.failRefusedTitle",
                fallback: "Connection refused")
        }
        public static var failRefusedNext: String {
            ShinL10n.tr(
                "server.failRefusedNext",
                fallback: "Check that SSH is running there and the port is right, then retry.")
        }
        public static func failCannotReachTitle(_ value: String) -> String {
            ShinL10n.trFormat(
                "server.failCannotReachTitle",
                fallback: "Cannot reach %@",
                value)
        }
        public static func failCannotReachBody(_ value: String) -> String {
            ShinL10n.trFormat(
                "server.failCannotReachBody",
                fallback: "This device cannot reach %@.",
                value)
        }
        public static var failCannotReachNext: String {
            ShinL10n.tr(
                "server.failCannotReachNext",
                fallback: "Check Wi-Fi, VPN or cellular data, then retry.")
        }
        public static var failResetTitle: String {
            ShinL10n.tr(
                "server.failResetTitle",
                fallback: "Connection reset")
        }
        public static var retryInAMoment: String {
            ShinL10n.tr(
                "server.retryInAMoment",
                fallback: "Retry in a moment.")
        }
        public static var failClosedTitle: String {
            ShinL10n.tr(
                "server.failClosedTitle",
                fallback: "Connection closed")
        }
        public static var failHandshakeTitle: String {
            ShinL10n.tr(
                "server.failHandshakeTitle",
                fallback: "Secure handshake failed")
        }
        public static func failHandshakeBody(_ first: String, _ second: String) -> String {
            ShinL10n.trFormat(
                "server.failHandshakeBody",
                fallback: "The secure handshake with %1$@ failed before sign-in.%2$@",
                first, second)
        }
        public static var failHandshakeNext: String {
            ShinL10n.tr(
                "server.failHandshakeNext",
                fallback: "Retry in a moment. If it repeats, check that computer.")
        }
        public static var failTimeoutTitle: String {
            ShinL10n.tr(
                "server.failTimeoutTitle",
                fallback: "No answer in time")
        }
        public static var failTimeoutNext: String {
            ShinL10n.tr(
                "server.failTimeoutNext",
                fallback: "Check the network, then retry.")
        }
        public static var retryWhenReady: String {
            ShinL10n.tr(
                "server.retryWhenReady",
                fallback: "Retry when ready.")
        }
        public static var failHostKeyChangedTitle: String {
            ShinL10n.tr(
                "server.failHostKeyChangedTitle",
                fallback: "Host key changed")
        }
        public static func failHostKeyChangedBody(_ value: String) -> String {
            ShinL10n.trFormat(
                "server.failHostKeyChangedBody",
                fallback: "The host key of %@ changed since you trusted it. The connection was refused.",
                value)
        }
        public static var failHostKeyChangedNext: String {
            ShinL10n.tr(
                "server.failHostKeyChangedNext",
                fallback: "Check that computer, then review its key in Connection settings.")
        }
        public static var failHostKeyUntrustedTitle: String {
            ShinL10n.tr(
                "server.failHostKeyUntrustedTitle",
                fallback: "Host key not trusted")
        }
        public static func failHostKeyUntrustedBody(_ value: String) -> String {
            ShinL10n.trFormat(
                "server.failHostKeyUntrustedBody",
                fallback: "The host key of %@ is not trusted yet, so the connection was refused.",
                value)
        }
        public static var failHostKeyUntrustedNext: String {
            ShinL10n.tr(
                "server.failHostKeyUntrustedNext",
                fallback: "Open a terminal to this server to review its host key, or review it in Connection settings.")
        }
        public static var failSignatureTitle: String {
            ShinL10n.tr(
                "server.failSignatureTitle",
                fallback: "Host key signature did not verify")
        }
        public static func failSignatureBody(_ value: String) -> String {
            ShinL10n.trFormat(
                "server.failSignatureBody",
                fallback: "The host key signature of %@ did not verify.",
                value)
        }
        public static var failSignatureNext: String {
            ShinL10n.tr(
                "server.failSignatureNext",
                fallback: "Retry. If it repeats, check that computer before trusting a new key.")
        }
        public static var failAuthRejectedTitle: String {
            ShinL10n.tr(
                "server.failAuthRejectedTitle",
                fallback: "Sign-in refused")
        }
        public static func failAuthRejectedBody(_ value: String) -> String {
            ShinL10n.trFormat(
                "server.failAuthRejectedBody",
                fallback: "%@ refused the sign-in. The password or key was not accepted.",
                value)
        }
        public static func failAuthRejectedNext(_ value: String) -> String {
            ShinL10n.trFormat(
                "server.failAuthRejectedNext",
                fallback: "Check the password or key for %@, then try again.",
                value)
        }
        public static var failOutdatedTitle: String {
            ShinL10n.tr(
                "server.failOutdatedTitle",
                fallback: "Outdated security settings")
        }
        public static func failOutdatedBody(_ value: String) -> String {
            ShinL10n.trFormat(
                "server.failOutdatedBody",
                fallback: "%@ only offered security settings Shinphony cannot use safely.",
                value)
        }
        public static var failOutdatedNext: String {
            ShinL10n.tr(
                "server.failOutdatedNext",
                fallback: "Update that computer's SSH settings, then retry.")
        }
        public static var failUnlockCancelledJumpTitle: String {
            ShinL10n.tr(
                "server.failUnlockCancelledJumpTitle",
                fallback: "Jump host unlock cancelled")
        }
        public static var failUnlockCancelledTitle: String {
            ShinL10n.tr(
                "server.failUnlockCancelledTitle",
                fallback: "Unlock cancelled")
        }
        public static var failUnlockCancelledBody: String {
            ShinL10n.tr(
                "server.failUnlockCancelledBody",
                fallback: "Unlocking the saved credential on this device was cancelled.")
        }
        public static var failUnlockUnavailableTitle: String {
            ShinL10n.tr(
                "server.failUnlockUnavailableTitle",
                fallback: "Unlock unavailable")
        }
        public static var failUnlockUnavailableBody: String {
            ShinL10n.tr(
                "server.failUnlockUnavailableBody",
                fallback: "This device could not unlock the saved credential.")
        }
        public static var failUnlockUnavailableNext: String {
            ShinL10n.tr(
                "server.failUnlockUnavailableNext",
                fallback: "Unlock this device with its passcode, then retry.")
        }
        public static var failUnlockUnfinishedTitle: String {
            ShinL10n.tr(
                "server.failUnlockUnfinishedTitle",
                fallback: "Unlock did not finish")
        }
        public static var failUnlockUnfinishedBody: String {
            ShinL10n.tr(
                "server.failUnlockUnfinishedBody",
                fallback: "Face ID did not finish while Shinphony opened.")
        }
        public static var failUnlockUnfinishedNext: String {
            ShinL10n.tr(
                "server.failUnlockUnfinishedNext",
                fallback: "Choose Retry to try again.")
        }
        public static var failSavedPasswordTitle: String {
            ShinL10n.tr(
                "server.failSavedPasswordTitle",
                fallback: "Saved password unavailable")
        }
        public static var failSavedPasswordBody: String {
            ShinL10n.tr(
                "server.failSavedPasswordBody",
                fallback: "The saved password is not available on this device.")
        }
        public static var failSavedPasswordNext: String {
            ShinL10n.tr(
                "server.failSavedPasswordNext",
                fallback: "Unlock this device and retry, or enter the password again.")
        }
        public static var failKeyUnavailableTitle: String {
            ShinL10n.tr(
                "server.failKeyUnavailableTitle",
                fallback: "SSH key unavailable")
        }
        public static func failKeyUnavailableBody(_ value: String) -> String {
            ShinL10n.trFormat(
                "server.failKeyUnavailableBody",
                fallback: "The SSH key for %@ is not available on this device.",
                value)
        }
        public static var chooseAnotherKey: String {
            ShinL10n.tr(
                "server.chooseAnotherKey",
                fallback: "Choose another key in Connection settings.")
        }
        public static var failKeyUnusableTitle: String {
            ShinL10n.tr(
                "server.failKeyUnusableTitle",
                fallback: "Saved key cannot be used")
        }
        public static func failKeyUnusableBody(_ value: String) -> String {
            ShinL10n.trFormat(
                "server.failKeyUnusableBody",
                fallback: "The saved private key for %@ could not be read on this device.",
                value)
        }
        public static var failSigningTitle: String {
            ShinL10n.tr(
                "server.failSigningTitle",
                fallback: "Signing failed")
        }
        public static func failSigningBody(_ value: String) -> String {
            ShinL10n.trFormat(
                "server.failSigningBody",
                fallback: "This device could not sign with the saved key for %@.",
                value)
        }
        public static var unlockAndRetry: String {
            ShinL10n.tr(
                "server.unlockAndRetry",
                fallback: "Unlock this device and retry.")
        }
        public static var failSshMissingTitle: String {
            ShinL10n.tr(
                "server.failSshMissingTitle",
                fallback: "SSH is missing")
        }
        public static var failSshMissingJumpBody: String {
            ShinL10n.tr(
                "server.failSshMissingJumpBody",
                fallback: "SSH is not installed on the jump host, so it cannot reach the server.")
        }
        public static var failSshMissingBody: String {
            ShinL10n.tr(
                "server.failSshMissingBody",
                fallback: "SSH is not available for this connection.")
        }
        public static var installOpenSshOnJump: String {
            ShinL10n.tr(
                "server.installOpenSshOnJump",
                fallback: "Install OpenSSH on the jump host, then retry.")
        }
        public static var checkSshSetup: String {
            ShinL10n.tr(
                "server.checkSshSetup",
                fallback: "Check that computer's SSH setup, then retry.")
        }
        public static var failChannelTitle: String {
            ShinL10n.tr(
                "server.failChannelTitle",
                fallback: "Channel refused after sign-in")
        }
        public static func failChannelBody(_ value: String) -> String {
            ShinL10n.trFormat(
                "server.failChannelBody",
                fallback: "%@ signed in but refused to open a channel.",
                value)
        }
        public static var retryRepeatCheck: String {
            ShinL10n.tr(
                "server.retryRepeatCheck",
                fallback: "Retry. If it repeats, check that computer.")
        }
        public static var failPermissionTitle: String {
            ShinL10n.tr(
                "server.failPermissionTitle",
                fallback: "Permission denied")
        }
        public static var failPermissionBody: String {
            ShinL10n.tr(
                "server.failPermissionBody",
                fallback: "The computer refused the file transfer: permission denied.")
        }
        public static var failPermissionNext: String {
            ShinL10n.tr(
                "server.failPermissionNext",
                fallback: "Check the folder's permissions on that computer, then retry.")
        }
        public static var failNoFolderTitle: String {
            ShinL10n.tr(
                "server.failNoFolderTitle",
                fallback: "Folder does not exist")
        }
        public static var failNoFolderBody: String {
            ShinL10n.tr(
                "server.failNoFolderBody",
                fallback: "The folder does not exist on the computer.")
        }
        public static var failNoFolderNext: String {
            ShinL10n.tr(
                "server.failNoFolderNext",
                fallback: "Check the path on that computer, then retry.")
        }
        public static var failDiskFullTitle: String {
            ShinL10n.tr(
                "server.failDiskFullTitle",
                fallback: "Out of disk space")
        }
        public static var failDiskFullBody: String {
            ShinL10n.tr(
                "server.failDiskFullBody",
                fallback: "The computer is out of disk space.")
        }
        public static var failDiskFullNext: String {
            ShinL10n.tr(
                "server.failDiskFullNext",
                fallback: "Free space on that computer, then retry.")
        }
        public static var failTransferTitle: String {
            ShinL10n.tr(
                "server.failTransferTitle",
                fallback: "File transfer failed")
        }
        public static var failTransferBody: String {
            ShinL10n.tr(
                "server.failTransferBody",
                fallback: "The file transfer failed on the computer after sign-in.")
        }
        public static var failDeviceTitle: String {
            ShinL10n.tr(
                "server.failDeviceTitle",
                fallback: "This device could not finish")
        }
        public static var failDeviceBody: String {
            ShinL10n.tr(
                "server.failDeviceBody",
                fallback: "This device could not finish noticing that credential.")
        }
        public static var failGenericTitle: String {
            ShinL10n.tr(
                "server.failGenericTitle",
                fallback: "Connection failed")
        }
        public static func failGenericBody(_ value: String) -> String {
            ShinL10n.trFormat(
                "server.failGenericBody",
                fallback: "The connection to %@ failed before sign-in finished.",
                value)
        }
        public static var jumpSshMissingTitle: String {
            ShinL10n.tr(
                "server.jumpSshMissingTitle",
                fallback: "SSH is missing on the jump host")
        }
        public static var jumpAuthTitle: String {
            ShinL10n.tr(
                "server.jumpAuthTitle",
                fallback: "Jump host could not sign in to the server")
        }
        public static var jumpAuthBody: String {
            ShinL10n.tr(
                "server.jumpAuthBody",
                fallback: "The jump host's SSH could not sign in to the server. The jump host has no key the server accepts.")
        }
        public static var jumpAuthNext: String {
            ShinL10n.tr(
                "server.jumpAuthNext",
                fallback: "Give the jump host a key the server accepts, then retry.")
        }
        public static var jumpHostKeyTitle: String {
            ShinL10n.tr(
                "server.jumpHostKeyTitle",
                fallback: "Server host key not trusted by the jump host")
        }
        public static var jumpHostKeyBody: String {
            ShinL10n.tr(
                "server.jumpHostKeyBody",
                fallback: "The jump host does not trust the server's host key, or it changed since the jump host trusted it.")
        }
        public static var jumpHostKeyNext: String {
            ShinL10n.tr(
                "server.jumpHostKeyNext",
                fallback: "Check that computer, then review its key on the jump host.")
        }
        public static var jumpNameTitle: String {
            ShinL10n.tr(
                "server.jumpNameTitle",
                fallback: "Jump host cannot find the server's name")
        }
        public static var jumpNameBody: String {
            ShinL10n.tr(
                "server.jumpNameBody",
                fallback: "The jump host could not resolve the server's name.")
        }
        public static var jumpNameNext: String {
            ShinL10n.tr(
                "server.jumpNameNext",
                fallback: "Check the server's address as the jump host sees it, then retry.")
        }
        public static var jumpRefusedTitle: String {
            ShinL10n.tr(
                "server.jumpRefusedTitle",
                fallback: "Server refused the jump host")
        }
        public static var jumpRefusedBody: String {
            ShinL10n.tr(
                "server.jumpRefusedBody",
                fallback: "The server refused the connection from the jump host.")
        }
        public static var jumpRefusedNext: String {
            ShinL10n.tr(
                "server.jumpRefusedNext",
                fallback: "Check that SSH is running on the server and the port is right, then retry.")
        }
        public static var jumpUnreachableTitle: String {
            ShinL10n.tr(
                "server.jumpUnreachableTitle",
                fallback: "Jump host cannot reach the server")
        }
        public static var jumpUnreachableBody: String {
            ShinL10n.tr(
                "server.jumpUnreachableBody",
                fallback: "The jump host could not reach the server. It timed out, or there is no route from the jump host.")
        }
        public static var jumpUnreachableNext: String {
            ShinL10n.tr(
                "server.jumpUnreachableNext",
                fallback: "Check the network between the jump host and the server, then retry.")
        }
        public static var jumpCouldNotReachTitle: String {
            ShinL10n.tr(
                "server.jumpCouldNotReachTitle",
                fallback: "Jump host could not reach the server")
        }
        public static var jumpCouldNotReachBody: String {
            ShinL10n.tr(
                "server.jumpCouldNotReachBody",
                fallback: "The jump host's SSH failed before it reached the server.")
        }
        public static var jumpCouldNotReachNext: String {
            ShinL10n.tr(
                "server.jumpCouldNotReachNext",
                fallback: "Retry. If it repeats, check the jump host and that computer.")
        }
        public static var failJumpKeyTitle: String {
            ShinL10n.tr(
                "server.failJumpKeyTitle",
                fallback: "Jump host needs its key")
        }
        public static func failJumpKeyBody(_ value: Int) -> String {
            ShinL10n.trFormat(
                "server.failJumpKeyBody",
                fallback: "Jump host %lld signs in with a key and none is selected for it. A jump host never borrows the server's key.",
                value)
        }
        public static var failJumpKeyNext: String {
            ShinL10n.tr(
                "server.failJumpKeyNext",
                fallback: "Select a key for this jump host in Connection settings, then connect again.")
        }
        public static var failServerKeyTitle: String {
            ShinL10n.tr(
                "server.failServerKeyTitle",
                fallback: "Server needs its key")
        }
        public static var failServerKeyViaJumpBody: String {
            ShinL10n.tr(
                "server.failServerKeyViaJumpBody",
                fallback: "The server signs in with a key and none is selected. Jump hosts forward the connection and never lend their own keys to the server.")
        }
        public static var failServerKeyBody: String {
            ShinL10n.tr(
                "server.failServerKeyBody",
                fallback: "The server signs in with a key and none is selected.")
        }
        public static var failServerKeyNext: String {
            ShinL10n.tr(
                "server.failServerKeyNext",
                fallback: "Select a key for this server in Connection settings, then connect again.")
        }
        public static var whichHop: String { ShinL10n.tr("server.whichHop", fallback: "Which hop") }
        public static var problem: String { ShinL10n.tr("server.problem", fallback: "Problem") }
        public static var whatToDoNext: String { ShinL10n.tr("server.whatToDoNext", fallback: "What to do next") }
        public static var alreadyRetriedOnce: String {
            ShinL10n.tr(
                "server.alreadyRetriedOnce",
                fallback: "Shinphony already retried once.")
        }
        public static var diagnosticsSummary: String {
            ShinL10n.tr(
                "server.diagnosticsSummary",
                fallback: "Diagnostics summary")
        }
        public static func checkedAgainOutcome(_ value: String) -> String {
            ShinL10n.trFormat(
                "server.checkedAgainOutcome",
                fallback: "Checked again. %@",
                value)
        }
        public static var checkedAgain: String { ShinL10n.tr("server.checkedAgain", fallback: "Checked again.") }
        public static var safeDiagnosticSummary: String {
            ShinL10n.tr(
                "server.safeDiagnosticSummary",
                fallback: "Safe diagnostic summary")
        }
        public static var diagnosticsPrivacy: String {
            ShinL10n.tr(
                "server.diagnosticsPrivacy",
                fallback: "Only platform, build mode and recent status and SSH stage categories. No host names, addresses, page text, keys, tokens or terminal output. Nothing is sent automatically. Review before sharing.")
        }
        public static var copySummary: String { ShinL10n.tr("server.copySummary", fallback: "Copy summary") }
        public static var openInBrowser: String {
            ShinL10n.tr(
                "server.openInBrowser",
                fallback: "Open in your browser")
        }
        public static var browserFallbackBody: String {
            ShinL10n.tr(
                "server.browserFallbackBody",
                fallback: "Shinphony could not open the support page here. Open this address in your browser instead.")
        }
        public static var importKeyTitle: String { ShinL10n.tr("server.importKeyTitle", fallback: "Import Key") }
        public static var hideKeyboard: String { ShinL10n.tr("server.hideKeyboard", fallback: "Hide keyboard") }
        public static var importPrivateKey: String {
            ShinL10n.tr(
                "server.importPrivateKey",
                fallback: "Import a private key")
        }
        public static var importKeyBody: String {
            ShinL10n.tr(
                "server.importKeyBody",
                fallback: "Paste a key or choose one from Files. The key stays on this device; only its public key is shown afterwards.")
        }
        public static var privateKey: String { ShinL10n.tr("server.privateKey", fallback: "Private key") }
        public static var chooseFromFiles: String {
            ShinL10n.tr(
                "server.chooseFromFiles",
                fallback: "Choose from Files")
        }
        public static var passphraseIfEncrypted: String {
            ShinL10n.tr(
                "server.passphraseIfEncrypted",
                fallback: "Passphrase (if encrypted)")
        }
        public static var enterPassphrase: String {
            ShinL10n.tr(
                "server.enterPassphrase",
                fallback: "Enter passphrase")
        }
        public static var passphrase: String { ShinL10n.tr("server.passphrase", fallback: "Passphrase") }
        public static var importKey: String { ShinL10n.tr("server.importKey", fallback: "Import key") }
        public static var keyErrNotAKey: String {
            ShinL10n.tr(
                "server.keyErrNotAKey",
                fallback: "This does not look like a private key. Paste an OpenSSH or PEM key, or import one from Files.")
        }
        public static var keyErrTruncated: String {
            ShinL10n.tr(
                "server.keyErrTruncated",
                fallback: "This key looks cut off. Paste the complete key, including the END line.")
        }
        public static var keyErrWrongPassphrase: String {
            ShinL10n.tr(
                "server.keyErrWrongPassphrase",
                fallback: "The passphrase did not unlock this key. Check it and try again.")
        }
        public static var keyErrNeedsPassphrase: String {
            ShinL10n.tr(
                "server.keyErrNeedsPassphrase",
                fallback: "This key is encrypted. Enter its passphrase to import it.")
        }
        public static var keyErrUnsupported: String {
            ShinL10n.tr(
                "server.keyErrUnsupported",
                fallback: "This key format is not supported. Use an OpenSSH, RSA PEM, EC PEM, or unencrypted PKCS#8 key.")
        }
        public static var keyErrEncryptedPkcs8: String {
            ShinL10n.tr(
                "server.keyErrEncryptedPkcs8",
                fallback: "encrypted PKCS#8 keys are not supported; re-save the key in OpenSSH format (ssh-keygen -p)")
        }
        public static var importAgain: String { ShinL10n.tr("server.importAgain", fallback: "Import again") }
        public static var publicKey: String { ShinL10n.tr("server.publicKey", fallback: "Public key") }
        public static var copyPublicKey: String { ShinL10n.tr("server.copyPublicKey", fallback: "Copy public key") }
        public static var sharePublicKey: String {
            ShinL10n.tr(
                "server.sharePublicKey",
                fallback: "Share public key")
        }
        public static var publicKeyCopiedPeriod: String {
            ShinL10n.tr(
                "server.publicKeyCopiedPeriod",
                fallback: "Public key copied.")
        }
        public static var publicKeyCopied: String {
            ShinL10n.tr(
                "server.publicKeyCopied",
                fallback: "Public key copied")
        }
        public static var alwaysAskForKey: String {
            ShinL10n.tr(
                "server.alwaysAskForKey",
                fallback: "Always ask for this key")
        }
        public static var alwaysAskFooter: String {
            ShinL10n.tr(
                "server.alwaysAskFooter",
                fallback: "Ask for Face ID every time this key signs in, even while another unlock is still open.")
        }
        public static var changeFaceIdSetting: String {
            ShinL10n.tr(
                "server.changeFaceIdSetting",
                fallback: "Change the Face ID setting for this key")
        }
        public static var deviceKeyDetailKey: String { ShinL10n.tr("server.deviceKeyDetailKey", fallback: "Key") }
        public static var faceIdLabel: String { ShinL10n.tr("server.faceIdLabel", fallback: "Face ID") }
        public static func deviceKeyMissingBody(_ first: String, _ second: String) -> String {
            ShinL10n.trFormat(
                "server.deviceKeyMissingBody",
                fallback: "The private key for this key is missing on this %1$@ — for example after restoring to a new %2$@. The public key below is still saved, but this key cannot sign in until you import it again.",
                first, second)
        }
        public static var keyType: String { ShinL10n.tr("server.keyType", fallback: "Type") }
        public static var keyFingerprint: String { ShinL10n.tr("server.keyFingerprint", fallback: "Fingerprint") }
        public static var installedOn: String { ShinL10n.tr("server.installedOn", fallback: "Installed on") }
        public static var keyFaceIdReimport: String {
            ShinL10n.tr(
                "server.keyFaceIdReimport",
                fallback: "Import this key again to change its Face ID setting.")
        }
        public static func keyNoFaceId(_ value: String) -> String {
            ShinL10n.trFormat(
                "server.keyNoFaceId",
                fallback: "This key does not ask for Face ID. Anyone who unlocks this %@ can connect with it.",
                value)
        }
        public static var needsReimport: String { ShinL10n.tr("server.needsReimport", fallback: "Needs re-import") }
        public static func addedDate(_ value: String) -> String {
            ShinL10n.trFormat(
                "server.addedDate",
                fallback: "Added %@",
                value)
        }
        public static var notKnownOnDevice: String {
            ShinL10n.tr(
                "server.notKnownOnDevice",
                fallback: "Not known on this device")
        }
        public static var keysTitle: String { ShinL10n.tr("server.keysTitle", fallback: "SSH Keys") }
        public static var noKeysYet: String { ShinL10n.tr("server.noKeysYet", fallback: "No keys yet") }
        public static func keysStoredBody(_ value: String) -> String {
            ShinL10n.trFormat(
                "server.keysStoredBody",
                fallback: "Keys stored on this %@ sign you in to your computers.",
                value)
        }
        public static var deleteThisKey: String { ShinL10n.tr("server.deleteThisKey", fallback: "Delete this key?") }
        public static func deleteKeyBody(_ value: String) -> String {
            ShinL10n.trFormat(
                "server.deleteKeyBody",
                fallback: "The private key is removed from this %@. Any computer that trusts it needs another key, and this cannot be undone.",
                value)
        }
        public static var deleteKey: String { ShinL10n.tr("server.deleteKey", fallback: "Delete key") }
        public static var publicKeyTitle: String { ShinL10n.tr("server.publicKeyTitle", fallback: "Public Key") }
        public static var keyImported: String { ShinL10n.tr("server.keyImported", fallback: "Key imported") }
        public static var publicKeyShareBody: String {
            ShinL10n.tr(
                "server.publicKeyShareBody",
                fallback: "Share this public key with the servers you sign in to. Your private key stays on this device.")
        }
        public static var algorithm: String { ShinL10n.tr("server.algorithm", fallback: "Algorithm") }
        public static var setupLogin: String { ShinL10n.tr("server.setupLogin", fallback: "Login") }
        public static var setupConnectionOrder: String {
            ShinL10n.tr(
                "server.setupConnectionOrder",
                fallback: "Connection order")
        }
        public static var setupDeviceKey: String { ShinL10n.tr("server.setupDeviceKey", fallback: "Device key") }
        public static var setupConnection: String { ShinL10n.tr("server.setupConnection", fallback: "Connection") }
        public static var setupSettingUp: String {
            ShinL10n.tr(
                "server.setupSettingUp",
                fallback: "Setting up the device key…")
        }
        public static var setupReady: String {
            ShinL10n.tr(
                "server.setupReady",
                fallback: "Device key login is ready.")
        }
        public static var setupMethod: String { ShinL10n.tr("server.setupMethod", fallback: "Method") }
        public static func setupMethodValue(_ value: String) -> String {
            ShinL10n.trFormat(
                "server.setupMethodValue",
                fallback: "Method, %@",
                value)
        }
        public static func setupDeviceKeyValue(_ value: String) -> String {
            ShinL10n.trFormat(
                "server.setupDeviceKeyValue",
                fallback: "Device key, %@",
                value)
        }
        public static func setupAskFor(_ value: String) -> String {
            ShinL10n.trFormat(
                "server.setupAskFor",
                fallback: "Ask for %@ to use this key",
                value)
        }
        public static var connectionSettings: String {
            ShinL10n.tr(
                "server.connectionSettings",
                fallback: "Connection settings")
        }
        public static var methodPassword: String { ShinL10n.tr("server.methodPassword", fallback: "Password") }
        public static var setupContinue: String {
            ShinL10n.tr(
                "server.setupContinue",
                fallback: "Continue device key setup")
        }
        public static var setupStart: String { ShinL10n.tr("server.setupStart", fallback: "Set up device key") }
        public static var setupNotSetUp: String { ShinL10n.tr("server.setupNotSetUp", fallback: "Not set up") }
        public static var setupNotAvailable: String {
            ShinL10n.tr(
                "server.setupNotAvailable",
                fallback: "Not available")
        }
        public static func setupUnsupported(_ value: String) -> String {
            ShinL10n.trFormat(
                "server.setupUnsupported",
                fallback: "Set up %@ on a supported physical iPhone or iPad first. Password login stays available for this computer.",
                value)
        }
        public static var setupCancelled: String {
            ShinL10n.tr(
                "server.setupCancelled",
                fallback: "Setup cancelled. Retry to continue the same setup.")
        }
        public static var trustTitle: String { ShinL10n.tr("server.trustTitle", fallback: "Trust Host Key") }
        public static var trustTypeChangedTitle: String {
            ShinL10n.tr(
                "server.trustTypeChangedTitle",
                fallback: "Host Key Type Changed")
        }
        public static var trustChangedTitle: String {
            ShinL10n.tr(
                "server.trustChangedTitle",
                fallback: "Host Key Changed")
        }
        public static func trustFirstSeenBody(_ value: String) -> String {
            ShinL10n.trFormat(
                "server.trustFirstSeenBody",
                fallback: "This %@ key is not trusted yet. Check the fingerprint, then trust it to continue.",
                value)
        }
        public static func trustTypeChangedBody(_ value: String) -> String {
            ShinL10n.trFormat(
                "server.trustTypeChangedBody",
                fallback: "This %@ is already trusted with another key type. Only trust this key if you changed the server.",
                value)
        }
        public static var trustChangedBody: String {
            ShinL10n.tr(
                "server.trustChangedBody",
                fallback: "The host key changed since you trusted it. The connection was refused; check that computer before trusting a new key.")
        }
        public static var trustRecordsUnreadable: String {
            ShinL10n.tr(
                "server.trustRecordsUnreadable",
                fallback: "Your trusted host records could not be read, so this host is asked about again.")
        }
        public static var errUnlockCancelledJump: String {
            ShinL10n.tr(
                "server.errUnlockCancelledJump",
                fallback: "Jump host unlock cancelled. Retry when ready.")
        }
        public static var errUnlockCancelled: String {
            ShinL10n.tr(
                "server.errUnlockCancelled",
                fallback: "Unlock cancelled. Retry when ready.")
        }
        public static var errFaceIdUnfinished: String {
            ShinL10n.tr(
                "server.errFaceIdUnfinished",
                fallback: "Face ID did not finish while Shinphony opened. Choose Connect to try again.")
        }
        public static var errJumpPasswordUnreadable: String {
            ShinL10n.tr(
                "server.errJumpPasswordUnreadable",
                fallback: "Unable to read saved jump password. Unlock your device and retry.")
        }
        public static var errPasswordUnreadable: String {
            ShinL10n.tr(
                "server.errPasswordUnreadable",
                fallback: "Unable to read saved password. Unlock your device and retry.")
        }
        public static var errPasswordRefused: String {
            ShinL10n.tr(
                "server.errPasswordRefused",
                fallback: "The server refused the password. Check it and try again.")
        }
        public static var errCredentialNotFinished: String {
            ShinL10n.tr(
                "server.errCredentialNotFinished",
                fallback: "This device could not finish noticing that credential. Unlock your device and retry.")
        }
        public static var errConnectionFailedRetry: String {
            ShinL10n.tr(
                "server.errConnectionFailedRetry",
                fallback: "The connection failed. Retry when ready.")
        }
        public static var protectPassword: String {
            ShinL10n.tr(
                "server.protectPassword",
                fallback: "Protect password")
        }
        public static var usePassword: String { ShinL10n.tr("server.usePassword", fallback: "Use password") }
        public static var verifyAndProtect: String {
            ShinL10n.tr(
                "server.verifyAndProtect",
                fallback: "Verify and protect")
        }
        public static var verifyPassword: String { ShinL10n.tr("server.verifyPassword", fallback: "Verify password") }
        public static var verify: String { ShinL10n.tr("server.verify", fallback: "Verify") }
        public static var serverPassword: String { ShinL10n.tr("server.serverPassword", fallback: "Server password") }
        public static var enterPassword: String { ShinL10n.tr("server.enterPassword", fallback: "Enter password") }
        public static var savePasswordOnDevice: String {
            ShinL10n.tr(
                "server.savePasswordOnDevice",
                fallback: "Save on this device")
        }
        public static var savePasswordFooter: String {
            ShinL10n.tr(
                "server.savePasswordFooter",
                fallback: "When off, you are asked again at the next connect, and a background reconnect waits for you.")
        }
        public static var savedPasswordFooter: String {
            ShinL10n.tr(
                "server.savedPasswordFooter",
                fallback: "A saved password stays in this device’s Keychain. With Face ID on in Settings ▸ Security, it is used only after Face ID.")
        }
        public static var signIn: String { ShinL10n.tr("server.signIn", fallback: "Sign in") }
        public static var hostLabel: String { ShinL10n.tr("server.hostLabel", fallback: "Host") }
        public static var presentedNow: String { ShinL10n.tr("server.presentedNow", fallback: "Presented now") }
        public static var previouslyTrusted: String {
            ShinL10n.tr(
                "server.previouslyTrusted",
                fallback: "Previously trusted")
        }
        public static var fingerprintCopied: String {
            ShinL10n.tr(
                "server.fingerprintCopied",
                fallback: "Fingerprint copied")
        }
        public static var copyFingerprint: String {
            ShinL10n.tr(
                "server.copyFingerprint",
                fallback: "Copy Fingerprint")
        }
        public static var reject: String { ShinL10n.tr("server.reject", fallback: "Reject") }
        public static var trust: String { ShinL10n.tr("server.trust", fallback: "Trust") }
        public static var understood: String { ShinL10n.tr("server.understood", fallback: "Understood") }
        public static var knownHostsTitle: String { ShinL10n.tr("server.knownHostsTitle", fallback: "Known Hosts") }
        public static var noTrustedKeysYet: String {
            ShinL10n.tr(
                "server.noTrustedKeysYet",
                fallback: "No trusted host keys yet")
        }
        public static var trustedKeysHint: String {
            ShinL10n.tr(
                "server.trustedKeysHint",
                fallback: "Keys you trust when you connect to a computer appear here.")
        }
        public static var trustedHostKeys: String {
            ShinL10n.tr(
                "server.trustedHostKeys",
                fallback: "Trusted host keys")
        }
        public static var deleteComputer: String { ShinL10n.tr("server.deleteComputer", fallback: "Delete Computer") }
        public static func deleteComputerQuestion(_ value: String) -> String {
            ShinL10n.trFormat(
                "server.deleteComputerQuestion",
                fallback: "Delete %@?",
                value)
        }
        public static func deleteComputerBodyNotify(_ first: String, _ second: String) -> String {
            ShinL10n.trFormat(
                "server.deleteComputerBodyNotify",
                fallback: "Removes %1$@ from this %2$@, closes its sessions here, and stops its notifications.",
                first, second)
        }
        public static func deleteComputerBody(_ first: String, _ second: String) -> String {
            ShinL10n.trFormat(
                "server.deleteComputerBody",
                fallback: "Removes %1$@ from this %2$@ and closes its sessions here.",
                first, second)
        }
        public static var deleteComputerDeviceKeyAsk: String {
            ShinL10n.tr(
                "server.deleteComputerDeviceKeyAsk",
                fallback: " This computer has a device key: deleting also asks the computer to remove it. If the computer cannot be reached, remove the key there yourself.")
        }
        public static var deleteComputerDeviceKeyRevoke: String {
            ShinL10n.tr(
                "server.deleteComputerDeviceKeyRevoke",
                fallback: " This computer has a device key: revoke it on the computer, or start the revoke flow now. Deleting here alone does not revoke it.")
        }
        public static var revokeDeviceKey: String {
            ShinL10n.tr(
                "server.revokeDeviceKey",
                fallback: "Revoke device key…")
        }
        public static var portRange: String {
            ShinL10n.tr(
                "server.portRange",
                fallback: "Use a port from 1 to 65535")
        }
        public static var chooseOrImportKey: String {
            ShinL10n.tr(
                "server.chooseOrImportKey",
                fallback: "Choose or import a key before saving.")
        }
        public static var signInWithKeysFrom: String {
            ShinL10n.tr(
                "server.signInWithKeysFrom",
                fallback: "Sign in to the target with SSH keys from")
        }
        public static var sectionComputer: String { ShinL10n.tr("server.sectionComputer", fallback: "Computer") }
        public static var sectionAuthentication: String {
            ShinL10n.tr(
                "server.sectionAuthentication",
                fallback: "Authentication")
        }
        public static var sectionJumpHosts: String { ShinL10n.tr("server.sectionJumpHosts", fallback: "Jump hosts") }
        public static var sectionAdvanced: String { ShinL10n.tr("server.sectionAdvanced", fallback: "Advanced") }
        public static var colour: String { ShinL10n.tr("server.colour", fallback: "Colour") }
        public static var addComputerTitle: String {
            ShinL10n.tr(
                "server.addComputerTitle",
                fallback: "Add Computer")
        }
        public static var editComputerTitle: String {
            ShinL10n.tr(
                "server.editComputerTitle",
                fallback: "Edit Computer")
        }
        public static var fieldAddress: String { ShinL10n.tr("server.fieldAddress", fallback: "Address") }
        public static var fieldPort: String { ShinL10n.tr("server.fieldPort", fallback: "Port") }
        public static var fieldUser: String { ShinL10n.tr("server.fieldUser", fallback: "User") }
        public static var fieldIdentityFile: String {
            ShinL10n.tr(
                "server.fieldIdentityFile",
                fallback: "Identity file")
        }
        public static var fieldWorkspacePath: String {
            ShinL10n.tr(
                "server.fieldWorkspacePath",
                fallback: "Workspace path")
        }
        public static var fieldNestedTmux: String {
            ShinL10n.tr(
                "server.fieldNestedTmux",
                fallback: "Nested tmux control command")
        }
        public static var fieldKeyPassphrase: String {
            ShinL10n.tr(
                "server.fieldKeyPassphrase",
                fallback: "Key passphrase")
        }
        public static var savedLeaveEmpty: String {
            ShinL10n.tr(
                "server.savedLeaveEmpty",
                fallback: "Saved. Leave empty to keep.")
        }
        public static var showPassword: String { ShinL10n.tr("server.showPassword", fallback: "Show Password") }
        public static var hidePassword: String { ShinL10n.tr("server.hidePassword", fallback: "Hide Password") }
        public static var authMethod: String { ShinL10n.tr("server.authMethod", fallback: "Authentication method") }
        public static var authTheJumpHost: String { ShinL10n.tr("server.authTheJumpHost", fallback: "The jump host") }
        public static var storedKey: String { ShinL10n.tr("server.storedKey", fallback: "Stored key") }
        public static var addJumpHost: String { ShinL10n.tr("server.addJumpHost", fallback: "Add jump host") }
        public static var removeComputer: String { ShinL10n.tr("server.removeComputer", fallback: "Remove Computer") }
        public static var jumpEditTitle: String { ShinL10n.tr("server.jumpEditTitle", fallback: "Edit Jump Host") }
        public static var jumpTitle: String { ShinL10n.tr("server.jumpTitle", fallback: "Jump Host") }
        public static var jumpName: String { ShinL10n.tr("server.jumpName", fallback: "Jump name") }
        public static var jumpHost: String { ShinL10n.tr("server.jumpHost", fallback: "Jump host") }
        public static var jumpPort: String { ShinL10n.tr("server.jumpPort", fallback: "Jump port") }
        public static var jumpUsername: String { ShinL10n.tr("server.jumpUsername", fallback: "Jump username") }
        public static var remoteIdentityFile: String {
            ShinL10n.tr(
                "server.remoteIdentityFile",
                fallback: "Remote identity file")
        }
        public static var jumpPassword: String { ShinL10n.tr("server.jumpPassword", fallback: "Jump host password") }
        public static func failNameNotFoundBody(_ value: String) -> String {
            ShinL10n.trFormat(
                "server.failNameNotFoundBody",
                fallback: "%@'s name could not be found.",
                value)
        }
        public static func failRefusedBody(_ value: String) -> String {
            ShinL10n.trFormat(
                "server.failRefusedBody",
                fallback: "%@ refused the connection.",
                value)
        }
        public static func failResetBody(_ first: String, _ second: String) -> String {
            ShinL10n.trFormat(
                "server.failResetBody",
                fallback: "%1$@ reset the connection before sign-in.%2$@",
                first, second)
        }
        public static func failClosedBody(_ first: String, _ second: String) -> String {
            ShinL10n.trFormat(
                "server.failClosedBody",
                fallback: "%1$@ closed the connection before sign-in.%2$@",
                first, second)
        }
        public static func failTimeoutBody(_ value: String) -> String {
            ShinL10n.trFormat(
                "server.failTimeoutBody",
                fallback: "%@ did not answer in time.",
                value)
        }
        public static var tmuxPrefix: String { ShinL10n.tr("server.tmuxPrefix", fallback: "tmux prefix") }
        public static var showPassphrase: String { ShinL10n.tr("server.showPassphrase", fallback: "Show Passphrase") }
        public static var hidePassphrase: String { ShinL10n.tr("server.hidePassphrase", fallback: "Hide Passphrase") }
        public static var failAuthTimeoutTitle: String {
            ShinL10n.tr(
                "server.failAuthTimeoutTitle",
                fallback: "Sign-in timed out")
        }
        public static func failAuthTimeoutBody(_ value: String) -> String {
            ShinL10n.trFormat(
                "server.failAuthTimeoutBody",
                fallback: "Sign-in to %@ timed out before it finished.",
                value)
        }
        public static var methodSshKey: String { ShinL10n.tr("server.methodSshKey", fallback: "SSH Key") }
        public static var jumpSshMissingBody: String {
            ShinL10n.tr(
                "server.jumpSshMissingBody",
                fallback: "SSH is not installed on the jump host, so the jump host cannot reach the server.")
        }
        public static var retrying: String { ShinL10n.tr("server.retrying", fallback: "Retrying...") }
        public static var savedShort: String { ShinL10n.tr("server.savedShort", fallback: "Saved.") }
        public static var importedSshKey: String { ShinL10n.tr("server.importedSshKey", fallback: "SSH key") }
    }
}
