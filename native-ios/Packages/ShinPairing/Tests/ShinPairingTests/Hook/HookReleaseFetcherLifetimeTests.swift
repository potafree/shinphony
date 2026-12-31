import Foundation
import XCTest
@testable import ShinPairing

/// M122 (Astra M106 on #585): a fetcher dropped without a fetch must not hand a dying `self` to a new session as its
/// delegate (use-after-free in the invalidate callback), and a fetcher that fetched must still deallocate.
final class HookReleaseFetcherLifetimeTests: XCTestCase {
    private static let rounds = 50

    func testFetchersDroppedWithoutAFetchDeallocateAndDoNotCrash() async throws {
        var released: [Weak] = []
        for _ in 0..<Self.rounds {
            var fetcher: URLSessionHookReleaseFetcher? = URLSessionHookReleaseFetcher()
            released.append(Weak(fetcher))
            fetcher = nil
            _ = fetcher
        }
        // Give the sessions' delegate queues time to deliver didBecomeInvalidWithError.
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(released.filter { $0.object != nil }.count, 0, "every fetcher deallocated")
    }

    func testFetchersThatFetchedDeallocate() async throws {
        let server = try LoopbackHTTPServer { _ in HTTPBody(bytes: Data("ok".utf8)) }
        defer { server.stop() }
        let urls = URLRecorder()
        var released: [Weak] = []
        for _ in 0..<10 {
            var fetcher: URLSessionHookReleaseFetcher? = URLSessionHookReleaseFetcher(
                connectTimeout: 10, totalTimeout: .seconds(30), route: server.route(recording: urls))
            let data = try await fetcher!.fetch(URL(string: HookRelease.origin + "/manifest.json")!, limit: 1024)
            XCTAssertEqual(data, Data("ok".utf8))
            released.append(Weak(fetcher))
            fetcher = nil
            _ = fetcher
        }
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(released.filter { $0.object != nil }.count, 0, "a fetch leaves no strong cycle")
    }

    private struct Weak {
        weak var object: URLSessionHookReleaseFetcher?
        init(_ object: URLSessionHookReleaseFetcher?) { self.object = object }
    }
}
