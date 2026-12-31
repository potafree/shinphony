import Foundation
import ShinAuth
import ShinModels
import ShinStore
import XCTest
@testable import ShinPairing

/// The Hook trust cases of `ssh_key_revocation_recovery_test.dart` that NR-59 moved here: what a verified pairing
/// learns about the computer's Hook (status, intent, platform), QR helper claims, the publisher trust ledgers, invalid
/// manifests, and the signed online preparation that upgrades a legacy helperHash. The writer (`HookDistribution`
/// after verification), the reader (`knowsVerifiedHelperHash`) and the trust source (the pinned key) are real (M29).
final class HookPairingTrustTests: XCTestCase {
    static let key = TestReleaseKey(seed: 19)
    let helperHash = String(repeating: "a", count: 64)

    // MARK: Fixture

    /// The Dart fixture's manifest: the four POSIX targets all carrying `helperHash`.
    static func manifest(_ helperHash: String, expires: String = "2035-01-01T00:00:00Z") -> Data {
        var targets: [String: JSONValue] = [:]
        for platform in HookRelease.installPlatforms {
            targets[platform] = .object(["sha256": .string(helperHash), "length": .int(128),
                                         "url": .string("\(HookRelease.origin)/agent/targets/agent/\(helperHash).\(platform)")])
        }
        return key.signed(["schema": .int(1), "sequence": .int(2_026_110_601), "expires": .string(expires),
                           "sshPairing": .int(1), "targets": .object(targets)])
    }

    /// The release server as the phone sees it: counts manifest reads; offline throws a transport error.
    final class Release: @unchecked Sendable {
        private let lock = NSLock()
        private var offline = false
        private var reads = 0
        let helperHash: String

        init(helperHash: String) { self.helperHash = helperHash }

        var cdnOffline: Bool {
            get { lock.withLock { offline } }
            set { lock.withLock { offline = newValue } }
        }

        var manifestRequests: Int { lock.withLock { reads } }

        var fetcher: ClosureFetcher {
            ClosureFetcher { [self] _, _ in
                try lock.withLock {
                    reads += 1
                    if offline { throw HookReleaseError.transport("offline") }
                }
                return HookPairingTrustTests.manifest(helperHash)
            }
        }
    }

    struct World {
        let defaults: DefaultsStore
        let receipt: MigrationReceipt
        let release: Release
        let registry = MemoryHookRegistry()
        let client = FakeNotificationClient()
        let board = HookCheckBoard(isCurrent: { _ in true })
        let requests = HookPairNotificationRequests()

        /// A fresh distribution on the same defaults, as the Dart `distribution()` builds one per call.
        func distribution(publicKey: String = HookPairingTrustTests.key.publicKey) -> HookDistribution {
            HookDistribution(trust: HookTrustStore(defaults: defaults, receipt: receipt, publicKey: publicKey),
                             publicKey: publicKey, fetcher: release.fetcher)
        }

        func pairing() -> ComputerPairingHook {
            ComputerPairingHook(distribution: distribution(), registry: registry, client: client, board: board,
                                requests: requests)
        }
    }

    func world() async -> World {
        let (defaults, receipt, _) = await memoryDefaults()
        return World(defaults: defaults, receipt: receipt, release: Release(helperHash: helperHash))
    }

    /// The computer behind the pairing proof connection (the Dart `Connection`): a POSIX or Windows platform probe,
    /// the Hook's pair intent, and what `shinphony-hook-<helperHash> status` answers (nil: nothing answers).
    final class Computer: @unchecked Sendable {
        let windows: Bool
        let intent: String?
        let hookStatus: String?
        let shell: ScriptShell
        private let lock = NSLock()
        private var opened = 0
        private var closed = 0

        init(windows: Bool = false, intent: String? = nil, hookStatus: String? = nil) {
            self.windows = windows
            self.intent = intent
            self.hookStatus = hookStatus
            shell = ScriptShell { command, _ in
                if command.hasPrefix("uname") {
                    return windows ? fail(1, "'uname' is not recognized as an internal command")
                        : ok("Darwin\narm64\n/Users/user\n")
                }
                if command.hasPrefix("powershell.exe") {
                    let script = HookShellSyntax.decodePowerShell(command)
                    if script.contains("'Windows';") { return ok("Windows\nX64\nC:\\Users\\user\n") }
                    if script.contains("Get-Content -LiteralPath") { return intent.map { ok($0) } ?? fail(1, "no such file") }
                    if script.contains("Remove-Item -LiteralPath") { return ok() }
                    if script.trimmingCharacters(in: .whitespaces).hasSuffix("status") {
                        return hookStatus.map { ok($0) } ?? fail()
                    }
                    throw FakeFailure("Unexpected PowerShell operation")
                }
                if command.contains("pair-intent-") { return intent.map { ok($0) } ?? fail() }
                if command.hasSuffix(" status") { return hookStatus.map { ok($0) } ?? fail() }
                throw FakeFailure("Unexpected SSH connection operation")
            }
        }

