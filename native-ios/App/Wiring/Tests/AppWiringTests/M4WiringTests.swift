import AppCore
import AppWiring
import Foundation
import Inventory
import NotifyUI
import ServerUI
import SettingsUI
import ShinAuth
import ShinModels
import ShinNotify
import ShinRouting
import ShinShared
import XCTest

/// NR-99 criterion 1: the four M4 entry points, each through the wiring the app uses.
final class M4WiringTests: XCTestCase {
    // MARK: URL entry

    @MainActor
    func testPairingLinkOpensThePairingFlow() {
        var pairing: [String] = []
        var activities: [ActivityLink] = []
        var unsupported = 0
        let handler = AppLinkHandler(
            presentPairing: { pairing.append($0) }, openActivity: { activities.append($0) },
            showUnsupported: { unsupported += 1 })
        let link = "shinphony://ssh-pair#eyJ2IjoxfQ"
        XCTAssertTrue(handler.open(URL(string: link)!))
        XCTAssertEqual(pairing, [link])
        XCTAssertEqual(activities, [])
        XCTAssertEqual(unsupported, 0)
    }

    @MainActor
    func testActivityLinkAndUnknownLinksRouteThroughShinRouting() {
        var pairing: [String] = []
        var activities: [ActivityLink] = []
        var unsupported = 0
        let handler = AppLinkHandler(
            presentPairing: { pairing.append($0) }, openActivity: { activities.append($0) },
            showUnsupported: { unsupported += 1 })
        XCTAssertTrue(handler.open(URL(string: "shinphony://activity?host=h1&answer=2")!))
        XCTAssertEqual(activities, [ActivityLink(hostId: "h1", answer: 2)])
        // The query form is not a pairing link (SshPairInvitation and decideLink take the fragment form only).
        XCTAssertFalse(handler.open(URL(string: "shinphony://ssh-pair?x=1")!))
        XCTAssertFalse(handler.open(URL(string: "https://example.com")!))
        XCTAssertEqual(pairing, [])
        XCTAssertEqual(unsupported, 2)
    }

    // MARK: APNs

    func testApnsTokenReachesRelayRegistrationWithTheSpikeBundle() async throws {
        let transport = RecordingRelayTransport()
        let push = AppPushWiring(
            config: AppNotifyConfig(bundleIdentifier: "net.potafree.shinphony.spike", lane: .production),
            platform: GrantingPushPlatform(), store: MemoryCredentialStore(), transport: transport,
            hasPro: { false }, purchaseProof: { "" })
        await push.registration.didRegister(deviceToken: Data(repeating: 0xab, count: 32))
        try await push.enable(invite: "")
        let requests = transport.requests
        XCTAssertEqual(requests.map(\.description), ["POST /v1/register"])
        XCTAssertEqual(requests.first?.body?["bundle"], .string("net.potafree.shinphony.spike"))
        XCTAssertEqual(requests.first?.body?["deviceToken"], .string(String(repeating: "ab", count: 32)))
    }

    func testANewTokenForAnExistingRegistrationRefreshesTheRelay() async throws {
        let transport = RecordingRelayTransport()
        let store = MemoryCredentialStore(owner: String(repeating: "o", count: 43))
        let push = AppPushWiring(
            config: AppNotifyConfig(bundleIdentifier: "net.potafree.shinphony.spike", lane: .production),
            platform: GrantingPushPlatform(), store: store, transport: transport,
            hasPro: { false }, purchaseProof: { "" })
        await push.registration.didRegister(deviceToken: Data(repeating: 0x01, count: 32))
        XCTAssertEqual(transport.requests.map(\.description), ["PUT /v1/device"])
    }

    func testTheSpikeBuildConfigReadsTheBundleAndLaneFromInfo() throws {
        let config = try AppNotifyConfig.fromInfo(
            bundleIdentifier: "net.potafree.shinphony.spike", laneValue: "production", isDebug: false)
        XCTAssertEqual(config, AppNotifyConfig(bundleIdentifier: "net.potafree.shinphony.spike", lane: .production))
        XCTAssertThrowsError(try AppNotifyConfig.fromInfo(bundleIdentifier: nil, laneValue: nil, isDebug: true))
    }

