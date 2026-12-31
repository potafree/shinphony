import Foundation
import ShinModels
import XCTest
@testable import ShinPairing

/// notification_installer_test.dart, the installer cases of host_helper_test.dart and update_configure_test.dart.
/// The native installer has only the daemon path; the Flutter legacy notifier (`loadNotifierAsset` →
/// `legacy_helper_retired`) is retired, so its cases are ported to the daemon equivalents.
final class HookInstallerTests: XCTestCase {
    func testWindowsHelperOnlyInstallInvokesOnPlatformCallbackWithWindows() async throws {
        let host = FakeHookDaemonHost { $0.windows = true }
        let bytes = package
        let installer = HookInstaller(shell: host, client: client, registry: registry, privacy: privacy,
                                      source: .package({ _ in bytes }), onPlatform: { id, platform in
            XCTAssertEqual(id, "helper")
            XCTAssertEqual(platform.os, "windows")
            await PlatformCallbackLog.shared.record(id)
        })
        _ = try await installer.install(HookInstallRequest(hostId: "helper", helperOnly: true))
        let names = await PlatformCallbackLog.shared.names
        XCTAssertTrue(names.contains("helper"))
    }

    func testHostCheckReportsPlatformCallbackOnReadOnlyReach() async {
        let shell = ScriptShell { command, _ in
            command.hasPrefix("uname") ? ok("Linux\nx86_64\n/home/test") :
                ok(#"{"service":"running","releaseSequence":100,"apiVersion":2,"setupJobs":true}"#)
        }
        let registry = MemoryHookRegistry(["check": HookRegistryRow(binary: String(repeating: "a", count: 64), profile: "p")])
        let checker = HookHostCheck(shell: shell, catalog: FakeCatalog(), registry: registry, onPlatform: { id, platform in
            XCTAssertEqual(platform.os, "linux")
            await PlatformCallbackLog.shared.record(id)
        })
        _ = await checker.check("check")
        let names = await PlatformCallbackLog.shared.names
        XCTAssertTrue(names.contains("check"))
    }


    let policy: JSONValue = .object([
        "enabled": .bool(true),
        "metadataURL": .string("https://downloads.potafree.net/agent/stable/metadata/"),
        "targetsURL": .string("https://downloads.potafree.net/agent/targets/"),
        "root": .object(["signed": .object(["_type": .string("root")])]),
    ])
    let package = Data([1, 2, 3])
    var client = FakeNotificationClient()
    var privacy = MemoryPrivacyStore()
    var registry = MemoryHookRegistry()

    override func setUp() {
        client = FakeNotificationClient()
        privacy = MemoryPrivacyStore()
        registry = MemoryHookRegistry()
    }

    func installer(_ host: FakeHookDaemonHost, catalog: FakeCatalog? = nil) -> HookInstaller {
        let bytes = package
        return HookInstaller(shell: host, client: client, registry: registry, privacy: privacy,
                             source: catalog.map(HookArtifactSource.signedRelease) ?? .package({ _ in bytes }))
    }

    func installError(_ body: () async throws -> String?) async -> HookInstallError? {
        do {
            _ = try await body()
            return nil
        } catch {
            return error as? HookInstallError ?? HookInstallError("other")
        }
    }

    // MARK: notification_installer_test.dart

    func testServerFirstDownloadNeverTransfersThePackageThroughThePhone() async throws {
        for windows in [false, true] {
            let host = FakeHookDaemonHost { $0.windows = windows }
            let catalog = FakeCatalog()
            let installer = self.installer(host, catalog: catalog)
            _ = try await installer.install(HookInstallRequest(hostId: "remote-\(windows)"))
            let downloads = await catalog.binaryDownloads
            XCTAssertEqual(downloads, 0)
            XCTAssertEqual(host.with { $0.uploads }, 0)
            host.with { $0.commands.removeAll() }
            _ = try await installer.install(HookInstallRequest(hostId: "remote-\(windows)", checkOnly: true))
            XCTAssertFalse(host.joined.contains("curl"))
            XCTAssertFalse(host.joined.contains("ensure-service"))
            host.with { $0.validFiles.removeAll(); $0.downloadFails = true }
            let error = await installError { try await installer.install(HookInstallRequest(hostId: "remote-\(windows)")) }
            XCTAssertEqual(error?.code, "host_download_failed")
            let after = await catalog.binaryDownloads
            XCTAssertEqual(after, 0)
            XCTAssertEqual(host.with { $0.uploads }, 0)
        }
    }

    func testRemoteIntegrityFailureNeverFallsBackToPhone() async {
        let host = FakeHookDaemonHost { $0.downloadCorrupt = true }
        let catalog = FakeCatalog()
        let error = await installError { try await installer(host, catalog: catalog).install(HookInstallRequest(hostId: "corrupt")) }
        XCTAssertNotNil(error)
        let downloads = await catalog.binaryDownloads
        XCTAssertEqual(downloads, 0)
        XCTAssertEqual(host.with { $0.uploads }, 0)
        XCTAssertFalse(host.joined.contains("'ensure-service'"))
    }

    func testDaemonAcceptsADurableJobWithoutClaimingDeliveryCheckDoesNotPair() async throws {
        let host = FakeHookDaemonHost()
        let installer = self.installer(host)
        let message = try await installer.install(HookInstallRequest(hostId: "host-one"))
        XCTAssertTrue(message?.contains("server has accepted") == true)
        XCTAssertFalse(message?.contains("setup complete") == true)
        XCTAssertEqual(client.pairs, 1)
        XCTAssertFalse(host.joined.contains(String(repeating: "b", count: 43)), "the code never reaches argv")
        let result = try await installer.install(HookInstallRequest(hostId: "host-one", checkOnly: true))
        XCTAssertTrue(result?.contains("Codex backend could not be fully verified") == true)
        XCTAssertEqual(client.pairs, 1)
        XCTAssertEqual(host.commands.filter { $0.contains("'ensure-service'") }.count, 1)
    }

    func testDaemonRecoveryRevokesThenResetsOnlyTheSelectedProfile() async throws {
        let host = FakeHookDaemonHost { $0.paired = true }
        _ = try await installer(host).install(HookInstallRequest(hostId: "host-one", resetPairing: true))
        XCTAssertEqual(client.relayCalls, ["/v1/hosts/revoke", "/v1/pair"])
        let reset = try XCTUnwrap(host.commands.firstIndex { $0.contains("'reset-profile'") })
        let pair = try XCTUnwrap(host.commands.firstIndex { $0.contains("'pair'") })
        XCTAssertLessThan(reset, pair)
        let resetInput = host.inputObjects().first { $0["code"] == nil && $0["jobId"] == nil }
        XCTAssertEqual(resetInput?["hostId"], .string("host-one"))
    }

    func testDaemonFailedJobIsAnErrorNotANeutralStatusReceipt() async {
        let host = FakeHookDaemonHost { $0.running = true; $0.jobState = "failed"; $0.jobCode = "existing_codex_notify" }
        await registry.set("host-one", HookRegistryRow(binary: sha256(package), profile: "p"))
        let error = await installError { try await installer(host).install(HookInstallRequest(hostId: "host-one", checkOnly: true)) }
        XCTAssertEqual(error?.code, "existing_codex_notify")
        XCTAssertEqual(client.pairs, 0)
    }

    func testPartialUploadIsNeverExecutedAndRetryUsesAFreshStagingPath() async throws {
        let host = FakeHookDaemonHost { $0.uploadCorrupt = true }
        let installer = self.installer(host)
        let error = await installError { try await installer.install(HookInstallRequest(hostId: "host-one")) }
        XCTAssertEqual(error?.code, "artifact_mismatch")
        XCTAssertFalse(host.joined.contains("'ensure-service'"))
        XCTAssertEqual(client.pairs, 0)
        host.with { $0.uploadCorrupt = false }
        _ = try await installer.install(HookInstallRequest(hostId: "host-one"))
        let paths = host.with { $0.uploadedPaths }
        XCTAssertEqual(Set(paths).count, 2)
        XCTAssertTrue(paths.allSatisfy { $0.hasSuffix(".part") })
        XCTAssertTrue(host.commands.contains { $0.hasPrefix("mv -n ") })
    }

    func testStatusReusesVerifiedInstalledDaemonWithoutAnyUpload() async throws {
        let host = FakeHookDaemonHost { $0.running = true }
        host.with { $0.validFiles.insert("/home/test user/.shinphony-agent/agent-\(sha256(package))") }
        await registry.set("host-one", HookRegistryRow(binary: sha256(package), profile: "p"))
        let result = try await installer(host).install(HookInstallRequest(hostId: "host-one", checkOnly: true))
        XCTAssertTrue(result?.contains("Codex backend could not be fully verified") == true)
        XCTAssertEqual(host.with { $0.uploads }, 0)
        XCTAssertEqual(client.pairs, 0)
        XCTAssertFalse(host.joined.contains("'ensure-service'"))
    }

    /// Daemon order: service, pairing (code on stdin), setup job; the code is never in argv and a second run reuses
    /// the pairing.
    func testOneClickOrdersPreflightPairingInstallTestNoCodeInArgv() async throws {
        let host = FakeHookDaemonHost()
        _ = try await installer(host).install(HookInstallRequest(hostId: "host-one"))
        XCTAssertEqual(client.pairs, 1)
        let code = String(repeating: "b", count: 43)
        XCTAssertTrue(host.inputObjects().contains { $0["code"] == .string(code) })
        XCTAssertFalse(host.joined.contains(code))
        let service = try XCTUnwrap(host.commands.firstIndex { $0.contains("'ensure-service'") })
        let pair = try XCTUnwrap(host.commands.firstIndex { $0.contains("'pair'") })
        let setup = try XCTUnwrap(host.commands.firstIndex { $0.contains("'setup'") })
        XCTAssertLessThan(service, pair)
        XCTAssertLessThan(pair, setup)
        _ = try await installer(host).install(HookInstallRequest(hostId: "host-one"))
        XCTAssertEqual(client.pairs, 1, "reuse the pairing, no credential rotation")
    }

    func testExistingIntegrationStopsBeforeConsumingPairingCode() async {
        let host = FakeHookDaemonHost { $0.failAt = "'ensure-service'" }
        let error = await installError { try await installer(host).install(HookInstallRequest(hostId: "host-one")) }
        XCTAssertEqual(error?.code, "existing_codex_notify")
        XCTAssertEqual(client.pairs, 0)
        XCTAssertTrue(host.inputs.isEmpty)
    }

    func testNonProNeverTouchesSSH() async {
        client.setPro(false)
        let host = FakeHookDaemonHost()
        do {
            _ = try await installer(host).install(HookInstallRequest(hostId: "host-one"))
            XCTFail("non-Pro installed")
        } catch {
            XCTAssertTrue(error is FakeNotificationClient.ProRequired)
        }
        XCTAssertTrue(host.commands.isEmpty)
        XCTAssertEqual(client.pairs, 0)
    }

    func testExplicitRecoveryRevokesBeforeObtainingANewPairCode() async throws {
        let host = FakeHookDaemonHost { $0.paired = true }
        _ = try await installer(host, catalog: FakeCatalog()).install(HookInstallRequest(hostId: "host-one", resetPairing: true))
        XCTAssertEqual(client.relayCalls, ["/v1/hosts/revoke", "/v1/pair"])
        let reset = try XCTUnwrap(host.commands.firstIndex { $0.contains("reset-profile") })
        let pair = try XCTUnwrap(host.commands.firstIndex { $0.contains("'pair'") })
        XCTAssertLessThan(reset, pair)
    }

    func testClaudeChoiceInstallsOnlyClaudeHooks() async throws {
        let host = FakeHookDaemonHost()
        _ = try await installer(host).install(HookInstallRequest(hostId: "host-one", agent: .claude))
        let job = host.inputObjects().first { $0["jobId"] != nil }
        XCTAssertEqual(job?["agent"], .string("claude"))
        XCTAssertFalse(host.inputObjects().contains { $0["agent"] == .string("codex") })
    }

    func testWindowsUsesEncodedPowerShellAndStdinForPairing() async throws {
        let host = FakeHookDaemonHost { $0.windows = true }
        let recorded = RecordingShell(inner: host)
        let installer = HookInstaller(shell: recorded, client: client, registry: registry, privacy: privacy,
                                      source: .package({ _ in Data([1, 2, 3]) }))
        _ = try await installer.install(HookInstallRequest(hostId: "host-one"))
        XCTAssertTrue(host.commands.contains { $0.contains("Get-FileHash") })
        let code = String(repeating: "b", count: 43)
        XCTAssertTrue(host.inputObjects().contains { $0["code"] == .string(code) })
        XCTAssertFalse(recorded.raw.joined().contains(code))
        let hookCalls = recorded.raw.filter { HookShellSyntax.decodePowerShell($0).contains("'pairing-status'") }
        XCTAssertFalse(hookCalls.isEmpty)
        XCTAssertTrue(hookCalls.allSatisfy { $0.hasPrefix("powershell.exe -NoLogo -NoProfile -NonInteractive -EncodedCommand ") })
    }

    func testPlatformAndQuotingHandleSpacesAndRejectUnknowns() {
        XCTAssertEqual(try HookPlatform.parse("Darwin\narm64\n/Users/test user\n").target, "darwin-arm64")
        XCTAssertThrowsError(try HookPlatform.parse("Linux\nmips\n/home/test")) {
            XCTAssertEqual($0 as? HookInstallError, HookInstallError("unsupported_platform"))
        }
        XCTAssertEqual(HookShellSyntax.quote("a'b"), "'a'\\''b'")
    }

    func testRemoteSshHookInstallDownloadsOnTheHostAndNeverUploads() async throws {
        let host = FakeHookDaemonHost(jump: JumpHostTarget(host: "demo-host.lan", username: "demo-user", jumpName: "Devbox"))
        let catalog = FakeCatalog()
        _ = try await installer(host, catalog: catalog).install(HookInstallRequest(hostId: "jump-host"))
        XCTAssertEqual(host.with { $0.uploads }, 0)
        let downloads = await catalog.binaryDownloads
        XCTAssertEqual(downloads, 0)
        let sideband = host.with { $0.sidebandCommands }
        XCTAssertTrue(sideband.contains {
            $0.hasPrefix("ssh -o BatchMode=yes") && $0.contains("demo-host.lan") && $0.contains("SHINPHONY_DOWNLOAD=1")
                && $0.contains("--output") && $0.contains("agent/targets/")
        }, "the host-download curl runs over the sideband")
        XCTAssertTrue(sideband.contains { $0.contains("agent/stable/manifest.json") })
    }

    func testPairingJSONCarriesTheNotificationKeyAndTheLinesChoice() async throws {
        let host = FakeHookDaemonHost()
        _ = try await installer(host, catalog: FakeCatalog()).install(
            HookInstallRequest(hostId: "host-one", e2ePublicKey: String(repeating: "c", count: 43), liveActivityLines: false))
        let pair = try XCTUnwrap(host.inputObjects().first { $0["e2e"] != nil })
        XCTAssertEqual(pair["e2e"], .object(["v": .int(1), "pub": .string(String(repeating: "c", count: 43))]))
        XCTAssertEqual(pair["liveActivityLines"], .bool(false))
        let e2e = await privacy.e2e["host-one"]
        XCTAssertEqual(e2e, true)
    }

    func testAnOlderHookPairsOnThePlainPathAndIsMarkedLegacy() async throws {
        let host = FakeHookDaemonHost { $0.rejectE2E = true }
        let message = try await installer(host, catalog: FakeCatalog()).install(
            HookInstallRequest(hostId: "host-old", e2ePublicKey: String(repeating: "c", count: 43)))
        XCTAssertTrue(message?.contains("server has accepted") == true)
        XCTAssertEqual(client.pairs, 1)
        let e2e = await privacy.e2e["host-old"]
        XCTAssertEqual(e2e, false)
        let bodies = host.inputObjects().filter { $0["code"] != nil }
        XCTAssertEqual(bodies.count, 2)
        XCTAssertNotNil(bodies.first?["e2e"])
        XCTAssertNil(bodies.last?["e2e"])
    }

    func testAPairedHostReceivesAChangedLiveActivityChoiceOnReach() async throws {
        let host = FakeHookDaemonHost { $0.running = true; $0.paired = true; $0.statusPrivate = true; $0.statusLines = false }
        _ = try await installer(host, catalog: FakeCatalog()).install(HookInstallRequest(hostId: "host-one", liveActivityLines: true))
        let update = try XCTUnwrap(host.inputObjects().first { $0["liveActivityLines"] == .bool(true) })
        guard case let .string(profile)? = update["profile"] else { return XCTFail("no profile") }
        XCTAssertFalse(profile.isEmpty)
        XCTAssertNil(update["code"])
        let applied = await privacy.linesApplied["host-one"]
        XCTAssertEqual(applied, true)
    }

    func testAPairedLegacyHostBecomesPrivateOnTheNextReach() async throws {
        let host = FakeHookDaemonHost {
            $0.running = true; $0.paired = true; $0.statusPrivate = false; $0.statusLines = false; $0.statusE2eSupported = true
        }
        _ = try await installer(host, catalog: FakeCatalog()).install(
            HookInstallRequest(hostId: "host-upgrade", e2ePublicKey: String(repeating: "c", count: 43)))
        let update = try XCTUnwrap(host.inputObjects().first { $0["e2e"] != nil })
        XCTAssertEqual(update["e2e"], .object(["v": .int(1), "pub": .string(String(repeating: "c", count: 43))]))
        XCTAssertNil(update["code"])
        let e2e = await privacy.e2e["host-upgrade"]
        XCTAssertEqual(e2e, true)
    }

    func testTheAutoUpgradeAlsoCarriesTheLiveActivityChoice() async throws {
        let host = FakeHookDaemonHost {
            $0.running = true; $0.paired = true; $0.statusPrivate = false; $0.statusLines = false; $0.statusE2eSupported = true
        }
        _ = try await installer(host, catalog: FakeCatalog()).install(
            HookInstallRequest(hostId: "host-upgrade", e2ePublicKey: String(repeating: "c", count: 43), liveActivityLines: true))
        let update = try XCTUnwrap(host.inputObjects().first { $0["e2e"] != nil })
        XCTAssertEqual(update["liveActivityLines"], .bool(true))
        let applied = await privacy.linesApplied["host-upgrade"]
        XCTAssertEqual(applied, true)
    }

    func testAnOlderHookOnAnExistingPairingReportsNoE2eSupport() async throws {
        let host = FakeHookDaemonHost { $0.running = true; $0.paired = true; $0.statusPrivate = false }
        _ = try await installer(host, catalog: FakeCatalog()).install(
            HookInstallRequest(hostId: "host-old", e2ePublicKey: String(repeating: "c", count: 43)))
        XCTAssertFalse(host.inputObjects().contains { $0["e2e"] != nil })
        let e2e = await privacy.e2e["host-old"]
        XCTAssertEqual(e2e, false)
    }

    func testRemoteSshOfflinePackageUploadsThroughTheJumpHost() async throws {
        let host = FakeHookDaemonHost(jump: JumpHostTarget(host: "demo-host.lan", username: "demo-user", jumpName: "Devbox"))
        _ = try await installer(host).install(HookInstallRequest(hostId: "jump-host"))
        XCTAssertEqual(host.with { $0.uploads }, 1)
        XCTAssertEqual(host.with { $0.validFiles.filter { !$0.hasSuffix(".part") }.count }, 1)
        XCTAssertFalse(host.commands.contains { $0.contains("--output") })
    }

    // MARK: host_helper_test.dart (installer cases)

    func testHelperSetupDoesNotRegisterPhonePairEnableUpdatesOrConfigureAgentHooks() async throws {
        client.setPro(false)
        let host = FakeHookDaemonHost()
        let message = try await installer(host).install(HookInstallRequest(hostId: "helper-only", helperOnly: true))
        XCTAssertEqual(message, "Helper ready")
        XCTAssertTrue(host.commands.contains { $0.contains("'ensure-service'") })
        XCTAssertFalse(host.commands.contains { $0.contains("'pair'") || $0.contains("'setup'") || $0.contains("configure-updates") })
        XCTAssertTrue(client.relayCalls.isEmpty)
        let row = await registry.read("helper-only")
        XCTAssertEqual(row?.binary, sha256(package))
    }

    func testNotificationOnlyOperationRefusesUnpreparedHostWithoutDownloading() async {
        let host = FakeHookDaemonHost()
        let error = await installError { try await installer(host).install(HookInstallRequest(hostId: "unprepared", helperPrepared: true)) }
        XCTAssertNotNil(error)
        XCTAssertFalse(host.commands.contains { $0.contains("curl") || $0.contains("ensure-service") })
    }

    func testNotificationPairingNeverRepairsAStoppedServiceImplicitly() async {
        await registry.set("stopped", HookRegistryRow(binary: hash64("a"), profile: "profile"))
        let host = FakeHookDaemonHost()
        let error = await installError { try await installer(host).install(HookInstallRequest(hostId: "stopped", helperPrepared: true)) }
        XCTAssertEqual(error?.code, "service_unavailable")
        XCTAssertFalse(host.commands.contains { $0.contains("install-service") || $0.contains("ensure-service") || $0.contains("curl") })
    }

    // MARK: update_configure_test.dart

    func testModeConfiguresAutomaticUpdatesOnAHookThatDoesNotReportThemConfigured() async throws {
        for windows in [false, true] {
            for mode in ["helperPrepared", "checkOnly"] {
                let host = FakeHookDaemonHost { $0.windows = windows }
                let hostId = "cfg-\(mode)-\(windows)"
                _ = try await installer(host, catalog: FakeCatalog(policy: policy)).install(HookInstallRequest(hostId: hostId))
                host.with { $0.configures = 0; $0.inputs.removeAll(); $0.updatesConfigured = nil }
                let fresh = FakeCatalog(policy: policy)
                let request = HookInstallRequest(hostId: hostId, checkOnly: mode == "checkOnly", helperPrepared: mode == "helperPrepared")
                _ = try? await installer(host, catalog: fresh).install(request)
                XCTAssertEqual(host.with { $0.configures }, 1, "\(mode) windows=\(windows)")
                XCTAssertTrue(host.inputs.contains { (try? JSONValue(parsingJSON: $0)) == policy })
                let prepares = await fresh.prepares
                XCTAssertEqual(prepares, 1)
                host.with { $0.configures = 0; $0.updatesConfigured = true }
                let again = FakeCatalog(policy: policy)
                _ = try? await installer(host, catalog: again).install(request)
                XCTAssertEqual(host.with { $0.configures }, 0, "a configured (or disabled) policy is never rewritten")
                let againPrepares = await again.prepares
                XCTAssertEqual(againPrepares, 0)
            }
        }
    }

    func testAFailedConfigureNeverFailsTheCheckAndAnOfflinePhoneSkipsIt() async throws {
        let host = FakeHookDaemonHost()
        _ = try await installer(host, catalog: FakeCatalog(policy: policy)).install(HookInstallRequest(hostId: "cfg-fail"))
        host.with { $0.updatesConfigured = false; $0.configureFails = true; $0.configures = 0 }
        let message = try await installer(host, catalog: FakeCatalog(policy: policy)).install(HookInstallRequest(hostId: "cfg-fail", checkOnly: true))
        XCTAssertNotNil(message)
        XCTAssertEqual(host.with { $0.configures }, 1)
        host.with { $0.configures = 0 }
        let offline = FakeCatalog(failure: HookReleaseError.transport("offline"), policy: policy)
        let message2 = try await installer(host, catalog: offline).install(HookInstallRequest(hostId: "cfg-fail", checkOnly: true))
        XCTAssertNotNil(message2)
        XCTAssertEqual(host.with { $0.configures }, 0)
    }

    func testHelperOnlySetupConfiguresAutomaticUpdatesWhenTheHookDoesNotReportThemConfigured() async throws {
        let host = FakeHookDaemonHost()
        _ = try? await installer(host, catalog: FakeCatalog(policy: policy)).install(HookInstallRequest(hostId: "cfg-helper", helperOnly: true))
        XCTAssertEqual(host.with { $0.configures }, 1)
        XCTAssertFalse(host.commands.contains { $0.contains("'pair'") || $0.contains("'setup'") })
    }

    // MARK: M37: the failing stage is kept

    func testAFailedInstallKeepsItsStageInTheHostJournal() async throws {
        let root = try temporaryDirectory("hook-journal-")
        defer { try? FileManager.default.removeItem(atPath: root) }
        // A real shell for the journal; the Hook itself and the download are answered here.
        let shell = LocalShell { command in
            if command.hasPrefix("uname") { return ok("Darwin\narm64\n\(root)\n") }
            if command.hasPrefix("curl ") { return fail(7) }
            if command.contains("SHINPHONY_DOWNLOAD=1") { return fail(7) }
            if command.contains("shasum -a 256") { return fail() }
            return nil
        }
        let installer = HookInstaller(shell: shell, client: client, registry: registry, privacy: privacy, source: .signedRelease(FakeCatalog()))
        do {
            _ = try await installer.install(HookInstallRequest(hostId: "journal-host"))
            XCTFail("the download cannot succeed")
        } catch {
            XCTAssertEqual(error as? HookInstallError, HookInstallError("host_download_failed"))
        }
        let platform = HookPlatform(os: "darwin", arch: "arm64", home: root)
        let key = String(sha256(Data("journal-host".utf8)).prefix(24))
        let read = await HookInstallProgress(shell: LocalShell(), platform: platform, key: key).read()
        XCTAssertEqual(read, "Installation failed. Last stage: Downloading on the server. Check the host before retrying.")
    }

    func testThePostInstallCheckIsIndependentAndKeepsItsFailingStage() async throws {
        // The install succeeds, but the independent check finds the service stopped: its stage is what is shown.
        let host = FakeHookDaemonHost()
        let installer = self.installer(host)
        let check = HookHostCheck(shell: ScriptShell { command, _ in
            command.hasPrefix("uname") ? ok("Linux\naarch64\n/home/test user") : fail(1, "service_unavailable")
        }, catalog: FakeCatalog(), registry: registry)
        let status = try await HookSetupOperation(installer: installer, check: check).installAndCheck("setup-host")
        XCTAssertEqual(status.failure, .service)
        XCTAssertEqual(status.diagnostic, "service_status · service_unavailable")
        XCTAssertFalse(status.usable)
        XCTAssertTrue(host.commands.contains { $0.contains("'ensure-service'") }, "the installer ran")
    }
}

/// Records the raw (encoded) commands before the fake host decodes them.
final class RecordingShell: HookShell, @unchecked Sendable {
    let inner: any HookShell
    private let lock = NSLock()
    private var log: [String] = []
    init(inner: any HookShell) { self.inner = inner }
    var raw: [String] { lock.withLock { log } }
    func run(_ command: String, input: String?) async throws -> HookShellResult {
        lock.withLock { log.append(command) }
        return try await inner.run(command, input: input)
    }
    func upload(_ path: String, _ bytes: Data) async throws { try await inner.upload(path, bytes) }
}

private actor PlatformCallbackLog {
    static let shared = PlatformCallbackLog()
    private(set) var names: Set<String> = []
    func record(_ name: String) { names.insert(name) }
}
