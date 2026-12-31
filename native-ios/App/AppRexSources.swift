import AppCore
import AppWiring
import Foundation
import RexSnapshot
import Sessions
import ShinConnect
import ShinModels

/// Rex blocks over the chain: probes host (auto-detecting Windows vs POSIX) then opens `dial-stdio` exec streams.
enum AppRexSources {
    static func make() -> ChainSessionSources.RexMaker {
        { connection, session, size in
            guard let target = connection.attach ?? session.target else { throw SessionSourceUnavailable.rex }
            let chain = connection.connection
            let probed = try await RexChainWiring.probe(expectedSocket: target.rexSocket, on: chain)
            let opener = try RexChainWiring.streamOpener(for: probed, on: chain) { channel in
                ChannelRexStream(channel: channel)
            }
            let source = RexTerminalSource(
                target: RexTarget(
                    block: target.name, socket: target.rexSocket ?? probed.server.socket,
                    instanceId: target.rexInstanceId, sessionId: target.rexSessionId,
                    sessionLabel: target.rexSessionLabel
                ),
                server: probed.server, columns: size.columns, rows: size.rows,
                openStream: opener,
                convert: RexSnapshot.converter
            )
            return SessionSource(source: source, resize: { source.resize(columns: $0, rows: $1) })
        }
    }
}

final class ChannelRexStream: RexByteStream {
    let channel: any ByteChannel

    init(channel: any ByteChannel) {
        self.channel = channel
    }

    var incoming: AsyncThrowingStream<Data, Error> {
        let output = channel.output
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await chunk in output { continuation.yield(chunk) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func write(_ data: Data) async throws {
        try await channel.write(data)
    }

    func close() async {
        await channel.close()
    }
}
