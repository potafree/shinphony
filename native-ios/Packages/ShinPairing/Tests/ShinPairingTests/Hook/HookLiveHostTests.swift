import Foundation
import XCTest
@testable import ShinPairing

/// Tier H (Astra only). Skipped unless `SHINPHONY_HOOK_LIVE=1`; the host test also needs
/// `SHINPHONY_HOOK_TEST_HOST=user@test-host` (a disposable test account reachable with `ssh -o BatchMode=yes`).
/// Never run against a real host by default.
func requireLive() throws {
    guard ProcessInfo.processInfo.environment["SHINPHONY_HOOK_LIVE"] == "1" else {
        throw XCTSkip("tier H: set SHINPHONY_HOOK_LIVE=1 (Astra only; real release server)")
    }
}

/// A `HookShell` over the system `ssh` client, for the tier-H host test only (the app uses `ChainHookShell`).
struct SSHProcessShell: HookShell {
    let destination: String

    func run(_ command: String, input: String?) async throws -> HookShellResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        process.arguments = ["-o", "BatchMode=yes", "-o", "ConnectTimeout=15", destination, command]
        let out = Pipe(), err = Pipe(), stdin = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = stdin
        try process.run()
        if let input { stdin.fileHandleForWriting.write(Data(input.utf8)) }
        try stdin.fileHandleForWriting.close()
        let output = out.fileHandleForReading.readDataToEndOfFile()
        let error = err.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        if process.terminationStatus == 255 { throw HookShellError.connection }
        return HookShellResult(code: process.terminationStatus, output: String(decoding: output, as: UTF8.self),
                               error: String(decoding: error, as: UTF8.self))
    }

    func upload(_ path: String, _ bytes: Data) async throws { throw HookShellError.uploadUnavailable }
}

/// Helper-only setup never pairs: any relay call is a failure.
struct NoRelayClient: HookNotificationClient {
    var lane: PairingLane { .production }
    func requirePro() throws {}
    func installationProfile(_ hostId: String) async throws -> String { "tier-h" }
    func pair(_ hostId: String) async throws -> String { throw HookInstallError("tier_h_must_not_pair") }
    func revoke(_ hostId: String) async throws { throw HookInstallError("tier_h_must_not_revoke") }
}

final class HookLiveHostTests: XCTestCase {
    /// Detect (connection check, discovery) → install (helper only, host downloads the signed release) → the
    /// independent check (M37) → a second read-only check.
    func testTierHDetectInstallAndCheckAgainstATestHost() async throws {
        try requireLive()
        guard let host = ProcessInfo.processInfo.environment["SHINPHONY_HOOK_TEST_HOST"], !host.isEmpty else {
            throw XCTSkip("tier H: set SHINPHONY_HOOK_TEST_HOST=user@test-host")
        }
        let shell = SSHProcessShell(destination: host)
        let hostId = "tier-h-" + host
        let (defaults, receipt, _) = await memoryDefaults()
        let catalog = HookDistribution(trust: HookTrustStore(defaults: defaults, receipt: receipt),
                                       fetcher: URLSessionHookReleaseFetcher())
        let registry = MemoryHookRegistry()
        let outcomes = Outcomes()
        let detected = await HookConnectionCheck(hostId: hostId, shell: shell, registry: registry, board: HookUpdateBoard(),
                                                 record: outcomes.add).run()
        print("TIER-H detect outcomes=\(outcomes.all) binary=\(detected?.binary ?? "none") sequence=\(detected?.sequence ?? 0)")
        let installer = HookInstaller(shell: shell, client: NoRelayClient(), registry: registry, privacy: MemoryPrivacyStore(),
                                      source: .signedRelease(catalog))
        let check = HookHostCheck(shell: shell, catalog: catalog, registry: registry)
        let status = try await HookSetupOperation(installer: installer, check: check).installAndCheck(hostId) { print("TIER-H progress \($0)") }
        print("TIER-H after install: \(status.label) diagnostic=\(status.diagnostic ?? "none")")
        XCTAssertTrue(status.usable, status.diagnostic ?? status.label)
        XCTAssertEqual(status.state, .ready)
        let again = await check.check(hostId)
        print("TIER-H recheck: \(again.label)")
        XCTAssertEqual(again.state, .ready)
        let row = await registry.read(hostId)
        XCTAssertTrue(HookRelease.isHash(row?.binary ?? ""))
    }
}
