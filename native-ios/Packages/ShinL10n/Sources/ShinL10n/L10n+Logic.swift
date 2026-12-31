import Foundation

extension L10n {
    /// Texts logic packages put on screens: Sessions, ShinFiles, ShinNotify (#952).
    public enum Logic {
        public static var statusDisconnected: String { ShinL10n.tr("logic.status.disconnected", fallback: "Disconnected") }
        public static var statusConnecting: String { ShinL10n.tr("logic.status.connecting", fallback: "Connecting") }
        public static var statusReconnecting: String { ShinL10n.tr("logic.status.reconnecting", fallback: "Reconnecting") }
        public static var statusConnected: String { ShinL10n.tr("logic.status.connected", fallback: "Connected") }
        public static var statusFailed: String { ShinL10n.tr("logic.status.failed", fallback: "Failed") }
        public static func reconnectingAttempt(_ attempt: Int) -> String {
            ShinL10n.trFormat("logic.status.reconnectingAttempt", fallback: "Reconnecting %lld", attempt)
        }
        public static func connectingTo(_ address: String) -> String {
            ShinL10n.trFormat("logic.connectingTo", fallback: "Connecting to %@...", address)
        }
        public static var herdrCoreError: String { ShinL10n.tr("logic.herdr.error", fallback: "herdr-core reported an error.") }
        public static func herdrCoreMessage(_ text: String) -> String {
            ShinL10n.trFormat("logic.herdr.message", fallback: "herdr-core: %@", text)
        }
        public static var herdrUnsupported: String { ShinL10n.tr("logic.herdr.unsupported", fallback: "This host's herdr-core does not support that.") }
        public static var helperViewerClosed: String { ShinL10n.tr("logic.herdr.viewerClosed", fallback: "The helper viewer was closed.") }
        public static var herdrConnectionLost: String { ShinL10n.tr("logic.herdr.lost", fallback: "Lost the connection to herdr-core. Try again.") }
        public static var herdrUnreadableReply: String { ShinL10n.tr("logic.herdr.unreadable", fallback: "herdr-core sent an unreadable reply. Try again.") }
        public static var helperAddressInvalid: String { ShinL10n.tr("logic.herdr.addressInvalid", fallback: "That helper address is not valid.") }
        public static var hostUnreachableTryAgain: String { ShinL10n.tr("logic.hostUnreachable", fallback: "Could not reach the host. Try again.") }
        public static func herdrReported(_ reason: String) -> String {
            ShinL10n.trFormat("logic.herdr.reported", fallback: "herdr-core reported %@. If it persists, run `hc server restart` on the host; running programs keep going.", reason)
        }
        public static var herdrInternalError: String { ShinL10n.tr("logic.herdr.internalError", fallback: "an internal error") }
        public static var detectionTimedOut: String { ShinL10n.tr("logic.detect.timedOut", fallback: "Detection timed out. Refresh to try again.") }
        public static var detectionFailed: String { ShinL10n.tr("logic.detect.failed", fallback: "This provider could not be detected. It may be missing, stopped, or incompatible.") }
        public static var moshMissingServer: String { ShinL10n.tr("logic.mosh.missingServer", fallback: "mosh-server was not found on the remote host. Install mosh on the server and try again.") }
        public static var moshInvalidConnectLine: String { ShinL10n.tr("logic.mosh.invalidConnectLine", fallback: "mosh-server did not return a valid MOSH CONNECT line.") }
        public static var moshInvalidPort: String { ShinL10n.tr("logic.mosh.invalidPort", fallback: "mosh-server returned an invalid UDP port.") }
        public static var moshInvalidKey: String { ShinL10n.tr("logic.mosh.invalidKey", fallback: "mosh-server returned an invalid session key.") }
        public static var moshPermissionDenied: String { ShinL10n.tr("logic.mosh.permissionDenied", fallback: "Permission denied while starting mosh-server over SSH.") }
        public static var moshProcessExited: String { ShinL10n.tr("logic.mosh.processExited", fallback: "mosh-server exited before completing bootstrap.") }
        public static var moshTimedOut: String { ShinL10n.tr("logic.mosh.timedOut", fallback: "Timed out waiting for mosh-server to start over SSH.") }
        public static func moshBootstrapFailed(_ kind: String, _ detail: String) -> String {
            ShinL10n.trFormat("logic.mosh.bootstrapFailed", fallback: "Mosh bootstrap failed (%1$@)%2$@", kind, detail)
        }
        public static var moshNotEnabled: String { ShinL10n.tr("logic.mosh.notEnabled", fallback: "Mosh is not enabled for this profile") }
        public static var rexAttemptEnded: String { ShinL10n.tr("logic.rex.attemptEnded", fallback: "Connection attempt ended. Retry from the current tab.") }
        public static var rexSessionGone: String { ShinL10n.tr("logic.rex.sessionGone", fallback: "That task’s session isn’t open any more.") }
        public static var rexConnectionEnded: String { ShinL10n.tr("logic.rex.connectionEnded", fallback: "The connection ended. Retry when ready.") }
        public static var rexAmbiguous: String { ShinL10n.tr("logic.rex.ambiguous", fallback: "More than one target matches this operation. Select it in Remote sessions.") }
        public static var rexMayHaveCompleted: String { ShinL10n.tr("logic.rex.mayHaveCompleted", fallback: "The request may have completed. Refresh Remote sessions to verify it.") }
        public static var rexCreateTimedOut: String { ShinL10n.tr("logic.rex.createTimedOut", fallback: "The create request timed out. Retry verifies the same operation before sending any new request.") }
        public static var rexCheckDirectoryTimedOut: String { ShinL10n.tr("logic.rex.checkDirTimedOut", fallback: "Checking the directory timed out. No create request was sent.") }
        public static var rexReplyLost: String { ShinL10n.tr("logic.rex.replyLost", fallback: "The server reply was lost or invalid. Retry verifies this same operation before creating anything.") }
        public static var rexCannotCheckServer: String { ShinL10n.tr("logic.rex.cannotCheck", fallback: "Unable to check the server. No create request was sent. Refresh Remote sessions and try again.") }
        public static var rexNotInstalled: String { ShinL10n.tr("logic.rex.notInstalled", fallback: "Rex is not installed.") }
        public static var rexPermissionDenied: String { ShinL10n.tr("logic.rex.permissionDenied", fallback: "Permission to the Rex server was denied.") }
        public static var rexServerStopped: String { ShinL10n.tr("logic.rex.serverStopped", fallback: "The Rex server is stopped or inaccessible. Start it on the server, then refresh.") }
        public static var rexTimeout: String { ShinL10n.tr("logic.rex.timeout", fallback: "Rex did not answer in time. Retry when ready.") }
        public static var rexServerGone: String { ShinL10n.tr("logic.rex.serverGone", fallback: "The connection to the Rex server ended.") }
        public static func rexUpdateRequired(_ version: String) -> String {
            ShinL10n.trFormat("logic.rex.updateRequired", fallback: "Update Rex to %@ or later on the server.", version)
        }
        public static var rexInvalidStatus: String { ShinL10n.tr("logic.rex.invalidStatus", fallback: "Rex reported a server status Shinphony cannot read. Update Rex, then refresh.") }
        public static var rexSessionLimit: String { ShinL10n.tr("logic.rex.sessionLimit", fallback: "Rex has more sessions than Shinphony can list. Close some, then refresh.") }
        public static var rexBlockLimit: String { ShinL10n.tr("logic.rex.blockLimit", fallback: "This Rex session has too many panes to show. Close some, then refresh.") }
        public static func rexViewUnavailable(_ cause: String) -> String {
            ShinL10n.trFormat("logic.rex.viewUnavailable", fallback: "Rex could not show this session right now%@. Refresh to try again.", cause)
        }
        public static var rexTargetGone: String { ShinL10n.tr("logic.rex.targetGone", fallback: "This Rex terminal is gone. Pick another one from the session list.") }
        public static var rexTargetChanged: String { ShinL10n.tr("logic.rex.targetChanged", fallback: "The Rex session changed while loading. Refresh to try again.") }
        public static var rexLocalSocket: String { ShinL10n.tr("logic.rex.localSocket", fallback: "Rex must listen on a local Unix socket.") }
        public static var rexLocalPipe: String { ShinL10n.tr("logic.rex.localPipe", fallback: "Rex must listen on a local named pipe.") }
        public static func rexReportedCode(_ code: String) -> String {
            ShinL10n.trFormat("logic.rex.reportedCode", fallback: "Rex reported \"%@\". Refresh to try again.", code)
        }
        public static var tmuxUnexpected: String { ShinL10n.tr("logic.tmux.unexpected", fallback: "tmux reported an unexpected result.") }
        public static var tmuxNoServer: String { ShinL10n.tr("logic.tmux.noServer", fallback: "No tmux server is running on the host. Start tmux there first.") }
        public static var tmuxSessionMissing: String { ShinL10n.tr("logic.tmux.sessionMissing", fallback: "That tmux session is not there any more.") }
        public static var tmuxNotInstalled: String { ShinL10n.tr("logic.tmux.notInstalled", fallback: "tmux is not installed on the host (or not on its PATH).") }
        public static var tmuxNested: String { ShinL10n.tr("logic.tmux.nested", fallback: "tmux refuses to nest inside itself. Detach the outer tmux first.") }
        public static var tmuxDenied: String { ShinL10n.tr("logic.tmux.denied", fallback: "tmux was denied permission on the host.") }
        public static func relayUnavailable(_ code: String) -> String {
            ShinL10n.trFormat("logic.relay.unavailable", fallback: "Notification service unavailable (%@)", code)
        }
        public static var nameEmpty: String { ShinL10n.tr("logic.files.nameEmpty", fallback: "Enter a name") }
        public static var nameDots: String { ShinL10n.tr("logic.files.nameDots", fallback: "A name cannot be “.” or “..”") }
        public static var nameSeparator: String { ShinL10n.tr("logic.files.nameSeparator", fallback: "A name cannot contain / or \\") }
        public static var nameControl: String { ShinL10n.tr("logic.files.nameControl", fallback: "A name cannot contain control characters") }
        public static func nameTooLong(_ bytes: Int) -> String {
            ShinL10n.trFormat("logic.files.nameTooLong", fallback: "A name cannot be longer than %lld bytes", bytes)
        }
        public static var itemExists: String { ShinL10n.tr("logic.files.itemExists", fallback: "An item with that name already exists") }
        public static var createPermissionDenied: String { ShinL10n.tr("logic.files.permissionDenied", fallback: "You do not have permission to create this item") }
        public static var folderCannotCreate: String { ShinL10n.tr("logic.files.cannotCreate", fallback: "This folder cannot create items yet") }
        public static var uploading: String { ShinL10n.tr("logic.upload.uploading", fallback: "Uploading") }
        public static func uploadingBytes(_ bytes: String) -> String {
            ShinL10n.trFormat("logic.upload.uploadingBytes", fallback: "Uploading %@", bytes)
        }
        public static func uploadingIndex(_ index: Int, _ count: Int) -> String {
            ShinL10n.trFormat("logic.upload.uploadingIndex", fallback: "Uploading %1$lld of %2$lld", index, count)
        }
        public static func bytesOf(_ sent: String, _ total: String, _ unit: String) -> String {
            ShinL10n.trFormat("logic.upload.bytesOf", fallback: "%1$@ of %2$@ %3$@", sent, total, unit)
        }
        public static func andMore(_ names: String, _ count: Int) -> String {
            ShinL10n.trFormat("logic.upload.andMore", fallback: "%1$@ and %2$lld more", names, count)
        }
        public static func couldNotRemove(_ host: String, _ names: String) -> String {
            ShinL10n.trFormat("logic.upload.couldNotRemove", fallback: "Could not remove from %1$@: %2$@", host, names)
        }
        public static var theComputer: String { ShinL10n.tr("logic.upload.theComputer", fallback: "the computer") }
        public static func uploadFailedBare(_ error: String) -> String {
            ShinL10n.trFormat("logic.upload.failedBare", fallback: "could not be uploaded: %@", error)
        }
        public static func uploadFailedNamed(_ name: String, _ error: String) -> String {
            ShinL10n.trFormat("logic.upload.failedNamed", fallback: "%1$@ could not be uploaded: %2$@", name, error)
        }
        public static var attachment: String { ShinL10n.tr("logic.upload.attachment", fallback: "Attachment") }
        public static func attachmentNumber(_ number: Int) -> String {
            ShinL10n.trFormat("logic.upload.attachmentNumber", fallback: "Attachment %lld", number)
        }
        public static var preparing: String { ShinL10n.tr("logic.upload.preparing", fallback: "Preparing") }
        public static func preparingFiles(_ count: Int) -> String {
            ShinL10n.trFormat("logic.upload.preparingFiles", fallback: "Preparing %lld files", count)
        }
        public static func sizeEstimate(_ original: String, _ estimate: String) -> String {
            ShinL10n.trFormat("logic.upload.sizeEstimate", fallback: "%1$@ → about %2$@", original, estimate)
        }
        public static var smallerFallback: String { ShinL10n.tr("logic.upload.smallerFallback", fallback: "Smaller was not available; uploading the original.") }
        public static var videoNotPrepared: String { ShinL10n.tr("logic.upload.videoNotPrepared", fallback: "The smaller video could not be prepared.") }
        public static var videoNotExported: String { ShinL10n.tr("logic.upload.videoNotExported", fallback: "The smaller video could not be exported.") }
    }
}
