import Foundation

extension L10n {
    /// Remote screen: viewer, controls, quality and the Hook App status sheet (#906 PR 2).
    public enum Screen {
        public static var title: String { ShinL10n.tr("screen.title", fallback: "Remote screen") }
        public static var closedSubtitle: String {
            ShinL10n.tr("screen.closed.subtitle", fallback: "Shows this computer’s screen through the Hook App on it.")
        }
        public static func connectingTo(_ name: String) -> String {
            ShinL10n.trFormat("screen.connectingTo", fallback: "Connecting to %@…", name)
        }
        public static func reconnectingAttempt(_ name: String, _ attempt: Int) -> String {
            ShinL10n.trFormat("screen.reconnectingAttempt", fallback: "Reconnecting to %1$@ (%2$lld)…", name, attempt)
        }
        public static func reconnectingTo(_ name: String) -> String {
            ShinL10n.trFormat("screen.reconnecting", fallback: "Reconnecting to %@…", name)
        }
        public static var timedOut: String { ShinL10n.tr("screen.timedOut", fallback: "Connection timed out") }
        public static func disconnectedFrom(_ name: String) -> String {
            ShinL10n.trFormat("screen.disconnectedFrom", fallback: "Disconnected from %@", name)
        }
        public static func disconnectedFromPeriod(_ name: String) -> String {
            ShinL10n.trFormat("screen.disconnectedFromPeriod", fallback: "Disconnected from %@.", name)
        }
        public static var locked: String { ShinL10n.tr("screen.locked", fallback: "Locked") }
        public static var unlockToContinue: String {
            ShinL10n.tr("screen.unlockToContinue", fallback: "Unlock the computer to continue.")
        }
        public static var secureScreen: String { ShinL10n.tr("screen.secure", fallback: "Secure screen") }
        public static var systemPrompt: String {
            ShinL10n.tr("screen.systemPrompt", fallback: "A system prompt is active on the computer.")
        }
        public static func hudPaused(_ name: String) -> String {
            ShinL10n.trFormat("screen.hud.paused", fallback: "%@ · Paused", name)
        }
        public static func hudRegion(_ name: String, _ quality: String) -> String {
            ShinL10n.trFormat("screen.hud.region", fallback: "%1$@ · Region HD · %2$@", name, quality)
        }
        public static func checkingHookApp(_ host: String) -> String {
            ShinL10n.trFormat("screen.status.checking", fallback: "Checking the Hook App on %@…", host)
        }
        public static func sshUnreachable(_ host: String) -> String {
            ShinL10n.trFormat("screen.status.sshUnreachable", fallback: "Could not reach %@ over SSH.", host)
        }
        public static func updatingHookApp(_ host: String) -> String {
            ShinL10n.trFormat("screen.status.updating", fallback: "Updating the Hook App on %@… This takes up to a minute.", host)
        }
        public static func installingHookApp(_ host: String) -> String {
            ShinL10n.trFormat("screen.status.installing", fallback: "Installing the Hook App on %@… This takes up to a minute.", host)
        }
        public static var installHookApp: String { ShinL10n.tr("screen.status.install", fallback: "Install Hook App") }
        public static var updateHookApp: String { ShinL10n.tr("screen.status.update", fallback: "Update Hook App") }
        public static var updateHookFirst: String {
            ShinL10n.tr("screen.status.updateHookFirst", fallback: "Update Hook first")
        }
        public static var checking: String { ShinL10n.tr("screen.status.checkingShort", fallback: "Checking…") }
        public static func hookAppValue(_ value: String) -> String {
            ShinL10n.trFormat("screen.status.hookAppValue", fallback: "Hook App, %@", value)
        }
        public static var permissions: String { ShinL10n.tr("screen.status.permissions", fallback: "Permissions") }
        public static func permissionsValue(_ summary: String) -> String {
            ShinL10n.trFormat("screen.status.permissionsValue", fallback: "Permissions, %@", summary)
        }
        public static var checkAgain: String { ShinL10n.tr("screen.status.checkAgain", fallback: "Check again") }
        public static var footerMac: String {
            ShinL10n.tr("screen.status.footer.mac", fallback: "Screen Recording and Accessibility are allowed on the Mac itself, in the Hook App › Remote screen.")
        }
        public static var footerLinux: String {
            ShinL10n.tr("screen.status.footer.linux", fallback: "On Linux, desktop access is approved once on that computer, in the Desktop Portal prompt the Hook App › Remote screen opens. KDE Plasma and GNOME Wayland sessions are supported.")
        }
        public static var footerWindows: String {
            ShinL10n.tr("screen.status.footer.windows", fallback: "On Windows, the Hook App runs in the signed-in desktop session, from the tray.")
        }
        public static var modifierLocked: String { ShinL10n.tr("screen.mod.locked", fallback: "Locked") }
        public static var modifierOneShot: String { ShinL10n.tr("screen.mod.oneShot", fallback: "One-shot") }
        public static var expandControls: String {
            ShinL10n.tr("screen.controls.expand", fallback: "Expand screen controls")
        }
        public static var controls: String { ShinL10n.tr("screen.controls.title", fallback: "Controls") }
        public static var inputMode: String { ShinL10n.tr("screen.controls.inputMode", fallback: "Input mode") }
        public static var videoQuality: String { ShinL10n.tr("screen.controls.quality", fallback: "Video quality") }
        public static var collapseControls: String {
            ShinL10n.tr("screen.controls.collapse", fallback: "Collapse controls")
        }
        public static var specialKeys: String { ShinL10n.tr("screen.controls.keys", fallback: "Special keys") }
        public static var syncClipboard: String { ShinL10n.tr("screen.controls.clipboard", fallback: "Sync clipboard") }
        public static var voiceToScreen: String { ShinL10n.tr("screen.controls.voice", fallback: "Voice to screen") }
        public static var fitScreen: String { ShinL10n.tr("screen.controls.fit", fallback: "Fit screen") }
        public static var hookScreenHost: String {
            ShinL10n.tr("screen.controls.hostStatus", fallback: "Hook Screen Host")
        }
        public static var disconnect: String { ShinL10n.tr("screen.controls.disconnect", fallback: "Disconnect") }
        public static func inputModeValue(_ value: String) -> String {
            ShinL10n.trFormat("screen.controls.inputModeValue", fallback: "Input mode, %@", value)
        }
        public static func videoQualityValue(_ value: String) -> String {
            ShinL10n.trFormat("screen.controls.qualityValue", fallback: "Video quality, %@", value)
        }
        public static func resetZoom(_ zoom: Double) -> String {
            ShinL10n.trFormat("screen.controls.resetZoom", fallback: "Reset zoom from %.1fx to fit", zoom)
        }
        public static func magnifierBadge(_ zoom: Double) -> String {
            ShinL10n.trFormat("screen.controls.magnifier", fallback: "%.1f× HD", zoom)
        }
        public static var keyEscape: String { ShinL10n.tr("screen.key.escape", fallback: "Escape") }
        public static var keyTab: String { ShinL10n.tr("screen.key.tab", fallback: "Tab") }
        public static var keyControl: String { ShinL10n.tr("screen.key.control", fallback: "Control") }
        public static var keyAlt: String { ShinL10n.tr("screen.key.alt", fallback: "Alt") }
        public static var keyCommand: String { ShinL10n.tr("screen.key.command", fallback: "Command") }
        public static var keyLeft: String { ShinL10n.tr("screen.key.left", fallback: "Left arrow") }
        public static var keyUp: String { ShinL10n.tr("screen.key.up", fallback: "Up arrow") }
        public static var keyDown: String { ShinL10n.tr("screen.key.down", fallback: "Down arrow") }
        public static var keyRight: String { ShinL10n.tr("screen.key.right", fallback: "Right arrow") }
        public static var inputTouch: String { ShinL10n.tr("screen.input.touch", fallback: "Touch") }
        public static var inputTrackpad: String { ShinL10n.tr("screen.input.trackpad", fallback: "Trackpad") }
        public static var qualityAuto: String { ShinL10n.tr("screen.quality.auto", fallback: "Auto") }
        public static var qualityBest: String { ShinL10n.tr("screen.quality.best", fallback: "Best quality") }
        public static var qualityDataSaver: String { ShinL10n.tr("screen.quality.dataSaver", fallback: "Data saver") }
        public static var qualitySharp: String { ShinL10n.tr("screen.quality.sharp", fallback: "Sharp") }
        public static var qualityBalanced: String { ShinL10n.tr("screen.quality.balanced", fallback: "Balanced") }
        public static var qualityMacNative: String { ShinL10n.tr("screen.quality.native", fallback: "Mac native") }
        public static var stallDialing: String {
            ShinL10n.tr("screen.stall.dialing", fallback: "The connection to this computer did not open.")
        }
        public static var stallWelcome: String {
            ShinL10n.tr("screen.stall.welcome", fallback: "The Hook App did not answer.")
        }
        public static var stallFrame: String {
            ShinL10n.tr("screen.stall.frame", fallback: "The Hook App sent no picture.")
        }
        public static var progressDialing: String {
            ShinL10n.tr("screen.progress.dialing", fallback: "Opening secure screen channel…")
        }
        public static var progressWelcome: String {
            ShinL10n.tr("screen.progress.welcome", fallback: "Waiting for the Hook App…")
        }
        public static var progressFrame: String {
            ShinL10n.tr("screen.progress.frame", fallback: "Waiting for the first picture…")
        }
        public static func couldNotConnect(_ name: String) -> String {
            ShinL10n.trFormat("screen.session.couldNotConnect", fallback: "Could not connect to %@.", name)
        }
        public static var computer: String { ShinL10n.tr("screen.session.computer", fallback: "computer") }
        public static var connectionLost: String { ShinL10n.tr("screen.session.lost", fallback: "Connection lost") }
        public static var disconnected: String { ShinL10n.tr("screen.session.disconnected", fallback: "Disconnected") }
        public static var phraseMac: String { ShinL10n.tr("screen.platform.mac", fallback: "the Mac") }
        public static var phraseWindows: String { ShinL10n.tr("screen.platform.windows", fallback: "this Windows PC") }
        public static var phraseLinux: String { ShinL10n.tr("screen.platform.linux", fallback: "this Linux computer") }
        public static var phraseUnknown: String { ShinL10n.tr("screen.platform.unknown", fallback: "this computer") }
        public static var headlessGuidance: String {
            ShinL10n.tr("screen.platform.headless", fallback: "Remote screen requires a desktop session running the Shinphony Hook App on macOS, Windows, or Linux. Headless SSH servers continue to work for Terminal, Files, and Git.")
        }
        public static var blockedMac: String {
            ShinL10n.tr("screen.blocked.mac", fallback: "Secure Input is on at the Mac")
        }
        public static var blockedWindows: String {
            ShinL10n.tr("screen.blocked.windows", fallback: "An administrator window is in front; control is blocked")
        }
        public static var blockedLinux: String {
            ShinL10n.tr("screen.blocked.linux", fallback: "Desktop input is blocked by a system prompt or permission policy")
        }
        public static var blockedUnknown: String {
            ShinL10n.tr("screen.blocked.unknown", fallback: "Input is blocked on the computer right now")
        }
        public static var permMacAll: String {
            ShinL10n.tr("screen.perm.macAll", fallback: "Screen Recording & Accessibility allowed")
        }
        public static var permMacInput: String {
            ShinL10n.tr("screen.perm.macInput", fallback: "Needs Accessibility for input")
        }
        public static var permMacScreen: String {
            ShinL10n.tr("screen.perm.macScreen", fallback: "Needs Screen Recording")
        }
        public static var permLinuxAll: String {
            ShinL10n.tr("screen.perm.linuxAll", fallback: "Desktop Portal access allowed")
        }
        public static var permLinuxInput: String {
            ShinL10n.tr("screen.perm.linuxInput", fallback: "Needs input access (Desktop Portal)")
        }
        public static var permLinuxScreen: String {
            ShinL10n.tr("screen.perm.linuxScreen", fallback: "Needs desktop access (Desktop Portal)")
        }
        public static var permAll: String { ShinL10n.tr("screen.perm.all", fallback: "Screen and input allowed") }
        public static var permInput: String { ShinL10n.tr("screen.perm.input", fallback: "Needs input access") }
        public static var permScreen: String { ShinL10n.tr("screen.perm.screen", fallback: "Needs screen access") }
        public static var byeLinux: String {
            ShinL10n.tr("screen.bye.linux", fallback: "Desktop access is not approved on this Linux computer. Open the Hook App › Remote screen there and allow it in the Desktop Portal prompt.")
        }
        public static var byeWindows: String {
            ShinL10n.tr("screen.bye.windows", fallback: "The Hook App cannot capture this Windows PC's screen. Open it › Remote screen, then connect again.")
        }
        public static var byeOther: String {
            ShinL10n.tr("screen.bye.other", fallback: "The Hook App does not have permission on this computer. Open it › Remote screen, then connect again.")
        }
        public static var reasonNotInstalled: String {
            ShinL10n.tr("screen.reason.notInstalled", fallback: "Install the Hook App on this computer to use Remote screen.")
        }
        public static var reasonHostOff: String {
            ShinL10n.tr("screen.reason.hostOff", fallback: "Turn on Remote screen in the Hook App on this computer.")
        }
        public static var reasonPermissionMac: String {
            ShinL10n.tr("screen.reason.permMac", fallback: "Allow Screen Recording for Shinphony Hook on the Mac: open the Hook App › Remote screen.")
        }
        public static var reasonPermissionLinux: String {
            ShinL10n.tr("screen.reason.permLinux", fallback: "Open Shinphony Hook on this Linux desktop › Remote screen and click Allow to approve desktop access once in the Desktop Portal prompt.")
        }
        public static var reasonPermissionOther: String {
            ShinL10n.tr("screen.reason.permOther", fallback: "The Hook App needs permission on this computer: open it › Remote screen.")
        }
        public static var reasonLocked: String {
            ShinL10n.tr("screen.reason.locked", fallback: "This computer is locked. Unlock it, then connect again.")
        }
        public static var reasonNoDesktopLinux: String {
            ShinL10n.tr("screen.reason.noDesktopLinux", fallback: "No desktop session is signed in on this Linux computer. Remote screen needs a Wayland desktop session (KDE Plasma or GNOME) running the Hook App; Terminal, Files and Git keep working over SSH.")
        }
        public static var reasonNoDesktop: String {
            ShinL10n.tr("screen.reason.noDesktop", fallback: "Nobody is signed in at this computer's screen. Sign in there, then connect again.")
        }
        public static var reasonTimeout: String {
            ShinL10n.tr("screen.reason.timeout", fallback: "The Hook App did not answer. Open it on this computer, then try again.")
        }
        public static var reasonStateDir: String {
            ShinL10n.tr("screen.reason.stateDir", fallback: "Hook's state folder on this computer is not usable. Update or reinstall Hook there.")
        }
        public static var reasonDefault: String {
            ShinL10n.tr("screen.reason.default", fallback: "Remote screen could not start on this computer.")
        }
        public static var reasonNoHook: String {
            ShinL10n.tr("screen.reason.noHook", fallback: "Install Hook on this computer to use Remote screen (Add computer).")
        }
        public static var reasonOldHook: String {
            ShinL10n.tr("screen.reason.oldHook", fallback: "Update Hook on this computer to use Remote screen.")
        }
        public static var appNeedsHook: String { ShinL10n.tr("screen.app.needsHook", fallback: "Needs Hook") }
        public static var appNeedsNewerHook: String {
            ShinL10n.tr("screen.app.needsNewerHook", fallback: "Needs a newer Hook")
        }
        public static var appNotInstalled: String { ShinL10n.tr("screen.app.notInstalled", fallback: "Not installed") }
        public static var appUpdateAvailable: String {
            ShinL10n.tr("screen.app.updateAvailable", fallback: "Update available")
        }
        public static var appSwitchedOff: String { ShinL10n.tr("screen.app.switchedOff", fallback: "Switched off") }
        public static var appNeedsScreenRecordingMac: String {
            ShinL10n.tr("screen.app.needsMac", fallback: "Needs Screen Recording on the Mac")
        }
        public static var appNeedsPortal: String {
            ShinL10n.tr("screen.app.needsPortal", fallback: "Needs Desktop Portal approval")
        }
        public static var appNeedsPermission: String {
            ShinL10n.tr("screen.app.needsPermission", fallback: "Needs permission")
        }
        public static func appReadyVersion(_ version: String) -> String {
            ShinL10n.trFormat("screen.app.readyVersion", fallback: "Ready · %@", version)
        }
        public static var appReady: String { ShinL10n.tr("screen.app.ready", fallback: "Ready") }
        public static var appNotChecked: String { ShinL10n.tr("screen.app.notChecked", fallback: "Not checked") }
        public static var explainNoHook: String {
            ShinL10n.tr("screen.app.explain.noHook", fallback: "Install Hook on this computer first (Add computer).")
        }
        public static var explainHookTooOld: String {
            ShinL10n.tr("screen.app.explain.hookTooOld", fallback: "This Hook cannot install the Hook App. Update Hook, then come back here.")
        }
        public static var explainNotInstalled: String {
            ShinL10n.tr("screen.app.explain.notInstalled", fallback: "The Hook App shows this computer's screen on your device. Install it here; it runs in the menu bar or tray.")
        }
        public static func explainUpdate(_ installed: String, _ available: String) -> String {
            ShinL10n.trFormat("screen.app.explain.update", fallback: "Installed %1$@. %2$@ is available.", installed, available)
        }
        public static var olderRelease: String { ShinL10n.tr("screen.app.olderRelease", fallback: "an older release") }
        public static var newerRelease: String { ShinL10n.tr("screen.app.newerRelease", fallback: "A newer release") }
        public static var explainGrantsMac: String {
            ShinL10n.tr("screen.app.explain.mac", fallback: "Open the Hook App on the Mac › Remote screen and allow Screen Recording and Accessibility.")
        }
        public static var explainGrantsLinux: String {
            ShinL10n.tr("screen.app.explain.linux", fallback: "Open the Hook App on this Linux desktop › Remote screen and approve the Desktop Portal prompt once for screen and input.")
        }
        public static var explainGrantsOther: String {
            ShinL10n.tr("screen.app.explain.other", fallback: "Open the Hook App on this computer › Remote screen and allow screen access.")
        }
        public static var explainReady: String {
            ShinL10n.tr("screen.app.explain.ready", fallback: "The Hook App is installed and Remote screen is on.")
        }
        public static var explainUnknown: String {
            ShinL10n.tr("screen.app.explain.unknown", fallback: "Check again to see the Hook App on this computer.")
        }
        public static var installCannot: String {
            ShinL10n.tr("screen.install.cannot", fallback: "Update Hook first: this Hook cannot install the Hook App yet.")
        }
        public static func installInstalled(_ version: String) -> String {
            ShinL10n.trFormat("screen.install.installed", fallback: "The Hook App %@ is installed and running.", version)
        }
        public static func installUpdated(_ version: String) -> String {
            ShinL10n.trFormat("screen.install.updated", fallback: "The Hook App was updated to %@ and is running.", version)
        }
        public static var latestRelease: String { ShinL10n.tr("screen.install.latest", fallback: "the latest release") }
        public static func installUpToDate(_ suffix: String) -> String {
            ShinL10n.trFormat("screen.install.upToDate", fallback: "The Hook App is already up to date%@.", suffix)
        }
        public static var errSessionActive: String {
            ShinL10n.tr("screen.err.sessionActive", fallback: "A remote screen session is open. End it, then try again.")
        }
        public static var errHookTooOld: String {
            ShinL10n.tr("screen.err.hookTooOld", fallback: "Update Hook first: this release of the Hook App needs a newer Hook.")
        }
        public static var errCheckFailed: String {
            ShinL10n.tr("screen.err.checkFailed", fallback: "The computer could not reach the update server. Check its network and try again.")
        }
        public static var errBusy: String {
            ShinL10n.tr("screen.err.busy", fallback: "Hook is updating right now; try again in a minute.")
        }
        public static var errNotConfigured: String {
            ShinL10n.tr("screen.err.notConfigured", fallback: "Hook on this computer is not set up for updates. Update Hook first.")
        }
        public static var errReleaseMissing: String {
            ShinL10n.tr("screen.err.releaseMissing", fallback: "No Hook App release for this computer yet.")
        }
        public static var errIncompatible: String {
            ShinL10n.tr("screen.err.incompatible", fallback: "The Hook App release does not fit this computer.")
        }
        public static var errAppInstalled: String {
            ShinL10n.tr("screen.err.appInstalled", fallback: "The Hook App is already installed. Check again, then update it.")
        }
        public static var errAppNotInstalled: String {
            ShinL10n.tr("screen.err.appNotInstalled", fallback: "The Hook App is not installed. Check again, then install it.")
        }
        public static func errRolledBack(_ suffix: String) -> String {
            ShinL10n.trFormat("screen.err.rolledBack", fallback: "The new Hook App did not start, so the previous one was put back%@.", suffix)
        }

