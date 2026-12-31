@testable import AppCore
import Foundation
import XCTest

final class BackgroundOutputBufferTests: XCTestCase {
    func testTheBackgroundBufferNeverHoldsMoreThanItsLimit() {
        var buffer = BackgroundOutputBuffer(limit: 1024)
        for index in 0..<100 { buffer.append(Data(repeating: UInt8(index), count: 300)) }
        XCTAssertLessThanOrEqual(buffer.heldBytes, 1024)
        XCTAssertEqual(buffer.heldBytes + buffer.droppedBytes, 30_000)
        buffer.append(Data(repeating: 7, count: 5000))
        XCTAssertEqual(buffer.heldBytes, 1024, "one chunk above the limit keeps its newest bytes")
        XCTAssertEqual(buffer.heldBytes + buffer.droppedBytes, 35_000)
    }

    func testTheOldestOutputIsDroppedFirstAndTheGapIsReported() {
        var buffer = BackgroundOutputBuffer(limit: 10)
        buffer.append(Data("aaaa".utf8))
        buffer.append(Data("bbbb".utf8))
        buffer.append(Data("cccc".utf8))
        XCTAssertEqual(buffer.drain(), [.gap(droppedBytes: 4), .bytes(Data("bbbb".utf8)), .bytes(Data("cccc".utf8))])
        XCTAssertEqual(buffer.drain(), [], "draining empties the buffer and its gap")
        buffer.append(Data("dd".utf8))
        XCTAssertEqual(buffer.drain(), [.bytes(Data("dd".utf8))], "nothing dropped, no gap")
    }
}
