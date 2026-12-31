import Foundation
import ShinL10n
import ShinNotify
import XCTest
@testable import SettingsUI

@MainActor
final class NotificationSettingsModelTests: XCTestCase {
    final class Recorder: @unchecked Sendable {
        var permissionRequests = 0
        var registrations = 0
        var invites: [String] = []
        var pairs = 0
        var revokes: [String] = []
        var disables = 0
        var installs = 0
        var installedHosts: [String] = []
        var installResets: [Bool] = []
        var checks = 0
        var checkedHosts: [String] = []
        var buy = 0
        var openSettings = 0
        var popHome = 0
        var helperSetup = 0
        var copied: [String] = []
        var otherPairingsOpened: [String] = []
        var permissionGranted = true
        var permissionDeniedNowValue = false
        var checkResult: () throws -> String = { "Setup complete" }
        var installResult: () throws -> String? = { nil }
        var installGate: (@Sendable (String) async -> Void)?
        var helperReadyValue = true
    }

    private func makeModel(
        recorder: Recorder,
        freeTier: Bool = false,
        hasPro: Bool = true,
        requiresInvitation: Bool = false,
        configured: Bool = false,
        hasCredentials: Bool = false,
        autoStart: Bool = false,
        hosts: [NotificationHostInput] = [NotificationHostInput(id: "demo-host", name: "Demo host")],
        statuses: [String: NotificationHostStatus] = [:]
    ) -> NotificationSettingsModel {
        let task = NotificationBackgroundSetupTask()
        let actions = NotificationSettingsActions(
            requestPermission: { recorder.permissionRequests += 1; return recorder.permissionGranted },
            permissionDeniedNow: { recorder.permissionDeniedNowValue },
            registerDevice: { invite in recorder.registrations += 1; recorder.invites.append(invite) },
            pair: { _ in recorder.pairs += 1; return "paircode-secret-bbbbbbbbbbbbbbbbbbbbbbbbb" },
            revokeHost: { recorder.revokes.append($0) },
            disableDevice: { recorder.disables += 1 },
            install: { _, reset, progress in
                recorder.installs += 1
                recorder.installResets.append(reset)
                progress("Pairing securely over SSH…")
                if let gate = recorder.installGate { await gate("x") }
                return try recorder.installResult()
            },
            checkHost: { _ in recorder.checks += 1; return try recorder.checkResult() },
            helperReady: { _ in recorder.helperReadyValue },
            onHelperSetup: { _ in recorder.helperSetup += 1 },
            onBuy: { recorder.buy += 1 },
            onOpenSystemSettings: { recorder.openSettings += 1 },
            onPopHome: { recorder.popHome += 1 },
            copyPairingCode: { recorder.copied.append($0) },
            onOtherPairings: { recorder.otherPairingsOpened.append($0) }
        )
        return NotificationSettingsModel(
            hosts: hosts, freeTier: freeTier, hasPro: hasPro,
            requiresInvitation: requiresInvitation, configured: configured,
            hasCredentials: hasCredentials, autoStart: autoStart,
            initialStatuses: statuses, actions: actions, setupTask: task)
    }


    func testDeniedPermissionSendsNoRegistrationAndShowsActionableMessage() async {
        let recorder = Recorder(); recorder.permissionGranted = false
        let model = makeModel(recorder: recorder, hasPro: true)
        let enabled = await model.enableNotifications(invite: "")
        XCTAssertFalse(enabled)
        XCTAssertEqual(recorder.permissionRequests, 1)
        XCTAssertEqual(recorder.registrations, 0, "denied permission sends no registration")
        XCTAssertEqual(model.deviceMessage, notificationDeniedMessage)
        XCTAssertTrue(model.deviceMessage.contains("iOS Settings"))
        XCTAssertTrue(model.showsOpenSystemSettings)
        model.openSystemSettings()
        XCTAssertEqual(recorder.openSettings, 1)
        recorder.permissionDeniedNowValue = false
        await model.refreshPermissionDenied()
        XCTAssertFalse(model.permissionDenied, "returning from Settings with permission granted clears the denied state")
        XCTAssertFalse(model.showsOpenSystemSettings)
    }

    func testFreeUserPromptedToBuyMakesNoPermissionOrRelayCall() async {
        let recorder = Recorder()
        let model = makeModel(recorder: recorder, freeTier: false, hasPro: false)
        XCTAssertTrue(model.showsPurchasePrompt)
        await model.enableNotifications(invite: "")
        _ = await model.requestSetup(hostId: "demo-host")
        XCTAssertEqual(recorder.buy, 2)
        XCTAssertEqual(recorder.permissionRequests, 0)
        XCTAssertEqual(recorder.registrations, 0)
        XCTAssertEqual(recorder.installs, 0)
        XCTAssertEqual(recorder.pairs, 0)
    }

    func testRunningSetupNeverStartsSecondInstall() async {
        let recorder = Recorder()
        let gate = Gate()
        recorder.installGate = { _ in await gate.wait() }
        let model = makeModel(recorder: recorder, configured: true, hasCredentials: true,
                              statuses: ["demo-host": .ready])
        let first = Task { await model.confirmSetup(hostId: "demo-host") }
        await waitUntil { recorder.installs == 1 }
        await waitUntil { model.status(for: "demo-host") == .running(detail: "Pairing securely over SSH…") }
        _ = await model.requestSetup(hostId: "demo-host")
        await model.confirmSetup(hostId: "demo-host")
        XCTAssertEqual(recorder.installs, 1, "running setup exposes progress, never a second install")
        gate.open()
        await first.value
    }

