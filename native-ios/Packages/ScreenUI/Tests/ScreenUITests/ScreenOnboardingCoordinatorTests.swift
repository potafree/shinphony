import Foundation
import ShinKit
import ShinKitTesting
import ShinL10n
import XCTest
@testable import ScreenUI

/// Scripted Hook CLI on the far side of SSH: `respond` maps the joined args (`"app ensure --enable --json"`) to stdout.
final class ScriptedHookRemote: ScreenHostRemoteTransporting, @unchecked Sendable {
    private let lock = NSLock()
    private var log: [String] = []
    private var responder: @Sendable (String) -> String

    init(_ responder: @escaping @Sendable (String) -> String) {
        self.responder = responder
    }

    var commands: [String] { lock.withLock { log } }

    func setResponder(_ next: @escaping @Sendable (String) -> String) {
        lock.withLock { responder = next }
    }

    func count(prefix: String) -> Int {
        commands.filter { $0.hasPrefix(prefix) }.count
    }

    func runHookCommand(_ args: [String], stdin: String?) async throws -> String {
        let key = args.joined(separator: " ")
        let reply = lock.withLock { () -> String in
            log.append(key)
            return responder(key)
        }
        return reply
    }

    func openLoopbackForward(port: Int) async throws -> any ScreenByteTransport {
        throw ScreenHostHandoffError("no loopback in onboarding tests")
    }
}

enum HookJSON {
    static func status(running: Bool = true, enabled: Bool = true, screen: Bool = true, installed: Bool = true) -> String {
        #"{"v":1,"installed":\#(installed),"running":\#(running),"enabled":\#(enabled),"permissions":{"screen":\#(screen),"input":true},"desktop":"active","ports":[47310]}"#
    }

    static func ensure(screen: String) -> String {
        #"{"installed":true,"action":"installed","version":"1.2.0","sequence":4,"path":"/p","enabled":true,"screen":\#(screen)}"#
    }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func bump() { lock.withLock { value += 1 } }
    var count: Int { lock.withLock { value } }
}

@MainActor
final class ScreenOnboardingCoordinatorTests: XCTestCase {
    func testWindowsNeedsHookInstallReacquiresRemoteTransportAfterHookInstall() async throws {
        let before = ScriptedHookRemote { _ in "" }
        let after = ScriptedHookRemote { _ in HookJSON.ensure(screen: HookJSON.status()) }
        let installed = Counter()
        let coordinator = ScreenOnboardingCoordinator(hostName: "PC", platform: .windows, requirement: .needsHookInstall,
            clock: ManualClock(), remote: { installed.count == 0 ? before : after },
            installHook: { installed.bump() }, onReady: {})
        coordinator.start()
        try await waitUntilMain { coordinator.phase == .connected || !before.commands.isEmpty }
        XCTAssertEqual(coordinator.phase, .connected)
        XCTAssertEqual(before.commands, [])
        XCTAssertEqual(after.commands, ["app ensure --enable --json"])
    }

    func testDynamicPlatformProviderUpdatesPermissionRequirementAfterHookInstall() async throws {
        let remote = ScriptedHookRemote { _ in HookJSON.ensure(screen: HookJSON.status(screen: false)) }
        let installed = Counter()
        let coordinator = ScreenOnboardingCoordinator(hostName: "PC", platform: .unknown,
            requirement: .needsHookInstall, clock: ManualClock(), remote: { remote },
            installHook: { installed.bump() }, onReady: {}, platformProvider: { installed.count == 0 ? .unknown : .windows })
        coordinator.start()
        try await waitUntilMain { coordinator.phase == .connected }
        XCTAssertEqual(coordinator.resolvedPlatform, .windows)
        XCTAssertFalse(coordinator.showsPermissionStep)
        XCTAssertEqual(remote.count(prefix: "screen prompt-permissions"), 0)
    }


    private func makeCoordinator(
        platform: ScreenHostPlatform,
        requirement: ScreenSetupRequirement,
        remote: ScriptedHookRemote,
        clock: ManualClock,
        installs: Counter,
        ready: Counter
    ) -> ScreenOnboardingCoordinator {
        ScreenOnboardingCoordinator(
            hostName: "Studio",
            platform: platform,
            requirement: requirement,
            clock: clock,
            remote: { remote },
            installHook: { installs.bump() },
            onReady: { ready.bump() }
        )
    }