    // MARK: Notification tap

    @MainActor
    func testATaskTapForAnOpenSessionReusesItsTab() async {
        let target = RemoteSessionTarget(manager: .tmux, name: "s0")
        let registry = RegistrySnapshot(sessions: [
            OpenSession(id: "tab-1", serverID: "h1", title: "agent", target: target, status: .connected),
        ], activeID: nil)
        var actions: [NotificationTapAction] = []
        let coordinator = NotificationTapCoordinator(
            snapshot: { NotificationRouting.snapshot(registry: registry, servers: ["h1"], frontSessionID: nil) },
            onDestination: { actions.append(NotificationRouting.action(for: $0)) })
        let tap = PushTap(
            hostId: "h1", eventId: "e1", status: "attention",
            context: AgentRouteContext(session: "s0", route: "e1", multiplexer: "tmux"))
        await coordinator.handle(tap)
        XCTAssertEqual(actions, [.focus(sessionID: "tab-1")])
    }

    @MainActor
    func testATaskTapWithNoOpenTabAttachesExactlyOnce() async {
        var actions: [NotificationTapAction] = []
        let coordinator = NotificationTapCoordinator(
            snapshot: { NotificationRouting.snapshot(registry: RegistrySnapshot(), servers: ["h1"], frontSessionID: nil) },
            onDestination: { actions.append(NotificationRouting.action(for: $0)) })
        let route = AgentRouteContext(session: "s0", route: "e1", multiplexer: "tmux")
        await coordinator.handle(PushTap(hostId: "h1", eventId: "e1", status: "attention", context: route))
        XCTAssertEqual(actions, [.open(serverID: "h1", target: notificationTarget(for: route))])
    }

    // MARK: Notification and Live Activity taps (moved cases)

