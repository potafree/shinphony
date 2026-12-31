import CryptoKit
import Foundation
import XCTest
@testable import ShinTrace

func replayRoot() -> URL {
    var url = URL(fileURLWithPath: #filePath)
    for _ in 0..<6 { url = url.deletingLastPathComponent() }
    return url.appendingPathComponent("fixtures/replay")
}

func allFixtureFiles() -> [URL] {
    let root = replayRoot()
    let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)!
    return enumerator.compactMap { $0 as? URL }.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true }.sorted { $0.path < $1.path }
}

func bundleFiles() -> [URL] {
    allFixtureFiles().filter { $0.pathExtension == "json" && !$0.path.contains("/schema/") }
}

final class ReplayBundleTests: XCTestCase {
    func testEveryFixtureFileIsRead() throws {
        let files = allFixtureFiles()
        XCTAssertEqual(files.count, 47)
        for file in files {
            let data = try Data(contentsOf: file)
            XCTAssertFalse(data.isEmpty, file.path)
            if file.lastPathComponent == "SHA256SUMS" {
                for line in String(decoding: data, as: UTF8.self).split(separator: "\n") where !line.isEmpty {
                    let parts = line.split(separator: " ").map(String.init)
                    XCTAssertEqual(parts.count, 2, String(line))
                    XCTAssertEqual(parts[0].count, 64)
                }
            } else if file.pathExtension == "gz" {
                XCTAssertGreaterThan(try decompressGzip(data).count, 0, file.path)
            }
        }
    }

    func testEveryBundleParsesAndValidates() throws {
        let files = bundleFiles()
        XCTAssertEqual(files.count, 38)
        var failures: [String] = []
        for file in files {
            let bundle = try TraceBundle.parse(Data(contentsOf: file))
            XCTAssertEqual(bundle.version, 1, file.path)
            failures += bundle.replayFailures().map { "\(file.lastPathComponent): \($0)" }
        }
        XCTAssertEqual(failures, [], failures.joined(separator: "\n"))
    }

    func testNamedBundlesAreHere() throws {
        let names = try bundleFiles().map { try TraceBundle.parse(Data(contentsOf: $0)).name }.compactMap { $0 }
        for want in ["tf172-claude-question-in-subfolder", "relay-refuses-claude-context", "needs-you-then-done", "tf176-stale-pairing-host-unknown", "tf177-pro-required-target-dropped"] {
            XCTAssertTrue(names.contains(want), want)
        }
    }

    func testAppBundleTabIdsB4() throws {
        let url = replayRoot().appendingPathComponent("app/needs-you-then-done.json")
        let bundle = try TraceBundle.parse(Data(contentsOf: url))
        let withTabs = bundle.app.filter { $0.data?["tab"] != nil }
        XCTAssertEqual(withTabs.compactMap { $0.reason?.rawValue }, ["execute.opened", "shown.tab_focused", "execute.front", "shown.tab_focused"])
        let ids = Set(withTabs.compactMap { $0.data?["tab"]?.objectValue?["id"]?.intValue })
        XCTAssertEqual(ids.count, 1)
        XCTAssertGreaterThan(ids.first!, 0)
    }

    func testCopyMatchesSHA256SUMS() throws {
        let sums = try String(contentsOf: replayRoot().appendingPathComponent("SHA256SUMS"), encoding: .utf8)
        var listed: [String: String] = [:]
        for line in sums.split(separator: "\n") where !line.isEmpty {
            let parts = line.split(separator: " ").map(String.init)
            listed[parts.last!] = parts.first!
        }
        XCTAssertEqual(listed.count, 34)
        XCTAssertEqual(try fixtureSums(at: replayRoot()), listed)
    }
}

final class SchemaContractTests: XCTestCase {
    func testReasonCodesAreSchemaAppList() throws {
        let schema = try JSONValue.parse(Data(contentsOf: replayRoot().appendingPathComponent("schema/trace-v1.schema.json")))
        let app = schema.objectValue?["x-reasons"]?.objectValue?["app"]?.objectValue ?? [:]
        var ours: [String: Set<String>] = [:]
        for reason in TapReason.allCases {
            ours[reason.step.rawValue, default: []].insert(reason.rawValue)
        }
        XCTAssertEqual(Set(ours.keys), Set(app.keys))
        for (step, codes) in app {
            let want = Set((codes.arrayValue ?? []).compactMap { $0.stringValue })
            XCTAssertEqual(ours[step], want, step)
        }
    }