    func testProPairAndRevokeNeverExposeOwnerOrCodeInVisibleText() async {
        let recorder = Recorder()
        let model = makeModel(recorder: recorder, hasPro: true)
        let enabledOK = await model.enableNotifications(invite: "")
        XCTAssertTrue(enabledOK)
        await model.pair(hostId: "demo-host")
        XCTAssertEqual(recorder.pairs, 1)
        XCTAssertTrue(model.canCopyPairingCode)
        model.copyPairingCode(hostId: "demo-host")
        XCTAssertEqual(recorder.copied.count, 1)
        for text in model.allVisibleText {
            XCTAssertFalse(text.contains("paircode-secret"), "pairing code stays hidden: \(text)")
            XCTAssertFalse(text.contains(String(repeating: "a", count: 43)), "owner credential never shown")
        }
        await model.revoke(hostId: "demo-host")
        XCTAssertEqual(recorder.revokes, ["demo-host"])
        XCTAssertFalse(model.canCopyPairingCode)
        XCTAssertEqual(recorder.registrations, 1)
    }


    func testBackgroundWorkOutlivesListenersAndDuplicateStartOnSameHostIsIgnoredWhileDistinctHostRuns() async {
        let task = NotificationBackgroundSetupTask()
        let gate = Gate()
        var calls = 0
        let token = task.addListener {}
        let done = Task {
            await task.start(hostId: "host", hostName: "Devbox") { _, progress in
                calls += 1
                progress("Uploading")
                await gate.wait()
                return "Server accepted setup"
            }
        }
        await waitUntil { calls == 1 }
        task.removeListener(token)
        await task.start(hostId: "host", hostName: "Devbox") { _, _ in calls += 1; return nil }
        XCTAssertEqual(calls, 1, "duplicate start for the same running host is ignored")
        await task.start(hostId: "other", hostName: "Other") { _, _ in calls += 1; return nil }
        XCTAssertEqual(calls, 2, "distinct host setup runs concurrently without being blocked by another host")
        XCTAssertTrue(task.running)
        gate.open()
        await done.value
        XCTAssertFalse(task.running)
    }

    func testBackgroundErrorStaysAvailableWithoutThrowing() async {
        let task = NotificationBackgroundSetupTask()
        await task.start(hostId: "host", hostName: "Devbox") { _, _ in
            throw NotificationInstallError(code: "existing_codex_notify")
        }
        XCTAssertTrue(task.failed)
        XCTAssertFalse(task.running)
        XCTAssertEqual(task.failureCode, "existing_codex_notify")
        XCTAssertTrue(task.message?.contains("existing_codex_notify") == true)
    }


    func testFreeTierSetsUpWithoutProAndShowsNoPurchasePrompt() async {
        let recorder = Recorder()
        let model = makeModel(recorder: recorder, freeTier: true, hasPro: false)
        XCTAssertFalse(model.showsPurchasePrompt)
        XCTAssertTrue(model.allowed)
        let outcome = await model.requestSetup(hostId: "demo-host")
        XCTAssertEqual(outcome, .needsConsent)
        await model.confirmSetup(hostId: "demo-host")
        XCTAssertEqual(recorder.installs, 1)
        XCTAssertEqual(recorder.buy, 0)
        XCTAssertEqual(model.status(for: "demo-host"), .ready)
    }

    func testNormalFreeEntryHasPurchaseActionAndPreservesHostOnReturn() async {
        let recorder = Recorder()
        let model = makeModel(recorder: recorder, freeTier: false, hasPro: false)
        XCTAssertTrue(model.showsPurchasePrompt)
        model.activatePurchasePrompt()
        XCTAssertEqual(recorder.buy, 1)
        XCTAssertEqual(recorder.permissionRequests, 0)
        model.refreshEntitlement(hasPro: true)
        XCTAssertFalse(model.showsPurchasePrompt)
        XCTAssertEqual(model.hosts.map(\.id), ["demo-host"])
        XCTAssertEqual(recorder.permissionRequests, 0)
        XCTAssertEqual(recorder.registrations, 0)
    }

    func testPublicProSetupHasNoInvitationFieldAndRequiresExplicitEnable() async {
        let recorder = Recorder()
        let model = makeModel(recorder: recorder, hasPro: true, requiresInvitation: false)
        XCTAssertFalse(model.showsInvitationField)
        XCTAssertEqual(recorder.registrations, 0, "explicit enable required; nothing on load")
        let enabledOK = await model.enableNotifications(invite: "")
        XCTAssertTrue(enabledOK)
        XCTAssertEqual(recorder.invites, [""])
        XCTAssertTrue(model.configured)
    }

    func testPendingSetupKeepsInvitationRetryAndCleanupWithoutExposingPairing() async {
        let recorder = Recorder()
        let model = makeModel(recorder: recorder, hasPro: true, requiresInvitation: true,
                              configured: false, hasCredentials: true)
        XCTAssertTrue(model.showsInvitationField)
        XCTAssertFalse(model.canPair(hostId: "demo-host"))
        await model.disableDevice()
        XCTAssertEqual(recorder.disables, 1)
        XCTAssertFalse(model.hasCredentials)
    }

    func testRefundRemovesSetupActionsButPreservesDisableAndCleanup() async {
        let recorder = Recorder()
        let model = makeModel(recorder: recorder, freeTier: false, hasPro: true,
                              configured: true, hasCredentials: true,
                              statuses: ["demo-host": .ready])
        model.refreshEntitlement(hasPro: false)
        XCTAssertFalse(model.canSetup(hostId: "demo-host"))
        XCTAssertFalse(model.canPair(hostId: "demo-host"))
        XCTAssertTrue(model.canDisableDevice)
        await model.disableDevice()
        XCTAssertEqual(recorder.disables, 1)
        XCTAssertFalse(model.hasCredentials)
    }

