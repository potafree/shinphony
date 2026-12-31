import Foundation
import Sessions
import ShinConnect
import ShinL10n
import ShinModels
import ShinMosh

/// Errors surfaced when a Mosh-configured `ServerProfile` cannot start a Mosh terminal source.
/// Mosh profiles never silently fall back to plain SSH.
public enum MoshSourceError: Error, Equatable, Sendable {
    case unsupportedTarget(RemoteSessionManager)
    case jumpHostUnsupported(String)

    public var providerFailure: RemoteProviderFailure {
        switch self {
        case .unsupportedTarget(.hc), .unsupportedTarget(.rex):
            return RemoteProviderFailure(
                .unavailable,
                L10n.Wiring.moshHcRex
            )
        case let .unsupportedTarget(manager):
            return RemoteProviderFailure(
                .unavailable,
                L10n.Wiring.moshUnsupportedTarget(manager.label)
            )
        case let .jumpHostUnsupported(jumpName):
            return RemoteProviderFailure(
                .unavailable,
                L10n.Wiring.moshJumpHost(jumpName)
            )
        }
    }
}

/// Maps Mosh bootstrap and source-selection errors to user-facing `RemoteProviderFailure` values.
public enum MoshFailureMapper {
    public static func providerFailure(for error: Error) -> RemoteProviderFailure? {
        if let bootstrap = error as? MoshBootstrapError {
            return bootstrap.providerFailure
        }
        if let source = error as? MoshSourceError {
            return source.providerFailure
        }
        return nil
    }
}

/// Thread-safe record of the most recent Mosh provider failure per open session ID, so the UI can surface
/// actionable bootstrap errors (such as missing `mosh-server`) when the registry marks a session `.failed(.link)`.
public final class MoshFailureBoard: @unchecked Sendable {
    private let lock = NSLock()
    private var failures: [String: RemoteProviderFailure] = [:]

    public init() {}

    public func record(_ failure: RemoteProviderFailure, for sessionID: String) {
        lock.withLock { failures[sessionID] = failure }
    }

    public func clear(for sessionID: String) {
        lock.withLock { _ = failures.removeValue(forKey: sessionID) }
    }

    public func failure(for sessionID: String) -> RemoteProviderFailure? {
        lock.withLock { failures[sessionID] }
    }
}

/// Runs `MoshBootstrap` over an ensured `ChainConnection`, draining stdout and stderr concurrently (M67).
public enum ChainMoshBootstrap {
    public static func bootstrap(
        profile: ServerProfile,
        startup: String = MoshBootstrapCommand.defaultStartup,
        locale: String = MoshBootstrapCommand.defaultLocale,
        on connection: any ChainConnection,
        outputLimit: Int = 256 * 1024
    ) async throws -> MoshBootstrapResult {
        try await MoshBootstrap.bootstrap(
            profile: profile,
            startup: startup,
            locale: locale
        ) { command in
            let channel = try await connection.exec(command)
            async let stdoutTask = collectStream(channel.output, limit: outputLimit)
            async let stderrTask = collectStream(channel.errors, limit: outputLimit)
            let stdoutData: Data
            let stderrData: Data
            do {
                stdoutData = try await stdoutTask
                stderrData = try await stderrTask
            } catch {
                await channel.close()
                throw error
            }
            let exitCode = await channel.exitStatus() ?? 0
            await channel.close()
            return MoshBootstrapCommandOutput(
                exitCode: exitCode,
                stdout: stdoutData,
                stderr: stderrData
            )
        }
    }

    private static func collectStream(
        _ stream: AsyncThrowingStream<Data, any Error>,
        limit: Int
    ) async throws -> Data {
        var data = Data()
        for try await chunk in stream {
            if data.count < limit {
                data.append(chunk.prefix(limit - data.count))
            }
        }
        return data
    }
}
