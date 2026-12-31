import Foundation
import ShinFiles
import XCTest
@testable import AppWiring

final class SFTPFileBackendHomeTests: XCTestCase {
    func testReadBytesResolvesTildeBeforeClientRead() async throws {
        let fake = HomePathFakeBackend()
        fake.realPaths["."] = "/Users/u"
        let reads = HomeReadRecorder()
        let backend = SFTPFileBackend(
            backend: fake,
            read: { path, _ in
                await reads.record(path)
                return Data("ok".utf8)
            },
            write: { _, _ in },
            create: { _ in },
            rename: { _, _ in },
            delete: { _ in })

        _ = try await backend.readBytes(path: "~/a.jpg", secret: nil)
        _ = try await backend.readBytes(path: "~/shots/b.png", secret: nil)
        _ = try await backend.readBytes(path: "/abs/c.jpg", secret: nil)

        let paths = await reads.paths
        XCTAssertEqual(paths, ["/Users/u/a.jpg", "/Users/u/shots/b.png", "/abs/c.jpg"])
        XCTAssertEqual(fake.realPathCallCount, 1, "home must be resolved once per backend instance")
    }
}

private actor HomeReadRecorder {
    private(set) var paths: [String] = []
    func record(_ path: String) { paths.append(path) }
}

private final class HomePathFakeBackend: RemoteDirectoryBackend, TransferBackend, @unchecked Sendable {
    var realPaths: [String: String] = [:]
    private let lock = NSLock()
    private var realPathCalls = 0

    var realPathCallCount: Int { lock.withLock { realPathCalls } }

    func realPath(_ path: String) async throws -> String {
        lock.withLock { realPathCalls += 1 }
        return realPaths[path] ?? path
    }

    func listRaw(_ path: String) async throws -> [RawDirectoryEntry] { [] }
    func remoteFileExists(_ path: String) async throws -> Bool { false }
    func uploadChunks(to path: String, chunks: AsyncThrowingStream<Data, Error>,
                      replaceExisting: Bool, progress: @escaping @Sendable (Int) -> Void) async throws {}
    func downloadChunks(from path: String) async throws -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { $0.finish() }
    }
}
