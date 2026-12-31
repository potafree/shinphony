import Foundation
import ShinModels

/// A catalog row: which stored names it covers, its group and stored type, and a decode-then-encode check.
public struct DefaultsEntry: Sendable {
    public enum Match: Equatable, Sendable {
        case exact(String)
        case prefix(String)
    }

    public let match: Match
    public let group: DefaultsGroup
    public let kind: DefaultsKind
    let roundTrip: @Sendable (DefaultsValue) -> MigrationRead<DefaultsValue>

    init<Value>(_ key: DefaultsKey<Value>) {
        self.init(match: .exact(key.name), group: key.group, codec: key.codec)
    }

    init<Value>(_ family: DefaultsFamily<Value>) {
        self.init(match: .prefix(family.prefix), group: family.group, codec: family.codec)
    }

    private init<Value>(match: Match, group: DefaultsGroup, codec: DefaultsCodec<Value>) {
        self.match = match
        self.group = group
        self.kind = codec.kind
        self.roundTrip = { stored in
            switch DefaultsDecoding.decode(stored, with: codec) {
            case let .ok(value):
                guard let encoded = try? codec.encode(value) else { return .unreadable(.malformed) }
                return .ok(encoded)
            case let .unreadable(problem):
                return .unreadable(problem)
            case .absent:
                return .absent
            }
        }
    }

    public func covers(storedName: String) -> Bool {
        let prefix = DefaultsKey<Bool>.storagePrefix
        guard storedName.hasPrefix(prefix) else { return false }
        let name = storedName.dropFirst(prefix.count)
        switch match {
        case let .exact(exact): return name == exact
        case let .prefix(start): return name.hasPrefix(start) && name.count > start.count
        }
    }

    /// Decodes and re-encodes one stored value; `ok` carries the value as the native app would write it back.
    public func migrationRead(_ stored: DefaultsValue?) -> MigrationRead<DefaultsValue> {
        guard let stored else { return .absent }
        return roundTrip(stored)
    }
}

enum DefaultsDecoding {
    static func decode<Value>(_ stored: DefaultsValue?, with codec: DefaultsCodec<Value>) -> MigrationRead<Value> {
        guard let stored else { return .absent }
        do {
            return .ok(try codec.decode(stored))
        } catch let problem as MigrationProblem {
            return .unreadable(problem)
        } catch {
            return .unreadable(.malformed)
        }
    }
}

public enum DefaultsCatalog {
    public static let entries: [DefaultsEntry] = [
        DefaultsEntry(DefaultsKeys.serverProfiles),
        DefaultsEntry(DefaultsKeys.sshKeys),
        DefaultsEntry(DefaultsKeys.knownHosts),
        DefaultsEntry(DefaultsKeys.terminalWorkspace),
        DefaultsEntry(DefaultsKeys.biometricKeys),
        DefaultsEntry(DefaultsKeys.biometricPolicy),
        DefaultsEntry(DefaultsKeys.biometricWindowMinutes),
        DefaultsEntry(DefaultsKeys.biometricAlwaysAsk),
        DefaultsEntry(DefaultsKeys.biometricKeepOpenHours),
        DefaultsEntry(DefaultsKeys.biometricChangedNoteSeen),
        DefaultsEntry(DefaultsKeys.deviceKeysWithoutFaceId),
        DefaultsEntry(DefaultsKeys.protectedPasswordTransactions),
        DefaultsEntry(DefaultsKeys.notificationRevokePending),
        DefaultsEntry(DefaultsKeys.appColorMode),
        DefaultsEntry(DefaultsKeys.homeLayout),
        DefaultsEntry(DefaultsKeys.appLanguage),
        DefaultsEntry(DefaultsKeys.workspaceTheme),
        DefaultsEntry(DefaultsKeys.systemWorkspaceThemes),
        DefaultsEntry(DefaultsKeys.terminalAppearanceSettings),
        DefaultsEntry(DefaultsKeys.terminalAccessoryActions),
        DefaultsEntry(DefaultsKeys.terminalPinnedActions),
        DefaultsEntry(DefaultsKeys.terminalCustomActions),
        DefaultsEntry(DefaultsKeys.backgroundKeepAliveSettings),
        DefaultsEntry(DefaultsKeys.filesRootHistory),
        DefaultsEntry(DefaultsKeys.attachmentQuality),
        DefaultsEntry(DefaultsKeys.voiceSettings),
        DefaultsEntry(DefaultsKeys.liveActivityLines),
        DefaultsEntry(DefaultsKeys.liveActivityAutoStartToken),
        DefaultsEntry(DefaultsKeys.liveActivityFollowed),
        DefaultsEntry(DefaultsKeys.serverPlatforms),
        DefaultsEntry(DefaultsKeys.remoteScreenLab),
        DefaultsEntry(DefaultsKeys.collapsedGroups),
        DefaultsEntry(DefaultsKeys.expandedMachines),
        DefaultsEntry(DefaultsKeys.sessionCustomTitles),
        DefaultsEntry(DefaultsKeys.agentsLastSeen),
        DefaultsEntry(DefaultsKeys.homePins),
        DefaultsEntry(DefaultsKeys.gettingStartedDismissed),
        DefaultsEntry(DefaultsKeys.gettingStartedSkipSecure),
        DefaultsEntry(DefaultsKeys.onboardingConnectedSheetShown),
        DefaultsEntry(DefaultsKeys.onboardingAha),
        DefaultsEntry(DefaultsKeys.onboardingAhaLast),
        DefaultsEntry(DefaultsKeys.onboardingClockLatest),
        DefaultsEntry(DefaultsKeys.onboardingTrialCardDismissed),
        DefaultsEntry(DefaultsKeys.onboardingTrialShows),
        DefaultsEntry(DefaultsKeys.onboardingTrialOpen),
        DefaultsEntry(DefaultsKeys.onboardingTrialLastDismissed),
        DefaultsEntry(DefaultsKeys.onboardingTrialLastShownDay),
        DefaultsEntry(DefaultsKeys.onboardingTrialEndingDone),
        DefaultsEntry(DefaultsKeys.onboardingTrialEndedDone),
        DefaultsEntry(DefaultsKeys.agentReleaseSequence),
        DefaultsEntry(DefaultsKeys.remoteCreate),
        DefaultsEntry(DefaultsKeys.tapTrace),
        DefaultsEntry(DefaultsKeys.hardwareMigration),
        DefaultsEntry(DefaultsKeys.hardwareRouteSecrets),
        DefaultsEntry(DefaultsKeys.liveActivityLinesApplied),
        DefaultsEntry(DefaultsKeys.liveActivityAuto),
        DefaultsEntry(DefaultsKeys.notificationDaemon),
        DefaultsEntry(DefaultsKeys.notificationE2E),
        DefaultsEntry(DefaultsKeys.remoteScreenControls),
        DefaultsEntry(DefaultsKeys.webPreviewBookmarks),
        DefaultsEntry(DefaultsKeys.webPreviewRecents),
        DefaultsEntry(DefaultsKeys.gettingStartedDone),
        DefaultsEntry(DefaultsKeys.verifiedHelperHashes),
        DefaultsEntry(DefaultsKeys.createOperation),
    ]

    public static func entry(forStoredName storedName: String) -> DefaultsEntry? {
        entries.first { $0.covers(storedName: storedName) }
    }
}
