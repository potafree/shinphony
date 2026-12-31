import Foundation
import ShinModels
import XCTest
@testable import SettingsUI

@MainActor
final class FakeBiometricStatusGate: BiometricStatusGate {
    var hardwareWindowOpen = false
    var biometricEnabled = false
    var windowOpen = false
    private(set) var hardwareChecks = 0
    private(set) var enabledChecks = 0
    private(set) var windowChecks = 0

    func hardwareUnlockWindowOpen() async -> Bool {
        hardwareChecks += 1
        return hardwareWindowOpen
    }

    func biometricEnabled() async -> Bool {
        enabledChecks += 1
        return biometricEnabled
    }

    func biometricWindowOpen() async -> Bool {
        windowChecks += 1
        return windowOpen
    }
}

@MainActor
final class CountingStatusCollector: ServerStatusCollecting {
    var calls = 0
    private(set) var allowAuthorization: [Bool] = []
    var next: () async throws -> HardwareStatusSnapshot = {
        throw ServerStatusError.other
    }

    func collectStatus(for target: ServerInfoTarget, allowAuthorization: Bool) async throws -> HardwareStatusSnapshot {
        calls += 1
        self.allowAuthorization.append(allowAuthorization)
        return try await next()
    }
}

@MainActor
final class ServerInfoModelTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func snapshot(_ hostname: String = "example.invalid") -> HardwareStatusSnapshot {
        HardwareStatusSnapshot(
            hostname: hostname,
            osInfo: "Darwin 25.0",
            uptime: "up 2 days, 3:00",
            workingDirectory: "/Users/tester/project",
            loadAverage: "0.42 0.38 0.30",
            memoryUsage: "4.2 / 8.0 GB",
            diskUsage: "38 / 120 GB (32%)",
            checkedAt: now)
    }

    func testSilentHealthPollsNeverRequestAHardwareKeyExplicitRefreshRemainsAvailable() async {
        let gate = FakeBiometricStatusGate()
        let collector = CountingStatusCollector()
        let target = ServerInfoTarget(
            id: "device-key", name: "Device key", address: "example.invalid",
            keyKind: .hardware)
        let model = ServerInfoModel(target: target, collector: collector, gate: gate)

        await model.refresh(silent: true)
        await model.refreshSilent()
        await model.refreshSilent(force: true)
        XCTAssertEqual(collector.calls, 0)
        XCTAssertEqual(model.status.kind, .unknown)
        XCTAssertEqual(gate.hardwareChecks, 3)

        await model.refresh(silent: false)
        XCTAssertEqual(collector.calls, 1)
        XCTAssertEqual(collector.allowAuthorization, [true])
        XCTAssertEqual(model.status.kind, .failed)
        XCTAssertNotNil(model.status.message)
    }

    func testSilentPollsNeverUnlockAnImportedKeyBehindFaceID() async {
        let gate = FakeBiometricStatusGate()
        gate.biometricEnabled = true
        gate.windowOpen = false
        let collector = CountingStatusCollector()
        let target = ServerInfoTarget(
            id: "imported-key", name: "Imported key", address: "example.invalid",
            keyKind: .imported)
        let model = ServerInfoModel(target: target, collector: collector, gate: gate)

        await model.refresh(silent: true)
        await model.refreshSilent()
        XCTAssertEqual(collector.calls, 0, "silent polls ask for no Face ID")
        XCTAssertEqual(model.status.kind, .unknown)
        XCTAssertEqual(gate.enabledChecks, 2)
        XCTAssertEqual(gate.windowChecks, 2)

        await model.refresh(silent: false)
        XCTAssertEqual(collector.calls, 1, "an explicit refresh may unlock")
    }

    func testSilentPollRunsWhenTheKeyNeedsNoPrompt() async {
        let gate = FakeBiometricStatusGate()
        let collector = CountingStatusCollector()
        collector.next = { [snapshot] in snapshot("mini.local") }
        let target = ServerInfoTarget(
            id: "password", name: "Password host", address: "example.invalid",
            keyKind: .none)
        let model = ServerInfoModel(target: target, collector: collector, gate: gate)

        await model.refresh(silent: true)
        XCTAssertEqual(collector.calls, 1)
        XCTAssertEqual(collector.allowAuthorization, [false])
        XCTAssertEqual(model.status.kind, .online)
        XCTAssertEqual(model.status.snapshot?.hostname, "mini.local")
        XCTAssertNil(model.lastError)
    }

    func testRefreshSetsCheckingOnlineAndFailedStates() async {
        let gate = FakeBiometricStatusGate()
        let collector = CountingStatusCollector()
        let target = ServerInfoTarget(
            id: "host", name: "Mac mini", address: "mini.local", keyKind: .none)

        var release: CheckedContinuation<Void, Never>?
        collector.next = {
            await withCheckedContinuation { release = $0 }
            return HardwareStatusSnapshot(
                hostname: "mini.local", osInfo: "Darwin 25.0", uptime: "up 1 day",
                workingDirectory: "/Users/tester", loadAverage: "0.1 0.2 0.3",
                memoryUsage: "1 / 8 GB", diskUsage: "10 / 100 GB (10%)", checkedAt: Date())
        }
        let model = ServerInfoModel(target: target, collector: collector, gate: gate)
        let task = Task { await model.refreshExplicit() }
        while collector.calls == 0 { await Task.yield() }
        XCTAssertEqual(model.status.kind, .checking)
        release?.resume()
        release = nil
        await task.value
        XCTAssertEqual(model.status.kind, .online)
        XCTAssertEqual(model.status.snapshot?.hostname, "mini.local")

        collector.next = { throw ServerStatusError.timeout }
        await model.refreshExplicit()
        XCTAssertEqual(model.status.kind, .failed)
        XCTAssertEqual(model.lastError, "Connection timed out.")
    }

    func testStatusParserReadsMarkedSectionsAndDefaults() {
        let text = """
        __SHINTERM_HOST__
        mini.local

        __SHINTERM_OS__
        Darwin 25.0

        __SHINTERM_UPTIME__
        up 2 days, 3:00

        __SHINTERM_WORKDIR__
        /Users/tester/project

        __SHINTERM_LOAD__
        0.42 0.38 0.30

        __SHINTERM_MEMORY__
        4.2 / 8.0 GB

        __SHINTERM_DISK__
        38 / 120 GB (32%)
        """
        let snapshot = HardwareStatusSnapshot.parse(text, checkedAt: now)
        XCTAssertEqual(snapshot.hostname, "mini.local")
        XCTAssertEqual(snapshot.osInfo, "Darwin 25.0")
        XCTAssertEqual(snapshot.uptime, "up 2 days, 3:00")
        XCTAssertEqual(snapshot.workingDirectory, "/Users/tester/project")
        XCTAssertEqual(snapshot.loadAverage, "0.42 0.38 0.30")
        XCTAssertEqual(snapshot.memoryUsage, "4.2 / 8.0 GB")
        XCTAssertEqual(snapshot.diskUsage, "38 / 120 GB (32%)")
        XCTAssertEqual(snapshot.checkedAt, now)

        let empty = HardwareStatusSnapshot.parse("not a status payload", checkedAt: now)
        XCTAssertEqual(empty.hostname, "Unknown host")
        XCTAssertEqual(empty.osInfo, "Unknown OS")
        XCTAssertEqual(empty.uptime, "Unknown uptime")
        XCTAssertEqual(empty.loadAverage, "")
        XCTAssertEqual(empty.memoryUsage, "")
        XCTAssertEqual(empty.diskUsage, "")
        XCTAssertTrue(HardwareStatusSnapshot.hasStatusMarkers(text))
        XCTAssertFalse(HardwareStatusSnapshot.hasStatusMarkers("not a status payload"))
        XCTAssertTrue(HardwareStatusSnapshot.hasStatusMarkers("__SHINTERM_HOST__\nx"))
        XCTAssertEqual(
            HardwareStatusSnapshot.preferMarkedOutput("plain", fallback: text), text)
        XCTAssertEqual(
            HardwareStatusSnapshot.preferMarkedOutput(text, fallback: "plain"), text)
        XCTAssertTrue(HardwareStatusSnapshot.command.contains("__SHINTERM_HOST__"))
        XCTAssertTrue(HardwareStatusSnapshot.command.contains("df -h"))
    }
}
