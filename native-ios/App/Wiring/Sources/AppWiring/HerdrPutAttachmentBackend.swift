import Foundation
import Sessions
import ShinFiles
import ShinL10n
import ShinModels

/// Why a terminal attachment could not be delivered through herdr (#940). The text is what the capsule shows.
public enum HerdrPutAttachmentError: Error, Equatable, CustomStringConvertible, Sendable {
    /// A federated terminal whose machine cannot do `terminal.put`; SFTP would land the file on the wrong computer.
    case unavailableOnFederated(machine: String)
    case tooLargeOnFederated(machine: String)
    case failed(String)

    public var description: String {
        switch self {
        case let .unavailableOnFederated(machine):
            return L10n.Wiring.putUnavailableOnFederated(machine)
        case let .tooLargeOnFederated(machine):
            return L10n.Wiring.putTooLargeOnFederated(machine)
        case let .failed(text):
            return text
        }
    }
}

/// #940: attachment upload for an hc terminal through herdr's own `terminal.put`, so the file lands beside the live
/// terminal on ITS machine (a federated `devbox/t7` gets `devbox`'s path, not the Mac mini's). The pipeline keeps
/// its naming, progress and cancel rules; this backend only swaps where the bytes go and the path they come back as.
///
/// - `terminal.put` takes the whole file (at most 8 MB). A bigger file, or a core without `terminal.put`, goes to
///   `fallback` (the SFTP backend) on a local terminal; on a federated one there is no fallback and the error says why.
/// - The files are removed with the terminal, so `remove` has nothing to do for them.
public final class HerdrPutAttachmentBackend: AttachmentUploadBackend, @unchecked Sendable {
    public typealias Fallback = @Sendable () async throws -> any AttachmentUploadBackend

    private let terminal: String
    private let exchange: HerdrHelpersChainRPC.Exchange
    private let fallback: Fallback?
    private let lock = NSLock()
    private var landed: [String: String] = [:]
    private var viaFallback: Set<String> = []

    public init(terminal: String, exchange: @escaping HerdrHelpersChainRPC.Exchange, fallback: Fallback?) {
        self.terminal = terminal
        self.exchange = exchange
        self.fallback = fallback
    }

    /// The `terminal.put` address of an hc session's terminal; nil for every other session (they keep SFTP).
    public static func terminalAddress(manager: RemoteSessionManager, name: String) -> String? {
        manager == .hc && RemoteSessionTarget.isValidHcAddress(name) ? name : nil
    }

    private var machine: String? {
        terminal.firstIndex(of: "/").map { String(terminal[..<$0]) }
    }

    public func write(
        remotePath: String, chunks: AsyncThrowingStream<Data, Error>, progress: @escaping @Sendable (Int) -> Void
    ) async throws {
        var iterator = chunks.makeAsyncIterator()
        var data = Data()
        while let chunk = try await iterator.next() {
            data.append(chunk)
            if data.count > HcPut.maxBytes {
                guard let fallback else { throw HerdrPutAttachmentError.tooLargeOnFederated(machine: machine ?? terminal) }
                try await write(
                    through: fallback, remotePath: remotePath,
                    chunks: Self.replay(buffered: data, rest: IteratorBox(iterator)), progress: progress)
                return
            }
            progress(data.count)
        }
        let name = RemotePath.fileName(remotePath)
        guard let params = HcPut.params(terminal: terminal, name: name, data: data) else { return }
        do {
            let reply = try await exchange(HcPut.method, HerdrRPCPayload(params))
            guard let result = HcPut.parseResult(reply.value) else { throw HcPut.Failure.invalidResult }
            lock.withLock { landed[remotePath] = result.path }
            progress(data.count)
        } catch {
            switch HcPut.classify(error) {
            case HcPut.Failure.unsupported:
                guard let fallback else {
                    throw HerdrPutAttachmentError.unavailableOnFederated(machine: machine ?? terminal)
                }
                try await write(
                    through: fallback, remotePath: remotePath,
                    chunks: Self.replay(buffered: data, rest: nil), progress: progress)
            case let failure:
                throw HerdrPutAttachmentError.failed(Self.message(for: failure))
            }
        }
    }

    public func remove(remotePaths: [String]) async throws -> [String] {
        let sftp = lock.withLock { remotePaths.filter { viaFallback.contains($0) } }
        guard !sftp.isEmpty, let fallback else { return [] }
        return try await fallback().remove(remotePaths: sftp)
    }

    /// The pipeline's result with each `terminal.put` file shown under the path its machine reported.
    public func remap(_ result: AttachmentUploadResult) -> AttachmentUploadResult {
        func mapped(_ paths: [String]) -> [String] {
            lock.withLock { paths.map { landed[$0] ?? $0 } }
        }
        switch result {
        case let .inserted(references, remotePaths):
            let paths = mapped(remotePaths)
            return .inserted(references: paths == remotePaths ? references : AttachmentUploadPipeline.references(for: paths),
                             remotePaths: paths)
        case let .partial(completed, references, failedName, detail):
            let paths = mapped(completed)
            return .partial(
                completedRemotePaths: paths,
                references: paths == completed ? references : AttachmentUploadPipeline.references(for: paths),
                failedName: failedName, detail: detail)
        default:
            return result
        }
    }

    private func write(
        through fallback: Fallback, remotePath: String, chunks: AsyncThrowingStream<Data, Error>,
        progress: @escaping @Sendable (Int) -> Void
    ) async throws {
        lock.withLock { _ = viaFallback.insert(remotePath) }
        try await fallback().write(remotePath: remotePath, chunks: chunks, progress: progress)
    }

    private final class IteratorBox: @unchecked Sendable {
        var iterator: AsyncThrowingStream<Data, Error>.Iterator
        init(_ iterator: AsyncThrowingStream<Data, Error>.Iterator) { self.iterator = iterator }
    }

    private static func replay(buffered: Data, rest: IteratorBox?) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    continuation.yield(buffered)
                    while let rest, let chunk = try await rest.iterator.next() {
                        try Task.checkCancellation()
                        continuation.yield(chunk)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func message(for error: Error) -> String {
        if let failure = error as? HcPut.Failure {
            switch failure {
            case .tooLarge: return L10n.Wiring.putTooLarge
            case .unsupported: return L10n.Wiring.putUnsupported
            case .invalidResult: return L10n.Logic.herdrUnreadableReply
            case let .remote(kind, message):
                switch kind {
                case "finished": return L10n.Wiring.putFinished
                case "not_found": return L10n.Wiring.putNotFound
                case "machine_unknown": return L10n.Wiring.putMachineUnknown
                default:
                    let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
                    return text.isEmpty ? L10n.Logic.herdrCoreError : L10n.Logic.herdrCoreMessage(String(text.prefix(160)))
                }
            }
        }
        return HerdrHelperCommandResult.message(for: error)
    }
}
