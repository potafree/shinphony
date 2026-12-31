import Foundation

extension L10n.Settings {
    public static var categoryGeneral: String { ShinL10n.tr("settings.category.general", fallback: "General") }
    public static var categoryNotifications: String {
        ShinL10n.tr("settings.category.notifications", fallback: "Notifications")
    }
    public static var categorySecurity: String { ShinL10n.tr("settings.category.security", fallback: "Security") }
    public static var categorySupport: String {
        ShinL10n.tr("settings.category.support", fallback: "Help & privacy")
    }
    public static var categories: String { ShinL10n.tr("settings.categories", fallback: "Categories") }
    public static func versionFooter(_ version: String, _ build: String) -> String {
        ShinL10n.trFormat("settings.versionFooter", fallback: "Shinphony %1$@ (%2$@)", version, build)
    }
    public static var appearance: String { ShinL10n.tr("settings.appearance", fallback: "Appearance") }
    public static var homeLayout: String { ShinL10n.tr("settings.homeLayout", fallback: "Home layout") }
    public static var terminal: String { ShinL10n.tr("settings.terminal", fallback: "Terminal") }
    public static var keepalive: String { ShinL10n.tr("settings.keepalive", fallback: "Keepalive") }
    public static var backgroundKeepalive: String {
        ShinL10n.tr("settings.backgroundKeepalive", fallback: "Background Keepalive")
    }
    public static var notifications: String { ShinL10n.tr("settings.notifications", fallback: "Notifications") }
    public static var security: String { ShinL10n.tr("settings.security", fallback: "Security") }
    public static var sshKeys: String { ShinL10n.tr("settings.sshKeys", fallback: "SSH Keys") }
    public static var voiceInput: String { ShinL10n.tr("settings.voiceInput", fallback: "Voice input") }
    public static var help: String { ShinL10n.tr("settings.help", fallback: "Help & privacy") }
    public static var terminalPlaceholder: String {
        ShinL10n.tr("settings.terminal.placeholder", fallback: "Terminal appearance and font settings arrive with the terminal settings page.")
    }
    public static var notificationsPlaceholder: String {
        ShinL10n.tr("settings.notifications.placeholder", fallback: "Notification settings arrive with the notifications settings page.")
    }
    public static var homeLayoutFooter: String {
        ShinL10n.tr("settings.homeLayout.footer", fallback: "Cards show a snapshot of each session you worked in. List shows the same sessions as rows.")
    }
    public static var licenses: String { ShinL10n.tr("settings.licenses", fallback: "Open-source licenses") }
    public static func licenceText(_ name: String) -> String {
        ShinL10n.trFormat("settings.licenceText", fallback: "%@ licence text", name)
    }
    public static func licenceVersion(_ version: String) -> String {
        ShinL10n.trFormat("settings.licenceVersion", fallback: "Version %@", version)
    }
    public static var copiesValue: String { ShinL10n.tr("settings.copiesValue", fallback: "Copies the value.") }
    public static var appearanceSystem: String { ShinL10n.tr("settings.appearance.system", fallback: "System") }
    public static var appearanceDark: String { ShinL10n.tr("settings.appearance.dark", fallback: "Dark") }
    public static var appearanceLight: String { ShinL10n.tr("settings.appearance.light", fallback: "Light") }
    public static var privacyPolicy: String {
        ShinL10n.tr("settings.help.privacyPolicy", fallback: "Privacy policy")
    }
    public static var termsOfUse: String { ShinL10n.tr("settings.help.terms", fallback: "Terms of use") }
    public static var support: String { ShinL10n.tr("settings.help.support", fallback: "Support") }
    public static var sourceCode: String { ShinL10n.tr("settings.help.sourceCode", fallback: "Source Code") }
    public static var privacyNote: String {
        ShinL10n.tr("settings.help.privacyNote", fallback: "Connect directly to the servers you choose. No Shinphony account is required. Copy cleanup runs on your device and does not send text to an AI service.")
    }
    public static func version(_ version: String) -> String {
        ShinL10n.trFormat("settings.help.version", fallback: "Version %@", version)
    }
    public static func versionBuild(_ version: String, _ build: String) -> String {
        ShinL10n.trFormat("settings.help.versionBuild", fallback: "Version %1$@ (%2$@)", version, build)
    }
    public static var byPotafree: String { ShinL10n.tr("settings.help.byPotafree", fallback: "By Potafree, LLC") }
    public static var opensInBrowser: String {
        ShinL10n.tr("settings.help.opensInBrowser", fallback: "Opens in your browser.")
    }
    public static var browserFailed: String {
        ShinL10n.tr("settings.help.browserFailed", fallback: "Could not open the browser")
    }
    public static func tapToCopyAddress(_ url: String) -> String {
        ShinL10n.trFormat("settings.help.copyAddressHint", fallback: "%@\nTap to copy this address.", url)
    }
    public static var supportDiagnostics: String {
        ShinL10n.tr("settings.help.diagnostics", fallback: "Support diagnostics")
    }
    public static var keepaliveScope: String { ShinL10n.tr("settings.keepalive.scope", fallback: "Scope") }
    public static var keepaliveOutput: String { ShinL10n.tr("settings.keepalive.output", fallback: "Output") }
    public static var keepaliveOptions: String { ShinL10n.tr("settings.keepalive.options", fallback: "Options") }
    public static var keepaliveFooter: String {
        ShinL10n.tr("settings.keepalive.footer", fallback: "iOS gives Shinphony about 30 seconds after the app leaves the screen. Shinphony asks for a short extension and warns you before it ends.")
    }
    public static var expiryWarning: String {
        ShinL10n.tr("settings.keepalive.expiryWarning", fallback: "Expiry warning")
    }
    public static var expiryWarningDetail: String {
        ShinL10n.tr("settings.keepalive.expiryWarning.detail", fallback: "Send a local notification before the background window ends.")
    }
    public static var reconnectOnReturn: String {
        ShinL10n.tr("settings.keepalive.reconnect", fallback: "Reconnect on return")
    }
    public static var reconnectOnReturnDetail: String {
        ShinL10n.tr("settings.keepalive.reconnect.detail", fallback: "Reconnect the kept sessions when Shinphony comes back.")
    }
    public static var frameRate: String { ShinL10n.tr("settings.terminal.frameRate", fallback: "Frame rate") }
    public static var frameRateFooter: String {
        ShinL10n.tr("settings.terminal.frameRate.footer", fallback: "Auto follows the display. A fixed rate can cut battery use at the cost of smoother scrolling.")
    }
    public static var frameRateAuto: String { ShinL10n.tr("settings.terminal.frameRate.auto", fallback: "Auto") }
    public static var frameRateAutoDetail: String {
        ShinL10n.tr("settings.terminal.frameRate.auto.detail", fallback: "Follow the display's refresh rate.")
    }
    public static var frameRate60Detail: String {
        ShinL10n.tr("settings.terminal.frameRate.60.detail", fallback: "Draw at 60 frames per second; less battery use.")
    }
    public static var frameRate120Detail: String {
        ShinL10n.tr("settings.terminal.frameRate.120.detail", fallback: "Draw at 120 frames per second on ProMotion displays.")
    }
    public static var frameRate30Detail: String {
        ShinL10n.tr("settings.terminal.frameRate.30.detail", fallback: "Draw at 30 frames per second; lowest battery use.")
    }
    public static var colors: String { ShinL10n.tr("settings.terminal.colors", fallback: "Colors") }
    public static var colorsFooter: String {
        ShinL10n.tr("settings.terminal.colors.footer", fallback: "Automatic follows the app's Dark or Light appearance.")
    }
    public static var smaller: String { ShinL10n.tr("settings.terminal.smaller", fallback: "Smaller") }
    public static var larger: String { ShinL10n.tr("settings.terminal.larger", fallback: "Larger") }
    public static func previewSpoken(_ font: String, _ size: String, _ palette: String, _ cursor: String) -> String {
        ShinL10n.trFormat("settings.terminal.previewSpoken", fallback: "Preview, %1$@ %2$@, %3$@ colors, %4$@ cursor", font, size, palette, cursor)
    }
    public static var text: String { ShinL10n.tr("settings.terminal.text", fallback: "Text") }
    public static var cursor: String { ShinL10n.tr("settings.terminal.cursor", fallback: "Cursor") }
    public static var performance: String { ShinL10n.tr("settings.terminal.performance", fallback: "Performance") }
    public static var keyBar: String { ShinL10n.tr("settings.terminal.keyBar", fallback: "Key Bar") }
    public static var font: String { ShinL10n.tr("settings.terminal.font", fallback: "Font") }
    public static func cursorStyle(_ style: String) -> String {
        ShinL10n.trFormat("settings.terminal.cursorStyle", fallback: "%@ cursor", style)
    }
    public static var blink: String { ShinL10n.tr("settings.terminal.blink", fallback: "Blink") }
    public static var size: String { ShinL10n.tr("settings.terminal.size", fallback: "Size") }
    public static var statusNotSetUp: String {
        ShinL10n.tr("settings.notif.status.notSetUp", fallback: "Not set up")
    }
    public static var statusQueued: String {
        ShinL10n.tr("settings.notif.status.queued", fallback: "Setting up in background")
    }
    public static var statusSettingUp: String {
        ShinL10n.tr("settings.notif.status.running", fallback: "Setting up")
    }
    public static var statusReady: String { ShinL10n.tr("settings.notif.status.ready", fallback: "Ready") }
    public static var statusNeedsAttention: String {
        ShinL10n.tr("settings.notif.status.failed", fallback: "Needs attention")
    }
    public static var notifNotAllowed: String {
        ShinL10n.tr("settings.notif.notAllowed", fallback: "Notifications are not allowed. Turn them on in iOS Settings.")
    }
    public static var notifUnencrypted: String {
        ShinL10n.tr("settings.notif.unencrypted", fallback: "Shows recent output on the Lock Screen. That output is sent unencrypted.")
    }
    public static var notifUpdateHook: String {
        ShinL10n.tr("settings.notif.updateHook", fallback: "Update Hook to encrypt notifications.")
    }
    public static var errRefresh: String {
        ShinL10n.tr("settings.notif.err.refresh", fallback: "Unable to refresh host progress. The server may still be working. Use Check status after reconnecting.")
    }
    public static var errNoAgent: String {
        ShinL10n.tr("settings.notif.err.noAgent", fallback: "No supported agent found. Install or run Codex, Claude Code, or DSH with its hooks bridge on this host, then retry.")
    }
    public static var errExisting: String {
        ShinL10n.tr("settings.notif.err.existing", fallback: "An existing notification integration was found and preserved. Keep using it until you choose to migrate it.")
    }
    public static var errCodexChanged: String {
        ShinL10n.tr("settings.notif.err.codexChanged", fallback: "Codex settings on this host changed after notifications were set up, so setup stopped to keep your changes. Nothing was modified.")
    }
    public static func errInterrupted(_ device: String) -> String {
        ShinL10n.trFormat("settings.notif.err.interrupted", fallback: "An earlier setup was interrupted. Wait 30 seconds, select “Reset this %1$@’s host pairing first” below, then set up again. Other devices are kept.", device)
    }
    public static var errUnauthorized: String {
        ShinL10n.tr("settings.notif.err.unauthorized", fallback: "Notification relay rejected the credentials (HTTP 401/403). Re-register notifications on this device and try again.")
    }
    public static var errPermissions: String {
        ShinL10n.tr("settings.notif.err.permissions", fallback: "The installed Hook cannot use its folders because their permissions changed. Set up Hook on this computer to install the current Hook, which repairs them. Your agent settings were preserved.")
    }
    public static func errDownload(_ device: String) -> String {
        ShinL10n.trFormat("settings.notif.err.download", fallback: "This computer could not download signed Hook. Your %@ did not download or upload the package. Use command installation or copy a verified offline package to the computer.", device)
    }
    public static var errUnsupportedHost: String {
        ShinL10n.tr("settings.notif.err.unsupported", fallback: "This host environment is not supported. Use native macOS, Linux or Windows with SSH and SFTP.")
    }
    public static func errCode(_ code: String) -> String {
        ShinL10n.trFormat("settings.notif.err.code", fallback: "Host setup did not finish (%@). Your existing agent settings were preserved. You can retry after checking the host connection.", code)
    }
    public static var preparingSetup: String {
        ShinL10n.tr("settings.notif.preparing", fallback: "Preparing setup")
    }
    public static func preparingHost(_ host: String) -> String {
        ShinL10n.trFormat("settings.notif.preparingHost", fallback: "Preparing %@. You can use other screens. Keep Shinphony open until the server accepts setup.", host)
    }
    public static func progressMessage(_ progress: String) -> String {
        ShinL10n.trFormat("settings.notif.progress", fallback: "%@\nYou can use other screens in Shinphony.", progress)
    }
    public static var completeCheck: String {
        ShinL10n.tr("settings.notif.completeCheck", fallback: "Setup complete. Start a new agent session and check your notification.")
    }
    public static func couldNotFinish(_ code: String, _ stage: String) -> String {
        ShinL10n.trFormat("settings.notif.couldNotFinish", fallback: "Setup could not finish (%1$@).\nStage: %2$@\nOpen Task notifications to check the host and retry. Do not reset pairing for a connection error.", code, stage)
    }
    public static func setUpHostTitle(_ host: String) -> String {
        ShinL10n.trFormat("settings.notif.setUpHost", fallback: "Set up %@?", host)
    }
    public static func setUpHostMessage(_ device: String) -> String {
        ShinL10n.trFormat("settings.notif.setUpHost.message", fallback: "Pair this %@ and configure task notifications for supported agents on this host.\n\nNotifications include up to 6 terminal lines, sent through Shinphony and Apple and visible on your lock screen. Start a new agent session after setup if needed.", device)
    }
    public static var deviceRegistered: String {
        ShinL10n.tr("settings.notif.registered", fallback: "Device registered. Pair a host below; this does not yet confirm notification delivery.")
    }
    public static var pairingCodeReady: String {
        ShinL10n.tr("settings.notif.codeReady", fallback: "Pairing code ready. Enter it in the task host’s hidden pairing prompt, not in agent chat.")
    }
    public static var hostRevoked: String {
        ShinL10n.tr("settings.notif.revoked", fallback: "Host revoked. Its saved credential no longer works.")
    }
    public static var registrationRemoved: String {
        ShinL10n.tr("settings.notif.removed", fallback: "Device registration and paired hosts removed.")
    }
    public static var completeUnverified: String {
        ShinL10n.tr("settings.notif.completeUnverified", fallback: "Setup complete. Start a new agent session if needed. Notification delivery is not yet verified.")
    }
    public static var settingUpEllipsis: String {
        ShinL10n.tr("settings.notif.settingUpEllipsis", fallback: "Setting up…")
    }
    public static var errNotifPermission: String {
        ShinL10n.tr("settings.notif.err.permission", fallback: "iOS did not let Shinphony ask for notifications. Allow them in Settings › Notifications › Shinphony, then try again.")
    }
    public static var errNoPush: String {
        ShinL10n.tr("settings.notif.err.noPush", fallback: "Apple has not returned a push registration yet. Wait a moment on a working network, then try again.")
    }
    public static var errInvitation: String {
        ShinL10n.tr("settings.notif.err.invitation", fallback: "The invitation or authorization is invalid. Request a new invitation; do not retry repeatedly.")
    }
    public static var errAuthorization: String {
        ShinL10n.tr("settings.notif.err.authorization", fallback: "Authorization is no longer valid. Remove this registration and set it up again.")
    }
    public static var errRelayRejected: String {
        ShinL10n.tr("settings.notif.err.relayRejected", fallback: "Notification relay rejected this registration. Re-register this device or try again later.")
    }
    public static var errTooMany: String {
        ShinL10n.tr("settings.notif.err.rate", fallback: "Too many requests. Wait before trying again.")
    }
    public static func errStoppedCode(_ code: String) -> String {
        ShinL10n.trFormat("settings.notif.err.stoppedCode", fallback: "Notification setup stopped (%@). Your saved settings are kept.", code)
    }
    public static var errStopped: String {
        ShinL10n.tr("settings.notif.err.stopped", fallback: "Notification setup stopped. Your saved settings are kept.")
    }
    public static var setUp: String { ShinL10n.tr("settings.notif.setUp", fallback: "Set up") }
    public static var turnOffTitle: String {
        ShinL10n.tr("settings.notif.turnOff.title", fallback: "Turn off notifications for this computer?")
    }
    public static func turnOffMessage(_ device: String) -> String {
        ShinL10n.trFormat("settings.notif.turnOff.message", fallback: "This computer will no longer send task notifications to this %@. You can set notifications up again later.", device)
    }
    public static var turnOff: String { ShinL10n.tr("settings.notif.turnOff", fallback: "Turn off") }
    public static var retrySetup: String { ShinL10n.tr("settings.notif.retrySetup", fallback: "Retry setup") }
    public static var setUpNotifications: String {
        ShinL10n.tr("settings.notif.setUpNotifications", fallback: "Set up notifications")
    }
    public static var status: String { ShinL10n.tr("settings.notif.status", fallback: "Status") }
    public static func statusValue(_ headline: String) -> String {
        ShinL10n.trFormat("settings.notif.statusValue", fallback: "Status, %@", headline)
    }
    public static var viewProgress: String { ShinL10n.tr("settings.notif.viewProgress", fallback: "View progress") }
    public static var checkStatus: String { ShinL10n.tr("settings.notif.checkStatus", fallback: "Check status") }
    public static var otherPairings: String {
        ShinL10n.tr("settings.notif.otherPairings", fallback: "Other pairings on this computer")
    }
    public static func otherPairingsCount(_ count: Int) -> String {
        ShinL10n.trFormat("settings.notif.otherPairingsCount", fallback: "Other pairings on this computer, %lld", count)
    }
    public static var generateCode: String {
        ShinL10n.tr("settings.notif.generateCode", fallback: "Generate pairing code")
    }
    public static var copyCode: String { ShinL10n.tr("settings.notif.copyCode", fallback: "Copy pairing code") }
    public static var turnOffForComputer: String {
        ShinL10n.tr("settings.notif.turnOffForComputer", fallback: "Turn off notifications for this computer")
    }
    public static var notificationPreview: String {
        ShinL10n.tr("settings.notif.preview", fallback: "Notification preview")
    }
    public static func previewFooter(_ device: String) -> String {
        ShinL10n.trFormat("settings.notif.preview.footer", fallback: "Full shows the task lines, Title hides them, None hides the preview until Shinphony is open. Applies to task notifications on this %@.", device)
    }
    public static var previewFull: String { ShinL10n.tr("settings.notif.preview.full", fallback: "Full") }
    public static var previewTitle: String { ShinL10n.tr("settings.notif.preview.title", fallback: "Title") }
    public static var previewFullDetail: String {
        ShinL10n.tr("settings.notif.preview.full.detail", fallback: "Show the task's terminal lines in the notification.")
    }
    public static var previewTitleDetail: String {
        ShinL10n.tr("settings.notif.preview.title.detail", fallback: "Show only the task title; hide the terminal lines.")
    }
    public static var previewNoneDetail: String {
        ShinL10n.tr("settings.notif.preview.none.detail", fallback: "Show no preview; reveal the task when the app opens.")
    }
    public static var sectionComputers: String {
        ShinL10n.tr("settings.notif.section.computers", fallback: "Computers")
    }
    public static var sectionTroubleshooting: String {
        ShinL10n.tr("settings.notif.section.troubleshooting", fallback: "Troubleshooting")
    }
    public static var sectionDeviceSettings: String {
        ShinL10n.tr("settings.notif.section.device", fallback: "Device settings")
    }
    public static var disableTitle: String {
        ShinL10n.tr("settings.notif.disable.title", fallback: "Disable task notifications?")
    }
    public static var disableMessage: String {
        ShinL10n.tr("settings.notif.disable.message", fallback: "Revoke all paired hosts for this device. SSH servers and terminal sessions are kept.")
    }
    public static var disable: String { ShinL10n.tr("settings.notif.disable", fallback: "Disable") }
    public static var alertsSummary: String {
        ShinL10n.tr("settings.notif.alertsSummary", fallback: "Alerts when a task finishes or needs you.")
    }
    public static var backgroundSetupNotice: String {
        ShinL10n.tr("settings.notif.backgroundNotice", fallback: "Setting up in the background. You can close this page anytime without interrupting setup.")
    }
    public static var developerInvitation: String {
        ShinL10n.tr("settings.notif.developerInvitation", fallback: "Developer invitation")
    }
    public static var enableNotifications: String {
        ShinL10n.tr("settings.notif.enable", fallback: "Enable notifications")
    }
    public static var addComputerFirst: String {
        ShinL10n.tr("settings.notif.addComputerFirst", fallback: "Add a computer first, then set up notifications here.")
    }
    public static func previewValue(_ level: String) -> String {
        ShinL10n.trFormat("settings.notif.previewValue", fallback: "Notification preview, %@", level)
    }
    public static var liveActivityLines: String {
        ShinL10n.tr("settings.notif.liveLines", fallback: "Terminal lines in Live Activity")
    }
    public static func reregister(_ device: String) -> String {
        ShinL10n.trFormat("settings.notif.reregister", fallback: "Re-register this %@", device)
    }
    public static var disableRemoveAll: String {
        ShinL10n.tr("settings.notif.disableRemoveAll", fallback: "Disable and remove all pairings")
    }
}
