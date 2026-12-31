import Foundation
import ShinAuth
import ShinPairing
import XCTest
@testable import SettingsUI

final class MemoryBiometricStore: BiometricSettingsStore, @unchecked Sendable {
    var stored: StoredBiometricSettings
    var saves: [StoredBiometricValues] = []
    init(_ stored: StoredBiometricSettings) { self.stored = stored }
    func load() async -> StoredBiometricSettings { stored }
    func save(_ values: StoredBiometricValues) async -> Bool {
        saves.append(values)
        stored = .ok(values)
        return true
    }
}

final class BoolBox: @unchecked Sendable { var value = false }

final class Counter: @unchecked Sendable {
    var value = 0
    var items: [String] = []
}

@MainActor
final class SecuritySettingsModelTests: XCTestCase {
    private func makeModel(
        store: MemoryBiometricStore,
        confirm: @escaping @Sendable () async -> Bool
    ) -> SecuritySettingsModel {
        SecuritySettingsModel(store: store, confirm: confirm)
    }

    func testPolicyTextsSayWhatARestartDoes() {
        XCTAssertEqual(BiometricKeyPolicy.keepWhileOpen.uiLabel, "Keep unlocked while Shinphony is running")
        for policy in BiometricKeyPolicy.allCases {
            XCTAssertFalse(policy.uiDetail.isEmpty, "\(policy)")
        }
        XCTAssertEqual(BiometricTexts.restartNote,
                       "Asks again after Shinphony restarts or iOS closes it in the background.")
        XCTAssertTrue(BiometricKeyPolicy.keepWhileOpen.uiDetail.contains("Anyone who unlocks this iPhone"))
        XCTAssertTrue(BiometricTexts.policyFooter(kindName: "Face ID").contains("Passwords saved with Face ID ask each time."))
    }

    func testOneFaceIDIsDefaultWithTimeoutRow() async {
        let store = MemoryBiometricStore(.ok(StoredBiometricValues(enabled: true, policy: .oncePerUnlock)))
        let model = makeModel(store: store, confirm: { true })
        await model.load()
        XCTAssertTrue(model.settings.enabled)
        XCTAssertEqual(model.settings.policy, .oncePerUnlock)
        XCTAssertEqual(model.settings.windowMinutes, 15)
        XCTAssertEqual(BiometricTexts.windowLabel(minutes: 15), "15 minutes")
        XCTAssertEqual(BiometricTexts.windowLabel(minutes: 1), "1 minute")
    }

    func testChangeNoteShownOnceThenGone() async {
        let store = MemoryBiometricStore(.ok(StoredBiometricValues(enabled: true, policy: .oncePerUnlock)))
        let note = Counter()
        let seen = BoolBox()
        let model = SecuritySettingsModel(
            store: store, confirm: { true },
            loadChangeNoteSeen: { seen.value },
            markChangeNoteSeen: { seen.value = true; note.value += 1 })
        await model.load()
        XCTAssertTrue(model.showsChangeNote)
        let second = SecuritySettingsModel(
            store: store, confirm: { true },
            loadChangeNoteSeen: { seen.value },
            markChangeNoteSeen: { seen.value = true })
        await second.load()
        XCTAssertFalse(second.showsChangeNote)
    }

    func testKeepUnlockedNeedsFaceIDCancelKeepsOncePerUnlock() async {
        let store = MemoryBiometricStore(.ok(StoredBiometricValues(enabled: true, policy: .oncePerUnlock)))
        let allow = BoolBox()
        let model = makeModel(store: store, confirm: { allow.value })
        await model.load()
        let ok = await model.setPolicy(.keepWhileOpen)
        XCTAssertFalse(ok)
        XCTAssertEqual(model.settings.policy, .oncePerUnlock)
        allow.value = true
        let ok2 = await model.setPolicy(.keepWhileOpen)
        XCTAssertTrue(ok2)
        XCTAssertEqual(model.settings.policy, .keepWhileOpen)
        XCTAssertEqual(store.saves.last?.policy, .keepWhileOpen)
    }

