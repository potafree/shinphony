import CryptoKit
import Foundation
import ShinFiles
import ShinFilesSSH
import ShinSSH
import XCTest

final class HFilesTests: XCTestCase {
    func testOneMiBRoundTripAgainstExampleHost() async throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["SHIN_H_HOST"] != nil, "H: set SHIN_H_HOST (example host) to run")
        let host = env["SHIN_H_HOST"]!
        let port = UInt16(env["SHIN_H_PORT"] ?? "22") ?? 22
        let user = env["SHIN_H_USER"] ?? "example"
        let password = env["SHIN_H_PASSWORD"] ?? "example-password"

        let session = SSHSession(configuration: SSHConfiguration(host: host, port: port, connectTimeout: .seconds(15)))
        _ = try await session.connect { _ in true }
        try await session.authenticate(username: user, password: password)
        let backend = try await session.openSFTPRemoteBackend()

        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "ShinFilesH-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let local = dir.appending(path: "roundtrip.bin")
        var bytes = [UInt8](repeating: 0, count: 1 << 20)
        bytes.withUnsafeMutableBytes { arc4random_buf($0.baseAddress!, $0.count) }
        try Data(bytes).write(to: local)

        let home = try await backend.realPath(".")
        let remoteDir = RemotePath.join(home, ".shinfiles-h-\(UUID().uuidString)")
        try await backend.client.makeDirectory(remoteDir)
        defer {
            Task {
                try? await backend.client.remove(RemotePath.join(remoteDir, "roundtrip.bin"))
                try? await backend.client.removeDirectory(remoteDir)
            }
        }
        let transfer = FileTransfer(backend: backend)
        let uploaded = try await transfer.upload(local: local, toDirectory: remoteDir, conflictPolicy: { _ in .replace })
        XCTAssertEqual(uploaded, .completed(destination: RemotePath.join(remoteDir, "roundtrip.bin")))

        let downloaded = dir.appending(path: "downloaded.bin")
        let outcome = try await transfer.download(remotePath: RemotePath.join(remoteDir, "roundtrip.bin"), toLocal: downloaded, conflictPolicy: { _ in .replace })
        XCTAssertEqual(outcome, .completed(destination: downloaded.path))
        XCTAssertEqual(try sha256(downloaded), try sha256(local))
    }

    private func sha256(_ url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
