import Foundation
import os
import XCTest
@testable import Sessions

final class CapabilitiesCacheTests: XCTestCase {
    private struct ProbeTimeoutError: Error {}

    func testCapabilitiesProbedOncePerTransportGeneration() async {
        let cache = RemoteShellCapabilitiesCache<Int>()
        let probeRuns = OSAllocatedUnfairLock(initialState: 0)

        for _ in 0..<10 {
            let caps = await cache.capabilities(for: "s1", generation: 1) { command in
                probeRuns.withLock { $0 += 1 }
                if command == "uname -s" {
                    return RemotePlatformCommandResult(exitCode: 0, stdout: "Linux\n")
                }
                if command == RemoteShellCapabilities.posixProbeCommand {
                    return RemotePlatformCommandResult(exitCode: 0, stdout: "\(RemoteShellCapabilities.posixMarker)\n")
                }
                return RemotePlatformCommandResult(exitCode: 1, stdout: "")
            }
            XCTAssertTrue(caps.supportsPosix)
            XCTAssertFalse(caps.usesPowerShell)
            XCTAssertEqual(caps.platform, "Linux")
        }
        XCTAssertEqual(probeRuns.withLock { $0 }, 2)

        let gen2 = await cache.capabilities(for: "s1", generation: 2) { command in
            probeRuns.withLock { $0 += 1 }
            if command == "uname -s" {
                return RemotePlatformCommandResult(exitCode: 0, stdout: "Darwin\n")
            }
            if command == RemoteShellCapabilities.posixProbeCommand {
                return RemotePlatformCommandResult(exitCode: 0, stdout: "\(RemoteShellCapabilities.posixMarker)\n")
            }
            return RemotePlatformCommandResult(exitCode: 1, stdout: "")
        }
        XCTAssertEqual(gen2.platform, "Darwin")
        XCTAssertEqual(probeRuns.withLock { $0 }, 4)

        let cachedGen2 = await cache.cached(for: "s1", generation: 2)
        XCTAssertEqual(cachedGen2, gen2)
    }

    func testTimedOutProbeIsNotCached() async {
        let cache = RemoteShellCapabilitiesCache<Int>()
        let calls = OSAllocatedUnfairLock(initialState: 0)

        let first = await cache.capabilities(for: "s1", generation: 1) { _ in
            calls.withLock { $0 += 1 }
            throw RemoteProbeTimeout()
        }
        XCTAssertTrue(first.supportsPosix)
        XCTAssertFalse(first.usesPowerShell)
        let afterTimeout = await cache.cached(for: "s1", generation: 1)
        XCTAssertNil(afterTimeout)
        XCTAssertGreaterThan(calls.withLock { $0 }, 0)

        let callsBeforeSecond = calls.withLock { $0 }
        let second = await cache.capabilities(for: "s1", generation: 1) { command in
            calls.withLock { $0 += 1 }
            if command == "uname -s" {
                return RemotePlatformCommandResult(exitCode: 127, stdout: "")
            }
            if command == RemoteShellCapabilities.posixProbeCommand {
                return RemotePlatformCommandResult(exitCode: 1, stdout: "")
            }
            if command == RemoteShellCapabilities.windowsProbeCommand {
                return RemotePlatformCommandResult(exitCode: 0, stdout: "\(RemoteShellCapabilities.windowsMarker)\n")
            }
            throw ProbeTimeoutError()
        }
        XCTAssertGreaterThan(calls.withLock { $0 }, callsBeforeSecond)
        XCTAssertTrue(second.usesPowerShell)
        XCTAssertFalse(second.supportsPosix)

        let callsAfterDefinite = calls.withLock { $0 }
        let third = await cache.capabilities(for: "s1", generation: 1) { _ in
            calls.withLock { $0 += 1 }
            throw ProbeTimeoutError()
        }
        XCTAssertEqual(third, second)
        XCTAssertEqual(calls.withLock { $0 }, callsAfterDefinite)
    }
}