        var connects: Int { lock.withLock { opened } }
        var closes: Int { lock.withLock { closed } }
        var commands: [String] { shell.commands }

        func connect() -> any HookShellSession {
            lock.withLock { opened += 1 }
            return Session(shell: shell) { [self] in lock.withLock { closed += 1 } }
        }

        struct Session: HookShellSession {
            let shell: any HookShell
            let onClose: @Sendable () -> Void
            func close() async { onClose() }
        }
    }

    /// The saved computers (the Dart `Profiles`): `persist` saves one and returns its check target.
    actor Saved {
        private(set) var ids: [String] = []
        private(set) var receipts: [String] = []
        func save(_ id: String, _ verifiedHelperHash: String) -> HookCheckTarget {
            ids.append(id)
            receipts.append(verifiedHelperHash)
            return HookCheckTarget(id: id, host: "test.local", port: 22, username: "user")
        }
    }

    func hello(mode: SshPairInvitation.Mode = .command, claimedHash: String? = nil) throws
        -> (host: SshPairHost, pairingId: String) {
        let command = SshPairInvitation.command(nowMilliseconds: Int64(Date().timeIntervalSince1970 * 1000))
        let wire = try command.seal("hello", [
            .string("Computer"), .string("test.local"), .int(22), .string("user"),
            .array([.string("SHA256:" + String(repeating: "A", count: 43))]),
            .string(claimedHash ?? helperHash), .string(mode.rawValue), .int(Int(command.expires)),
        ])
        let invitation = SshPairInvitation(id: command.id, secret: command.secret, expires: command.expires, mode: mode,
                                           helloHash: mode == .qr ? PairEncoding.hash(wire.payload) : nil)
        return (try SshPairHost.verify(invitation, hello: wire), invitation.id)
    }

    @discardableResult
    func pair(_ w: World, _ computer: Computer, saved: Saved, mode: SshPairInvitation.Mode = .command,
              claimedHash: String? = nil) async throws -> HookCheckTarget {
        let (host, pairingId) = try hello(mode: mode, claimedHash: claimedHash)
        return try await w.pairing().finish(host, pairingId: pairingId, connect: { computer.connect() },
                                            persist: { await saved.save("ssh-pair-\(pairingId)", $0) })
    }

    func running(_ executable: String, service: String = "running") -> String {
        PairJSON.encode(.object(["service": .string(service), "releaseSequence": .int(2_026_111_302), "apiVersion": .int(2),
                                 "setupJobs": .bool(true), "executable": .string(executable)]))
    }

    // MARK: Pairing

    func testAVerifiedPairingRecordsTheHookTheSignedHelloNames() async throws {
        let w = await world()
        _ = try await w.distribution().computerPairingTargets()
        let computer = Computer(hookStatus: running("/Users/user/.shinphony-agent/shinphony-hook-\(helperHash)"))
        let saved = Saved()
        let target = try await pair(w, computer, saved: saved)
        let row = await w.registry.read(target.id)
        let profile = try await w.client.installationProfile(target.id)
        XCTAssertEqual(row, HookRegistryRow(binary: helperHash, profile: profile, platform: "posix"))
        XCTAssertEqual(row?.revoked, false)
        // Ready for the notifications auto-start: no "Set up Hook" step, and no "up to date" claim the pairing never
        // checked.
        let state = await w.board.state(target.id)
        XCTAssertEqual(state?.usable, true)
        XCTAssertEqual(state?.state, .unknown)
        let receipts = await saved.receipts
        XCTAssertEqual(receipts, [helperHash])
        XCTAssertEqual(computer.closes, 1)
    }

    func testAPairingWhoseHookCannotAnswerStillSavesAndRecordsNothing() async throws {
        let w = await world()
        _ = try await w.distribution().computerPairingTargets()
        let saved = Saved()
        let target = try await pair(w, Computer(), saved: saved)
        let ids = await saved.ids
        XCTAssertEqual(ids, [target.id])
        let row = await w.registry.read(target.id)
        XCTAssertNil(row)
        let state = await w.board.state(target.id)
        XCTAssertNil(state)
    }

