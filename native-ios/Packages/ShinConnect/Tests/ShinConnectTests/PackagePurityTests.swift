import Foundation
import XCTest

final class PackagePurityTests: XCTestCase {
    func testOnlyShinConnectSSHImportsShinSSH() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }
            .filter { $0.pathExtension == "swift" }
        XCTAssertFalse(files.isEmpty)
        var importing: Set<String> = []
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            let imports = text.split(separator: "\n").contains {
                $0.trimmingCharacters(in: .whitespaces).range(of: #"^(@\w+\s+)*import\s+(\w+\s+)?ShinSSH\b"#,
                                                               options: .regularExpression) != nil
            }
            guard imports else { continue }
            let target = file.path.dropFirst(sources.path.count + 1).split(separator: "/").first.map(String.init)
            importing.insert(target ?? "")
        }
        XCTAssertEqual(importing, ["ShinConnectSSH"])
    }
}
