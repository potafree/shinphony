import ShinStore
import AppWiring
import Foundation
import SettingsUI
import ShinKit
import ShinKitTesting
import ShinModels
import XCTest

private let linuxProbeOutput = """
__SHINMON_V1__
__SHINMON_OS__
Linux
__SHINMON_HOST__
prod-1
__SHINMON_PLATFORM__
Linux 6.8.0 x86_64
__SHINMON_CORES__
4
__SHINMON_UPTIME__
500.25 1000.00
__SHINMON_CPU_LINUX__
cpu  100 0 50 800 50 0 0 0 0 0
__SHINMON_MEM_LINUX__
MemTotal:       8388608 kB
MemAvailable:   4194304 kB
"""

private let windowsProbeOutput = """
__SHINMON_V1__
__SHINMON_OS__
Windows
__SHINMON_HOST__
WIN-BUILD
__SHINMON_PLATFORM__
Microsoft Windows 11 Pro 10.0.26100 (AMD64)
__SHINMON_CORES__
16
__SHINMON_CPU_WINDOWS__
12
"""

@MainActor
private final class CountingHostMonitorCollector: HostMonitorCollecting {
    private(set) var calls = 0

    func collectSample(for target: ServerInfoTarget, allowAuthorization: Bool) async throws -> HostMonitorRawSample {
        calls += 1
        return HostMonitorRawSample(platform: .linux, hostname: "h", platformDescription: "Linux", cores: 1, receivedAt: 0)
    }
}

@MainActor
final class HostMonitorWiringTests: XCTestCase {
    func testUnknownHostPersistsDetectedWindowsPlatformSoNewCollectorSkipsPosixProbe() async throws {
        try await assertWindowsPersistence(initial: nil)
    }

    func testStaleCachedPosixPlatformSelfHealsToWindowsWhenHostReinstalled() async throws {
        try await assertWindowsPersistence(initial: "Linux")
    }

    private func assertWindowsPersistence(initial: String?) async throws {
        let defaults = DefaultsStore(backend: InMemoryDefaultsBackend())
        let receipt = await defaults.migrationRead().receipt
        await ServerPlatformStore.record(serverID: "s1", platform: initial, defaults: defaults, receipt: receipt)
        var commands: [String] = []
        func makeCollector() -> M5HostMonitorCollector {
            M5HostMonitorCollector(platform: {
                await ServerPlatformStore.read(serverID: "s1", defaults: defaults).map(M5RemoteShellPlatform.init(platformName:))
            }, onDetected: { platform in
                XCTAssertEqual(platform, .windows)
                await ServerPlatformStore.record(serverID: "s1", platform: "Windows", defaults: defaults, receipt: receipt)
            }) { command, _ in
                commands.append(command)
                return command == HostMonitorProbe.windowsCommand ? windowsProbeOutput : ""
            }
        }
        let target = M5ServerInfoWiring.target(for: server)
        _ = try await makeCollector().collectSample(for: target, allowAuthorization: false)
        XCTAssertEqual(commands, [HostMonitorProbe.posixCommand, HostMonitorProbe.windowsCommand])
        commands = []
        _ = try await makeCollector().collectSample(for: target, allowAuthorization: false)
        XCTAssertEqual(commands, [HostMonitorProbe.windowsCommand])
    }


    private let server = ServerProfile(
        id: "s1", name: "Production", host: "prod.example", port: 22, username: "deploy", authMethod: .password)

    private func until(_ condition: () -> Bool) async {
        for _ in 0..<200 where !condition() {
            try? await Task.sleep(nanoseconds: 2_000_000)
        }
    }

    func testCollectorRunsPosixProbeOnceAndParsesTheSampleWithDeviceClock() async throws {
        var commands: [String] = []
        var allows: [Bool] = []
        let collector = M5HostMonitorCollector(now: { 42.5 }) { command, allow in
            commands.append(command)
            allows.append(allow)
            return linuxProbeOutput
        }
        let target = M5ServerInfoWiring.target(for: server)
        let sample = try await collector.collectSample(for: target, allowAuthorization: true)
        XCTAssertEqual(commands, [HostMonitorProbe.posixCommand])
        XCTAssertEqual(allows, [true])
        XCTAssertEqual(sample.platform, .linux)
        XCTAssertEqual(sample.hostname, "prod-1")
        XCTAssertEqual(sample.receivedAt, 42.5)
        XCTAssertEqual(sample.monotonicSeconds, 500.25)
        XCTAssertEqual(collector.detectedPlatform, .posix)
        XCTAssertEqual(M5HostMonitorWiring.tool, "host-monitor")
    }

