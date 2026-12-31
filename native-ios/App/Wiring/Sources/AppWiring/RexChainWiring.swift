import Foundation
import Sessions
import ShinConnect

/// Bridges `ChainConnection` to `RexTransport.probe` and `RexTransport.dialCommand` with automatic Windows detection.
public enum RexChainWiring {
    public static func detectNativeWindows(
        expectedSocket: String?, knownWindows: Bool? = nil, on connection: any ChainConnection
    ) async -> Bool {
        if let expectedSocket, RexTarget.isPipe(expectedSocket) {
            return true
        }
        if let knownWindows {
            return knownWindows
        }
        let capabilities = await RemoteShellCapabilities.detect { command in
            let result = try await ChainExec.run(command, on: connection, limit: 64 * 1024)
            return RemotePlatformCommandResult(exitCode: Int(result.status ?? -1), stdout: result.output)
        }
        return capabilities.nativeWindows
    }

    public static func probe(
        expectedSocket: String? = nil, knownWindows: Bool? = nil, on connection: any ChainConnection
    ) async throws -> RexProbeResult {
        let nativeWindows = await detectNativeWindows(
            expectedSocket: expectedSocket, knownWindows: knownWindows, on: connection
        )
        return try await RexTransport.probe(expectedSocket: expectedSocket, nativeWindows: nativeWindows) { command in
            let result = try await ChainExec.run(command, on: connection)
            return (exitCode: result.status.map(Int.init), denied: false, output: result.output)
        }
    }

    public static func dialCommand(for probe: RexProbeResult) throws -> String {
        try RexTransport.dialCommand(socket: probe.server.socket, binary: probe.binary)
    }

    public static func streamOpener(
        for probe: RexProbeResult, on connection: any ChainConnection,
        makeStream: @escaping @Sendable (any ByteChannel) -> any RexByteStream
    ) throws -> RexStreamOpener {
        try RexTransport.execStreamOpener(socket: probe.server.socket, binary: probe.binary) { command in
            makeStream(try await connection.exec(command))
        }
    }
}
