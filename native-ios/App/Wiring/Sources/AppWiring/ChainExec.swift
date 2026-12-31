import Foundation
import ShinConnect
import Sessions

/// Runs one command on a signed-in chain and collects its output, up to `limit` bytes.
public enum ChainExec {
    public struct Result: Sendable, Equatable {
        public var status: Int32?
        public var output: String
    }

    public static func run(_ command: String, on connection: any ChainConnection, limit: Int = 4 * 1024 * 1024) async throws -> Result {
        let channel = try await connection.exec(command)
        var data = Data()
        do {
            for try await chunk in channel.output {
                data.append(chunk)
                if data.count > limit { break }
            }
            try Task.checkCancellation()
        } catch {
            await channel.close()
            throw error
        }
        let status = await channel.exitStatus()
        await channel.close()
        return Result(status: status, output: String(decoding: data.prefix(limit), as: UTF8.self))
    }
    static func sidebandResult(_ command: String, on connection: any ChainConnection) async throws -> SidebandCommandResult {
        let channel = try await connection.exec(command)
        do {
            async let output = collect(channel.output)
            async let stderr = collect(channel.errors)
            let (out, err) = try await (output, stderr)
            try Task.checkCancellation()
            let status = await channel.exitStatus()
            await channel.close()
            try Task.checkCancellation()
            return SidebandCommandResult(output: out, status: Int(status ?? -1), stderr: err)
        } catch {
            await channel.close()
            throw error
        }
    }

    private static func collect(_ stream: AsyncThrowingStream<Data, any Error>) async throws -> String {
        let limit = 4 * 1024 * 1024
        var data = Data()
        for try await chunk in stream {
            guard data.count + chunk.count <= limit else { throw SidebandError.outputTooLarge(limit: limit) }
            data.append(chunk)
        }
        return String(decoding: data, as: UTF8.self)
    }
}