    /// L1-8 Windows: one tap installs Hook (helper only), `app ensure --enable`, and connects with 0 desktop prompts.
    func testWindowsOneTapInstallsEnsuresAndConnectsWithZeroDesktopPrompts() async throws {
        let remote = ScriptedHookRemote { cmd in
            cmd == "app ensure --enable --json" ? HookJSON.ensure(screen: HookJSON.status()) : HookJSON.status()
        }
        let clock = ManualClock()
        let installs = Counter()
        let ready = Counter()
        let coordinator = makeCoordinator(
            platform: .windows, requirement: .needsHookInstall, remote: remote, clock: clock, installs: installs, ready: ready
        )
        coordinator.start()
        try await waitUntilMain { coordinator.phase == .connected }

        XCTAssertEqual(installs.count, 1)
        XCTAssertEqual(ready.count, 1)
        XCTAssertEqual(remote.count(prefix: "app ensure --enable --json"), 1)
        XCTAssertEqual(remote.count(prefix: "screen prompt-permissions"), 0, "Windows needs 0 desktop prompts")
        XCTAssertEqual(coordinator.stepState(.hook), .done)
        XCTAssertEqual(coordinator.stepState(.app), .done)
        XCTAssertEqual(clock.sleeperCount, 0, "no watcher left running")
    }

    /// L1-8 macOS / Linux: install + enable, one permission prompt, then a 1 Hz watcher auto-connects within one tick.
    func testMacOneTapPromptsOnceThenWatcherConnectsWithinOneTickOfPermissionFlip() async throws {
        let granted = Counter()
        let remote = ScriptedHookRemote { cmd in
            switch cmd {
            case "app ensure --enable --json": HookJSON.ensure(screen: HookJSON.status(screen: false))
            case "screen prompt-permissions --json": #"{"ok":true,"prompted":true}"#
            default: HookJSON.status(screen: false)
            }
        }
        let clock = ManualClock()
        let installs = Counter()
        let ready = Counter()
        let coordinator = makeCoordinator(
            platform: .macOS, requirement: .needsAppInstall, remote: remote, clock: clock, installs: installs, ready: ready
        )
        coordinator.start()
        try await waitUntilMain { coordinator.phase == .waitingForPermission }
        try await waitForSleepers(clock, 1)

        XCTAssertEqual(installs.count, 0, "Hook CLI already present")
        XCTAssertEqual(remote.count(prefix: "screen prompt-permissions --json"), 1)
        XCTAssertEqual(ready.count, 0)
        XCTAssertEqual(coordinator.stepState(.permission), .active)

        clock.advance(by: .seconds(1))
        try await waitForSleepers(clock, 1)
        XCTAssertEqual(ready.count, 0, "still waiting while the permission is off")

        remote.setResponder { _ in HookJSON.status(screen: true) }
        granted.bump()
        clock.advance(by: .seconds(1))
        try await waitUntilMain { coordinator.phase == .connected }
        XCTAssertEqual(ready.count, 1)
        XCTAssertLessThanOrEqual(clock.uptime, .milliseconds(2000), "connects on the first 1 Hz tick after the flip")
        XCTAssertEqual(remote.count(prefix: "screen prompt-permissions"), 1, "never re-prompts on its own")
    }

    func testOpenSettingsAgainRunsPromptPermissionsAgain() async throws {
        let remote = ScriptedHookRemote { cmd in
            cmd == "screen prompt-permissions --json" ? #"{"ok":true,"prompted":true}"# : HookJSON.status(screen: false)
        }
        let clock = ManualClock()
        let coordinator = makeCoordinator(
            platform: .linux, requirement: .needsPermissions(.linux), remote: remote, clock: clock,
            installs: Counter(), ready: Counter()
        )
        coordinator.start()
        try await waitUntilMain { coordinator.phase == .waitingForPermission }
        coordinator.openSettingsAgain()
        try await waitUntilMain { remote.count(prefix: "screen prompt-permissions --json") == 2 }
        XCTAssertEqual(remote.count(prefix: "app ensure"), 0, "only permissions were missing")
        coordinator.cancel()
    }

    func testSwitchedOffUsesScreenEnableWithoutInstallingAnything() async throws {
        let remote = ScriptedHookRemote { cmd in
            cmd == "screen enable --json" ? HookJSON.status() : HookJSON.status(enabled: false)
        }
        let clock = ManualClock()
        let installs = Counter()
        let ready = Counter()
        let coordinator = makeCoordinator(
            platform: .windows, requirement: .switchedOff, remote: remote, clock: clock, installs: installs, ready: ready
        )
        coordinator.start()
        try await waitUntilMain { coordinator.phase == .connected }
        XCTAssertEqual(installs.count, 0)
        XCTAssertEqual(remote.count(prefix: "screen enable --json"), 1)
        XCTAssertEqual(remote.count(prefix: "app ensure"), 0)
    }

