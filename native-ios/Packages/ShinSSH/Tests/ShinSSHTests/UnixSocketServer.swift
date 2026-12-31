import CryptoKit
import Darwin
import Foundation

#if os(macOS)

/// A Unix-socket service for the streamlocal tests (SP-06 P3), standing in
/// for Rex's socket. Blocking accept loop on its own thread; each
/// connection on its own thread. Test fixture only.
final class UnixSocketServer: @unchecked Sendable {
    enum Mode {
        /// Echo every byte; half-close after the client's EOF.
        case echo
        /// RFC 6455 server handshake, then echo one client frame back as
        /// an unmasked text frame prefixed `echo:`, then close.
        case webSocket
    }

    let path: String
    private let mode: Mode
    private let fd: Int32
    private let lock = NSLock()
    private var _accepted = 0

    var accepted: Int { lock.withLock { _accepted } }

    init(path: String, mode: Mode) throws {
        self.path = path
        self.mode = mode
        unlink(path)
        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else {
            Darwin.close(fd)
            throw POSIXError(.ENAMETOOLONG)
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { p in
            for (i, b) in bytes.enumerated() { p[i] = b }
            p[bytes.count] = 0
        }
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let ok = withUnsafePointer(to: &addr) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) == 0
            }
        } && listen(fd, 8) == 0
        guard ok else {
            let e = errno
            Darwin.close(fd)
            throw POSIXError(.init(rawValue: e) ?? .EIO)
        }
        let t = Thread { [self] in acceptLoop() }
        t.start()
    }

    func stop() {
        Darwin.shutdown(fd, SHUT_RDWR)
        Darwin.close(fd)
        unlink(path)
    }

    private func acceptLoop() {
        while true {
            let c = accept(fd, nil, nil)
            if c < 0 { return }
            lock.withLock { _accepted += 1 }
            var one: Int32 = 1
            setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
            let mode = self.mode
            Thread {
                switch mode {
                case .echo: UnixSocketServer.echo(c)
                case .webSocket: UnixSocketServer.webSocket(c)
                }
                Darwin.close(c)
            }.start()
        }
    }

    private static func writeAll(_ c: Int32, _ data: Data) -> Bool {
        data.withUnsafeBytes { raw in
            var off = 0
            while off < raw.count {
                let n = Darwin.write(c, raw.baseAddress! + off, raw.count - off)
                if n <= 0 { return false }
                off += n
            }
            return true
        }
    }

    private static func echo(_ c: Int32) {
        var buf = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let n = Darwin.read(c, &buf, buf.count)
            if n <= 0 { break }
            if !writeAll(c, Data(buf[0..<n])) { return }
        }
        Darwin.shutdown(c, SHUT_WR)
    }

    private static func readExactly(_ c: Int32, _ count: Int, into buf: inout Data) -> Bool {
        var chunk = [UInt8](repeating: 0, count: 4096)
        while buf.count < count {
            let n = Darwin.read(c, &chunk, min(chunk.count, count - buf.count))
            if n <= 0 { return false }
            buf.append(contentsOf: chunk[0..<n])
        }
        return true
    }

    private static func webSocket(_ c: Int32) {
        // Request head, byte by byte up to the blank line.
        var head = Data()
        var byte: UInt8 = 0
        while !head.hasSuffix("\r\n\r\n") {
            if Darwin.read(c, &byte, 1) != 1 { return }
            head.append(byte)
            if head.count > 16 * 1024 { return }
        }
        let text = String(decoding: head, as: UTF8.self)
        guard text.hasPrefix("GET "),
              let keyLine = text.split(separator: "\r\n").first(where: {
                  $0.lowercased().hasPrefix("sec-websocket-key:")
              }) else {
            _ = writeAll(c, Data("HTTP/1.1 400 Bad Request\r\n\r\n".utf8))
            return
        }
        let key = keyLine.split(separator: ":", maxSplits: 1)[1].trimmingCharacters(in: .whitespaces)
        let response = "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
            + "Sec-WebSocket-Accept: \(webSocketAccept(key))\r\n\r\n"
        guard writeAll(c, Data(response.utf8)) else { return }

        // One client frame (FIN, masked, length < 126 or 126).
        var hdr = Data()
        guard readExactly(c, 2, into: &hdr) else { return }
        let masked = hdr[1] & 0x80 != 0
        var len = Int(hdr[1] & 0x7f)
        if len == 126 {
            var ext = Data()
            guard readExactly(c, 2, into: &ext) else { return }
            len = Int(ext[0]) << 8 | Int(ext[1])
        }
        guard masked, len < 65536 else { return }
        var mask = Data()
        guard readExactly(c, 4, into: &mask) else { return }
        var payload = Data()
        guard readExactly(c, len, into: &payload) else { return }
        let unmasked = Data(payload.enumerated().map { $0.element ^ mask[$0.offset % 4] })
        let reply = Data("echo:".utf8) + unmasked
        var frame = Data([0x81])
        if reply.count < 126 {
            frame.append(UInt8(reply.count))
        } else {
            frame.append(126)
            frame.append(UInt8(reply.count >> 8))
            frame.append(UInt8(reply.count & 0xff))
        }
        frame.append(reply)
        _ = writeAll(c, frame)
        Darwin.shutdown(c, SHUT_WR)
    }
}

/// RFC 6455 §4.2.2: base64(SHA-1(key + GUID)).
func webSocketAccept(_ key: String) -> String {
    let digest = Insecure.SHA1.hash(data: Data((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8))
    return Data(digest).base64EncodedString()
}

extension Data {
    func hasSuffix(_ s: String) -> Bool {
        let tail = Data(s.utf8)
        return count >= tail.count && self.suffix(tail.count) == tail
    }
}
#endif
