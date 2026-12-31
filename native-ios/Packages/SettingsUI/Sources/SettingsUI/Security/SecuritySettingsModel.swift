import Foundation
import ShinAuth
import ShinL10n

/// User-facing copy for the biometric key policy (NR-61 left the texts to
/// this page): what each choice means, the risk of keeping a key unlocked,
/// and that a restart asks again.
extension BiometricKeyPolicy {
    public var uiLabel: String {
        switch self {
        case .everyConnection: return L10n.Settings.Security.everyConnection
        case .oncePerUnlock: return L10n.Settings.Security.oncePerUnlock
        case .keepWhileOpen: return L10n.Settings.Security.keepWhileOpen
        }
    }

    public var uiShortLabel: String {
        self == .keepWhileOpen ? L10n.Settings.Security.keepUnlocked : uiLabel
    }

    public var uiDetail: String {
        uiDetail(deviceName: SettingsDeviceCopy.currentDeviceName)
    }

    public func uiDetail(deviceName: String) -> String {
        switch self {
        case .everyConnection:
            return L10n.Settings.Security.everyConnectionDetail
        case .oncePerUnlock:
            return L10n.Settings.Security.oncePerUnlockDetail(deviceName)
        case .keepWhileOpen:
            return L10n.Settings.Security.keepWhileOpenDetail(deviceName)
        }
    }
}

public enum BiometricTexts {
    public static var restartNote: String { L10n.Settings.Security.restartNote }
    public static var changeNote: String {
        changeNote(deviceName: SettingsDeviceCopy.currentDeviceName)
    }

    public static func changeNote(deviceName: String) -> String {
        L10n.Settings.Security.changeNote(deviceName)
    }

    public static func windowLabel(minutes: Int) -> String {
        minutes == 1 ? L10n.Settings.Security.oneMinute : L10n.Settings.Security.minutes(minutes)
    }

    public static func keepOpenLabel(hours: Int) -> String {
        hours == 1 ? L10n.Settings.Security.oneHour : L10n.Settings.Security.hours(hours)
    }

    /// The risk of leaving Face ID off (#723): the footer under the switch whenever it is off.
    public static func riskNote(kindName: String, deviceName: String? = nil) -> String {
        let device = deviceName ?? SettingsDeviceCopy.currentDeviceName
        return L10n.Settings.Security.riskNote(kindName, device)
    }

    public static func policyFooter(kindName: String) -> String {
        L10n.Settings.Security.policyFooter(restartNote, kindName)
    }
}

/// Settings › Security model (NR-70): the Face ID switch, the Ask-again
/// policy and its timeouts, the per-key always-ask set, and the one-time
/// change note. Every write goes through the `BiometricSettingsStore`;
/// relaxing the policy or a timeout needs a confirmation, and a cancel
/// keeps the previous choice. Face ID is off by default and the switch
/// never asks in either direction (#723): the risk note says what off means.
@MainActor
public final class SecuritySettingsModel {
    public private(set) var settings = BiometricSettings()
    public private(set) var changeNoteSeen = true
    public var showsChangeNote: Bool { !changeNoteSeen }
    /// Off shows the risk note under the switch.
    public var showsRiskNote: Bool { !settings.enabled }

    private let store: BiometricSettingsStore
    private let confirm: @Sendable () async -> Bool
    private let loadChangeNoteSeen: @Sendable () async -> Bool
    private let markChangeNoteSeen: @Sendable () async -> Void

    public init(
        store: BiometricSettingsStore,
        confirm: @escaping @Sendable () async -> Bool,
        initial: BiometricSettings? = nil,
        loadChangeNoteSeen: @escaping @Sendable () async -> Bool = { true },
        markChangeNoteSeen: @escaping @Sendable () async -> Void = {}
    ) {
        if let initial { settings = initial }
        self.store = store
        self.confirm = confirm
        self.loadChangeNoteSeen = loadChangeNoteSeen
        self.markChangeNoteSeen = markChangeNoteSeen
    }

    public func load() async {
        switch await store.load() {
        case .absent:
            settings = BiometricSettings()
        case .ok(let stored):
            settings = BiometricSettings(stored: stored)
        case .unreadable(let alwaysAsk):
            settings = .strictest(alwaysAsk: Set(alwaysAsk))
        }
        changeNoteSeen = await loadChangeNoteSeen()
        if !changeNoteSeen && settings.enabled {
            await markChangeNoteSeen()
        }
    }

    /// Neither direction asks (#723).
    @discardableResult
    public func setEnabled(_ on: Bool) async -> Bool {
        var next = settings
        next.enabled = on
        return await persist(next)
    }

    /// A more relaxed policy (Every connection → Once per unlock → Keep
    /// unlocked) needs a Face ID; a cancel keeps the old policy (AU-1).
    @discardableResult
    public func setPolicy(_ policy: BiometricKeyPolicy) async -> Bool {
        var next = settings
        next.policy = policy
        return await persistAsking(next)
    }