    /// Dart "the notification mirror keeps what AppDelegate keeps": the tap keeps the details the app routes and
    /// answers by (category, project, agent, title, body, session), the question, and the delivered time as `at`.
    func testTheNotificationMirrorKeepsWhatAppDelegateKeeps() throws {
        let delivered = Date(timeIntervalSince1970: 1_800_000_000)
        let info: [AnyHashable: Any] = [
            "version": 2, "hostId": "h1", "eventId": "e1", "status": "attention",
            "details": ["category": "question", "project": "shin", "agent": "claude", "session": "abc",
                        "title": "Pick one", "body": "1. Yes\n2. No"],
            "aps": ["alert": "x"], 42: "dropped",
        ]
        let payload = try XCTUnwrap(NotificationTapPayload.parse(info, deliveredAt: delivered))
        XCTAssertEqual(payload.tap.hostId, "h1")
        XCTAssertEqual(payload.tap.project, "shin")
        XCTAssertEqual(payload.tap.agent, "claude")
        XCTAssertEqual(payload.tap.category, "question")
        XCTAssertEqual(payload.tap.at, delivered)
        XCTAssertEqual(payload.question, TaskQuestion(text: "Pick one", options: ["Yes", "No"]))
        // A tap that names its own time keeps it.
        var timed = info
        timed["at"] = 1_700_000_000_000
        XCTAssertEqual(NotificationTapPayload.parse(timed, deliveredAt: delivered)?.tap.at,
                       Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertNil(NotificationTapPayload.parse(["hostId": "h1"], deliveredAt: delivered))
    }

    private func activityPayload(host: String, contextJSON: String) -> [String: Any] {
        TaskActivityShared.payload(
            host: host, status: "attention", category: "question", eventId: "e1", updatedAt: 1_800_000_000,
            contextJSON: contextJSON, hostRef: nil, route: nil, project: "shin", title: "t", summary: "s",
            agent: "claude")
    }

    /// Dart "a live activity tap shows one workspace; Home is one tap": the activity's tap for an open session
    /// brings that tab forward, once.
    @MainActor
    func testALiveActivityTapForAnOpenSessionShowsThatTabOnce() async throws {
        let context = #"{"version":1,"agent":"claude","multiplexer":"tmux","thread":"th1","route":"e1","session":"s0","binary":"\#(String(repeating: "a", count: 64))"}"#
        let link = try XCTUnwrap(ActivityLink.parse(URL(string: "shinphony://activity?host=h1")!))
        let tap = try XCTUnwrap(link.tap(payload: activityPayload(host: "h1", contextJSON: context)))
        XCTAssertTrue(tap.liveActivity)
        let registry = RegistrySnapshot(sessions: [
            OpenSession(id: "tab-1", serverID: "h1", title: "agent", target: RemoteSessionTarget(manager: .tmux, name: "s0"),
                        status: .connected),
        ], activeID: nil)
        var actions: [NotificationTapAction] = []
        let coordinator = NotificationTapCoordinator(
            snapshot: { NotificationRouting.snapshot(registry: registry, servers: ["h1"], frontSessionID: nil) },
            onDestination: { actions.append(NotificationRouting.action(for: $0)) })
        await coordinator.handle(tap)
        XCTAssertEqual(actions, [.focus(sessionID: "tab-1")])
        // Another host's activity is never taken for this link.
        XCTAssertNil(link.tap(payload: activityPayload(host: "h2", contextJSON: context)))
    }

    /// Dart "an activity tap opens Home's own workspace; Home is one tap": an activity with no route opens no
    /// session; it lands on the host's list, exactly one destination.
    @MainActor
    func testAnActivityTapWithoutARouteLandsOnTheHostListOnce() async throws {
        let link = ActivityLink(hostId: "h1", answer: nil)
        let tap = try XCTUnwrap(link.tap(payload: activityPayload(host: "h1", contextJSON: "")))
        var actions: [NotificationTapAction] = []
        let coordinator = NotificationTapCoordinator(
            snapshot: { NotificationRouting.snapshot(registry: RegistrySnapshot(), servers: ["h1"], frontSessionID: nil) },
            onDestination: { actions.append(NotificationRouting.action(for: $0)) })
        await coordinator.handle(tap)
        XCTAssertEqual(actions.count, 1)
        switch actions.first {
        case .serverList, .home: break
        default: XCTFail("expected the host list or Home, got \(String(describing: actions.first))")
        }
    }

    // MARK: Key import (NR-99 round 2)

    /// A saved import closes the sheet; a failed save says so and keeps the sheet (never a silent no-op).
    func testAKeyImportEitherSavesOrSaysWhyNot() async {
        let key = ImportedKey(text: "k", passphrase: nil, algorithm: "ssh-ed25519", fingerprint: "SHA256:x",
                              publicKeyLine: "ssh-ed25519 AAAA")
        var saved: [ImportedKey] = []
        let ok = await KeyImportSave.run(key) { saved.append($0) }
        XCTAssertEqual(ok, .saved)
        XCTAssertEqual(saved, [key])
        struct Broken: Error {}
        let failed = await KeyImportSave.run(key) { _ in throw Broken() }
        XCTAssertEqual(failed, .failed("The key could not be saved on this device. Try again."))
    }

    // MARK: Delete computer

    @MainActor
    func testDeleteComputerRevokesTheDeviceKeyAtTheSeam() async {
        let key = "se-p256:" + "0123abcd-0000-4000-8000-00000000beef"
        let servers = [
            ServerProfile(id: "s1", name: "Studio", host: "studio.example", port: 22, username: "me",
                          authMethod: .sshKey, identityKeyId: key),
            ServerProfile(id: "s2", name: "Vault", host: "vault.example", port: 22, username: "me"),
        ]
        let revoker = RecordingRevoker()
        var failures: [DeviceKeySeamError] = []
        let model = DeleteComputerWiring.model(
            servers: { servers }, revoker: revoker, liveActivity: { nil }, endLiveActivity: { _ in },
            onRevokeFailure: { failures.append($0) })
        await model.delete(hostId: "s1")
        await model.delete(hostId: "s2")
        let requests = await revoker.requests
        XCTAssertEqual(requests, [DeviceKeyRevokeRequest(hostId: "s1", keyId: key)])
        XCTAssertEqual(failures, [])
    }

    @MainActor
    func testARevokeFailureIsShownInsteadOfSucceeding() async {
        let key = "se-p256:" + "0123abcd-0000-4000-8000-00000000beef"
        let servers = [ServerProfile(id: "s1", name: "Studio", host: "studio.example", port: 22, username: "me",
                                     authMethod: .sshKey, identityKeyId: key)]
        var failures: [DeviceKeySeamError] = []
        let model = DeleteComputerWiring.model(
            servers: { servers }, revoker: FailingRevoker(), liveActivity: { nil },
            endLiveActivity: { _ in }, onRevokeFailure: { failures.append($0) })
        await model.delete(hostId: "s1")
        XCTAssertEqual(failures, [.failed("Removal cancelled. The key stays on this device and on the computer.")])
    }

    @MainActor
    func testNotificationSettingsWiringModelRestoresAllHostStatesAcrossReopenAndNeverPopsHome() async throws {
        let transport = RecordingRelayTransport()
        let store = MemoryCredentialStore(owner: String(repeating: "o", count: 43))
        let push = AppPushWiring(
            config: AppNotifyConfig(bundleIdentifier: "net.potafree.shinphony.spike", lane: .production),
            platform: GrantingPushPlatform(), store: store, transport: transport,
            hasPro: { true }, purchaseProof: { "proof" })
        let servers = [
            ServerProfile(id: "mini-pc", name: "Mini PC", host: "mini.example", port: 22, username: "me"),
            ServerProfile(id: "devbox", name: "Devbox", host: "lab.example", port: 22, username: "me"),
        ]
        final class PopCounter: @unchecked Sendable { var count = 0 }
        let popHome = PopCounter()
        let actions = NotificationSettingsActions(
            install: { hostId, _, progress in
                progress("Installing \(hostId)…")
                return hostId == "mini-pc" ? "Server accepted setup" : nil
            },
            onPopHome: { popHome.count += 1 }
        )
        let setupTask = NotificationBackgroundSetupTask()
        let firstOpen = await NotificationSettingsWiring.model(
            servers: servers, push: push, hasPro: true, actions: actions, setupTask: setupTask)
        await firstOpen.confirmSetup(hostId: "mini-pc")
        await firstOpen.confirmSetup(hostId: "devbox")
        XCTAssertEqual(popHome.count, 0, "confirmSetup must never dismiss Settings via onPopHome (#1031)")
        XCTAssertEqual(firstOpen.status(for: "mini-pc"), .queued(detail: "Server accepted setup"))
        XCTAssertEqual(firstOpen.status(for: "devbox"), .ready)

        let reopened = await NotificationSettingsWiring.model(
            servers: servers, push: push, hasPro: true, actions: actions, setupTask: setupTask)
        XCTAssertEqual(reopened.status(for: "mini-pc"), .queued(detail: "Server accepted setup"),
                       "reopening Notifications must restore Mini PC queued state instead of .notSetUp")
        XCTAssertEqual(reopened.status(for: "devbox"), .ready,
                       "reopening Notifications must restore Devbox ready state instead of .notSetUp")
    }
}

// MARK: - Fakes

final class RecordingRelayTransport: RelayTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [RelayRequest] = []
    var requests: [RelayRequest] { lock.withLock { recorded } }