    func testRegisteredIsNotReadyCheckCompletionReplacesSetupAndRefundClearsReady() async {
        let recorder = Recorder()
        let model = makeModel(recorder: recorder, hasPro: true, configured: true, hasCredentials: true)
        XCTAssertNotEqual(model.status(for: "demo-host"), .ready)
        XCTAssertTrue(model.canSetup(hostId: "demo-host"))
        await model.checkHostStatus(hostId: "demo-host")
        XCTAssertEqual(model.status(for: "demo-host"), .ready)
        XCTAssertFalse(model.canSetup(hostId: "demo-host"), "check completion replaces setup")
        model.refreshEntitlement(hasPro: false)
        XCTAssertNotEqual(model.status(for: "demo-host"), .ready, "refund clears ready")
        XCTAssertTrue(model.showsPurchasePrompt)
    }


    func testStatusPollShowsHostFailureReasonNotConnectionHint() async {
        let recorder = Recorder()
        recorder.checkResult = { throw NotificationInstallError(code: "codex_config_changed") }
        let model = makeModel(recorder: recorder, configured: true, hasCredentials: true)
        await model.checkHostStatus(hostId: "demo-host")
        let status = model.status(for: "demo-host")
        guard case .failed(let detail) = status else { return XCTFail("expected failed, got \(status)") }
        XCTAssertTrue(detail.contains("Codex settings on this host changed"), detail)
        XCTAssertFalse(detail.contains("Unable to refresh host progress"))
        XCTAssertEqual(status.headline, "Needs attention")
    }

    func testFreshHostReadsNotSetUpNotFailure() async {
        let recorder = Recorder()
        recorder.checkResult = { throw NotificationInstallError(code: "service_not_configured") }
        let model = makeModel(recorder: recorder, configured: true, hasCredentials: true)
        await model.checkHostStatus(hostId: "demo-host")
        XCTAssertEqual(model.status(for: "demo-host"), .notSetUp)
        XCTAssertEqual(model.status(for: "demo-host").headline, "Not set up")
        XCTAssertFalse(model.allVisibleText.joined(separator: " ").contains("service_not_configured"))
        XCTAssertTrue(model.canSetup(hostId: "demo-host"))
    }

    func testInstalledHookRefusingFolderPointsToHookSetup() {
        for code in ["unsafe_state_directory", "unsafe_state_directory_acl",
                     "credentials_unsafe_acl", "credentials_unsafe_owner",
                     "unsafe_remote_path_state", "unsafe_path_or_permissions"] {
            let text = notificationInstallErrorMessage(code: code)
            XCTAssertTrue(text.contains("Set up Hook"), "\(code): \(text)")
            XCTAssertFalse(text.contains("did not finish"), code)
        }
        XCTAssertTrue(notificationInstallErrorMessage(code: "unsupported_platform").contains("not supported"))
        XCTAssertTrue(notificationInstallErrorMessage(code: "host_download_failed").contains("could not download"))
        XCTAssertTrue(notificationInstallErrorMessage(code: "no_supported_agents").contains("No supported agent"))
    }

    func testQueuedSetupStaysDistinctFromCompletion() async {
        let recorder = Recorder()
        recorder.installResult = { "The server has accepted setup. You can leave this page." }
        let model = makeModel(recorder: recorder, configured: true, hasCredentials: true)
        await model.confirmSetup(hostId: "demo-host")
        guard case .queued(let detail) = model.status(for: "demo-host") else {
            return XCTFail("queued expected, got \(model.status(for: "demo-host"))")
        }
        XCTAssertTrue(detail.contains("accepted setup"))
        XCTAssertNotEqual(model.status(for: "demo-host"), .ready)
    }

    func testHostProgressRefreshesOnlyInForegroundAndStopsAtCompletion() async {
        let recorder = Recorder()
        var reads = 0
        recorder.checkResult = {
            reads += 1
            return reads == 1 ? "Installation in progress: Downloading on the server" : "Setup complete"
        }
        let model = makeModel(recorder: recorder, configured: true, hasCredentials: true,
                              statuses: ["demo-host": .running(detail: "x")])
        model.isForeground = false
        await model.refreshHostProgress(hostId: "demo-host")
        XCTAssertEqual(reads, 0, "no refresh in background")
        model.isForeground = true
        await model.refreshHostProgress(hostId: "demo-host")
        XCTAssertEqual(reads, 1)
        guard case .running(let detail) = model.status(for: "demo-host") else {
            return XCTFail("running expected")
        }
        XCTAssertTrue(detail.contains("Downloading on the server"))
        await model.refreshHostProgress(hostId: "demo-host")
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(model.status(for: "demo-host"), .ready)
        await model.refreshHostProgress(hostId: "demo-host")
        XCTAssertEqual(reads, 2, "polling stops at completion")
    }


    func testAutomaticSetupAsksConsentKeepsCodeHiddenAndReportsAgentRestart() async {
        let recorder = Recorder()
        let model = makeModel(recorder: recorder, configured: true, hasCredentials: true)
        let outcome = await model.requestSetup(hostId: "demo-host")
        XCTAssertEqual(outcome, .needsConsent)
        XCTAssertEqual(recorder.installs, 0, "consent first")
        XCTAssertEqual(NotificationSettingsModel.setupConsentTitle(hostName: "Demo host"), "Set up Demo host?")
        XCTAssertTrue(NotificationSettingsModel.setupConsentMessage.contains("6 terminal lines"))
        await model.confirmSetup(hostId: "demo-host")
        XCTAssertEqual(recorder.installs, 1)
        XCTAssertEqual(model.status(for: "demo-host"), .ready)
        XCTAssertTrue(model.deviceMessage.contains("new agent session") || model.allVisibleText.joined(separator: " ").contains("new agent session"))
        XCTAssertFalse(model.allVisibleText.joined(separator: " ").contains("paircode-secret"))
        XCTAssertFalse(model.canCopyPairingCode, "automatic setup shows no pairing code to copy")
    }

