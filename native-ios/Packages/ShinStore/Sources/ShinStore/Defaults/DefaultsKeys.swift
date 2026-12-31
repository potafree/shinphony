import Foundation
import ShinModels

/// Every UserDefaults key the Flutter app writes and the native app migrates (data_migration.md §2.1–2.3).
public enum DefaultsKeys {
    public static let serverProfiles = DefaultsKey("shinphony.serverProfiles.v1", .u01, .json(.array) as DefaultsCodec<[ServerProfile]>)
    public static let sshKeys = DefaultsKey("shinphony.sshKeys.v1", .u02, .json(.array) as DefaultsCodec<[StoredSshKey]>)
    public static let knownHosts = DefaultsKey("shinphony.knownHosts.v1", .u03, knownHostsCodec)
    public static let terminalWorkspace = DefaultsKey("shinphony.terminalWorkspace.v1", .u04, .json(.object) as DefaultsCodec<TerminalWorkspaceLayout>)

    public static let biometricKeys = DefaultsKey("security.biometricKeys", .u05, .bool)
    public static let biometricPolicy = DefaultsKey("security.biometricKeys.policy", .u05, .oneOf(Set(StoredBiometricPolicy.allCases.map(\.rawValue))))
    public static let biometricWindowMinutes = DefaultsKey("security.biometricKeys.windowMinutes", .u05, .int)
    public static let biometricAlwaysAsk = DefaultsKey("security.biometricKeys.alwaysAsk", .u05, .stringList)
    public static let biometricKeepOpenHours = DefaultsKey("security.biometricKeys.keepOpenHours", .u05, .int)
    public static let biometricChangedNoteSeen = DefaultsKey("security.biometricKeys.changedNoteSeen", .u05, .bool)
    public static let deviceKeysWithoutFaceId = DefaultsKey("security.deviceKeys.noFaceId", .u06, .stringList)
    public static let hardwareMigration = DefaultsFamily("ssh.hardwareMigration.v1.", .u07, .json(.object) as DefaultsCodec<JSONValue>)
    public static let hardwareRouteSecrets = DefaultsFamily("ssh.hardwareRouteSecrets.v1.", .u08, .stringList)
    public static let protectedPasswordTransactions = DefaultsKey("ssh.protectedPasswordTransactions.v1", .u09, .json(.object) as DefaultsCodec<JSONValue>)
    public static let notificationRevokePending = DefaultsKey("notification.revoke.pending", .u10, .json(.array) as DefaultsCodec<JSONValue>)

    public static let appColorMode = DefaultsKey("shinphony.appColorMode.v1", .u11, .nonEmptyString)
    /// Native only (R2a, D4): Home layout `cards` / `list`; absent reads as cards. Grouped with the app appearance.
    public static let homeLayout = DefaultsKey("shinphony.homeLayout.v1", .u11, .nonEmptyString)
    /// Native only (#906, U11): in-app UI language (`en` / `zh-Hans` / `zh-Hant`); absent reads as `en`.
    public static let appLanguage = DefaultsKey("shinphony.appLanguage.v1", .u11, .nonEmptyString)
    public static let workspaceTheme = DefaultsKey("shinphony.workspaceTheme.v1", .u12, .nonEmptyString)
    public static let systemWorkspaceThemes = DefaultsKey("shinphony.systemWorkspaceThemes.v1", .u12, .json(.object) as DefaultsCodec<SystemWorkspaceThemes>)
    public static let terminalAppearanceSettings = DefaultsKey("shinphony.terminalAppearanceSettings.v1", .u13, .json(.object) as DefaultsCodec<TerminalAppearanceSettings>)
    public static let terminalAccessoryActions = DefaultsKey("shinphony.terminalAccessoryActions.v1", .u14, .stringList)
    public static let terminalPinnedActions = DefaultsKey("shinphony.terminalPinnedActions.v1", .u14, .stringList)
    public static let terminalCustomActions = DefaultsKey("shinphony.terminalCustomActions.v1", .u15, customActionsCodec)
    public static let backgroundKeepAliveSettings = DefaultsKey("shinphony.backgroundKeepAliveSettings.v1", .u16, .json(.object) as DefaultsCodec<BackgroundKeepAliveSettings>)
    public static let filesRootHistory = DefaultsKey("shinphony.filesRootHistory.v1", .u17, .json(.object) as DefaultsCodec<FilesRootHistory>)
    public static let attachmentQuality = DefaultsKey("shinphony.attachmentQuality.v1", .u18, .nonEmptyString)
    public static let voiceSettings = DefaultsKey("voice_settings.v1", .u19, .json(.object) as DefaultsCodec<VoiceSettings>)
    public static let liveActivityLines = DefaultsKey("shinphony.liveActivityLines.v1", .u20, .bool)
    public static let liveActivityLinesApplied = DefaultsFamily("shinphony.liveActivityLines.applied.", .u20, .bool)
    public static let liveActivityAuto = DefaultsFamily("liveActivity.auto.", .u21, .bool)
    public static let liveActivityAutoStartToken = DefaultsKey("liveActivity.autoStartToken", .u21, .string)
    public static let liveActivityFollowed = DefaultsKey("liveActivity.followed", .u21, .json(.object) as DefaultsCodec<JSONValue>)
    public static let notificationDaemon = DefaultsFamily("notification.daemon.", .u22, .json(.object) as DefaultsCodec<JSONValue>)
    public static let notificationE2E = DefaultsFamily("notification.e2e.", .u22, .string)
    public static let serverPlatforms = DefaultsKey("shinphony.serverPlatforms.v1", .u23, .json(.object) as DefaultsCodec<JSONValue>)
    public static let remoteScreenControls = DefaultsFamily("remoteScreen.controls.", .u24, .string)
    public static let remoteScreenLab = DefaultsKey("shinphony.lab.remoteScreen.v1", .u25, .bool)
    public static let webPreviewBookmarks = DefaultsFamily("shinphony.webPreview.bookmarks.v1.", .u26, .stringList)
    public static let webPreviewRecents = DefaultsFamily("shinphony.webPreview.recents.v1.", .u26, .stringList)
    public static let collapsedGroups = DefaultsKey("conversationTree.collapsedGroups", .u27, .stringList)
    public static let expandedMachines = DefaultsKey("conversationTree.expandedMachines", .u27, .stringList)
    public static let sessionCustomTitles = DefaultsKey("shinphony.sessionCustomTitles.v1", .u27, .json(.object) as DefaultsCodec<JSONValue>)
    public static let agentsLastSeen = DefaultsKey("shinphony.agents.lastSeen.v1", .u28, .json(.object) as DefaultsCodec<JSONValue>)
    /// Home pins (Phase 2, #835): one ordered, versioned document. An unknown version or corrupt value is retained.
    public static let homePins = DefaultsKey("shinphony.homePins.v1", .u27, homePinsCodec)

