import XCTest
@testable import Sessions

final class WebSocketFrameTests: XCTestCase {
    private func bytes(_ values: [UInt8]) -> Data { Data(values) }
    private let hello = Data("Hello".utf8)
    private let rfcMask: [UInt8] = [0x37, 0xfa, 0x21, 0x3d]

    private func parse(_ data: Data, as role: WebSocketRole = .client, max: Int = 1 << 20) throws -> [WebSocketFrame] {
        var parser = WebSocketFrameParser(role: role, maxPayload: max)
        return try parser.push(data)
    }

    private func assemble(_ frames: [WebSocketFrame], max: Int = 1 << 20) throws -> [WebSocketEvent] {
        var assembler = WebSocketMessageAssembler(maxMessageBytes: max)
        return try frames.compactMap { try assembler.accept($0) }
    }

    private func assertViolation(_ data: Data, role: WebSocketRole = .client, code: UInt16 = 1002,
                                 file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try parse(data, as: role), file: file, line: line) { error in
            XCTAssertEqual((error as? WebSocketError)?.closeCode, code, "\(error)", file: file, line: line)
        }
    }

    // RFC 6455 §5.7 examples

    func testRFCSingleFrameUnmaskedText() throws {
        let frames = try parse(bytes([0x81, 0x05, 0x48, 0x65, 0x6c, 0x6c, 0x6f]))
        XCTAssertEqual(frames, [WebSocketFrame(fin: true, opcode: .text, payload: hello)])
        XCTAssertEqual(try assemble(frames), [.message(.text("Hello"))])
    }

    func testRFCSingleFrameMaskedTextEncodesAndParsesExactly() throws {
        let wire = bytes([0x81, 0x85, 0x37, 0xfa, 0x21, 0x3d, 0x7f, 0x9f, 0x4d, 0x51, 0x58])
        XCTAssertEqual(WebSocketFrameEncoder.encode(.text, payload: hello, mask: rfcMask), wire)
        XCTAssertEqual(try parse(wire, as: .server), [WebSocketFrame(fin: true, opcode: .text, payload: hello)])
    }

    func testRFCFragmentedUnmaskedText() throws {
        let frames = try parse(bytes([0x01, 0x03, 0x48, 0x65, 0x6c, 0x80, 0x02, 0x6c, 0x6f]))
        XCTAssertEqual(frames.map(\.fin), [false, true])
        XCTAssertEqual(try assemble(frames), [.message(.text("Hello"))])
    }

    func testRFCPingAndMaskedPong() throws {
        let ping = bytes([0x89, 0x05, 0x48, 0x65, 0x6c, 0x6c, 0x6f])
        XCTAssertEqual(try assemble(try parse(ping)), [.ping(hello)])
        let pong = bytes([0x8a, 0x85, 0x37, 0xfa, 0x21, 0x3d, 0x7f, 0x9f, 0x4d, 0x51, 0x58])
        XCTAssertEqual(WebSocketFrameEncoder.encode(.pong, payload: hello, mask: rfcMask), pong)
        XCTAssertEqual(try assemble(try parse(pong, as: .server)), [.pong(hello)])
    }

    func testRFC256ByteBinaryUses16BitLength() throws {
        let payload = Data((0..<256).map { UInt8($0) })
        let wire = WebSocketFrameEncoder.encode(.binary, payload: payload, mask: nil)
        XCTAssertEqual(Array(wire.prefix(4)), [0x82, 0x7e, 0x01, 0x00])
        XCTAssertEqual(wire.count, 4 + 256)
        XCTAssertEqual(try parse(wire).first?.payload, payload)
    }

    func testRFC64KiBBinaryUses64BitLength() throws {
        let payload = Data(repeating: 0x5a, count: 65536)
        let wire = WebSocketFrameEncoder.encode(.binary, payload: payload, mask: nil)
        XCTAssertEqual(Array(wire.prefix(10)), [0x82, 0x7f, 0, 0, 0, 0, 0, 0x01, 0, 0])
        XCTAssertEqual(try parse(wire).first?.payload, payload)
    }

    func testLengthBoundariesRoundTripMaskedAndUnmasked() throws {
        for count in [0, 125, 126, 127, 65535, 65536] {
            let payload = Data((0..<count).map { UInt8(truncatingIfNeeded: $0 &* 31) })
            let masked = WebSocketFrameEncoder.encode(.binary, payload: payload, mask: [1, 2, 3, 4])
            XCTAssertEqual(try parse(masked, as: .server).first?.payload, payload, "masked \(count)")
            let plain = WebSocketFrameEncoder.encode(.binary, payload: payload, mask: nil)
            XCTAssertEqual(try parse(plain).first?.payload, payload, "plain \(count)")
        }
    }

    func testFramesSplitAtEveryByteParseTheSame() throws {
        let payload = Data((0..<300).map { UInt8($0 & 0xff) })
        let wire = WebSocketFrameEncoder.encode(.binary, payload: payload, mask: nil)
            + WebSocketFrameEncoder.encode(.text, payload: hello, mask: nil)
        var parser = WebSocketFrameParser(role: .client, maxPayload: 1 << 20)
        var frames: [WebSocketFrame] = []
        for byte in wire { frames += try parser.push(Data([byte])) }
        XCTAssertEqual(frames.map(\.payload), [payload, hello])
    }

    // Masking direction (§5.1)

    func testClientRefusesMaskedServerFrame() {
        assertViolation(bytes([0x81, 0x85, 0x37, 0xfa, 0x21, 0x3d, 0x7f, 0x9f, 0x4d, 0x51, 0x58]), role: .client)
    }

    func testServerRefusesUnmaskedClientFrame() {
        assertViolation(bytes([0x81, 0x05, 0x48, 0x65, 0x6c, 0x6c, 0x6f]), role: .server)
    }

    func testEncoderUsesFreshMaskForClientFrames() {
        let a = WebSocketFrameEncoder.encode(.text, payload: hello, mask: WebSocketFrameEncoder.randomMask())
        XCTAssertEqual(a[1] & 0x80, 0x80)
        XCTAssertEqual(a.count, 2 + 4 + 5)
    }

    // Header validity (§5.2)

    func testReservedBitsAreRefused() {
        assertViolation(bytes([0xc1, 0x00]))
        assertViolation(bytes([0x91, 0x00]))
    }

    func testReservedOpcodesAreRefused() {
        assertViolation(bytes([0x83, 0x00]))
        assertViolation(bytes([0x8b, 0x00]))
    }

    func test64BitLengthWithHighBitIsRefused() {
        assertViolation(bytes([0x82, 0x7f, 0x80, 0, 0, 0, 0, 0, 0, 0]))
    }

    func testNonMinimalLengthEncodingIsRefused() {
        assertViolation(bytes([0x82, 0x7e, 0x00, 0x05]) + hello)
        assertViolation(bytes([0x82, 0x7f, 0, 0, 0, 0, 0, 0, 0x01, 0x00]))
    }

    // Control frames (§5.5)

    func testControlFrameOver125BytesIsRefused() {
        assertViolation(bytes([0x89, 0x7e, 0x00, 0x7e]) + Data(repeating: 0, count: 126))
    }

    func testFragmentedControlFrameIsRefused() {
        assertViolation(bytes([0x09, 0x00]))
    }

    func testControlFramesBetweenFragmentsAreDeliveredFirst() throws {
        let wire = bytes([0x01, 0x03, 0x48, 0x65, 0x6c])
            + bytes([0x89, 0x02, 0x68, 0x69])
            + bytes([0x8a, 0x00])
            + bytes([0x80, 0x02, 0x6c, 0x6f])
        XCTAssertEqual(try assemble(try parse(wire)), [
            .ping(Data("hi".utf8)), .pong(Data()), .message(.text("Hello")),
        ])
    }

    // Fragmentation rules (§5.4)

    func testContinuationWithoutStartIsRefused() throws {
        let frames = try parse(bytes([0x80, 0x02, 0x6c, 0x6f]))
        XCTAssertThrowsError(try assemble(frames)) { XCTAssertEqual(($0 as? WebSocketError)?.closeCode, 1002) }
    }

    func testNewDataFrameInsideFragmentedMessageIsRefused() throws {
        let frames = try parse(bytes([0x01, 0x01, 0x48, 0x81, 0x01, 0x49]))
        XCTAssertThrowsError(try assemble(frames)) { XCTAssertEqual(($0 as? WebSocketError)?.closeCode, 1002) }
    }

    func testFragmentedBinaryAssembles() throws {
        let frames = try parse(bytes([0x02, 0x02, 1, 2, 0x00, 0x01, 3, 0x80, 0x01, 4]))
        XCTAssertEqual(try assemble(frames), [.message(.binary(Data([1, 2, 3, 4])))])
    }

    // Limits (§10.4) and UTF-8 (§8.1)

    func testOversizedFrameHeaderIsRefusedBeforeThePayloadArrives() {
        var parser = WebSocketFrameParser(role: .client, maxPayload: 1024)
        XCTAssertThrowsError(try parser.push(bytes([0x82, 0x7e, 0x04, 0x01]))) {
            XCTAssertEqual(($0 as? WebSocketError)?.closeCode, 1009)
        }
    }

    func testMessageOverLimitAcrossFragmentsIsRefused() throws {
        let frames = try parse(bytes([0x02, 0x03, 1, 2, 3, 0x80, 0x03, 4, 5, 6]))
        XCTAssertThrowsError(try assemble(frames, max: 5)) { XCTAssertEqual(($0 as? WebSocketError)?.closeCode, 1009) }
        XCTAssertNoThrow(try assemble(frames, max: 6))
    }

    func testInvalidUTF8TextIsRefusedButSplitCodePointsAssemble() throws {
        XCTAssertThrowsError(try assemble(try parse(bytes([0x81, 0x02, 0xc3, 0x28])))) {
            XCTAssertEqual(($0 as? WebSocketError)?.closeCode, 1007)
        }
        let zhong = Array("中".utf8)
        let split = bytes([0x01, 0x01, zhong[0], 0x80, 0x02, zhong[1], zhong[2]])
        XCTAssertEqual(try assemble(try parse(split)), [.message(.text("中"))])
    }

    // Close (§5.5.1, §7.4)

    func testCloseFramePayloads() throws {
        XCTAssertEqual(try assemble(try parse(bytes([0x88, 0x00]))), [.close(code: nil, reason: "")])
        let normal = bytes([0x88, 0x04, 0x03, 0xe8, 0x6f, 0x6b])
        XCTAssertEqual(try assemble(try parse(normal)), [.close(code: 1000, reason: "ok")])
        XCTAssertEqual(WebSocketFrameEncoder.closePayload(code: 1000, reason: "ok"), Data([0x03, 0xe8, 0x6f, 0x6b]))
    }

    func testMalformedCloseFramesAreRefused() throws {
        XCTAssertThrowsError(try assemble(try parse(bytes([0x88, 0x01, 0x03])))) {
            XCTAssertEqual(($0 as? WebSocketError)?.closeCode, 1002)
        }
        for code: UInt16 in [999, 1004, 1005, 1006, 1015, 2999] {
            let frame = bytes([0x88, 0x02, UInt8(code >> 8), UInt8(code & 0xff)])
            XCTAssertThrowsError(try assemble(try parse(frame)), "code \(code)")
        }
        XCTAssertThrowsError(try assemble(try parse(bytes([0x88, 0x03, 0x03, 0xe8, 0xff])))) {
            XCTAssertEqual(($0 as? WebSocketError)?.closeCode, 1007)
        }
        XCTAssertEqual(try assemble(try parse(bytes([0x88, 0x02, 0x0f, 0xa0]))), [.close(code: 4000, reason: "")])
    }

    // Opening handshake (§4)

    func testRFCAcceptValue() {
        XCTAssertEqual(WebSocketHandshake.acceptValue(for: "dGhlIHNhbXBsZSBub25jZQ=="), "s3pPLMBiTxaQ9kYGzzhZRbK+xOo=")
    }

    func testRequestNamesPathProtocolAndVersionWithoutExtensions() throws {
        let handshake = WebSocketHandshake(host: "localhost", path: "/api/control", protocols: ["rex.control.v1"],
                                           key: "dGhlIHNhbXBsZSBub25jZQ==")
        let request = String(decoding: handshake.request, as: UTF8.self)
        XCTAssertTrue(request.hasPrefix("GET /api/control HTTP/1.1\r\n"))
        for line in ["Host: localhost", "Upgrade: websocket", "Connection: Upgrade",
                     "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==", "Sec-WebSocket-Version: 13",
                     "Sec-WebSocket-Protocol: rex.control.v1"] {
            XCTAssertTrue(request.contains("\r\n\(line)\r\n"), line)
        }
        XCTAssertFalse(request.lowercased().contains("extensions"))
        XCTAssertTrue(request.hasSuffix("\r\n\r\n"))
        XCTAssertEqual(Data(base64Encoded: WebSocketHandshake(host: "h", path: "/", protocols: []).key)?.count, 16)
    }

    private func response(status: String = "101 Switching Protocols", accept: String = "s3pPLMBiTxaQ9kYGzzhZRbK+xOo=",
                          proto: String? = "rex.control.v1", extra: String = "") -> String {
        var lines = ["HTTP/1.1 \(status)", "Upgrade: WebSocket", "Connection: keep-alive, Upgrade",
                     "Sec-WebSocket-Accept: \(accept)"]
        if let proto { lines.append("Sec-WebSocket-Protocol: \(proto)") }
        if !extra.isEmpty { lines.append(extra) }
        return lines.joined(separator: "\r\n")
    }

    func testResponseValidation() throws {
        let handshake = WebSocketHandshake(host: "localhost", path: "/api/control", protocols: ["rex.control.v1"],
                                           key: "dGhlIHNhbXBsZSBub25jZQ==")
        XCTAssertEqual(try handshake.validate(responseHead: response()), "rex.control.v1")
        let refused = [
            response(status: "200 OK"),
            response(accept: "AAAAAAAAAAAAAAAAAAAAAAAAAAA="),
            response(proto: nil),
            response(proto: "rex.data.terminal.v1"),
            response(extra: "Sec-WebSocket-Extensions: permessage-deflate"),
        ]
        for head in refused {
            XCTAssertThrowsError(try handshake.validate(responseHead: head), head)
        }
    }

    func testResponseHeadSplitKeepsFrameBytesAndCapsHeaderSize() throws {
        let raw = Data("HTTP/1.1 101 X\r\nA: b\r\n\r\n".utf8) + bytes([0x81, 0x00])
        let split = try XCTUnwrap(try WebSocketHandshake.splitHead(raw))
        XCTAssertEqual(split.head, "HTTP/1.1 101 X\r\nA: b")
        XCTAssertEqual(split.rest, bytes([0x81, 0x00]))
        XCTAssertNil(try WebSocketHandshake.splitHead(Data("HTTP/1.1 101".utf8)))
        XCTAssertThrowsError(try WebSocketHandshake.splitHead(Data(repeating: 0x41, count: WebSocketHandshake.maxHeadBytes + 1)))
    }
}