    func testAPosixPairingConsumesTheHookIntentWithCatAndRm() async throws {
        let w = await world()
        _ = try await w.distribution().computerPairingTargets()
        let computer = Computer(intent: #"{"notify":true}"#)
        let target = try await pair(w, computer, saved: Saved())
        let intent = computer.commands.filter { $0.contains("pair-intent-") }
        XCTAssertEqual(intent.count, 2)
        XCTAssertTrue(intent.first?.hasPrefix(#"cat "$HOME/.shinphony-agent/"#) == true, intent.first ?? "")
        XCTAssertTrue(intent.last?.hasPrefix(#"rm -f "$HOME/.shinphony-agent/"#) == true, intent.last ?? "")
        // The intent is taken once, so the pairing page starts notifications.
        let first = await w.requests.take(target.id)
        let second = await w.requests.take(target.id)
        XCTAssertTrue(first)
        XCTAssertFalse(second)
    }

    /// windows-pair P: a Windows host has no `cat`, `rm` or `uname`. The same verified connection probes with
    /// PowerShell, reads the intent from `$env:USERPROFILE` and asks the `.exe` Hook for its status.
    func testAWindowsPairingReadsTheIntentAndAsksTheHookThroughPowerShell() async throws {
        let w = await world()
        _ = try await w.distribution().computerPairingTargets()
        let computer = Computer(windows: true, intent: #"{"notify":true}"#,
                                hookStatus: running("C:\\Users\\user\\.shinphony-agent\\shinphony-hook-\(helperHash).exe"))
        let target = try await pair(w, computer, saved: Saved())
        let commands = computer.commands
        // Nothing POSIX ran after the probe: the reads and the removal are PowerShell.
        XCTAssertTrue(commands.filter { $0.contains("pair-intent-") }.isEmpty)
        XCTAssertTrue(commands.filter { $0.hasPrefix("cat ") || $0.hasPrefix("rm ") }.isEmpty)
        let scripts = commands.map(HookShellSyntax.decodePowerShell)
        XCTAssertEqual(scripts.filter {
            $0.contains(#"Get-Content -LiteralPath "$env:USERPROFILE\.shinphony-agent\pair-intent-"#) && $0.contains("-Raw")
        }.count, 1)
        XCTAssertEqual(scripts.filter {
            $0.contains(#"Remove-Item -LiteralPath "$env:USERPROFILE\.shinphony-agent\pair-intent-"#) && $0.contains("-Force")
        }.count, 1)
        XCTAssertEqual(scripts.filter { $0.contains("shinphony-hook-\(helperHash).exe") && $0.contains("status") }.count, 1)
        let requested = await w.requests.take(target.id)
        XCTAssertTrue(requested)
        // The Hook page and the next status check must use the Windows form.
        let row = await w.registry.read(target.id)
        XCTAssertEqual(row?.platform, "windows")
        XCTAssertEqual(row?.binary, helperHash)
    }

    func testAStoppedHookServiceIsLeftToTheInstallerNotRecordedAsDetected() async throws {
        let w = await world()
        _ = try await w.distribution().computerPairingTargets()
        let computer = Computer(hookStatus: running("/Users/user/.shinphony-agent/shinphony-hook-\(helperHash)", service: "stopped"))
        let target = try await pair(w, computer, saved: Saved())
        // A stopped service is "Check failed / Retry" with no Start action, so "Not detected · Install" stays.
        let row = await w.registry.read(target.id)
        XCTAssertNil(row)
        let state = await w.board.state(target.id)
        XCTAssertNil(state)
    }

    /// R13: a status naming another helper than the verified one is not recorded.
    func testAStatusNamingAnotherHelperIsNotRecorded() async throws {
        let w = await world()
        _ = try await w.distribution().computerPairingTargets()
        let other = String(repeating: "c", count: 64)
        let computer = Computer(hookStatus: running("/Users/user/.shinphony-agent/shinphony-hook-\(other)"))
        let target = try await pair(w, computer, saved: Saved())
        let row = await w.registry.read(target.id)
        XCTAssertNil(row)
        let saves = await w.registry.saves
        XCTAssertTrue(saves.isEmpty)
    }

    func testQrHelperClaimsAreRejectedUnlessMatchedByASignedRelease() async throws {
        let w = await world()
        let computer = Computer()
        let saved = Saved()
        let claim = String(repeating: "b", count: 64)
        do {
            try await pair(w, computer, saved: saved, mode: .qr, claimedHash: claim)
            XCTFail("an unsigned QR claim was trusted")
        } catch {
            XCTAssertEqual(error as? HookReleaseError, .invalid("untrusted_pairing_helper"))
        }
        var ids = await saved.ids
        XCTAssertTrue(ids.isEmpty)
        XCTAssertEqual(computer.connects, 0)
        w.release.cdnOffline = true
        do {
            try await pair(w, computer, saved: saved, mode: .qr, claimedHash: claim)
            XCTFail("an unverifiable QR claim was trusted")
        } catch {
            XCTAssertEqual((error as? HookReleaseError)?.isTransport, true, "\(error)")
        }
        ids = await saved.ids
        XCTAssertTrue(ids.isEmpty)
        XCTAssertEqual(computer.connects, 0)
        let known = await w.distribution().knowsVerifiedHelperHash(claim)
        XCTAssertFalse(known)
    }

    // MARK: Trust ledgers

    func testPublisherTrustLedgersDoNotCrossPinnedSigningRoots() async throws {
        let w = await world()
        _ = try await w.distribution().computerPairingTargets()
        let pinned = await w.distribution().knowsVerifiedHelperHash(helperHash)
        XCTAssertTrue(pinned)
        let production = await w.distribution(publicKey: HookRelease.publicKey).knowsVerifiedHelperHash(helperHash)
        XCTAssertFalse(production)
    }

    func testInvalidFailureCannotPopulateTheTrustedHelperLedger() async throws {
        for failure in ["signature", "expiry", "rollback"] {
            let (defaults, receipt, _) = await memoryDefaults(failure == "rollback"
                ? ["flutter.agent_release_sequence": .int(2_026_110_602)] : [:])
            let w = World(defaults: defaults, receipt: receipt, release: Release(helperHash: helperHash))
            let raw = Self.manifest(helperHash, expires: failure == "expiry" ? "2020-01-01T00:00:00Z" : "2035-01-01T00:00:00Z")
            var envelope = try XCTUnwrap(PairJSON.parse(String(decoding: raw, as: UTF8.self))?.objectValue)
            if failure == "signature" { envelope["signature"] = .string(Data(count: 64).base64EncodedString()) }
            do {
                _ = try await w.distribution().prepare("darwin-arm64", manifestBytes: Data(PairJSON.encode(.object(envelope)).utf8))
                XCTFail("an invalid \(failure) manifest was accepted")
            } catch {
                XCTAssertEqual((error as? HookReleaseError)?.isTransport, false, failure)
            }
            let known = await w.distribution().knowsVerifiedHelperHash(helperHash)
            XCTAssertFalse(known, failure)
        }
    }

    // MARK: Signed online preparation (VerifiedHookPreparer)

    /// The computer behind a key route (the Dart `Remote`): POSIX probe, `id -u`, the host's manifest `curl` (offline:
    /// exit 7), the folder and helper checks, and the helper's `keys list | revoke`.
    final class KeyComputer: @unchecked Sendable {
        let shell: ScriptShell
        private let lock = NSLock()
        private var safeValue = true
        private var revokes = 0

        init(platform: String = "Darwin\narm64\n/Users/test user\n", uid: String = "501\n") {
            let box = Box()
            shell = ScriptShell { command, input in
                if command.hasPrefix("uname") { return ok(platform) }
                if command == "id -u" { return ok(uid) }
                if command.hasPrefix("curl") { return fail(7, "offline") }
                if command.hasPrefix("d=") || command.hasPrefix("umask 077; d=") || command.hasPrefix("test -f ") {
                    return box.computer?.safe == false ? fail() : ok()
                }
                if command.contains(" keys list") { return ok(#"{"schema":1,"keys":[]}"#) }
                if command.contains(" keys revoke") {
                    let id = input.flatMap(PairJSON.parse)?.objectValue?["id"]
                    box.computer?.countRevoke()
                    return ok(PairJSON.encode(.object(["schema": .int(1), "id": id ?? .null, "state": .string("revoked")])))
                }
                throw FakeFailure("Unexpected operation: \(command)")
            }
            box.computer = self
        }

        final class Box: @unchecked Sendable { weak var computer: KeyComputer? }

        var safe: Bool {
            get { lock.withLock { safeValue } }
            set { lock.withLock { safeValue = newValue } }
        }

        var revoked: Int { lock.withLock { revokes } }
        func countRevoke() { lock.withLock { revokes += 1 } }
        var commands: [String] { shell.commands }
    }

    struct KeyConnection: DeviceKeyRouteConnection, HookShellSession {
        let shell: any HookShell
        var hook: any HookCommandRunner { NoHook() }
        func close() async {}
    }

    /// A route connection's own Hook runner must never be used by the verified preparer.
    struct NoHook: HookCommandRunner {
        func run(_ command: [String], input: String?) async throws -> HookCommandResult {
            throw FakeFailure("the unverified connection Hook ran")
        }
    }

    actor KeyNetwork: DeviceKeyRouteNetwork {
        let computer: KeyComputer
        private(set) var connects = 0
        init(_ computer: KeyComputer) { self.computer = computer }
        func connect(_ route: ServerProfile, secret: String?, oneTimeJumpPasswords: [String: String]) async throws
            -> any DeviceKeyRouteConnection {
            connects += 1
            return KeyConnection(shell: computer.shell)
        }
        func trustedHostKeys(for route: ServerProfile) -> [String] { ["SHA256:" + String(repeating: "A", count: 43)] }
    }

    func testLegacyHelperHashWithoutAReceiptUpgradesThroughSignedOnlinePreparation() async throws {
        let w = await world()
        var legacy = ServerProfile(id: "legacy-online", name: "Computer", host: "test.local", port: 22, username: "user")
        legacy.authMethod = .sshKey
        legacy.identityKeyId = jumpKeyOld
        let h = await KeySetupHarness(servers: [legacy])
        await h.passwords.set("legacy-online", "test password")
        await h.metadata.set([StoredSshKey(id: jumpKeyOld, name: "Device")])
        await h.migration.set("legacy-online", ["schema": .int(1), "target": .string(DeviceKeyRoute.targetText(legacy)),
                                                "keyId": .string(jumpKeyOld), "publicKey": .string("public"),
                                                "phase": .string("complete"), "helperHash": .string(helperHash)])
        let computer = KeyComputer()
        let setup = DeviceKeySetup(routes: h.routes, ordinary: h.passwords, protected: h.protected,
                                   passwordJournal: h.passwordJournal, migrationJournal: h.migration, slots: h.slots,
                                   deviceKeys: h.keys, network: KeyNetwork(computer), metadata: h.metadata,
                                   supported: { true }, hooks: HookKeyHelperPreparer(distribution: w.distribution()))
        await setup.load()
        try await setup.revoke(legacy, password: "test password")
        XCTAssertEqual(w.release.manifestRequests, 1)
        XCTAssertEqual(computer.revoked, 1)
        XCTAssertTrue(computer.commands.contains { $0.hasPrefix("test -f ") })
        let verified = await h.migration.read("legacy-online")?["verifiedHelperHash"]
        XCTAssertEqual(verified, .string(helperHash))
        let known = await w.distribution().knowsVerifiedHelperHash(helperHash)
        XCTAssertTrue(known)
        let metadata = await h.metadata.values
        XCTAssertTrue(metadata.isEmpty)
    }

    func session(_ computer: KeyComputer) -> KeyConnection { KeyConnection(shell: computer.shell) }

    /// A receipt for a safe, unchanged helper runs it without the release server (the pinned check, never the binary).
    func testAReceiptForASafeHelperPreparesWithoutTheReleaseServer() async throws {
        let w = await world()
        w.release.cdnOffline = true
        let computer = KeyComputer()
        let hook = try await HookKeyHelperPreparer(distribution: w.distribution())
            .prepare(session(computer), previouslyVerifiedHash: helperHash)
        XCTAssertEqual(hook.helperHash, helperHash)
        XCTAssertEqual(w.release.manifestRequests, 0)
        XCTAssertTrue(computer.commands.contains { $0.hasPrefix("d=") && $0.contains("shinphony-hook-\(helperHash)") })
        XCTAssertFalse(computer.commands.contains { $0.hasPrefix("curl") })
        let list = try await hook.runner.run(["keys", "list"], input: nil)
        XCTAssertEqual(list.exitCode, 0)
        XCTAssertEqual(computer.commands.last, "'/Users/test user/.shinphony-agent/shinphony-hook-\(helperHash)' keys list")
    }

    /// A missing helper is downloaded on the host into a fresh staging file, checked, moved into place without
    /// replacing anything, checked again, and the staging file is removed.
    func testAMissingHelperIsDownloadedOnTheHostCheckedAndPublished() async throws {
        let w = await world()
        let published = Published()
        let shell = ScriptShell { command, _ in
            if command.hasPrefix("uname") { return ok("Linux\nx86_64\n/home/user\n") }
            if command == "id -u" { return ok("1000\n") }
            if command.hasPrefix("curl") { return fail(7, "offline") }
            if command.hasPrefix("umask 077; d=") { return ok() }
            if command.hasPrefix("SHINPHONY_DOWNLOAD=1") { return ok() }
            if command.hasPrefix("test -f ") {
                return command.contains(".part'") || published.done ? ok() : fail()
            }
            if command.hasPrefix("mv -n ") { published.done = true; return ok() }
            if command.hasPrefix("rm -f ") { return ok() }
            if command.contains(" keys list") { return ok(#"{"schema":1,"keys":[]}"#) }
            throw FakeFailure("Unexpected operation: \(command)")
        }
        let hook = try await HookKeyHelperPreparer(distribution: w.distribution())
            .prepare(KeyConnection(shell: shell), previouslyVerifiedHash: nil)
        XCTAssertEqual(hook.helperHash, helperHash)
        let steps = shell.commands.map { String($0.prefix(while: { $0 != " " })) }
        XCTAssertEqual(steps, ["uname", "id", "curl", "umask", "test", "SHINPHONY_DOWNLOAD=1;", "test", "mv", "test", "rm",
                               "'/home/user/.shinphony-agent/shinphony-hook-\(helperHash)'"])
        let download = try XCTUnwrap(shell.commands.first { $0.hasPrefix("SHINPHONY_DOWNLOAD=1") })
        XCTAssertTrue(download.contains("--max-filesize 128 "))
        XCTAssertTrue(download.contains("'\(HookRelease.origin)/agent/targets/agent/\(helperHash).linux-amd64'"))
        XCTAssertTrue(shell.commands.contains { $0.hasPrefix("test -f ") && $0.contains("sha256sum") })
        let known = await w.distribution().knowsVerifiedHelperHash(helperHash)
        XCTAssertTrue(known)
    }

    final class Published: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var done: Bool {
            get { lock.withLock { value } }
            set { lock.withLock { value = newValue } }
        }
    }

    /// An unsafe helper is never run on a receipt: it needs the signed catalog, and offline that fails.
    func testAnUnsafeHelperWithAReceiptNeedsTheReleaseServer() async throws {
        let w = await world()
        w.release.cdnOffline = true
        let computer = KeyComputer()
        computer.safe = false
        do {
            _ = try await HookKeyHelperPreparer(distribution: w.distribution())
                .prepare(session(computer), previouslyVerifiedHash: helperHash)
            XCTFail("an unsafe helper was prepared offline")
        } catch {
            XCTAssertEqual((error as? HookReleaseError)?.isTransport, true, "\(error)")
        }
        XCTAssertFalse(computer.commands.contains { $0.contains(" keys ") })
        let known = await w.distribution().knowsVerifiedHelperHash(helperHash)
        XCTAssertFalse(known)
    }

    /// The key path is POSIX and never root (ssh_key_installer.dart); a connection without a shell is refused.
    func testWindowsRootAndShellLessConnectionsAreRefused() async throws {
        let w = await world()
        let cases: [(KeyComputer, String)] = [
            (KeyComputer(platform: "Windows\nX64\nC:\\Users\\user\n"), "keys_platform_not_supported"),
            (KeyComputer(uid: "0\n"), "keys_root_not_supported"),
        ]
        for (computer, code) in cases {
            do {
                _ = try await HookKeyHelperPreparer(distribution: w.distribution())
                    .prepare(session(computer), previouslyVerifiedHash: nil)
                XCTFail(code)
            } catch {
                XCTAssertEqual(error as? DeviceKeySetupError, .hook(code: code))
            }
            XCTAssertEqual(w.release.manifestRequests, 0, code)
        }
        do {
            _ = try await HookKeyHelperPreparer(distribution: w.distribution())
                .prepare(FakeConnection(hook: NoHook()), previouslyVerifiedHash: helperHash)
            XCTFail("a shell-less connection was prepared")
        } catch {
            XCTAssertEqual(error as? DeviceKeySetupError, .hookNotVerified)
        }
    }
}