    func testUnknownPlatformFallsBackToPowerShellOnceThenRemembersWindows() async throws {
        var commands: [String] = []
        let collector = M5HostMonitorCollector { command, _ in
            commands.append(command)
            return command == HostMonitorProbe.windowsCommand
                ? windowsProbeOutput : "'/bin/sh' is not recognized as an internal or external command"
        }
        let target = M5ServerInfoWiring.target(for: server)
        let first = try await collector.collectSample(for: target, allowAuthorization: false)
        XCTAssertEqual(first.platform, .windows)
        XCTAssertEqual(commands, [HostMonitorProbe.posixCommand, HostMonitorProbe.windowsCommand])
        XCTAssertEqual(collector.detectedPlatform, .windows)
        _ = try await collector.collectSample(for: target, allowAuthorization: false)
        XCTAssertEqual(commands.count, 3, "the next tick sends only the PowerShell probe")
        XCTAssertEqual(commands.last, HostMonitorProbe.windowsCommand)
    }

    func testKnownWindowsHostRunsOnlyPowerShellAndUnmarkedOutputFails() async throws {
        var commands: [String] = []
        let collector = M5HostMonitorCollector(platform: { .windows }) { command, _ in
            commands.append(command)
            return windowsProbeOutput
        }
        let target = M5ServerInfoWiring.target(for: server)
        let sample = try await collector.collectSample(for: target, allowAuthorization: false)
        XCTAssertEqual(sample.platform, .windows)
        XCTAssertEqual(commands, [HostMonitorProbe.windowsCommand])

        let known = M5HostMonitorCollector(platform: { .posix }) { _, _ in "permission denied" }
        do {
            _ = try await known.collectSample(for: target, allowAuthorization: false)
            XCTFail("unmarked output must fail")
        } catch let error as ServerStatusError {
            XCTAssertEqual(error, .other)
        }

        struct Boom: Error {}
        let failing = M5HostMonitorCollector(platform: { .posix }) { _, _ in throw Boom() }
        do {
            _ = try await failing.collectSample(for: target, allowAuthorization: false)
            XCTFail("transport failure must throw")
        } catch let error as ServerStatusError {
            XCTAssertEqual(error, .network)
        }
    }

    func testLifecycleBindingPausesPollerOffActiveAndResumesOnActive() async throws {
        XCTAssertEqual(M5HostMonitorWiring.phase(.active), .active)
        XCTAssertEqual(M5HostMonitorWiring.phase(.inactive), .inactive)
        XCTAssertEqual(M5HostMonitorWiring.phase(.background), .background)

        let collector = CountingHostMonitorCollector()
        let slow = HostMonitorTiming(firstDeltaDelay: 3_600, interval: 3_600, tickTimeout: 5, idlePauseTicks: 200)
        let poller = M5HostMonitorWiring.poller(server: server, collector: collector, timing: slow)
        XCTAssertEqual(poller.target.id, "s1")
        XCTAssertEqual(poller.target.address, "deploy@prod.example")
        let source = ManualLifecyclePhaseSource(.active)
        let binding = M5HostMonitorWiring.bindLifecycle(poller, source: source)
        defer { binding.cancel() }

        poller.start(allowAuthorization: true)
        await until { collector.calls == 1 }
        XCTAssertEqual(collector.calls, 1)
        XCTAssertTrue(poller.isRunning)

        source.set(.background)
        await until { poller.lifecycle == .background }
        XCTAssertEqual(poller.lifecycle, .background)
        XCTAssertEqual(poller.state, .paused(.lifecycle))
        XCTAssertFalse(poller.isRunning)

        source.set(.active)
        await until { collector.calls == 2 }
        XCTAssertEqual(collector.calls, 2)
        XCTAssertTrue(poller.isRunning)

        poller.stop()
        XCTAssertFalse(poller.isRunning)
    }
}