        public static func setupTitle(_ a0: String) -> String {
            ShinL10n.trFormat("screen.setup.title", fallback: "Set up Remote Screen on %@", a0)
        }
        public static var setupSubtitleWindows: String {
            ShinL10n.tr("screen.setup.subtitle.windows", fallback: "Shinphony installs its signed screen host over SSH, then connects automatically. Nothing to click on the PC.")
        }
        public static var setupSubtitleMac: String {
            ShinL10n.tr("screen.setup.subtitle.mac", fallback: "Shinphony installs its notarized companion app over SSH, then opens Screen Recording settings on your Mac.")
        }
        public static var setupSubtitleLinux: String {
            ShinL10n.tr("screen.setup.subtitle.linux", fallback: "Shinphony installs its companion app over SSH, then asks the desktop for screen sharing approval once.")
        }
        public static var setupSubtitleUnknown: String {
            ShinL10n.tr("screen.setup.subtitle.unknown", fallback: "Shinphony installs its companion app over SSH, then connects automatically.")
        }
        public static var setupSubtitleOff: String {
            ShinL10n.tr("screen.setup.subtitle.off", fallback: "Remote Screen is switched off in Shinphony Hook on this computer. Turn it on from here.")
        }
        public static var setupSubtitlePermissionsMac: String {
            ShinL10n.tr("screen.setup.subtitle.permissions.mac", fallback: "Allow Shinphony Hook in Screen Recording on your Mac. Shinphony connects as soon as you do.")
        }
        public static var setupSubtitlePermissionsLinux: String {
            ShinL10n.tr("screen.setup.subtitle.permissions.linux", fallback: "Approve screen sharing in the desktop prompt on the computer. Shinphony connects as soon as you do.")
        }
        public static var setupPrimary: String {
            ShinL10n.tr("screen.setup.primary", fallback: "Set up Remote Screen")
        }
        public static var setupPrimaryTurnOn: String {
            ShinL10n.tr("screen.setup.primary.turnOn", fallback: "Turn On Remote Screen")
        }
        public static func setupPrimaryPermissions(_ a0: String) -> String {
            ShinL10n.trFormat("screen.setup.primary.permissions", fallback: "Open Permissions on %@", a0)
        }
        public static var setupRowHook: String {
            ShinL10n.tr("screen.setup.row.hook", fallback: "Shinphony Hook")
        }
        public static var setupRowApp: String {
            ShinL10n.tr("screen.setup.row.app", fallback: "Hook App")
        }
        public static func setupRowPermission(_ a0: String) -> String {
            ShinL10n.trFormat("screen.setup.row.permission", fallback: "Screen permission on %@", a0)
        }
        public static var setupStateWaiting: String {
            ShinL10n.tr("screen.setup.state.waiting", fallback: "Waiting")
        }
        public static var setupStateHookInstalling: String {
            ShinL10n.tr("screen.setup.state.hookActive", fallback: "Installing…")
        }
        public static var setupStateHookReady: String {
            ShinL10n.tr("screen.setup.state.hookDone", fallback: "Ready")
        }
        public static var setupStateAppInstalling: String {
            ShinL10n.tr("screen.setup.state.appActive", fallback: "Downloading & verifying…")
        }
        public static var setupStateAppRunning: String {
            ShinL10n.tr("screen.setup.state.appDone", fallback: "Running")
        }
        public static func setupStatePermissionWaiting(_ a0: String) -> String {
            ShinL10n.trFormat("screen.setup.state.permissionActive", fallback: "Waiting for approval on %@…", a0)
        }
        public static var setupStatePermissionGranted: String {
            ShinL10n.tr("screen.setup.state.permissionDone", fallback: "Allowed")
        }
        public static var setupOpenSettingsAgain: String {
            ShinL10n.tr("screen.setup.openSettingsAgain", fallback: "Open Settings Again")
        }
        public static var setupTimedOut: String {
            ShinL10n.tr("screen.setup.timedOut", fallback: "Still waiting. Check again once you have approved it on the computer.")
        }
        public static func setupOldHook(_ a0: String) -> String {
            ShinL10n.trFormat("screen.setup.failed.oldHook", fallback: "Shinphony Hook on %@ is too old for one-tap setup. Update it in Hook setup, then try again.", a0)
        }
        public static var setupNoDesktop: String {
            ShinL10n.tr("screen.setup.failed.noDesktop", fallback: "The computer has no signed-in desktop to share. Sign in on it, then check again.")
        }
        public static var setupLocked: String {
            ShinL10n.tr("screen.setup.failed.locked", fallback: "The computer is locked. Unlock it, then check again.")
        }
        public static var statusInstallHookAndApp: String {
            ShinL10n.tr("screen.status.installHookAndApp", fallback: "Install Hook & Hook App")
        }
        public static func statusShowPermissionPrompt(_ a0: String) -> String {
            ShinL10n.trFormat("screen.status.showPermissionPrompt", fallback: "Show Permission Prompt on %@", a0)
        }
        public static func statusSettingUp(_ a0: String) -> String {
            ShinL10n.trFormat("screen.status.settingUp", fallback: "Setting up Remote Screen on %@…", a0)
        }
        public static func statusPromptSent(_ a0: String) -> String {
            ShinL10n.trFormat("screen.status.promptSent", fallback: "The permission prompt is on %@ now.", a0)
        }