    func testRetrySetupStaysOnPageAndShowsProgressThere() async {
        let recorder = Recorder()
        recorder.installResult = { throw NotificationInstallError(code: "unsafe_state_directory") }
        let model = makeModel(recorder: recorder, configured: true, hasCredentials: true)
        await model.confirmSetup(hostId: "demo-host")
        guard case .failed = model.status(for: "demo-host") else { return XCTFail("failed expected") }
        let popsAfterFailure = recorder.popHome
        let gate = Gate()
        recorder.installGate = { _ in await gate.wait() }
        recorder.installResult = { nil }
        let retry = Task { await model.confirmSetup(hostId: "demo-host") }
        await waitUntil { recorder.installs == 2 }
        await waitUntil { if case .running = model.status(for: "demo-host") { true } else { false } }
        XCTAssertEqual(recorder.popHome, popsAfterFailure, "retry stays on the page")
        guard case .running(let detail) = model.status(for: "demo-host") else { return XCTFail("progress expected") }
        XCTAssertFalse(detail.isEmpty)
        XCTAssertFalse(model.canSetup(hostId: "demo-host"), "no second install while running")
        gate.open()
        await retry.value
        XCTAssertEqual(model.status(for: "demo-host"), .ready)
    }

    func testRetryingReconciliationFailureResetsThisPhonesPairing() async {
        let recorder = Recorder()
        recorder.installResult = { throw NotificationInstallError(code: "pairing_needs_reconciliation") }
        let model = makeModel(recorder: recorder, configured: true, hasCredentials: true)
        await model.confirmSetup(hostId: "demo-host")
        XCTAssertEqual(model.setupTask.failureCode, "pairing_needs_reconciliation")
        recorder.installResult = { nil }
        await model.confirmSetup(hostId: "demo-host")
        XCTAssertEqual(recorder.installResets, [false, true])
    }

    func testSetupStaysOnPageAndSurvivesReopeningItsRoute() async {
        let recorder = Recorder()
        let gate = Gate()
        recorder.installGate = { _ in await gate.wait() }
        recorder.installResult = { "Server accepted setup" }
        let model = makeModel(recorder: recorder, configured: true, hasCredentials: true)
        let running = Task { await model.confirmSetup(hostId: "demo-host") }
        await waitUntil { recorder.installs == 1 }
        XCTAssertEqual(recorder.popHome, 0, "fresh setup stays on the page instead of dismissing Settings")
        model.detachFromSetupTask()
        gate.open()
        await running.value
        XCTAssertTrue(model.setupTask.message?.contains("accepted") == true, "background work outlives the route")
        let reopened = NotificationSettingsModel(
            hosts: [NotificationHostInput(id: "demo-host", name: "Demo host")],
            freeTier: false, hasPro: true, requiresInvitation: false,
            configured: true, hasCredentials: true,
            actions: NotificationSettingsActions(), setupTask: model.setupTask)
        XCTAssertEqual(reopened.status(for: "demo-host"), .queued(detail: "Server accepted setup"))
        XCTAssertTrue(reopened.allVisibleText.joined(separator: " ").contains("accepted"))
    }

    func testAutoStartRunsSetupWithoutConfirmationDialog() async {
        let recorder = Recorder()
        let model = makeModel(recorder: recorder, configured: true, hasCredentials: true, autoStart: true)
        await model.startAutoSetupIfNeeded(hostId: "demo-host")
        XCTAssertEqual(recorder.installs, 1)
        XCTAssertEqual(model.status(for: "demo-host"), .ready)
    }

    func testAutoStartWaitsBehindProGate() async {
        let recorder = Recorder()
        let model = makeModel(recorder: recorder, freeTier: false, hasPro: false,
                              configured: true, hasCredentials: true, autoStart: true)
        await model.startAutoSetupIfNeeded(hostId: "demo-host")
        XCTAssertEqual(recorder.installs, 0)
        XCTAssertTrue(model.showsPurchasePrompt)
        XCTAssertEqual(recorder.permissionRequests, 0)
    }

    func testOfflineHelperReturnsToSameConsentWithoutPairingAutomatically() async {
        let recorder = Recorder()
        recorder.helperReadyValue = false
        let model = makeModel(recorder: recorder, configured: true, hasCredentials: true)
        let outcome = await model.requestSetup(hostId: "demo-host")
        XCTAssertEqual(outcome, .helperSetup)
        XCTAssertEqual(recorder.helperSetup, 1)
        XCTAssertEqual(recorder.installs, 0)
        XCTAssertEqual(recorder.pairs, 0)
        XCTAssertEqual(recorder.permissionRequests, 0)
        recorder.helperSetup = 0
        let second = await model.requestSetup(hostId: "demo-host")
        XCTAssertEqual(second, .helperSetup)
        XCTAssertEqual(recorder.installs, 0)
        recorder.helperReadyValue = true
        let third = await model.requestSetup(hostId: "demo-host")
        XCTAssertEqual(third, .needsConsent)
        XCTAssertEqual(model.awaitingConsentHostId, "demo-host")
        model.cancelConsent(hostId: "demo-host")
        XCTAssertNil(model.awaitingConsentHostId)
        XCTAssertEqual(recorder.installs, 0)
    }

    func testOlderHookShowsUpdateMessage() {
        let recorder = Recorder()
        let model = makeModel(recorder: recorder, configured: true, hasCredentials: true)
        XCTAssertFalse(model.showsOlderHookCaption)
        model.e2eSupported = false
        XCTAssertTrue(model.showsOlderHookCaption)
        XCTAssertEqual(olderHookE2ECaption, "Update Hook to encrypt notifications.")
    }