    func send(_ request: RelayRequest) async throws -> [String: JSONValue] {
        lock.withLock { recorded.append(request) }
        switch request.path {
        case let path where path.hasSuffix("/v1/register"):
            return ["ownerToken": request.body?["ownerToken"] ?? .null, "environment": .string("production")]
        default:
            return ["ok": .bool(true)]
        }
    }
}

final class MemoryCredentialStore: NotificationCredentialStore, @unchecked Sendable {
    private let lock = NSLock()
    private var owner: String?
    init(owner: String? = nil) { self.owner = owner }
    func read() async throws -> String? { lock.withLock { owner } }
    func write(_ owner: String) async throws { lock.withLock { self.owner = owner } }
    func delete() async throws { lock.withLock { owner = nil } }
}

struct GrantingPushPlatform: PushPlatform {
    func authorization() async -> PushAuthorization { .authorized }
    func requestAuthorization() async throws -> Bool { true }
    func registerForRemoteNotifications() async {}
}

private struct FailingRevoker: DeviceKeyRevoking {
    func revoke(_ request: DeviceKeyRevokeRequest) async throws {
        throw DeviceKeySeamError.failed("Removal cancelled. The key stays on this device and on the computer.")
    }
}

actor RecordingHookOps: HookHostOperating {
    private(set) var installs: [String] = []
    private(set) var checks: [String] = []
    func installHook(hostId: String, resetPairing: Bool, progress: @escaping @Sendable (String) -> Void) async throws -> String? {
        installs.append(hostId)
        return nil
    }
    func checkHook(hostId: String) async throws -> String {
        checks.append(hostId)
        return "Setup complete"
    }
}