        // MARK: Transport disclosure (#939 PR-A3, OD-7: status sheet only)

        public static var transportConnection: String {
            ShinL10n.tr("screen.transport.connection", fallback: "Connection")
        }
        public static func transportUDP(_ rttMs: Int) -> String {
            ShinL10n.trFormat("screen.transport.udp", fallback: "Direct (UDP) · %lld ms", rttMs)
        }
        public static var transportCheckingUDP: String {
            ShinL10n.tr("screen.transport.checking", fallback: "SSH · Checking UDP…")
        }
        public static func transportSSH(_ rttMs: Int) -> String {
            ShinL10n.trFormat("screen.transport.ssh", fallback: "SSH tunnel · %lld ms", rttMs)
        }
        public static var transportSSHPlain: String {
            ShinL10n.tr("screen.transport.sshPlain", fallback: "SSH tunnel")
        }
        public static func transportConnectionValue(_ value: String) -> String {
            ShinL10n.trFormat("screen.transport.connectionValue", fallback: "Connection, %@", value)
        }
        public static var transportUDPMode: String {
            ShinL10n.tr("screen.transport.udpMode", fallback: "UDP Acceleration")
        }
        public static var hudReconnecting: String {
            ShinL10n.tr("screen.hud.reconnecting", fallback: "Reconnecting…")
        }
    }
}