    func testOtherPairingsRowShowsCountAndOpensSheetAction() async {
        let recorder = Recorder()
        let model = makeModel(recorder: recorder, configured: true, hasCredentials: true)
        XCTAssertEqual(model.otherPairingsCount(for: "demo-host"), 0, "no list from the computer: no row")
        model.activateOtherPairings(hostId: "demo-host")
        XCTAssertEqual(recorder.otherPairingsOpened, [])
        model.otherPairingsCounts["demo-host"] = 2
        XCTAssertEqual(model.otherPairingsCount(for: "demo-host"), 2)
        model.activateOtherPairings(hostId: "demo-host")
        XCTAssertEqual(recorder.otherPairingsOpened, ["demo-host"])
    }

    func testLiveActivityLinesCaptionIsFinalCopy() {
        XCTAssertEqual(liveActivityLinesCaption, "Shows recent output on the Lock Screen. That output is sent unencrypted.")
    }

    func testLocalNetworkDeniedInstallErrorReturnsLocalizedGuidance() {
        let message = notificationInstallErrorMessage(code: "local_network_denied")
        XCTAssertFalse(message.isEmpty)
        XCTAssertNotEqual(message, L10n.Settings.errCode("local_network_denied"))
        XCTAssertEqual(message, "\(L10n.Wiring.localNetworkOff)\n\(L10n.Wiring.localNetworkNextStep)")
    }

    func testFirstTimeConfirmSetupDoesNotPopHomeOnImmediateLocalNetworkDeniedAndHidesRawCode() async {
        let recorder = Recorder()
        let actions = NotificationSettingsActions(
            install: { _, _, _ in
                recorder.installs += 1
                throw NotificationInstallError(code: "local_network_denied")
            },
            onPopHome: { recorder.popHome += 1 }
        )
        let model = NotificationSettingsModel(
            hosts: [NotificationHostInput(id: "demo-host", name: "Demo host")],
            freeTier: false, hasPro: true, requiresInvitation: false,
            configured: true, hasCredentials: true,
            actions: actions)

        await model.confirmSetup(hostId: "demo-host")

        XCTAssertEqual(recorder.installs, 1)
        XCTAssertEqual(recorder.popHome, 0, "immediate local_network_denied before progress must keep user on settings page")
        let expected = "\(L10n.Wiring.localNetworkOff)\n\(L10n.Wiring.localNetworkNextStep)"
        XCTAssertEqual(model.status(for: "demo-host"), .failed(detail: expected))
        XCTAssertEqual(model.deviceMessage, expected)
        XCTAssertFalse(model.deviceMessage.contains("local_network_denied"))
    }

    func testFirstTimeConfirmSetupNeverPopsHomeAcrossProgressUpdates() async {
        let recorder = Recorder()
        let beforeProgress = Gate()
        let afterProgress = Gate()
        let actions = NotificationSettingsActions(
            install: { _, _, progress in
                recorder.installs += 1
                await beforeProgress.wait()
                progress("Step 1")
                progress("Step 2")
                await afterProgress.wait()
                return nil
            },
            onPopHome: { recorder.popHome += 1 }
        )
        let model = NotificationSettingsModel(
            hosts: [NotificationHostInput(id: "demo-host", name: "Demo host")],
            freeTier: false, hasPro: true, requiresInvitation: false,
            configured: true, hasCredentials: true,
            actions: actions)

        let task = Task { await model.confirmSetup(hostId: "demo-host") }
        await waitUntil { recorder.installs == 1 }
        XCTAssertEqual(recorder.popHome, 0, "onPopHome must not fire before install emits progress")
        beforeProgress.open()
        await waitUntil { model.status(for: "demo-host") == .running(detail: "Step 2") }
        XCTAssertEqual(recorder.popHome, 0, "onPopHome must not fire when install emits progress (#1031)")
        afterProgress.open()
        await task.value
        XCTAssertEqual(recorder.popHome, 0, "onPopHome must remain 0 after setup completes (#1031)")
        XCTAssertEqual(model.status(for: "demo-host"), .ready)
    }