    func testUnlockCodesAndBucketsAreSchemaXUnlock() throws {
        let schema = try JSONValue.parse(Data(contentsOf: replayRoot().appendingPathComponent("schema/trace-v1.schema.json")))
        let codes = schema.objectValue?["x-unlock"]?.objectValue ?? [:]
        XCTAssertEqual(UnlockWhy.allCases.map(\.rawValue), (codes["why"]?.arrayValue ?? []).compactMap(\.stringValue))
        XCTAssertEqual(traceSecondBuckets, (codes["age_s"]?.arrayValue ?? []).compactMap(\.intValue))
        XCTAssertEqual(unlockFailCodes, (codes["fail"]?.arrayValue ?? []).compactMap(\.stringValue))
        XCTAssertEqual(["none"] + TapTrace.lifecycleReasons.map(\.rawValue), (codes["prev"]?.arrayValue ?? []).compactMap(\.stringValue))
    }

    func testUnlockBundlesFitSchema() throws {
        let dir = replayRoot().appendingPathComponent("unlock")
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).filter { $0.pathExtension == "json" }
        XCTAssertFalse(files.isEmpty)
        for file in files {
            let bundle = try TraceBundle.parse(Data(contentsOf: file))
            XCTAssertGreaterThan(bundle.app.count, 0, file.path)
            for record in bundle.app {
                XCTAssertEqual(record.step.rawValue == "unlock" ? record.reason?.step.rawValue : record.step.rawValue, record.step.rawValue)
                if let reason = record.reason {
                    XCTAssertEqual(reason.step.rawValue, record.step.rawValue, "\(file.path) \(reason.rawValue)")
                }
                if record.step == .unlock, let data = record.data {
                    for (key, value) in data {
                        if key == "why", let why = value.stringValue {
                            XCTAssertNotNil(UnlockWhy(rawValue: why), "\(file.path) why=\(why)")
                        }
                        if key == "fail", let fail = value.stringValue {
                            XCTAssertTrue(unlockFailCodes.contains(fail), "\(file.path) fail=\(fail)")
                        }
                    }
                }
            }
        }
    }

    func testCopyMatchesHookTestdata() throws {
        let hookRoots = [replayRoot().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("../ShinphonyHook"), replayRoot().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("../ShinphonyHook")]
        let hook = hookRoots.first { FileManager.default.fileExists(atPath: $0.appendingPathComponent("testdata/replay").path) }
        guard let hook else {
            throw XCTSkip("No ShinphonyHook checkout next to this one; SHA256SUMS check covers the copy.")
        }
        XCTAssertEqual(try fixtureSums(at: replayRoot()), try fixtureSums(at: hook.appendingPathComponent("testdata/replay")))
    }

    func testGeneratedCorporaMatchTheirSHA256() throws {
        let gen = replayRoot().appendingPathComponent("gen")
        for (corpus, count) in [("gen-v1", 500), ("gen-lessons-v1", 200), ("gen-resolved-v1", 200)] {
            let gz = try Data(contentsOf: gen.appendingPathComponent("\(corpus).jsonl.gz"))
            let raw = try decompressGzip(gz)
            let want = try String(contentsOf: gen.appendingPathComponent("\(corpus).sha256"), encoding: .utf8).split(separator: " ").first.map(String.init)
            let got = SHA256.hash(data: raw).map { String(format: "%02x", $0) }.joined()
            XCTAssertEqual(got, want, corpus)
            let lines = String(decoding: raw, as: UTF8.self).split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            XCTAssertEqual(lines.count, count, corpus)
            for line in lines.prefix(3) {
                _ = try TraceBundle.parse(Data(line.utf8))
            }
        }
    }
}

func fixtureSums(at root: URL) throws -> [String: String] {
    var result: [String: String] = [:]
    func scan(_ dir: URL, prefix: String, keep: (URL) -> Bool) throws {
        for file in try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) where keep(file) {
            result[prefix + file.lastPathComponent] = SHA256.hash(data: try Data(contentsOf: file)).map { String(format: "%02x", $0) }.joined()
        }
    }
    try scan(root, prefix: "", keep: { $0.pathExtension == "json" })
    try scan(root.appendingPathComponent("schema"), prefix: "schema/", keep: { $0.lastPathComponent.contains("trace-v1.") })
    try scan(root.appendingPathComponent("gen"), prefix: "gen/", keep: { $0.lastPathComponent.contains("gen-v1.") || $0.lastPathComponent.contains("gen-lessons-v1.") || $0.lastPathComponent.contains("gen-resolved-v1.") })
    return result
}

func decompressGzip(_ data: Data) throws -> Data {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/gzip")
    process.arguments = ["-dc"]
    process.standardInput = Pipe()
    process.standardOutput = Pipe()
    try process.run()
    DispatchQueue.global().async {
        (process.standardInput as? Pipe)?.fileHandleForWriting.write(data)
        (process.standardInput as? Pipe)?.fileHandleForWriting.closeFile()
    }
    let out = ((process.standardOutput as? Pipe)?.fileHandleForReading.readDataToEndOfFile()) ?? Data()
    process.waitUntilExit()
    XCTAssertEqual(process.terminationStatus, 0)
    return out
}
