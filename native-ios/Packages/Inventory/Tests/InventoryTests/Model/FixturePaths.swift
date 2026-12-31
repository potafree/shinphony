import Foundation

enum FixturePaths {
    static var repoRoot: URL {
        var url = URL(fileURLWithPath: #filePath)
        while url.pathComponents.count > 1 {
            url.deleteLastPathComponent()
            if FileManager.default.fileExists(atPath: url.appendingPathComponent("fixtures/inventory").path) {
                return url
            }
        }
        return url
    }

    static var sessionKeys: URL {
        repoRoot.appendingPathComponent("fixtures/session_keys.json")
    }

    static func inventoryFixture(_ name: String) -> String {
        let path = repoRoot.appendingPathComponent("fixtures/inventory/\(name)").path
        return try! String(contentsOfFile: path, encoding: .utf8)
    }
}

