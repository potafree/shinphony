import Foundation
import ShinModels
import XCTest
@testable import ShinPairing

/// host_helper_test.dart (the read-only check): not detected / update available / up to date, the failing stage,
/// and M36 (a network failure keeps the last observed capability).
final class HookHostCheckTests: XCTestCase {
    let digest = String(repeating: "a", count: 64)

    /// The Dart `ReadRemote`: a running Hook on Linux, overridable status fields.
    func readShell(running: Int = 100, fails: Bool = false, fields: [String: String] = [:]) -> ScriptShell {
        ScriptShell { command, _ in
            if fails { return fail(1, "offline") }
            if command.hasPrefix("uname") { return ok("Linux\nx86_64\n/home/test") }
            var status = ["\"service\"": "\"running\"", "\"releaseSequence\"": "\(running)", "\"apiVersion\"": "2", "\"setupJobs\"": "true"]
            for (key, value) in fields { status["\"\(key)\""] = value }
            return ok("{" + status.map { "\($0.key):\($0.value)" }.joined(separator: ",") + "}")
        }
    }

    func stageShell(_ status: Result<HookShellResult, HookShellError>, probe: HookShellResult = ok("Darwin\narm64\n/tmp/test")) -> ScriptShell {
        ScriptShell { command, _ in
            if command.hasPrefix("uname") { return probe }
            return try status.get()
        }
    }

    func check(_ shell: any HookShell, catalog: FakeCatalog = FakeCatalog(), host: String = "host",
               row: HookRegistryRow? = nil, timeout: Duration = .seconds(8)) async -> HookStatus {
        let registry = MemoryHookRegistry([host: row ?? HookRegistryRow(binary: digest, profile: "profile")])
        return await HookHostCheck(shell: shell, catalog: catalog, registry: registry, catalogTimeout: timeout).check(host)
    }

    func testCheckFailuresRetainASafeStageAndNeverPromoteCompatibility() async {
        let valid = #"{"service":"running","releaseSequence":100,"apiVersion":2,"setupJobs":true}"#
        let unsafeDir = await check(stageShell(.success(fail(1, "unsafe_state_directory_acl\r\n"))))
        XCTAssertEqual(unsafeDir.failure, .stateDirectory)
        XCTAssertEqual(unsafeDir.diagnostic, "service_status · unsafe_state_directory_acl")
        XCTAssertFalse(unsafeDir.usable)
        let wrapped = await check(stageShell(.success(fail(1, "#< CLIXML\r\nunsafe_state_directory\r\n<Objs Version=\"1.1.0.1\"><S S=\"Error\">SECRET</S></Objs>"))))
        XCTAssertEqual(wrapped.failure, .stateDirectory)
        XCTAssertEqual(wrapped.diagnostic, "service_status · unsafe_state_directory")
        XCTAssertTrue(HookFailure.stateDirectory.message.contains("Set up Hook"))
        let unsafeOther = await check(stageShell(.success(fail(1, "unsafe_state_directory_acl SECRET"))))
        XCTAssertEqual(unsafeOther.diagnostic, "service_status · exit_1")
        let cases: [(ScriptShell, HookFailure, String)] = [
            (stageShell(.failure(.connection)), .connection, "service_status"),
            (stageShell(.success(fail(1, "service_unavailable\n"))), .service, "service_status"),
            (stageShell(.success(fail(127, "SECRET"))), .command, "service_status"),
            (stageShell(.success(ok("SECRET invalid json"))), .response, "service_status"),
            (stageShell(.success(ok(valid)), probe: ok("SECRET")), .platform, "platform_probe"),
        ]
        for (shell, failure, stage) in cases {
            let result = await check(shell)
            XCTAssertEqual(result.failure, failure)
            XCTAssertTrue(result.diagnostic?.hasPrefix(stage) == true, "\(String(describing: result.diagnostic))")
            XCTAssertFalse(result.diagnostic?.contains("SECRET") ?? false)
            XCTAssertFalse(result.usable)
        }
        let verified = await check(readShell(), catalog: FakeCatalog(failure: HookReleaseError.invalid("SECRET")))
        XCTAssertEqual(verified.failure, .verification)
        XCTAssertEqual(verified.diagnostic, "signed_update · verification_failed")
        XCTAssertEqual(verified.running, 100)
        XCTAssertFalse(verified.usable)
    }

