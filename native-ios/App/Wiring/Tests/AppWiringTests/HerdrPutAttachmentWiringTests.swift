import AppWiring
import Foundation
import Sessions
import ShinFiles
import XCTest

/// #940: terminal attachments on hc sessions land via `terminal.put`, on the terminal's own machine.
final class HerdrPutAttachmentWiringTests: XCTestCase {
    private final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var calls: [(String, [String: Any])] = []
        var sftpWrites: [String] = []
        var sftpRemoved: [String] = []
        var puts: [(String, [String: Any])] { lock.withLock { calls } }
        func record(_ method: String, _ params: [String: Any]) { lock.withLock { calls.append((method, params)) } }
    }

    private struct FakeSFTP: AttachmentUploadBackend {
        let recorder: Recorder
        func write(remotePath: String, chunks: AsyncThrowingStream<Data, Error>,
                   progress: @escaping @Sendable (Int) -> Void) async throws {
            var total = 0
            for try await chunk in chunks { total += chunk.count }
            progress(total)
            recorder.sftpWrites.append(remotePath)
        }
        func remove(remotePaths: [String]) async throws -> [String] {
            recorder.sftpRemoved += remotePaths
            return []
        }
    }

    private func stream(_ data: Data) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(data.prefix(data.count / 2))
            continuation.yield(data.dropFirst(data.count / 2))
            continuation.finish()
        }
    }

    private func backend(
        terminal: String, recorder: Recorder, sftp: Bool,
        reply: @escaping @Sendable ([String: Any]) throws -> [String: Any]
    ) -> HerdrPutAttachmentBackend {
        let fallback: HerdrPutAttachmentBackend.Fallback? = sftp ? { @Sendable in FakeSFTP(recorder: recorder) } : nil
        return HerdrPutAttachmentBackend(
            terminal: terminal,
            exchange: { method, params in
                recorder.record(method, params.value)
                return HerdrRPCPayload(try reply(params.value))
            },
            fallback: fallback)
    }

    func testFederatedPutReturnsRemoteMachinePathWithZeroSFTPCalls() async throws {
        let recorder = Recorder()
        let backend = backend(terminal: "devbox/t7", recorder: recorder, sftp: false) { _ in
            ["path": "/home/me/.herdr/put/t7/shinphony-1-1-a.png", "bytes": 4]
        }
        let data = Data([1, 2, 3, 4])
        try await backend.write(remotePath: "/root/shinphony-1-1-a.png", chunks: stream(data), progress: { _ in })
        let call = try XCTUnwrap(recorder.puts.first)
        XCTAssertEqual(recorder.puts.count, 1)
        XCTAssertEqual(call.0, "terminal.put")
        XCTAssertEqual(call.1["terminal"] as? String, "devbox/t7")
        XCTAssertEqual(call.1["name"] as? String, "shinphony-1-1-a.png")
        XCTAssertEqual(call.1["data"] as? String, data.base64EncodedString())
        XCTAssertEqual(recorder.sftpWrites, [])
        let result = backend.remap(.inserted(
            references: "x", remotePaths: ["/root/shinphony-1-1-a.png"]))
        XCTAssertEqual(result, .inserted(
            references: AttachmentUploadPipeline.references(for: ["/home/me/.herdr/put/t7/shinphony-1-1-a.png"]),
            remotePaths: ["/home/me/.herdr/put/t7/shinphony-1-1-a.png"]))
    }

    func testOverEightMegabytesAndMissingMethodFallBackToSFTPOnLocalHc() async throws {
        let recorder = Recorder()
        let local = backend(terminal: "t7", recorder: recorder, sftp: true) { _ in
            ["path": "/never", "bytes": 0]
        }
        let big = Data(count: HcPut.maxBytes + 1)
        try await local.write(remotePath: "/root/big.bin", chunks: stream(big), progress: { _ in })
        XCTAssertEqual(recorder.puts.count, 0, "over the cap: no put attempt")
        XCTAssertEqual(recorder.sftpWrites, ["/root/big.bin"])

        let old = backend(terminal: "t7", recorder: recorder, sftp: true) { _ in
            throw HcMultiplexClient.Failure.unsupportedMethod("terminal.put")
        }
        try await old.write(remotePath: "/root/a.png", chunks: stream(Data([1, 2])), progress: { _ in })
        XCTAssertEqual(recorder.puts.count, 1)
        XCTAssertEqual(recorder.sftpWrites, ["/root/big.bin", "/root/a.png"])
        XCTAssertEqual(
            old.remap(.inserted(references: "r", remotePaths: ["/root/a.png"])),
            .inserted(references: "r", remotePaths: ["/root/a.png"]), "SFTP paths stay as written")
    }

    func testFederatedWithoutPutSurfacesClearErrorAndNeverTouchesSFTP() async throws {
        let recorder = Recorder()
        let federated = backend(terminal: "devbox/t7", recorder: recorder, sftp: false) { _ in
            throw HcMultiplexClient.Failure.unsupportedMethod("terminal.put")
        }
        do {
            try await federated.write(remotePath: "/root/a.png", chunks: stream(Data([1, 2])), progress: { _ in })
            XCTFail("expected an error")
        } catch let error as HerdrPutAttachmentError {
            XCTAssertEqual(error, .unavailableOnFederated(machine: "devbox"))
            XCTAssertTrue(error.description.contains("devbox"))
        }
        XCTAssertEqual(recorder.sftpWrites, [])
    }

    func testPlainSessionsKeepSFTPBackend() {
        XCTAssertNil(HerdrPutAttachmentBackend.terminalAddress(manager: .tmux, name: "main"))
        XCTAssertNil(HerdrPutAttachmentBackend.terminalAddress(manager: .rex, name: "t7"))
        XCTAssertEqual(HerdrPutAttachmentBackend.terminalAddress(manager: .hc, name: "devbox/t7"), "devbox/t7")
        XCTAssertNil(HerdrPutAttachmentBackend.terminalAddress(manager: .hc, name: "bad address"))
    }
}