    func testMultiHostSetupPreservesMiniPCQueuedAndReadyWhileHomeLabRunsAndAcrossReopenedModel() async {
        let hosts = [
            NotificationHostInput(id: "mini-pc", name: "Mini PC"),
            NotificationHostInput(id: "devbox", name: "Devbox"),
        ]
        let sharedTask = NotificationBackgroundSetupTask()
        let homelabGate = Gate()
        let recorder = Recorder()

        let actions = NotificationSettingsActions(
            revokeHost: { recorder.revokes.append($0) },
            disableDevice: { recorder.disables += 1 },
            install: { hostId, _, progress in
                recorder.installedHosts.append(hostId)
                if hostId == "mini-pc" {
                    progress("Pairing Mini PC…")
                    return "The server has accepted setup."
                }
                progress("Installing Hook on Devbox…")
                await homelabGate.wait()
                return nil
            },
            checkHost: { hostId in
                recorder.checkedHosts.append(hostId)
                return "Setup complete"
            }
        )

        let model1 = NotificationSettingsModel(
            hosts: hosts, freeTier: false, hasPro: true, requiresInvitation: false,
            configured: true, hasCredentials: true, actions: actions, setupTask: sharedTask)

        await model1.confirmSetup(hostId: "mini-pc")
        XCTAssertEqual(model1.status(for: "mini-pc"), .queued(detail: "The server has accepted setup."))
        XCTAssertEqual(model1.status(for: "devbox"), .notSetUp)
        XCTAssertTrue(model1.canSetup(hostId: "devbox"), "Mini PC queued must not block setting up Devbox")
        XCTAssertFalse(model1.canSetup(hostId: "mini-pc"), "queued host must not offer redundant setup")

        let homelabTask = Task { await model1.confirmSetup(hostId: "devbox") }
        await waitUntil { model1.status(for: "devbox") == .running(detail: "Installing Hook on Devbox…") }
        XCTAssertEqual(model1.status(for: "mini-pc"), .queued(detail: "The server has accepted setup."),
                       "starting Devbox must never clobber Mini PC's queued state")

        let reopenedWhileRunning = NotificationSettingsModel(
            hosts: hosts, freeTier: false, hasPro: true, requiresInvitation: false,
            configured: true, hasCredentials: true, actions: actions, setupTask: sharedTask)
        XCTAssertEqual(recorder.checkedHosts, [], "M28: opening Notifications must not trigger silent checkHost SSH")
        XCTAssertEqual(reopenedWhileRunning.status(for: "mini-pc"), .queued(detail: "The server has accepted setup."))
        XCTAssertEqual(reopenedWhileRunning.status(for: "devbox"), .running(detail: "Installing Hook on Devbox…"))

        await reopenedWhileRunning.checkHostStatus(hostId: "mini-pc")
        XCTAssertEqual(reopenedWhileRunning.status(for: "mini-pc"), .ready)
        XCTAssertEqual(model1.status(for: "mini-pc"), .ready, "live sibling model stays in sync via setupTask")

        homelabGate.open()
        await homelabTask.value
        XCTAssertEqual(model1.status(for: "devbox"), .ready)
        XCTAssertEqual(reopenedWhileRunning.status(for: "devbox"), .ready)

        let reopenedBothReady = NotificationSettingsModel(
            hosts: hosts, freeTier: false, hasPro: true, requiresInvitation: false,
            configured: true, hasCredentials: true, actions: actions, setupTask: sharedTask)
        XCTAssertEqual(reopenedBothReady.status(for: "mini-pc"), .ready)
        XCTAssertEqual(reopenedBothReady.status(for: "devbox"), .ready)

        await reopenedBothReady.revoke(hostId: "mini-pc")
        XCTAssertEqual(recorder.revokes, ["mini-pc"])
        XCTAssertEqual(reopenedBothReady.status(for: "mini-pc"), .notSetUp)
        XCTAssertEqual(reopenedBothReady.status(for: "devbox"), .ready)

        let reopenedAfterRevoke = NotificationSettingsModel(
            hosts: hosts, freeTier: false, hasPro: true, requiresInvitation: false,
            configured: true, hasCredentials: true, actions: actions, setupTask: sharedTask)
        XCTAssertEqual(reopenedAfterRevoke.status(for: "mini-pc"), .notSetUp)
        XCTAssertEqual(reopenedAfterRevoke.status(for: "devbox"), .ready)

        await reopenedAfterRevoke.disableDevice()
        XCTAssertEqual(recorder.disables, 1)
        XCTAssertEqual(reopenedAfterRevoke.status(for: "devbox"), .notSetUp)

        let reopenedAfterDisable = NotificationSettingsModel(
            hosts: hosts, freeTier: false, hasPro: true, requiresInvitation: false,
            configured: false, hasCredentials: false, actions: actions, setupTask: sharedTask)
        XCTAssertEqual(reopenedAfterDisable.status(for: "mini-pc"), .notSetUp)
        XCTAssertEqual(reopenedAfterDisable.status(for: "devbox"), .notSetUp)
    }

    func testConcurrentSetupOnTwoDistinctHostsAndIndependentHostCheckDoNotBlockEachOther() async {
        let hosts = [
            NotificationHostInput(id: "host-a", name: "Host A"),
            NotificationHostInput(id: "host-b", name: "Host B"),
        ]
        let gateA = Gate()
        let gateB = Gate()
        let checkGateA = Gate()
        let recorder = Recorder()

        let actions = NotificationSettingsActions(
            install: { hostId, _, progress in
                recorder.installedHosts.append(hostId)
                progress("Setting up \(hostId)")
                if hostId == "host-a" {
                    await gateA.wait()
                } else {
                    await gateB.wait()
                }
                return nil
            },
            checkHost: { hostId in
                recorder.checkedHosts.append(hostId)
                if hostId == "host-a" { await checkGateA.wait() }
                return "Setup complete"
            }
        )
        let model = NotificationSettingsModel(
            hosts: hosts, freeTier: false, hasPro: true, requiresInvitation: false,
            configured: true, hasCredentials: true, actions: actions)

        let slowCheckA = Task { await model.checkHostStatus(hostId: "host-a") }
        await waitUntil { recorder.checkedHosts == ["host-a"] }
        XCTAssertTrue(model.canSetup(hostId: "host-b"), "slow check on Host A must not block Host B setup")
        let outcomeB = await model.requestSetup(hostId: "host-b")
        XCTAssertEqual(outcomeB, .needsConsent)
        let setupB = Task { await model.confirmSetup(hostId: "host-b") }
        await waitUntil { recorder.installedHosts == ["host-b"] }

        checkGateA.open()
        await slowCheckA.value
        XCTAssertEqual(model.status(for: "host-a"), .ready)

        let model2 = NotificationSettingsModel(
            hosts: hosts, freeTier: false, hasPro: true, requiresInvitation: false,
            configured: true, hasCredentials: true, actions: actions)
        recorder.installedHosts = []
        let runA = Task { await model2.confirmSetup(hostId: "host-a") }
        await waitUntil { recorder.installedHosts == ["host-a"] }
        let dupA = await model2.requestSetup(hostId: "host-a")
        XCTAssertEqual(dupA, .ignored)
        await model2.confirmSetup(hostId: "host-a")
        XCTAssertEqual(recorder.installedHosts, ["host-a"])

        let reqB = await model2.requestSetup(hostId: "host-b")
        XCTAssertEqual(reqB, .needsConsent)
        let runB = Task { await model2.confirmSetup(hostId: "host-b") }
        await waitUntil { recorder.installedHosts == ["host-a", "host-b"] }
        XCTAssertEqual(model2.status(for: "host-a"), .running(detail: "Setting up host-a"))
        XCTAssertEqual(model2.status(for: "host-b"), .running(detail: "Setting up host-b"))

        gateA.open()
        gateB.open()
        await setupB.value
        await runA.value
        await runB.value
        XCTAssertEqual(model2.status(for: "host-a"), .ready)
        XCTAssertEqual(model2.status(for: "host-b"), .ready)
    }