    func testHookUpdateRequirementReinstallsHelperBeforeEnsure() async throws {
        let remote = ScriptedHookRemote { cmd in
            cmd == "app ensure --enable --json" ? HookJSON.ensure(screen: HookJSON.status()) : HookJSON.status()
        }
        let installs = Counter()
        let coordinator = makeCoordinator(
            platform: .windows, requirement: .needsHookUpdate, remote: remote, clock: ManualClock(),
            installs: installs, ready: Counter()
        )
        coordinator.start()
        try await waitUntilMain { coordinator.phase == .connected }
        XCTAssertEqual(installs.count, 1)
    }

    /// An older remote Hook without `app ensure` falls back to `app install --json`; it never crashes or loops.
    func testOlderHookWithoutEnsureFallsBackToAppInstall() async throws {
        let remote = ScriptedHookRemote { cmd in
            switch cmd {
            case "app ensure --enable --json": ""
            case "app install --json": #"{"installed":true,"version":"1.0.0"}"#
            default: HookJSON.status()
            }
        }
        let ready = Counter()
        let coordinator = makeCoordinator(
            platform: .windows, requirement: .needsAppInstall, remote: remote, clock: ManualClock(),
            installs: Counter(), ready: ready
        )
        coordinator.start()
        try await waitUntilMain { coordinator.phase == .connected }
        XCTAssertEqual(remote.count(prefix: "app install --json"), 1)
        XCTAssertEqual(ready.count, 1)
    }

    func testOlderHookWithoutScreenEnableEndsInGuidanceNotCrash() async throws {
        let remote = ScriptedHookRemote { cmd in cmd == "screen enable --json" ? "" : HookJSON.status(enabled: false) }
        let ready = Counter()
        let coordinator = makeCoordinator(
            platform: .windows, requirement: .switchedOff, remote: remote, clock: ManualClock(),
            installs: Counter(), ready: ready
        )
        coordinator.start()
        try await waitUntilMain {
            if case .failed = coordinator.phase { return true }
            return false
        }
        XCTAssertEqual(ready.count, 0)
    }

    func testEnsureErrorCodeBecomesFailedPhaseWithTheCodesMessage() async throws {
        let remote = ScriptedHookRemote { cmd in
            cmd == "app ensure --enable --json" ? #"{"error":"screen_session_active"}"# : HookJSON.status()
        }
        let coordinator = makeCoordinator(
            platform: .windows, requirement: .needsAppInstall, remote: remote, clock: ManualClock(),
            installs: Counter(), ready: Counter()
        )
        coordinator.start()
        try await waitUntilMain {
            if case .failed = coordinator.phase { return true }
            return false
        }
        XCTAssertEqual(coordinator.phase, .failed(HookAppInstallOutcome.errorMessage(for: "screen_session_active")))
    }

    /// The watcher is bounded to 120 ticks, then offers a quiet "Check again" and stops polling.
    func testWatcherStopsAfter120SecondsAndCheckAgainRestartsIt() async throws {
        let remote = ScriptedHookRemote { cmd in
            cmd == "screen prompt-permissions --json" ? #"{"ok":true,"prompted":true}"# : HookJSON.status(screen: false)
        }
        let clock = ManualClock()
        let coordinator = makeCoordinator(
            platform: .macOS, requirement: .needsPermissions(.macOS), remote: remote, clock: clock,
            installs: Counter(), ready: Counter()
        )
        coordinator.start()
        try await waitUntilMain { coordinator.phase == .waitingForPermission }
        let baseline = remote.count(prefix: "screen status --json")
        for _ in 0..<120 {
            try await waitForSleepers(clock, 1)
            clock.advance(by: .seconds(1))
        }
        try await waitUntilMain { coordinator.phase == .timedOut }
        XCTAssertEqual(remote.count(prefix: "screen status --json") - baseline, 120)
        XCTAssertEqual(clock.sleeperCount, 0)

        remote.setResponder { _ in HookJSON.status(screen: true) }
        coordinator.checkAgain()
        try await waitUntilMain { coordinator.phase == .connected }
    }

    /// The watcher does not poll (or burn its 120 s budget) while the app is in the background.
    func testWatcherPausesInBackgroundAndResumesWhenActive() async throws {
        let remote = ScriptedHookRemote { cmd in
            cmd == "screen prompt-permissions --json" ? #"{"ok":true,"prompted":true}"# : HookJSON.status(screen: false)
        }
        let clock = ManualClock()
        let coordinator = makeCoordinator(
            platform: .macOS, requirement: .needsPermissions(.macOS), remote: remote, clock: clock,
            installs: Counter(), ready: Counter()
        )
        coordinator.start()
        try await waitUntilMain { coordinator.phase == .waitingForPermission }
        try await waitForSleepers(clock, 1)
        coordinator.applyLifecyclePhase(.background)
        let before = remote.count(prefix: "screen status --json")
        for _ in 0..<5 {
            try await waitForSleepers(clock, 1)
            clock.advance(by: .seconds(1))
        }
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(remote.count(prefix: "screen status --json"), before, "0 polls while backgrounded")
        XCTAssertEqual(coordinator.phase, .waitingForPermission)

        coordinator.applyLifecyclePhase(.active)
        try await waitForSleepers(clock, 1)
        clock.advance(by: .seconds(1))
        try await waitUntilMain { remote.count(prefix: "screen status --json") == before + 1 }
        coordinator.cancel()
    }