    func testKeepOpenPageStores1_4Or8HoursAndSaved24ShowsAs8() async {
        let store = MemoryBiometricStore(.ok(StoredBiometricValues(
            enabled: true, policy: .keepWhileOpen, keepOpenHours: 24)))
        let model = makeModel(store: store, confirm: { true })
        await model.load()
        XCTAssertEqual(model.settings.keepOpenHours, 8, "a saved 24 hours shows as 8")
        XCTAssertEqual(BiometricChoices.keepOpenHours, [1, 4, 8])
        let kept8 = await model.setKeepOpenHours(8)
        XCTAssertTrue(kept8)
        XCTAssertEqual(model.settings.keepOpenHours, 8)
        XCTAssertEqual(store.saves.last?.keepOpenHours, 8)
        let kept1 = await model.setKeepOpenHours(1)
        XCTAssertTrue(kept1)
        XCTAssertEqual(BiometricTexts.keepOpenLabel(hours: model.settings.keepOpenHours), "1 hour")
    }

    func testTimeoutPageStoresMinutes() async {
        let store = MemoryBiometricStore(.ok(StoredBiometricValues(enabled: true, policy: .oncePerUnlock)))
        let model = makeModel(store: store, confirm: { true })
        await model.load()
        let win1 = await model.setWindowMinutes(1)
        XCTAssertTrue(win1)
        XCTAssertEqual(model.settings.windowMinutes, 1)
        XCTAssertEqual(store.saves.last?.windowMinutes, 1)
        XCTAssertEqual(Set(BiometricChoices.windowMinutes), [1, 5, 15, 60])
    }

    func testAlwaysAskStoredPerKey() async {
        let store = MemoryBiometricStore(.ok(StoredBiometricValues(enabled: true, policy: .oncePerUnlock)))
        let model = makeModel(store: store, confirm: { true })
        await model.load()
        let ask1 = await model.setAlwaysAsk(keyId: "key-1", on: true)
        XCTAssertTrue(ask1)
        XCTAssertTrue(model.settings.alwaysAsk.contains("key-1"))
        XCTAssertEqual(store.saves.last?.alwaysAsk, ["key-1"])
        let ask0 = await model.setAlwaysAsk(keyId: "key-1", on: false)
        XCTAssertTrue(ask0)
        XCTAssertTrue(model.settings.alwaysAsk.isEmpty)
    }

    func testPreviewPreferenceLatePrivacyCancelSaveReadback() {
        var persisted: Bool? = nil
        let model = PreviewPreferenceModel(savedHidden: false) { hidden in persisted = hidden }
        model.externalUpdate(hidden: true)
        XCTAssertTrue(model.draftHidden, "late-arriving privacy updates an untouched draft")
        model.save()
        XCTAssertEqual(persisted, true)
        XCTAssertTrue(model.savedHidden)
        model.setShowsPreviews(true)
        XCTAssertFalse(model.draftHidden)
        model.cancel()
        XCTAssertTrue(model.draftHidden)
        XCTAssertTrue(model.savedHidden)
        model.setShowsPreviews(true)
        model.save()
        XCTAssertEqual(persisted, false)
        XCTAssertFalse(model.savedHidden, "persisted readback")
    }

    func testPasswordConsentHasNoDefaultAndCancelStoresNothing() {
        let model = PasswordConsentModel()
        let commits = Counter()
        XCTAssertNil(model.choice, "no default choice")
        XCTAssertFalse(model.canConfirm)
        model.choose(.keepProtected)
        XCTAssertTrue(model.canConfirm)
        model.cancel()
        XCTAssertNil(model.choice)
        XCTAssertFalse(model.confirm { _ in commits.value += 1 })
        XCTAssertEqual(commits.value, 0, "Cancel keeps choices ineffective: nothing stored")
        model.choose(.remove)
        XCTAssertTrue(model.confirm { choice in
            commits.value += 1
            commits.items.append(choice == .remove ? "remove" : "keep")
        })
        XCTAssertEqual(commits.items, ["remove"])
    }

