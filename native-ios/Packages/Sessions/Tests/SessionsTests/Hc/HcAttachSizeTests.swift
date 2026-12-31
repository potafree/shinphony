import Foundation
import XCTest
@testable import Sessions

/// SP-15: `hc attach` paints the screen once, at the PTY size it attached
/// with, and does not repaint on SIGWINCH (captured from hc 0.1.23). So
/// the attach must open at the grid the view shows, and later grid
/// changes must reach the PTY.
final class HcAttachSizeTests: XCTestCase {
    /// A fake host: each open records the PTY size and, once completed,
    /// paints for that size the way hc does.
    final class FakeHcHost {
        var opens: [(Int, Int)] = []
        var transports: [FakeTransport] = []
        private var pending: [(Result<TerminalTransport, Error>) -> Void] = []

        func open(columns: Int, rows: Int, completion: @escaping (Result<TerminalTransport, Error>) -> Void) {
            opens.append((columns, rows))
            pending.append(completion)
        }

        /// Completes the oldest open; hc paints at the size it was opened with.
        func complete() {
            let size = opens[transports.count]
            let transport = FakeTransport()
            transports.append(transport)
            pending.removeFirst()(.success(transport))
            transport.feed("paint@\(size.0)x\(size.1)")
        }

        func fail() {
            pending.removeFirst()(.failure(SpikeTestError.refused))
        }
    }

    enum SpikeTestError: Error { case refused }

    private let marker = "\u{1b}]9;shinphony-hc-detached=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA\u{07}"

    private func make() -> (HcAttachSource, FakeHcHost, Box) {
        let host = FakeHcHost()
        let source = HcAttachSource(detachMarker: marker, open: host.open)
        let box = Box()
        source.onOutput = { box.output.append(String(decoding: $0, as: UTF8.self)) }
        return (source, host, box)
    }

    final class Box {
        var output: [String] = []
    }

    private func sizes(_ list: [(Int, Int)]) -> [[Int]] { list.map { [$0.0, $0.1] } }

    /// The tier B bug: the app opened the attach at 80 x 24 before the view
    /// laid out at 44 x 40, so hc painted 80-column rows into a 44-column grid.
    func testAttachOpensAtTheFirstReportedGridAndPaintsForIt() {
        let (source, host, box) = make()
        source.start()
        XCTAssertEqual(source.state, .running)
        XCTAssertTrue(host.opens.isEmpty, "no attach before the grid is known")
        source.resize(columns: 44, rows: 40)
        XCTAssertEqual(sizes(host.opens), [[44, 40]])
        host.complete()
        XCTAssertEqual(box.output, ["paint@44x40"])
    }

    func testAGridReportedBeforeStartOpensOnStart() {
        let (source, host, box) = make()
        source.resize(columns: 44, rows: 40)
        XCTAssertTrue(host.opens.isEmpty, "nothing opens before start")
        source.start()
        XCTAssertEqual(sizes(host.opens), [[44, 40]])
        host.complete()
        XCTAssertEqual(box.output, ["paint@44x40"])
    }

    /// The keyboard or a rotation changes the grid after the attach is open.
    func testResizesAfterTheAttachOpenedReachThePTY() {
        let (source, host, _) = make()
        source.start()
        source.resize(columns: 44, rows: 40)
        host.complete()
        source.resize(columns: 44, rows: 22)
        source.resize(columns: 90, rows: 20)
        XCTAssertEqual(sizes(host.transports[0].resizes), [[44, 22], [90, 20]])
        XCTAssertEqual(host.opens.count, 1, "a resize never reattaches")
    }

    /// The grid changed while the attach was still opening: the PTY gets
    /// the latest grid as soon as it exists; one open only.
    func testAGridChangeWhileOpeningIsAppliedWhenTheAttachOpens() {
        let (source, host, _) = make()
        source.start()
        source.resize(columns: 44, rows: 40)
        source.resize(columns: 44, rows: 30)
        source.resize(columns: 44, rows: 22)
        XCTAssertEqual(host.opens.count, 1)
        host.complete()
        XCTAssertEqual(sizes(host.transports[0].resizes), [[44, 22]])
    }