    func testCancelLeavesNoSleepersAndNoFurtherCommands() async throws {
        let remote = ScriptedHookRemote { _ in HookJSON.status(screen: false) }
        let clock = ManualClock()
        let coordinator = makeCoordinator(
            platform: .macOS, requirement: .needsPermissions(.macOS), remote: remote, clock: clock,
            installs: Counter(), ready: Counter()
        )
        coordinator.start()
        try await waitUntilMain { coordinator.phase == .waitingForPermission }
        coordinator.cancel()
        try await waitUntilMain { clock.sleeperCount == 0 }
        let issued = remote.commands.count
        clock.advance(by: .seconds(10))
        try await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertEqual(remote.commands.count, issued)
    }
}

@MainActor
final class ScreenSetupRequirementTests: XCTestCase {
    func testHandoffClassifiesActionableGapsAndLeavesTransientErrorsAlone() async throws {
        func thrown(_ platform: ScreenHostPlatform, _ reply: String) async -> ScreenHostHandoffError? {
            let remote = ScriptedHookRemote { _ in reply }
            let controller = ScreenHostHandoffController(platform: platform)
            do {
                _ = try await controller.handoffAndDial(using: remote)
            } catch {
                return error as? ScreenHostHandoffError
            }
            return nil
        }
        let noHook = await thrown(.macOS, #"{"hook":"none"}"#)
        XCTAssertEqual(noHook?.setup, .needsHookInstall)
        let oldHook = await thrown(.macOS, "usage: shinphony-hook")
        XCTAssertEqual(oldHook?.setup, .needsHookUpdate)
        let notInstalled = await thrown(.windows, HookJSON.status(running: false, enabled: false, installed: false))
        XCTAssertEqual(notInstalled?.setup, .needsAppInstall)
        let off = await thrown(.windows, HookJSON.status(enabled: false))
        XCTAssertEqual(off?.setup, .switchedOff)
        let grants = await thrown(.macOS, HookJSON.status(screen: false))
        XCTAssertEqual(grants?.setup, .needsPermissions(.macOS))
    }

    func testRequirementFromHookAppState() {
        XCTAssertEqual(ScreenSetupRequirement(appState: .noHook, platform: .linux), .needsHookInstall)
        XCTAssertEqual(ScreenSetupRequirement(appState: .hookTooOld, platform: .linux), .needsHookUpdate)
        XCTAssertEqual(ScreenSetupRequirement(appState: .notInstalled, platform: .linux), .needsAppInstall)
        XCTAssertEqual(ScreenSetupRequirement(appState: .switchedOff, platform: .linux), .switchedOff)
        XCTAssertEqual(ScreenSetupRequirement(appState: .needsGrants, platform: .linux), .needsPermissions(.linux))
        XCTAssertNil(ScreenSetupRequirement(appState: .ready, platform: .linux))
        XCTAssertNil(ScreenSetupRequirement(appState: .unknown, platform: .linux))
    }

    func testSessionFailureCarriesSetupRequirementAndNeverAutoRetries() async throws {
        let dials = Counter()
        let controller = ScreenSessionController(
            serverName: "Studio",
            hostPlatform: "Darwin",
            maxScreenSidePixels: 1704,
            networkMonitor: ManualScreenNetworkMonitor(),
            dialer: {
                dials.bump()
                throw ScreenHostHandoffError("off", setup: .switchedOff)
            }
        )
        controller.connect()
        try await waitUntilMain {
            if case .failed = controller.state { return true }
            return false
        }
        guard case let .failed(failure) = controller.state else { return XCTFail("expected failed") }
        XCTAssertEqual(failure.setup, .switchedOff)
        XCTAssertEqual(dials.count, 1)
    }

    func testPlainTransportFailureHasNoSetupRequirement() async throws {
        let controller = ScreenSessionController(
            serverName: "Studio",
            hostPlatform: "Darwin",
            maxScreenSidePixels: 1704,
            networkMonitor: ManualScreenNetworkMonitor(),
            dialer: { throw ScreenHostHandoffError("link dropped") }
        )
        controller.connect()
        try await waitUntilMain {
            if case .failed = controller.state { return true }
            return false
        }
        guard case let .failed(failure) = controller.state else { return XCTFail("expected failed") }
        XCTAssertNil(failure.setup)
    }
}