    /// #723: the device-key setup switch starts off and shows the risk; neither direction asks.
    func testNewKeySwitchStartsOffAndNeverAsks() {
        let model = DeviceKeyFaceIDSwitchModel()
        XCTAssertFalse(model.requiresFaceID)
        XCTAssertTrue(model.showsRiskText)
        XCTAssertTrue(model.createsWithoutFaceID)
        XCTAssertEqual(model.riskText, BiometricTexts.riskNote(kindName: "Face ID"))
        model.setRequiresFaceID(true)
        XCTAssertTrue(model.requiresFaceID)
        XCTAssertFalse(model.showsRiskText)
        XCTAssertFalse(model.createsWithoutFaceID)
        model.setRequiresFaceID(false)
        XCTAssertFalse(model.requiresFaceID, "turning it off needs no Face ID")
        XCTAssertTrue(model.showsRiskText)
    }

    func testNewKeySwitchFollowsTheSecuritySetting() {
        XCTAssertTrue(DeviceKeyFaceIDSwitchModel(requiresFaceID: true).requiresFaceID)
        XCTAssertFalse(DeviceKeyFaceIDSwitchModel(requiresFaceID: false).requiresFaceID)
    }

    func testRiskNoteSaysWhatOffMeans() {
        XCTAssertEqual(
            BiometricTexts.riskNote(kindName: "Face ID"),
            "Without Face ID, anyone holding your unlocked iPhone can open Shinphony and connect with your keys. "
                + "Device keys never leave this iPhone. For more protection, turn this on, or lock "
                + "the app with iOS (touch and hold the icon › Require Face ID).")
        XCTAssertFalse(BiometricTexts.riskNote(kindName: "Face ID").contains("backup"),
                       "round 2 (2): no absolute backup claim (older saved items keep their accessibility)")
    }

    /// #723: a fresh install reads Face ID off and the footer carries the risk note; on, the note is gone.
    func testFreshSecurityPageIsOffWithRiskFooter() async {
        let store = MemoryBiometricStore(.absent)
        let model = makeModel(store: store, confirm: { XCTFail("never asks"); return false })
        await model.load()
        XCTAssertFalse(model.settings.enabled)
        XCTAssertTrue(model.showsRiskNote)
        XCTAssertEqual(model.footerText(kindName: "Face ID"), BiometricTexts.riskNote(kindName: "Face ID"))
        XCTAssertTrue(store.saves.isEmpty, "loading writes nothing")
    }

    func testTurningFaceIDOnAndOffAsksNothing() async {
        let store = MemoryBiometricStore(.absent)
        let asks = Counter()
        let model = makeModel(store: store, confirm: { asks.value += 1; return false })
        await model.load()
        let on = await model.setEnabled(true)
        XCTAssertTrue(on)
        XCTAssertTrue(model.settings.enabled)
        XCTAssertFalse(model.showsRiskNote)
        XCTAssertFalse(model.footerText(kindName: "Face ID")?.contains("Without Face ID") ?? false)
        let off = await model.setEnabled(false)
        XCTAssertTrue(off)
        XCTAssertFalse(model.settings.enabled)
        XCTAssertTrue(model.showsRiskNote)
        XCTAssertEqual(asks.value, 0, "neither direction asks for Face ID")
        XCTAssertEqual(store.saves.map(\.enabled), [true, false])
    }

    func testStoredOnSurvivesAndMigratedKeepUnlockedMapsUnchanged() async {
        let store = MemoryBiometricStore(.ok(StoredBiometricValues(enabled: true, policy: .keepWhileOpen,
                                                                   keepOpenHours: 4)))
        let model = makeModel(store: store, confirm: { true })
        await model.load()
        XCTAssertTrue(model.settings.enabled)
        XCTAssertEqual(model.settings.policy, .keepWhileOpen)
        XCTAssertEqual(model.settings.keepOpenHours, 4)
        XCTAssertFalse(model.showsRiskNote)
        XCTAssertTrue(store.saves.isEmpty)
    }

