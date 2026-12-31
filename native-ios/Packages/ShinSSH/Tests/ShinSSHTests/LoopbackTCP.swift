import CryptoKit
import Darwin
import Foundation

#if os(macOS)

/// A blocking TCP endpoint used by the forwarding tests (server side and
/// client side). Every call blocks its own thread; tests run them through
/// `blocking { }` so the Swift concurrency pool is never held.
final class TCPConn: @unchecked Sendable {
    let fd: Int32
    private var buffer = Data()

    init(fd: Int32) {
        self.fd = fd
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
    }

    /// Connects to `host:port` (IPv4 literal). Throws the errno on failure.
    static func connect(_ host: String = "127.0.0.1", port: UInt16) throws -> TCPConn {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = inet_addr(host)
        let rc = withUnsafePointer(to: &addr) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard rc == 0 else {
            let e = errno
            Darwin.close(fd)
            throw POSIXError(.init(rawValue: e) ?? .EIO)
        }
        return TCPConn(fd: fd)
    }

    func send(_ data: Data) throws {
        var off = 0
        try data.withUnsafeBytes { raw in
            while off < raw.count {
                let n = Darwin.send(fd, raw.baseAddress! + off, raw.count - off, 0)
                if n < 0 {
                    if errno == EINTR { continue }
                    throw POSIXError(.init(rawValue: errno) ?? .EIO)
                }
                off += n
            }
        }
    }

    func send(_ s: String) throws { try send(Data(s.utf8)) }

    /// One recv; nil at EOF.
    func recvSome(_ max: Int = 64 * 1024) throws -> Data? {
        if !buffer.isEmpty {
            let out = buffer.prefix(max)
            buffer = Data(buffer.dropFirst(out.count))
            return Data(out)
        }
        var tmp = [UInt8](repeating: 0, count: max)
        while true {
            let n = Darwin.recv(fd, &tmp, max, 0)
            if n > 0 { return Data(tmp[0..<n]) }
            if n == 0 { return nil }
            if errno == EINTR { continue }
            throw POSIXError(.init(rawValue: errno) ?? .EIO)
        }
    }

    func recv(exactly count: Int) throws -> Data {
        var out = Data()
        while out.count < count {
            guard let d = try recvSome(count - out.count) else { throw POSIXError(.ECONNRESET) }
            out.append(d)
        }
        return out
    }

    /// Reads through `marker` (inclusive); keeps the rest for later reads.
    func recv(through marker: String) throws -> Data {
        let m = Data(marker.utf8)
        var acc = buffer
        buffer = Data()
        while true {
            if let r = acc.firstRange(of: m) {
                buffer = Data(acc[r.upperBound...])
                return Data(acc[..<r.upperBound])
            }
            var tmp = [UInt8](repeating: 0, count: 64 * 1024)
            let n = Darwin.recv(fd, &tmp, tmp.count, 0)
            if n > 0 { acc.append(contentsOf: tmp[0..<n]); continue }
            if n < 0 && errno == EINTR { continue }
            throw POSIXError(.ECONNRESET)
        }
    }

    func recvToEnd() throws -> Data {
        var out = Data()
        while let d = try recvSome() { out.append(d) }
        return out
    }

    func shutdownWrite() { Darwin.shutdown(fd, SHUT_WR) }
    func close() { Darwin.close(fd) }

    /// Receive timeout for the blocking calls.
    func setTimeout(_ seconds: Double) {
        var tv = timeval(tv_sec: Int(seconds), tv_usec: Int32((seconds - Double(Int(seconds))) * 1e6))
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    }
}

/// Runs blocking work on a GCD thread, off the Swift concurrency pool.
func blocking<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { cont in
        DispatchQueue.global().async {
            cont.resume(with: Result { try body() })
        }
    }
}

/// A loopback TCP server: each accepted connection runs `handler` on its
/// own thread; the connection is closed when the handler returns.
final class LoopbackTCPServer: @unchecked Sendable {
    let port: UInt16
    private let fd: Int32
    private let lock = NSLock()
    private var stopped = false
    private var open: [Int32] = []
    private(set) var accepted = 0

    init(handler: @escaping @Sendable (TCPConn) -> Void) throws {
        fd = socket(AF_INET, SOCK_STREAM, 0)
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let fd = self.fd
        let ok = withUnsafeMutablePointer(to: &addr) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                bind(fd, sa, len) == 0 && listen(fd, 64) == 0 && getsockname(fd, sa, &len) == 0
            }
        }
        guard ok else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        port = UInt16(bigEndian: addr.sin_port)
        let thread = Thread { [self] in
            while true {
                let c = accept(fd, nil, nil)
                if c < 0 {
                    if errno == EINTR { continue }
                    return
                }
                let keep: Bool = lock.withLock {
                    if stopped { return false }
                    open.append(c)
                    accepted += 1
                    return true
                }
                guard keep else { Darwin.close(c); return }
                let conn = TCPConn(fd: c)
                Thread {
                    handler(conn)
                    self.lock.withLock { self.open.removeAll { $0 == c } }
                    conn.close()
                }.start()
            }
        }
        thread.start()
    }

    var acceptedCount: Int { lock.withLock { accepted } }

    func stop() {
        let fds: [Int32] = lock.withLock {
            stopped = true
            return open
        }
        Darwin.shutdown(fd, SHUT_RDWR)
        Darwin.close(fd)
        for c in fds { Darwin.shutdown(c, SHUT_RDWR) }
    }
}