    public static let gettingStartedDismissed = DefaultsKey("gettingStarted.dismissed", .u29, .bool)
    public static let gettingStartedSkipSecure = DefaultsKey("gettingStarted.skipSecure", .u29, .bool)
    public static let gettingStartedDone = DefaultsFamily("gettingStarted.done.", .u29, .bool)
    public static let onboardingConnectedSheetShown = DefaultsKey("onboarding.connectedSheet.shown", .u30, .bool)
    public static let onboardingAha = DefaultsKey("onboarding.aha", .u30, .bool)
    public static let onboardingAhaLast = DefaultsKey("onboarding.aha.last", .u30, .int)
    public static let onboardingClockLatest = DefaultsKey("onboarding.clock.latest", .u30, .int)
    public static let onboardingTrialCardDismissed = DefaultsKey("onboarding.trialCard.dismissed", .u30, .bool)
    public static let onboardingTrialShows = DefaultsKey("onboarding.trial.shows", .u30, .int)
    public static let onboardingTrialOpen = DefaultsKey("onboarding.trial.open", .u30, .bool)
    public static let onboardingTrialLastDismissed = DefaultsKey("onboarding.trial.lastDismissed", .u30, .int)
    public static let onboardingTrialLastShownDay = DefaultsKey("onboarding.trial.lastShownDay", .u30, .string)
    public static let onboardingTrialEndingDone = DefaultsKey("onboarding.trial.endingDone", .u30, .bool)
    public static let onboardingTrialEndedDone = DefaultsKey("onboarding.trial.endedDone", .u30, .bool)
    public static let agentReleaseSequence = DefaultsKey("agent_release_sequence", .u31, .int)
    public static let verifiedHelperHashes = DefaultsFamily("agent.verifiedHelperHashes.v1.", .u31, .stringList)
    public static let remoteCreate = DefaultsKey("shinphony.remoteCreate.v1", .u32, .stringList)
    public static let createOperation = DefaultsFamily("shinphony.createOperation.v1.", .u32, .json(.object) as DefaultsCodec<JSONValue>)
    public static let tapTrace = DefaultsKey("tapTrace.v1", .u33, .stringList)

    static let homePinsCodec: DefaultsCodec<HomePinsDocument> = (DefaultsCodec<HomePinsDocument>.json(.object)).mapping(
        decode: { document in
            guard document.version == HomePinsDocument.currentVersion else { throw MigrationProblem.malformed }
            return document
        },
        encode: { $0 }
    )

    static let knownHostsCodec: DefaultsCodec<[KnownHostEntry]> = (DefaultsCodec<JSONValue>.json(.array)).mapping(
        decode: { value in
            guard case let .array(list) = value else { throw MigrationProblem.malformed }
            return KnownHostEntry.entries(from: list)
        },
        encode: { entries in .array(entries.map { .object($0.json) }) }
    )

    static let customActionsCodec: DefaultsCodec<[TerminalCustomAction]> = (DefaultsCodec<[TerminalCustomAction]>.json(.array)).mapping(
        decode: { actions in
            Array(actions.filter(\.isRunnable).prefix(TerminalCustomAction.maxCustomActions))
        },
        encode: { actions in
            Array(actions.map { $0.normalized() }.filter(\.isRunnable).prefix(TerminalCustomAction.maxCustomActions))
        }
    )
}

/// The stored names of `security.biometricKeys.policy` (`BiometricKeyPolicy.name` in the Flutter app).
public enum StoredBiometricPolicy: String, Equatable, Sendable, CaseIterable {
    case everyConnection
    case oncePerUnlock
    case keepWhileOpen
}
