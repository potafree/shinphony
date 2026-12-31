import Darwin
import Foundation

#if os(macOS)

final class LoopbackServer {
    static let binaryVariable = "SHINCONNECT_H_SSHD"
    static let user = "example"

    let port: UInt16
    private let process: Process
    private let input: Pipe
    private let dir: URL
    private let eventsURL: URL

    init(password: String) throws {
        let binary = try loopbackBinary()
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("shinconnect-h-\(UUID().uuidString)")
        let home = dir.appendingPathComponent("home")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        eventsURL = dir.appendingPathComponent("events.log")
        process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = ["-user", Self.user, "-password", password, "-events", eventsURL.path, "-home", home.path]
        let out = Pipe()
        input = Pipe()
        process.standardOutput = out
        process.standardInput = input
        process.standardError = FileHandle.standardError
        try process.run()
        let line = try Self.readLine(out.fileHandleForReading, timeout: 10)
        let field = line.split(separator: " ").first { $0.hasPrefix("port=") }
        guard line.hasPrefix("READY"), let port = field.flatMap({ UInt16($0.dropFirst(5)) }) else {
            process.terminate()
            throw CocoaError(.fileReadCorruptFile)
        }
        self.port = port
    }

    func events() -> [String] {
        ((try? String(contentsOf: eventsURL, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    func stop() {
        try? input.fileHandleForWriting.close()
        if process.isRunning { process.terminate() }
        let pid = process.processIdentifier
        for _ in 0..<500 {
            var status: Int32 = 0
            let reaped = waitpid(pid, &status, WNOHANG)
            if reaped == pid || (reaped == -1 && errno == ECHILD) { break }
            usleep(10_000)
        }
        if kill(pid, 0) == 0 { kill(pid, SIGKILL) }
        try? FileManager.default.removeItem(at: dir)
    }

    private static func readLine(_ handle: FileHandle, timeout: TimeInterval) throws -> String {
        var buffer = Data()
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let chunk = handle.availableData
            if chunk.isEmpty { break }
            buffer.append(chunk)
            if let newline = buffer.firstIndex(of: 0x0a) {
                return String(decoding: buffer[..<newline], as: UTF8.self)
            }
        }
        throw CocoaError(.fileReadUnknown)
    }
}

private func loopbackBinary() throws -> String {
    guard let path = ProcessInfo.processInfo.environment[LoopbackServer.binaryVariable],
          FileManager.default.isExecutableFile(atPath: path) else { throw CocoaError(.fileNoSuchFile) }
    return path
}

#endif