/// Deterministic bytes for downloads (byte i = i * 31 + 7 mod 256).
func patternBytes(_ count: Int, offset: Int = 0) -> Data {
    var d = Data(count: count)
    d.withUnsafeMutableBytes { raw in
        let p = raw.bindMemory(to: UInt8.self)
        for i in 0..<count { p[i] = UInt8(truncatingIfNeeded: (offset + i) &* 31 &+ 7) }
    }
    return d
}

func sha256Hex(_ d: Data) -> String {
    SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined()
}

/// Minimal HTTP/1.1 fixture (one request per connection, `Connection:
/// close`):
/// - `GET /download?n=N` → N pattern bytes
/// - `POST /upload` (Content-Length) → "<size> <sha256 hex>"
/// - `GET /video` with `Range: bytes=a-b` → 206 slice of 256 KiB pattern
/// - `GET /ws` with `Upgrade` → 101, then echoes raw bytes until EOF
/// - anything else → "preview:<request target>"
enum HTTPFixture {
    static let videoSize = 256 * 1024

    static func serve(_ c: TCPConn) {
        guard let headData = try? c.recv(through: "\r\n\r\n") else { return }
        let head = String(decoding: headData, as: UTF8.self)
        let lines = head.components(separatedBy: "\r\n")
        let parts = lines[0].split(separator: " ")
        guard parts.count >= 2 else { return }
        let method = String(parts[0])
        let target = String(parts[1])
        var headers: [String: String] = [:]
        for l in lines.dropFirst() {
            guard let i = l.firstIndex(of: ":") else { continue }
            headers[l[..<i].lowercased()] = l[l.index(after: i)...].trimmingCharacters(in: .whitespaces)
        }
        let path = String(target.split(separator: "?").first ?? "")
        if headers["upgrade"]?.lowercased() == "websocket" {
            try? c.send("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n\r\n")
            while let d = try? c.recvSome(), !d.isEmpty {
                if (try? c.send(d)) == nil { return }
            }
            return
        }
        if method == "POST", path == "/upload" {
            let length = Int(headers["content-length"] ?? "0") ?? 0
            var hasher = SHA256()
            var got = 0
            while got < length {
                guard let d = try? c.recvSome(min(256 * 1024, length - got)) else { break }
                hasher.update(data: d)
                got += d.count
            }
            let hex = hasher.finalize().map { String(format: "%02x", $0) }.joined()
            respond(c, status: "200 OK", body: Data("\(got) \(hex)".utf8))
            return
        }
        if path == "/download" {
            let n = Int(target.components(separatedBy: "n=").last ?? "0") ?? 0
            respond(c, status: "200 OK", body: patternBytes(n))
            return
        }
        if path == "/video", let range = headers["range"],
           let eq = range.firstIndex(of: "=") {
            let bounds = range[range.index(after: eq)...].split(separator: "-").compactMap { Int($0) }
            guard bounds.count == 2 else { return }
            let body = patternBytes(bounds[1] - bounds[0] + 1, offset: bounds[0])
            respond(c, status: "206 Partial Content", body: body,
                    extra: "Content-Range: bytes \(bounds[0])-\(bounds[1])/\(videoSize)\r\n")
            return
        }
        respond(c, status: "200 OK", body: Data("preview:\(target)".utf8))
    }

    static func respond(_ c: TCPConn, status: String, body: Data, extra: String = "") {
        let head = "HTTP/1.1 \(status)\r\nContent-Length: \(body.count)\r\n\(extra)Connection: close\r\n\r\n"
        try? c.send(Data(head.utf8) + body)
    }
}

/// A parsed HTTP response from the client side.
struct HTTPResponse {
    var status: Int
    var headers: [String: String]
    var body: Data
}

/// Sends one request on a fresh connection to `port`, reads to EOF.
func httpRequest(port: UInt16, _ request: String, body: Data = Data(), timeout: Double = 20) throws -> HTTPResponse {
    let c = try TCPConn.connect(port: port)
    defer { c.close() }
    c.setTimeout(timeout)
    try c.send(Data(request.utf8) + body)
    let raw = try c.recvToEnd()
    return try parseHTTP(raw)
}

func parseHTTP(_ raw: Data) throws -> HTTPResponse {
    guard let r = raw.firstRange(of: Data("\r\n\r\n".utf8)) else { throw POSIXError(.EBADMSG) }
    let head = String(decoding: raw[..<r.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
    let status = Int(head[0].split(separator: " ").dropFirst().first ?? "") ?? 0
    var headers: [String: String] = [:]
    for l in head.dropFirst() {
        guard let i = l.firstIndex(of: ":") else { continue }
        headers[l[..<i].lowercased()] = l[l.index(after: i)...].trimmingCharacters(in: .whitespaces)
    }
    return HTTPResponse(status: status, headers: headers, body: Data(raw[r.upperBound...]))
}
#endif
