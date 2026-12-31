import AppCore
import AppWiring
import Foundation
import ShinConnect
import ShinConnectTesting
import ShinKit
import ShinKitTesting
import ShinModels
import XCTest

private struct LeaseCatalog: ServerCatalog {
    let profiles: [ServerProfile]
    func servers() async -> [ServerProfile]? { profiles }
    func hostPins(serverID: String) async -> Set<String>? { nil }
}

/// A pooled transport that only records whether it was closed.
final class LeaseConnection: ChainConnection, @unchecked Sendable {
    let plan: ConnectionPlan
    private let lock = NSLock()
    private var _closed = false
    var closed: Bool { lock.withLock { _closed } }

    init(plan: ConnectionPlan) { self.plan = plan }

    func openShell(_ request: ShellRequest) async throws -> any ByteChannel { FakeByteChannel() }
    func exec(_ command: String) async throws -> any ByteChannel { FakeByteChannel() }
    func openTCPStream(host: String, port: Int) async throws -> any ByteChannel { FakeByteChannel() }
    func openSFTPStream() async throws -> any ByteChannel { FakeByteChannel() }
    func close() async { lock.withLock { _closed = true } }
}

/// Dials a fresh `LeaseConnection` each time and keeps them in order.
actor FreshConnector: ChainConnector {
    private(set) var connections: [LeaseConnection] = []
    var dials: Int { connections.count }

    func connect(_ plan: ConnectionPlan, hostKeys: any HopHostKeys, secrets: any HopSecrets) async -> ChainOutcome {
        for hop in plan.hops {
            _ = await hostKeys.verify(HostKeyConnector.key, for: hop)
        }
        let connection = LeaseConnection(plan: plan)
        connections.append(connection)
        return .connected(connection)
    }
}

/// PW-D2 (#979): the workspace tools take typed roles. Control tools share the computer's `.service` transport, Files
/// and attachments take the `.transfer` one; one eviction after a roam heals every tool on that transport (#960).
@MainActor
final class TransportLeaseWiringTests: XCTestCase {
    private let studio = ServerProfile(id: "s1", name: "Studio", host: "127.0.0.1", port: 22, username: "me")

    private func world() -> (M5ToolConnections, FreshConnector, ConnectionPool) {
        let clock = ManualClock()
        let connector = FreshConnector()
        let pool = ConnectionPool(services: EnsureServices(
            connector: connector, knownHosts: MemoryHostRecords(), hostKeyPrompt: RecordingTrustPrompt(.trust),
            gate: CountingCredentialGate(needsUser: .no, outcome: .unlocked),
            secrets: { _ in ReadySecrets() }, targetCheck: PresentTargetCheck(),
            lifecycle: ManualLifecyclePhaseSource(.active), clock: clock,
            userWait: DeadlineUserWaitClock(clock: clock), trace: RecordingTraceSink()))
        return (M5ToolConnections(ensurer: pool, catalog: LeaseCatalog(profiles: [studio])), connector, pool)
    }

    func testToolsTakeTypedRoles() {
        XCTAssertEqual(M5ToolConnections.role(serverID: "s1", tool: "files"), .transfer(serverID: "s1"))
        XCTAssertEqual(M5ToolConnections.role(serverID: "s1", tool: "attachments"), .transfer(serverID: "s1"))
        for tool in ["git", "server-info", "host-monitor", "herdr-helpers", "hc-history", "tmux-links"] {
            XCTAssertEqual(M5ToolConnections.role(serverID: "s1", tool: tool), .service(serverID: "s1"), tool)
        }
        XCTAssertEqual(M5ToolConnections.targetID(serverID: "s1", tool: "files"), EnsureRole.transfer(serverID: "s1").poolKey)
        XCTAssertEqual(LiveConnections.serverID(forEnsureID: EnsureRole.service(serverID: "s1").poolKey), "s1")
        XCTAssertNil(LiveConnections.serverID(forEnsureID: "tab-7"))
    }

    func testEvictingServiceAndTransferTransportsHealsTools() async throws {
        let (tools, connector, _) = world()
        let git = try await tools.ensured(serverID: "s1", tool: "git", entry: .retry)
        let info = try await tools.ensured(serverID: "s1", tool: "server-info", entry: .retry)
        let files = try await tools.ensured(serverID: "s1", tool: "files", entry: .retry)
        var dials = await connector.dials
        XCTAssertEqual(dials, 2, "one service transport for git + server info, one transfer transport for Files")
        XCTAssertTrue(git.connection as AnyObject === info.connection as AnyObject)
        XCTAssertFalse(git.connection as AnyObject === files.connection as AnyObject)

        // A roam: one eviction of the service transport heals every control tool at once.
        await tools.evict(serverID: "s1", tool: "git")
        let first = try await XCTUnwrapAsync(await connector.connections.first)
        let closed = first.closed
        XCTAssertTrue(closed)
        let git2 = try await tools.ensured(serverID: "s1", tool: "git", entry: .retry)
        let info2 = try await tools.ensured(serverID: "s1", tool: "server-info", entry: .retry)
        dials = await connector.dials
        XCTAssertEqual(dials, 3)
        XCTAssertTrue(git2.connection as AnyObject === info2.connection as AnyObject)
        XCTAssertFalse(git2.connection as AnyObject === git.connection as AnyObject)
        // Files keeps its own transport through a service eviction ...
        let files2 = try await tools.ensured(serverID: "s1", tool: "files", entry: .retry)
        XCTAssertTrue(files2.connection as AnyObject === files.connection as AnyObject)
        // ... and its own eviction redials only the transfer transport.
        await tools.evict(serverID: "s1", tool: "files")
        let files3 = try await tools.ensured(serverID: "s1", tool: "files", entry: .retry)
        let info3 = try await tools.ensured(serverID: "s1", tool: "server-info", entry: .retry)
        dials = await connector.dials
        XCTAssertEqual(dials, 4)
        XCTAssertFalse(files3.connection as AnyObject === files.connection as AnyObject)
        XCTAssertTrue(info3.connection as AnyObject === git2.connection as AnyObject)
    }
}

private func XCTUnwrapAsync<T>(_ value: T?, file: StaticString = #filePath, line: UInt = #line) async throws -> T {
    try XCTUnwrap(value, file: file, line: line)
}