    func testMissingReceiptOffersSetupWithoutExecutingOrInstallingAnything() async {
        let shell = readShell()
        let status = await HookHostCheck(shell: shell, catalog: FakeCatalog(), registry: MemoryHookRegistry()).check("absent")
        XCTAssertEqual(status.state, .notDetected)
        XCTAssertTrue(shell.commands.isEmpty)
    }

    func testChecksRunningReleaseAgainstCatalogAndNeverInstallOnRead() async {
        let catalog = FakeCatalog()
        let older = readShell(running: 100)
        let first = await check(older, catalog: catalog)
        XCTAssertEqual(first.state, .updateAvailable)
        let current = readShell(running: 200)
        let second = await check(current, catalog: catalog)
        XCTAssertEqual(second.state, .ready)
        await catalog.set(failure: HookReleaseError.transport("offline"))
        let offline = await check(current, catalog: catalog)
        XCTAssertEqual(offline.state, .unknown)
        let failing = readShell(fails: true)
        let failed = await check(failing, catalog: catalog)
        XCTAssertEqual(failed.state, .unknown)
        for command in older.commands + current.commands + failing.commands {
            XCTAssertTrue(command.hasPrefix("uname") || command.hasSuffix("status"), command)
        }
    }

    func testAStalledCatalogTimesOutWithoutLosingCompatibleCapabilities() async {
        let catalog = FakeCatalog()
        await catalog.set(gate: { try? await Task.sleep(for: .seconds(30)) })
        let started = Date()
        let status = await check(readShell(), catalog: catalog, timeout: .milliseconds(200))
        XCTAssertLessThan(Date().timeIntervalSince(started), 10)
        XCTAssertEqual(status.state, .unknown)
        XCTAssertTrue(status.usable)
    }

    func testCatalogTransportFailuresKeepCapabilitiesButNotLatestVersionClaims() async {
        for failure: any Error in [HookReleaseError.transport("release_network"), HookReleaseError.transport("release_download_failed"),
                                   HookShellError.connection] {
            let status = await check(readShell(), catalog: FakeCatalog(failure: failure))
            XCTAssertTrue(status.usable)
            XCTAssertEqual(status.state, .unknown)
            XCTAssertNil(status.latest)
        }
    }

    func testOfflineIncompatibleHookDoesNotClaimCompatibility() async {
        let status = await check(readShell(fields: ["apiVersion": "1"]), catalog: FakeCatalog(failure: HookReleaseError.transport("offline")))
        XCTAssertEqual(status.failure, .updateNetwork)
        XCTAssertFalse(status.usable)
    }

    func testOfflineCatalogPreservesCompatibleCapabilities() async {
        let shell = readShell()
        let status = await check(shell, catalog: FakeCatalog(failure: HookReleaseError.transport("offline")))
        XCTAssertEqual(status.state, .unknown)
        XCTAssertEqual(status.running, 100)
        XCTAssertNil(status.latest)
        XCTAssertTrue(status.usable)
        XCTAssertEqual(shell.commands.count, 2)
        XCTAssertTrue(shell.commands.allSatisfy { $0.hasPrefix("uname") || $0.hasSuffix("status") })
    }

    func testOfflineCatalogCannotPromoteInvalidCapabilities() async {
        let invalid: [[String: String]] = [["apiVersion": "1"], ["apiVersion": "null"], ["apiVersion": "2.0"], ["setupJobs": "false"],
                                           ["setupJobs": "\"true\""], ["service": "\"stopped\""], ["releaseSequence": "0"],
                                           ["releaseSequence": "\"100\""]]
        for fields in invalid {
            let status = await check(readShell(fields: fields), catalog: FakeCatalog(failure: HookReleaseError.transport("offline")))
            XCTAssertFalse(status.usable, "\(fields)")
        }
    }