private actor RecordingRevoker: DeviceKeyRevoking {
    var requests: [DeviceKeyRevokeRequest] = []
    func revoke(_ request: DeviceKeyRevokeRequest) async throws { requests.append(request) }
}

final class DeviceKeyRowsTests: XCTestCase {
    private let key = "se-p256:0123abcd-0000-4000-8000-00000000beef"

    func testDeviceKeyRowsShowInstalledOnAndNeedsReimportWithoutAPublicKey() {
        let keys = [
            StoredSshKey(id: key, name: "Studio · This device", createdAt: Date(timeIntervalSince1970: 0),
                         comment: "Secure Enclave · Face ID"),
            StoredSshKey(id: "imported-1", name: "prod", createdAt: Date(timeIntervalSince1970: 0)),
        ]
        let servers = [ServerProfile(id: "s1", name: "Studio", host: "h", port: 22, username: "me",
                                     authMethod: .sshKey, identityKeyId: key)]
        let rows = DeviceKeyRows.details(keys: keys, servers: servers, publicKeys: [:], dateText: { _ in "1970-01-01" })
        XCTAssertEqual(rows.map(\.installedOn), [["Studio"], []])
        XCTAssertEqual(rows.map(\.needsReimport), [true, false])
        XCTAssertEqual(rows.first?.isFaceIdProtected, true)
        XCTAssertEqual(rows.last?.importedDateText, "1970-01-01")
    }

    func testKeyListSwipeDeleteRoutesImportedKeysToTheBookAndDeviceKeysToTheSeam() {
        let servers = [ServerProfile(id: "s1", name: "Studio", host: "h", port: 22, username: "me",
                                     authMethod: .sshKey, identityKeyId: key)]
        let rows = DeviceKeyRows.details(
            keys: [StoredSshKey(id: key, name: "d"), StoredSshKey(id: "imported-1", name: "prod")],
            servers: servers, publicKeys: [:])
        XCTAssertEqual(DeviceKeyRows.deleteRoute(rows[0], servers: servers),
                       .deviceKey(DeviceKeyRevokeRequest(hostId: "s1", keyId: key)))
        XCTAssertEqual(DeviceKeyRows.deleteRoute(rows[1], servers: servers), .importedKey("imported-1"))
    }
}

final class NR99bSeamTests: XCTestCase {
    @MainActor
    func testNotificationSettingsRegisterThroughThePushWiring() async throws {
        let transport = RecordingRelayTransport()
        let push = AppPushWiring(
            config: AppNotifyConfig(bundleIdentifier: "net.potafree.shinphony.spike", lane: .production),
            platform: GrantingPushPlatform(), store: MemoryCredentialStore(), transport: transport,
            hasPro: { false }, purchaseProof: { "" })
        await push.registration.didRegister(deviceToken: Data(repeating: 0xab, count: 32))
        let hooks = RecordingHookOps()
        let actions = NotificationSettingsWiring.actions(
            push: push, hooks: hooks, onOpenSystemSettings: {}, onPopHome: {},
            copyPairingCode: { _ in }, onOtherPairings: { _ in }, onBuy: {})
        try await actions.registerDevice("")
        XCTAssertEqual(transport.requests.map(\.description), ["POST /v1/register"])
        let receipt = try await actions.install("h1", false, { _ in })
        XCTAssertNil(receipt)
        let checked = try await actions.checkHost("h1")
        XCTAssertEqual(checked, "Setup complete")
        let installs = await hooks.installs
        let checks = await hooks.checks
        XCTAssertEqual(installs, ["h1"], "Set up reaches the Hook operations (criterion 4)")
        XCTAssertEqual(checks, ["h1"])
    }
}