    func testAnUnchangedGridWhileOpeningSendsNoResize() {
        let (source, host, _) = make()
        source.start()
        source.resize(columns: 44, rows: 40)
        source.resize(columns: 44, rows: 40)
        host.complete()
        XCTAssertTrue(host.transports[0].resizes.isEmpty)
    }

    func testStopWhileOpeningClosesTheTransportWhenItArrives() {
        let (source, host, box) = make()
        source.start()
        source.resize(columns: 44, rows: 40)
        source.stop()
        XCTAssertEqual(source.state, .stopped)
        host.complete()
        XCTAssertTrue(host.transports[0].closed)
        XCTAssertTrue(box.output.isEmpty)
        XCTAssertEqual(source.state, .stopped)
    }

    func testAFailedOpenDisconnects() {
        let (source, host, _) = make()
        source.start()
        source.resize(columns: 44, rows: 40)
        host.fail()
        XCTAssertEqual(source.state, .disconnected)
        XCTAssertNotNil(source.openFailure)
    }

    /// Input typed before the attach opened is not lost.
    func testInputBeforeTheAttachOpensIsSentOnceItOpens() {
        let (source, host, _) = make()
        source.start()
        source.send(Data("a".utf8))
        source.resize(columns: 44, rows: 40)
        source.send(Data("b".utf8))
        host.complete()
        source.send(Data("c".utf8))
        XCTAssertEqual(host.transports[0].sent, [Data("a".utf8), Data("b".utf8), Data("c".utf8)])
    }

    /// Detach marker and states behave as with an open transport.
    func testDeferredAttachStillDetachesOnTheMarker() {
        let (source, host, _) = make()
        source.start()
        source.resize(columns: 44, rows: 40)
        host.complete()
        host.transports[0].feed("bye \(marker)")
        XCTAssertEqual(source.state, .detached)
        source.resize(columns: 50, rows: 20)
        XCTAssertEqual(sizes(host.transports[0].resizes), [[50, 20]], "the shell after detach still gets the size")
    }

    /// An already open transport (the SP-07 init) forwards resizes too.
    func testOpenTransportInitForwardsResize() {
        let transport = FakeTransport()
        let source = HcAttachSource(transport: transport, detachMarker: marker)
        source.start()
        source.resize(columns: 44, rows: 40)
        XCTAssertEqual(sizes(transport.resizes), [[44, 40]])
    }

    /// Rotation after the attach: the view may report the new grid more
    /// than once (layout passes); the PTY gets it exactly once, and hc is
    /// not reattached.
    func testRotationAfterAttachForwardsTheNewSizeOnce() {
        let (source, host, box) = make()
        source.start()
        source.resize(columns: 44, rows: 40)
        host.complete()
        source.resize(columns: 44, rows: 40)
        source.resize(columns: 90, rows: 18)
        source.resize(columns: 90, rows: 18)
        XCTAssertEqual(sizes(host.transports[0].resizes), [[90, 18]])
        XCTAssertEqual(host.opens.count, 1)
        XCTAssertEqual(box.output, ["paint@44x40"], "a resize only forwards the size")
        source.resize(columns: 44, rows: 40)
        XCTAssertEqual(sizes(host.transports[0].resizes), [[90, 18], [44, 40]])
    }

    /// The async opener (production: `session.exec` with a PTY request) is
    /// awaited and its transport delivered on the given queue.
    func testAsyncOpenerDeliversOnTheQueue() {
        let opened = expectation(description: "opened")
        let queue = DispatchQueue(label: "sp15.delivery")
        let transport = FakeTransport()
        var openedAt: (Int, Int)?
        let source = HcAttachSource(detachMarker: marker, delivery: queue) { columns, rows in
            openedAt = (columns, rows)
            return transport
        }
        source.onStateChange = { _ in }
        queue.sync {
            source.start()
            source.resize(columns: 44, rows: 40)
        }
        queue.async {
            func poll() {
                if transport.onReceive != nil { opened.fulfill() } else { queue.asyncAfter(deadline: .now() + 0.01, execute: poll) }
            }
            poll()
        }
        wait(for: [opened], timeout: 5)
        queue.sync { XCTAssertEqual(openedAt.map { [$0.0, $0.1] }, [44, 40]) }
    }
}