    func testCatalogVerificationFailuresAndInvalidLocalIdentityFailClosed() async throws {
        for failure: any Error in [HookReleaseError.invalid("release_signature_invalid"),
                                   HookReleaseError.invalid("release_expired_or_downgraded"), HookReleaseError.trustWriteFailed] {
            let status = await check(readShell(), catalog: FakeCatalog(failure: failure))
            XCTAssertEqual(status.state, .unknown)
            XCTAssertFalse(status.usable)
        }
        // A real distribution whose manifest is signed with zeros.
        let (defaults, receipt, _) = await memoryDefaults()
        let zeros = Data(PairJSON.encode(.object(["payload": .string(Data("{}".utf8).base64EncodedString()),
                                                  "signature": .string(Data(repeating: 0, count: 64).base64EncodedString())])).utf8)
        let distribution = HookDistribution(trust: HookTrustStore(defaults: defaults, receipt: receipt),
                                            fetcher: ClosureFetcher { _, _ in zeros })
        let registry = MemoryHookRegistry(["bad": HookRegistryRow(binary: digest, profile: "profile")])
        let real = await HookHostCheck(shell: readShell(), catalog: distribution, registry: registry).check("bad")
        XCTAssertFalse(real.usable)
        let shell = readShell()
        let identity = await check(shell, catalog: FakeCatalog(failure: HookReleaseError.transport("offline")),
                                   row: HookRegistryRow(binary: "../unsafe", profile: "profile"))
        XCTAssertFalse(identity.usable)
        XCTAssertTrue(shell.commands.isEmpty)
    }

    func testWindowsSidebandCheckDoesNotProbeUname() async {
        let commands = LockedList()
        let shell = HookSidebandShell { command in
            commands.append(command)
            let script = HookShellSyntax.decodePowerShell(command)
            if script.contains("OSArchitecture") { return "Windows\r\nX64\r\nC:\\Users\\test" }
            return #"{"service":"running","releaseSequence":200,"apiVersion":2,"setupJobs":true}"#
        }
        let status = await check(shell, row: HookRegistryRow(binary: digest, profile: "profile", platform: "windows"))
        XCTAssertEqual(status.state, .ready)
        XCTAssertTrue(commands.items.allSatisfy { $0.hasPrefix("powershell.exe") })
    }

    // MARK: States

    func testNotDetectedUpdateAvailableAndUpToDateAreDistinct() async {
        let missing = await HookHostCheck(shell: readShell(), catalog: FakeCatalog(), registry: MemoryHookRegistry()).check("h")
        let older = await check(readShell(running: 199))
        let incompatible = await check(readShell(running: 300, fields: ["setupJobs": "false"]))
        let current = await check(readShell(running: 200))
        XCTAssertEqual([missing.state, older.state, incompatible.state, current.state], [.notDetected, .updateAvailable, .updateAvailable, .ready])
        XCTAssertEqual([missing.shortLabel, older.shortLabel, current.shortLabel], ["Not detected", "Update available", "Up to date"])
        XCTAssertEqual(older.latest, 200)
        XCTAssertEqual(older.running, 199)
        XCTAssertTrue(older.usable)
        XCTAssertFalse(incompatible.usable)
    }

    // MARK: M36 (2)

    func testANetworkFailureKeepsTheLastObservedCapabilityAndRunningRelease() async {
        let status = await check(readShell(running: 150), catalog: FakeCatalog(failure: HookReleaseError.transport("release_timeout")))
        XCTAssertEqual(status.running, 150)
        XCTAssertTrue(status.setupSupported)
        XCTAssertTrue(status.usable)
        XCTAssertEqual(status.diagnostic, "signed_update · transport_unavailable")
        XCTAssertEqual(status.shortLabel, "Ready")
    }

    func testANetworkFailureNeverCreatesACapabilityTheHostDidNotReport() async {
        let status = await check(readShell(running: 150, fields: ["apiVersion": "3"]),
                                 catalog: FakeCatalog(failure: HookReleaseError.transport("release_network")))
        XCTAssertEqual(status.running, 150)
        XCTAssertFalse(status.setupSupported)
        XCTAssertFalse(status.usable)
        XCTAssertEqual(status.shortLabel, "Check failed")
    }
}

final class LockedList: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String] = []
    func append(_ value: String) { lock.withLock { values.append(value) } }
    var items: [String] { lock.withLock { values } }
}
