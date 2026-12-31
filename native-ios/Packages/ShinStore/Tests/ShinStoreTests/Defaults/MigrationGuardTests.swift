import Foundation
import ShinModels
import XCTest
@testable import ShinStore

final class MigrationGuardTests: XCTestCase {
    func testDeleteBeforeTheMigrationReadDoesNotCompile() throws {
        try assertCompiles(Self.allowedAfterRead)
        let result = try typecheck("""
        import ShinStore
        func deleteEarly(store: DefaultsStore) async throws {
            try await store.remove(DefaultsKeys.terminalWorkspace)
        }
        """)
        XCTAssertNotEqual(result.status, 0)
        XCTAssertTrue(result.output.contains("missing argument for parameter 'receipt'"), result.output)
    }

    func testDowngradeWithAForgedReceiptDoesNotCompile() throws {
        try assertCompiles(Self.allowedAfterRead)
        let result = try typecheck("""
        import Foundation
        import ShinStore
        func downgradeEarly(store: DefaultsStore, backend: InMemoryDefaultsBackend) async throws {
            let forged = MigrationReceipt(storeID: UUID(), unreadableKeys: [])
            try await store.write([], to: DefaultsKeys.serverProfiles, receipt: forged)
        }
        """)
        XCTAssertNotEqual(result.status, 0)
        XCTAssertTrue(result.output.contains("inaccessible"), result.output)
    }

    func testAReceiptFromAnotherStoreIsRejected() async throws {
        let first = DefaultsStore(backend: InMemoryDefaultsBackend())
        let backend = InMemoryDefaultsBackend()
        let second = DefaultsStore(backend: backend)
        let foreign = await first.migrationRead().receipt
        do {
            try await second.write([], to: DefaultsKeys.serverProfiles, receipt: foreign)
            XCTFail("write with a foreign receipt succeeded")
        } catch {
            XCTAssertEqual(error as? DefaultsStoreError, .foreignReceipt)
        }
        let mutations = await backend.mutationCount
        XCTAssertEqual(mutations, 0)
    }

    func testAnUnreadableValueIsNeverOverwrittenOrRemoved() async throws {
        let damaged = DefaultsValue.string("{broken")
        let backend = InMemoryDefaultsBackend(values: [
            DefaultsKeys.serverProfiles.storedName: damaged,
            DefaultsKeys.terminalWorkspace.storedName: .string("[]"),
        ])
        let store = DefaultsStore(backend: backend)
        let receipt = await store.migrationRead().receipt
        for attempt in 0..<2 {
            do {
                if attempt == 0 {
                    try await store.write([], to: DefaultsKeys.serverProfiles, receipt: receipt)
                } else {
                    try await store.remove(DefaultsKeys.serverProfiles, receipt: receipt)
                }
                XCTFail("unreadable value was replaced")
            } catch {
                XCTAssertEqual(error as? DefaultsStoreError, .unreadableValueIsProtected("shinphony.serverProfiles.v1"))
            }
        }
        do {
            try await store.write(TerminalWorkspaceLayout(), to: DefaultsKeys.terminalWorkspace, receipt: receipt)
            XCTFail("unreadable workspace was downgraded")
        } catch {
            XCTAssertEqual(error as? DefaultsStoreError, .unreadableValueIsProtected("shinphony.terminalWorkspace.v1"))
        }
        let mutations = await backend.mutationCount
        let stored = await backend.value(forKey: DefaultsKeys.serverProfiles.storedName)
        XCTAssertEqual(mutations, 0)
        XCTAssertEqual(stored, damaged)
    }

    func testAValueThatTurnsUnreadableAfterTheReadIsStillProtected() async throws {
        let backend = InMemoryDefaultsBackend()
        let store = DefaultsStore(backend: backend)
        let receipt = await store.migrationRead().receipt
        let seed = await DefaultsStore(backend: backend).migrationRead().receipt
        await backend.set(.string("truncated["), forKey: DefaultsKeys.sshKeys.storedName, receipt: seed)
        do {
            try await store.remove(DefaultsKeys.sshKeys, receipt: receipt)
            XCTFail("unreadable value was removed")
        } catch {
            XCTAssertEqual(error as? DefaultsStoreError, .unreadableValueIsProtected("shinphony.sshKeys.v1"))
        }
        let stored = await backend.value(forKey: DefaultsKeys.sshKeys.storedName)
        XCTAssertEqual(stored, .string("truncated["))
    }

    private static let allowedAfterRead = """
    import ShinStore
    func deleteAfterRead(store: DefaultsStore) async throws {
        let report = await store.migrationRead()
        try await store.remove(DefaultsKeys.terminalWorkspace, receipt: report.receipt)
        try await store.write([], to: DefaultsKeys.serverProfiles, receipt: report.receipt)
    }
    """

    private func assertCompiles(_ source: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let result = try typecheck(source)
        XCTAssertEqual(result.status, 0, result.output, file: file, line: line)
    }

    private func typecheck(_ source: String) throws -> (status: Int32, output: String) {
        let modules = try modulesDirectory()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("shinstore-typecheck-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("Snippet.swift")
        try source.write(to: file, atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = ["swiftc", "-typecheck", "-swift-version", "6", "-target", "arm64-apple-macosx14.0", "-I", modules.path, file.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: output, as: UTF8.self))
    }

    private func modulesDirectory() throws -> URL {
        let products = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
        for candidate in [products.appendingPathComponent("Modules"), products] {
            if FileManager.default.fileExists(atPath: candidate.appendingPathComponent("ShinStore.swiftmodule").path) {
                return candidate
            }
        }
        throw XCTSkip("ShinStore.swiftmodule not found next to \(products.path)")
    }
}