    /// A longer timeout needs a Face ID; a shorter one does not.
    @discardableResult
    public func setWindowMinutes(_ minutes: Int) async -> Bool {
        var next = settings
        next.windowMinutes = BiometricChoices.windowMinutes(stored: minutes)
        return await persistAsking(next)
    }

    /// Keeping keys unlocked for longer needs a Face ID; shorter does not.
    @discardableResult
    public func setKeepOpenHours(_ hours: Int) async -> Bool {
        var next = settings
        next.keepOpenHours = BiometricChoices.keepOpenHours(stored: hours)
        return await persistAsking(next)
    }

    @discardableResult
    public func setAlwaysAsk(keyId: String, on: Bool) async -> Bool {
        var next = settings
        if on { next.alwaysAsk.insert(keyId) } else { next.alwaysAsk.remove(keyId) }
        return await persist(next)
    }

    /// The Security section footer: the risk note while off; the restart
    /// note for a policy that keeps keys unlocked; the one-time change note.
    public func footerText(kindName: String, deviceName: String? = nil) -> String? {
        let device = deviceName ?? SettingsDeviceCopy.currentDeviceName
        var parts: [String] = []
        if showsRiskNote {
            parts.append(BiometricTexts.riskNote(kindName: kindName, deviceName: device))
        } else if settings.policy != .everyConnection {
            parts.append(BiometricTexts.restartNote)
        }
        if showsChangeNote {
            parts.append(BiometricTexts.changeNote(deviceName: device))
        }
        return parts.isEmpty ? nil : parts.joined(separator: "\n\n")
    }

    /// Asks first when `next` keeps a key unlocked for longer than now, as
    /// `BiometricGate` does.
    private func persistAsking(_ next: BiometricSettings) async -> Bool {
        if Self.loosens(from: settings, to: next) {
            guard await confirm() else { return false }
        }
        return await persist(next)
    }

    static func loosens(from old: BiometricSettings, to new: BiometricSettings) -> Bool {
        let order = BiometricKeyPolicy.allCases
        let oldRank = order.firstIndex(of: old.policy) ?? 0
        let newRank = order.firstIndex(of: new.policy) ?? 0
        if newRank != oldRank { return newRank > oldRank }
        return new.windowMinutes > old.windowMinutes || new.keepOpenHours > old.keepOpenHours
    }

    private func persist(_ next: BiometricSettings) async -> Bool {
        guard await store.save(StoredBiometricValues(next)) else { return false }
        settings = next
        return true
    }
}

/// The workspace-preview privacy preference (NR-98 → NR-70): a draft the
/// user edits, Save persists it, Cancel discards it. A late-arriving saved
/// value updates an untouched draft (late privacy) but never overrides an
/// edit already made; saving an untouched draft keeps that late value.
@MainActor
public final class PreviewPreferenceModel {
    public private(set) var savedHidden: Bool
    public private(set) var draftHidden: Bool
    public private(set) var isDirty = false
    private let persist: (Bool) -> Void

    public init(savedHidden: Bool, persist: @escaping (Bool) -> Void) {
        self.savedHidden = savedHidden
        draftHidden = savedHidden
        self.persist = persist
    }

    public var showsPreviews: Bool { !draftHidden }

    public func setShowsPreviews(_ shows: Bool) {
        draftHidden = !shows
        isDirty = draftHidden != savedHidden
    }

    public func externalUpdate(hidden: Bool) {
        savedHidden = hidden
        if !isDirty { draftHidden = hidden }
    }

    public func save() {
        persist(draftHidden)
        savedHidden = draftHidden
        isDirty = false
    }

    public func cancel() {
        draftHidden = savedHidden
        isDirty = false
    }
}

/// The saved-password choice in the device-key install consent (NR-98 →
/// NR-70): no default, and Cancel keeps the choice ineffective — nothing
/// is stored and no commit runs until a choice is confirmed.
public enum SavedPasswordChoice: Equatable, Sendable {
    case keepProtected
    case remove
}

@MainActor
public final class PasswordConsentModel {
    public private(set) var choice: SavedPasswordChoice?
    public var canConfirm: Bool { choice != nil }

    public init() {}

    public func choose(_ choice: SavedPasswordChoice) {
        self.choice = choice
    }

    public func cancel() {
        choice = nil
    }

    @discardableResult
    public func confirm(commit: (SavedPasswordChoice) -> Void) -> Bool {
        guard let choice else { return false }
        commit(choice)
        return true
    }
}

/// The "Ask for Face ID to use this key" switch of device-key setup
/// (#723): off unless the Security setting is on; neither direction asks;
/// off shows the risk note, and a key made while off has no biometry flag.
@MainActor
public final class DeviceKeyFaceIDSwitchModel {
    public private(set) var requiresFaceID: Bool
    public var showsRiskText: Bool { !requiresFaceID }
    public var createsWithoutFaceID: Bool { !requiresFaceID }
    public let riskText: String

    public init(requiresFaceID: Bool = false, kindName: String = "Face ID") {
        self.requiresFaceID = requiresFaceID
        riskText = BiometricTexts.riskNote(kindName: kindName)
    }

    public func setRequiresFaceID(_ on: Bool) {
        requiresFaceID = on
    }
}