    func testQueuedStatusCopyAvoidsAmbiguousQueuedLabelInEnglishAndSimplifiedChinese() {
        XCTAssertEqual(L10n.Settings.statusQueued, "Setting up in background")
        XCTAssertEqual(NotificationHostStatus.queued(detail: "x").headline, "Setting up in background")
        let zhHans = ShinL10n.withLanguage(.simplifiedChinese) { L10n.Settings.statusQueued }
        XCTAssertEqual(zhHans, "后台设置中")
        XCTAssertNotEqual(zhHans, "已排队")
    }

    func testClassifyCheckResultCodexBackendUnknownIsReadyWithNoteAndStopsPolling() async {
        let message = "Codex backend could not be fully verified. For reliable task-to-terminal routing, start or resume Codex with --no-daemon in the intended tmux pane. No settings were changed.\nThe local service is running. Notification delivery is not verified.\nAutomatic update: Service is up to date."
        let status = NotificationSettingsModel.classifyCheckResult(message)
        XCTAssertEqual(status, .readyWithNote(detail: message))
        XCTAssertEqual(status.headline, L10n.Settings.statusReady)
        XCTAssertEqual(status.detail, message)
        XCTAssertTrue(status.stopsPolling)

        let recorder = Recorder()
        var reads = 0
        recorder.checkResult = { reads += 1; return message }
        let model = makeModel(recorder: recorder, configured: true, hasCredentials: true,
                              statuses: ["demo-host": .running(detail: "Checking")])
        await model.refreshHostProgress(hostId: "demo-host")
        XCTAssertEqual(reads, 1)
        XCTAssertEqual(model.status(for: "demo-host"), .readyWithNote(detail: message))
        XCTAssertFalse(model.hasActiveBackgroundSetup)
        XCTAssertFalse(model.canSetup(hostId: "demo-host"))
        await model.refreshHostProgress(hostId: "demo-host")
        XCTAssertEqual(reads, 1, "polling must stop after readyWithNote")

        let outcome = await model.requestSetup(hostId: "demo-host")
        XCTAssertEqual(outcome, .needsConsent, "requestSetup matches .ready")
        model.cancelConsent(hostId: "demo-host")

        model.refreshEntitlement(hasPro: false)
        XCTAssertEqual(model.status(for: "demo-host"), .notSetUp, "refund clears readyWithNote")
    }

    func testClassifyCheckResultCodexSharedDaemonIsReadyWithNoteAndStopsPolling() async {
        let message = "Codex shared background server detected or enabled. Setup files are installed, but task-to-terminal routing is not ready. Start or resume Codex with --no-daemon in the intended tmux pane. Changing the host-wide setting or stopping its shared server requires your confirmation and may interrupt other sessions. No settings were changed.\nThe local service is running. Notification delivery is not verified."
        let status = NotificationSettingsModel.classifyCheckResult(message)
        XCTAssertEqual(status, .readyWithNote(detail: message))
        XCTAssertEqual(status.headline, L10n.Settings.statusReady)
        XCTAssertEqual(status.detail, message)
        XCTAssertTrue(status.stopsPolling)

        let localOnly = "Some future advisory.\nThe local service is running. Notification delivery is not verified."
        XCTAssertEqual(NotificationSettingsModel.classifyCheckResult(localOnly), .readyWithNote(detail: localOnly))

        let recorder = Recorder()
        let model = makeModel(recorder: recorder, configured: true, hasCredentials: true,
                              statuses: ["demo-host": status])
        XCTAssertFalse(model.hasActiveBackgroundSetup)
        XCTAssertFalse(model.canSetup(hostId: "demo-host"))
    }

    func testClassifyCheckResultAcceptedAgentSetupIsQueued() {
        let codexAccepted = "The server has accepted Codex setup. You can leave this page or disconnect SSH. Use “Check host setup” to see the result. Setup does not send a task-completed notification. Delivery is not yet verified."
        let claudeAccepted = "The server has accepted Claude Code setup. You can leave this page."
        let legacyAccepted = "The server has accepted setup. You can leave this page."
        let queued = "Setup queued on the server\nThe local service is running. Notification delivery is not verified."

        for text in [codexAccepted, claudeAccepted, legacyAccepted, queued] {
            let status = NotificationSettingsModel.classifyCheckResult(text)
            XCTAssertEqual(status, .queued(detail: text), text)
            XCTAssertFalse(status.stopsPolling, text)
        }
    }

    func testClassifyCheckResultNoSetupRequestedYetIsNotSetUp() {
        let message = "No setup requested yet\nThe local service is running. Notification delivery is not verified."
        let status = NotificationSettingsModel.classifyCheckResult(message)
        XCTAssertEqual(status, .notSetUp)
        XCTAssertTrue(status.stopsPolling)
        XCTAssertNil(status.detail)
    }