    func testFailedReadOnlyCheckClearsClaimsAndNeverInstalls() async {
        let installs = Counter()
        let model = HookSetupModel(
            initialStatus: HookStatus(.ready),
            check: { throw NSError(domain: "test", code: 1) },
            install: { _ in installs.value += 1; return HookStatus(.ready) })
        await model.retry()
        XCTAssertEqual(installs.value, 0, "a failed read-only check never installs")
        XCTAssertFalse(model.status.usable, "current claims cleared")
        XCTAssertNotNil(model.errorMessage)
    }

    func testManualHelperSetupCannotBeDuplicatedWhilePending() async {
        let installs = Counter()
        final class Gate: @unchecked Sendable { var release: (() -> Void)? }
        let gate = Gate()
        let model = HookSetupModel(
            initialStatus: HookStatus(.notDetected),
            check: { HookStatus(.notDetected) },
            install: { _ in
                installs.value += 1
                await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                    gate.release = { c.resume() }
                }
                return HookStatus(.ready)
            })
        model.requestInstall()
        let task = Task { await model.confirmInstall() }
        try? await Task.sleep(nanoseconds: 50_000_000)
        model.requestInstall()
        XCTAssertEqual(installs.value, 1, "duplicate blocked while pending")
        gate.release?()
        await task.value
        XCTAssertEqual(installs.value, 1)
    }

    func testStaleSecurityReadCannotReplaceCurrentSummary() {
        let bound = TargetBoundSecuritySummary()
        bound.retarget("old-target")
        let oldGen = bound.beginLoad(for: "old-target")
        bound.retarget("current-target")
        let newGen = bound.beginLoad(for: "current-target")
        bound.completeLoad(generation: newGen, for: "current-target",
                           summary: HostSecuritySummary(title: "SSH login", status: "Cleanup pending"))
        bound.completeLoad(generation: oldGen, for: "old-target",
                           summary: HostSecuritySummary(title: "SSH login", status: "Ready"))
        XCTAssertEqual(bound.summary?.status, "Cleanup pending")
        XCTAssertEqual(bound.target, "current-target")
    }

    func testCleanupStatusReachableWithoutBiometricsAndTargetBound() {
        let match = TargetBoundSecuritySummary.boundSummary(targetMatches: true, phaseRevoked: true, supported: false)
        XCTAssertEqual(match.status, "Cleanup pending")
        XCTAssertEqual(match.title, "SSH login")
        let other = TargetBoundSecuritySummary.boundSummary(targetMatches: false, phaseRevoked: true, supported: false)
        XCTAssertEqual(other.status, "Not supported")
    }

    func testHelperFailureDoesNotGateFreeCleanup() {
        let bound = TargetBoundSecuritySummary.boundSummary(targetMatches: true, phaseRevoked: true, supported: true)
        XCTAssertEqual(bound.status, "Cleanup pending", "cleanup reachable regardless of helper state")
    }

    func testCompatibleOlderHelperReturnsWithoutForcedUpdate() {
        let model = HookSetupModel(
            prerequisite: true,
            initialStatus: HookStatus(.updateAvailable, setupSupported: true),
            check: { HookStatus(.ready) },
            install: { _ in HookStatus(.ready) })
        XCTAssertTrue(model.offersContinue)
        XCTAssertNil(model.primaryAction, "no forced update when a compatible older helper can return")
    }

    func testDeletingComputerRevokesKeyAndEndsOnlyItsLiveActivity() async {
        let ended = Counter()
        let revoked = Counter()
        let model = DeleteComputerModel(
            liveActivity: { LiveActivityReference(activityId: "a1", hostId: "stale") },
            hasDeviceKey: { _ in true },
            revoke: { _ in revoked.value += 1 },
            endLiveActivity: { _ in ended.value += 1 })
        await model.delete(hostId: "stale")
        XCTAssertEqual(ended.value, 1)
        XCTAssertEqual(revoked.value, 1)
    }

    func testLiveActivityForAnotherHostIsLeftAlone() async {
        let ended = Counter()
        let revoked = Counter()
        let model = DeleteComputerModel(
            liveActivity: { LiveActivityReference(activityId: "a1", hostId: "other-host") },
            hasDeviceKey: { _ in false },
            revoke: { _ in revoked.value += 1 },
            endLiveActivity: { _ in ended.value += 1 })
        await model.delete(hostId: "stale")
        XCTAssertEqual(ended.value, 0, "another host's Live Activity is left alone")
    }

    func testDeletingServerEndsLiveActivityFollowingIt() async {
        let ended = Counter()
        let model = DeleteComputerModel(
            liveActivity: { LiveActivityReference(activityId: "activity-1", hostId: "host-1") },
            hasDeviceKey: { _ in false },
            revoke: { _ in },
            endLiveActivity: { id in ended.items.append(id) })
        await model.delete(hostId: "host-1")
        XCTAssertEqual(ended.items, ["activity-1"])
    }

    func testSessionPolicyUsesRealPolicyWithoutInstallingHelper() {
        let events = Counter()
        let allowed = HostSessionsPolicyModel(
            onChoose: { events.items.append("choose") },
            onConnection: { events.items.append("connection") })
        XCTAssertTrue(events.items.isEmpty, "nothing fires on init")
        XCTAssertTrue(allowed.allowsMultiplexers)
        allowed.activateMain()
        allowed.activateConnection()
        XCTAssertEqual(events.items, ["choose", "connection"])
    }

    func testSavedHostSettingsResolveCurrentProfileAndHandleRemoval() {
        var saved: SavedComputerRef? = SavedComputerRef(id: "a", name: "Saved A")
        let calls = Counter()
        let resolved = LockedRefs()
        let model = PerComputerSettingsModel(hostId: "a", resolve: { saved }) { action, ref in
            calls.value += 1
            resolved.append("\(action.rawValue):\(ref.name)")
        }
        saved = SavedComputerRef(id: "a", name: "Current A")
        XCTAssertEqual(model.displayedName, "Current A")
        for action in PerComputerAction.allCases { model.activate(action) }
        XCTAssertEqual(calls.value, 5)
        XCTAssertTrue(resolved.items.allSatisfy { $0.hasSuffix(":Current A") }, resolved.items.joined(separator: ","))
        saved = nil
        XCTAssertEqual(model.displayedName, "This host is no longer saved.")
        XCTAssertTrue(model.isRemoved)
        model.activate(.sshLogin)
        XCTAssertEqual(calls.value, 5, "removed host has no actions")
    }

    func testPhoneSettingsReadOnlyNavigatesToExactHost() {
        var settingsOpened = 0
        var selected: String? = nil
        let model = PhoneSettingsModel(
            hosts: [PhoneHostRef(id: "host-1", name: "Test host")],
            permissionText: "Not allowed",
            onSystemSettings: { settingsOpened += 1 },
            onHost: { selected = $0 })
        XCTAssertEqual(settingsOpened, 0)
        model.tapPermission()
        XCTAssertEqual(settingsOpened, 1)
        model.tapHost(id: "host-1")
        XCTAssertEqual(selected, "host-1")
    }

    func testEmptyPhoneHostListExplainsNextStep() {
        let model = PhoneSettingsModel(
            hosts: [], permissionText: "Not allowed",
            onSystemSettings: {}, onHost: { _ in })
        XCTAssertTrue(model.isEmpty)
        XCTAssertTrue(model.emptyText.contains("Add a host first"), model.emptyText)
    }
}

final class LockedRefs: @unchecked Sendable {
    var items: [String] = []
    func append(_ item: String) { items.append(item) }
}