    func testFreeTierHttp403RegistrationSurfacesRelayTroubleshootingWithoutProCopy() async {
        let recorder = Recorder()
        let actions = NotificationSettingsActions(
            requestPermission: { recorder.permissionRequests += 1; return true },
            registerDevice: { _ in
                recorder.registrations += 1
                throw RelayError("http_403")
            }
        )
        let model = NotificationSettingsModel(
            hosts: [NotificationHostInput(id: "demo-host", name: "Demo host")],
            freeTier: true, hasPro: false, requiresInvitation: false,
            configured: false, hasCredentials: false,
            actions: actions)
        XCTAssertTrue(model.allowed)
        XCTAssertFalse(model.showsPurchasePrompt)

        let enabled = await model.enableNotifications(invite: "")
        XCTAssertFalse(enabled)
        XCTAssertEqual(recorder.registrations, 1)
        XCTAssertEqual(model.deviceMessage, L10n.Settings.errRelayRejected)
        XCTAssertFalse(model.deviceMessage.isEmpty)

        for lang in AppLanguage.allCases {
            let localized = ShinL10n.withLanguage(lang) { L10n.Settings.errRelayRejected }
            XCTAssertFalse(localized.isEmpty, "empty errRelayRejected for \(lang)")
            XCTAssertFalse(localized.localizedCaseInsensitiveContains("Restore Purchases"), "\(lang): \(localized)")
            XCTAssertFalse(localized.localizedCaseInsensitiveContains("Verify Pro"), "\(lang): \(localized)")
            XCTAssertFalse(localized.localizedCaseInsensitiveContains("purchase"), "\(lang): \(localized)")
            XCTAssertNil(localized.range(of: #"\bPro\b"#, options: [.regularExpression, .caseInsensitive]), "\(lang): \(localized)")
        }
    }

    func testHostSetupRelayHttp401And403SurfaceRelayTroubleshootingWithoutProCopy() async {
        for code in ["relay_http_401", "relay_http_403"] {
            let direct = notificationInstallErrorMessage(code: code)
            XCTAssertEqual(direct, L10n.Settings.errUnauthorized, code)

            let recorder = Recorder()
            recorder.installResult = { throw NotificationInstallError(code: code) }
            let model = makeModel(recorder: recorder, freeTier: true, hasPro: false, configured: true, hasCredentials: true)
            await model.confirmSetup(hostId: "demo-host")
            guard case .failed(let detail) = model.status(for: "demo-host") else {
                return XCTFail("expected failed status for \(code), got \(model.status(for: "demo-host"))")
            }
            XCTAssertEqual(detail, L10n.Settings.errUnauthorized, code)
            XCTAssertFalse(detail.localizedCaseInsensitiveContains("Verify Pro"), "\(code): \(detail)")
            XCTAssertFalse(detail.localizedCaseInsensitiveContains("Restore Purchases"), "\(code): \(detail)")
            XCTAssertFalse(detail.localizedCaseInsensitiveContains("purchase"), "\(code): \(detail)")
            XCTAssertNil(detail.range(of: #"\bPro\b"#, options: [.regularExpression, .caseInsensitive]), "\(code): \(detail)")
        }

        for lang in AppLanguage.allCases {
            let localized = ShinL10n.withLanguage(lang) { L10n.Settings.errUnauthorized }
            XCTAssertFalse(localized.isEmpty, "empty errUnauthorized for \(lang)")
            XCTAssertFalse(localized.localizedCaseInsensitiveContains("Verify Pro"), "\(lang): \(localized)")
            XCTAssertFalse(localized.localizedCaseInsensitiveContains("Restore Purchases"), "\(lang): \(localized)")
            XCTAssertFalse(localized.localizedCaseInsensitiveContains("purchase"), "\(lang): \(localized)")
            XCTAssertNil(localized.range(of: #"\bPro\b"#, options: [.regularExpression, .caseInsensitive]), "\(lang): \(localized)")
        }
    }

    func testClassifyCheckResultUnknownFallbackStopsPolling() async {
        let running = "Setup is running on the server\nThe local service is running. Notification delivery is not verified."
        XCTAssertEqual(NotificationSettingsModel.classifyCheckResult(running), .running(detail: running))
        let installing = "Installation in progress: Downloading on the server"
        XCTAssertEqual(NotificationSettingsModel.classifyCheckResult(installing), .running(detail: installing))

        let unknown = "Unexpected server output from future hook"
        let status = NotificationSettingsModel.classifyCheckResult(unknown)
        XCTAssertEqual(status, .failed(detail: unknown))
        XCTAssertTrue(status.stopsPolling)

        let recorder = Recorder()
        var reads = 0
        recorder.checkResult = { reads += 1; return unknown }
        let model = makeModel(recorder: recorder, configured: true, hasCredentials: true,
                              statuses: ["demo-host": .running(detail: "Checking")])
        await model.refreshHostProgress(hostId: "demo-host")
        XCTAssertEqual(reads, 1)
        XCTAssertEqual(model.status(for: "demo-host"), .failed(detail: unknown))
        await model.refreshHostProgress(hostId: "demo-host")
        XCTAssertEqual(reads, 1, "unknown fallback must stop polling")
    }
}

private actor GateBox {
    private var open = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func openGate() { open = true; waiters.forEach { $0.resume() }; waiters = [] }
    func wait() async { if !open { await withCheckedContinuation { waiters.append($0) } } }
}

private final class Gate: @unchecked Sendable {
    private let box = GateBox()
    func open() { Task { await box.openGate() } }
    func wait() async { await box.wait() }
}

@MainActor
private func waitUntil(_ condition: @escaping @MainActor () -> Bool) async {
    for _ in 0..<2000 {
        if condition() { return }
        try? await Task.sleep(nanoseconds: 2_000_000)
    }
    XCTFail("condition never met")
}
