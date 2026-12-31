import Foundation
import XCTest
@testable import ShinFiles

private struct Injected: Error, Equatable { let what: String }

final class FakeDirectoryBackend: RemoteDirectoryBackend, @unchecked Sendable {
    var canonicalByInput: [String: String] = [:]
    var realPathError: Error?
    var listError: Error?
    var rawEntries: [RawDirectoryEntry] = []
    private let lock = NSLock()
    private var recorded: [String] = []
    var calls: [String] { lock.withLock { recorded } }

    func realPath(_ path: String) async throws -> String {
        lock.withLock { recorded.append("realpath:\(path)") }
        if let realPathError { throw realPathError }
        return canonicalByInput[path] ?? "/home/用户 dir/project"
    }

    func listRaw(_ path: String) async throws -> [RawDirectoryEntry] {
        lock.withLock { recorded.append("readdir:\(path)") }
        if let listError { throw listError }
        return rawEntries
    }
}

final class ListingTests: XCTestCase {
    func testRealPathThenReaddirEvenForEmptyDirectory() async throws {
        for path in ["", ".", "project", "../other", "/home/用户 dir", "C:\\Users\\用户 dir", "\\\\server\\share"] {
            let backend = FakeDirectoryBackend()
            let expected = (path.hasPrefix("C:") || path.hasPrefix("\\\\")) ? path : "/home/用户 dir/project"
            backend.canonicalByInput[path.isEmpty ? "." : path] = expected
            let listing = try await DirectoryLister(backend: backend).load(path)
            XCTAssertEqual(backend.calls, ["realpath:\(path.isEmpty ? "." : path)", "readdir:\(expected)"], path)
            XCTAssertEqual(listing.path, expected)
            XCTAssertTrue(listing.entries.isEmpty)
        }
    }

    func testInvalidRealPathRefusesSelectionAndNeverStartsReaddir() async {
        let backend = FakeDirectoryBackend()
        backend.canonicalByInput["."] = "relative"
        do {
            _ = try await DirectoryLister(backend: backend).load(".")
            XCTFail("expected throw")
        } catch {
            XCTAssertEqual(error as? ShinFilesError, .notAbsoluteCanonical("relative"))
        }
        XCTAssertEqual(backend.calls, ["realpath:."])
    }

    func testRealPathAndReaddirErrorsPropagateWithoutShellFallback() async {
        let resolveFails = FakeDirectoryBackend()
        resolveFails.realPathError = Injected(what: "resolve")
        do {
            _ = try await DirectoryLister(backend: resolveFails).load(".")
            XCTFail()
        } catch { XCTAssertEqual(error as? Injected, Injected(what: "resolve")) }

        let listFails = FakeDirectoryBackend()
        listFails.canonicalByInput["."] = "/home"
        listFails.listError = Injected(what: "list")
        do {
            _ = try await DirectoryLister(backend: listFails).load(".")
            XCTFail()
        } catch { XCTAssertEqual(error as? Injected, Injected(what: "list")) }
    }

    func testListingSortsFoldersFirstThenLocalizedCaseInsensitiveName() async throws {
        let backend = FakeDirectoryBackend()
        backend.canonicalByInput["."] = "/root"
        backend.rawEntries = [
            RawDirectoryEntry(name: "banana.txt", kind: .file, size: 2),
            RawDirectoryEntry(name: "Cherry", kind: .directory),
            RawDirectoryEntry(name: "apple.txt", kind: .file),
            RawDirectoryEntry(name: "Apricot", kind: .directory),
            RawDirectoryEntry(name: "link", kind: .symlink, symlinkTarget: "/target ")
        ]
        let listing = try await DirectoryLister(backend: backend).load(".")
        XCTAssertEqual(listing.entries.map(\.name), ["Apricot", "Cherry", "apple.txt", "banana.txt", "link"])
        XCTAssertEqual(listing.entries.map(\.path), ["/root/Apricot", "/root/Cherry", "/root/apple.txt", "/root/banana.txt", "/root/link"])
        XCTAssertEqual(listing.entries.last?.kind, .symlink)
        XCTAssertEqual(listing.entries.last?.symlinkTarget, "/target ")
    }

    func testListingHiddenFilterFlag() async throws {
        let backend = FakeDirectoryBackend()
        backend.canonicalByInput["."] = "/root"
        backend.rawEntries = [
            RawDirectoryEntry(name: ".hidden", kind: .file),
            RawDirectoryEntry(name: "visible", kind: .file),
            RawDirectoryEntry(name: ".hdir", kind: .directory)
        ]
        let lister = DirectoryLister(backend: backend)
        let withoutHidden = try await lister.load(".", includeHidden: false)
        XCTAssertEqual(withoutHidden.entries.map(\.name), ["visible"])
        let withHidden = try await lister.load(".", includeHidden: true)
        XCTAssertEqual(withHidden.entries.map(\.name), [".hdir", ".hidden", "visible"])
    }

    func testListingResolvesTildeThroughRealPathOfDot() async throws {
        let backend = FakeDirectoryBackend()
        backend.canonicalByInput["."] = "/home/me"
        backend.canonicalByInput["/home/me/docs"] = "/home/me/docs"
        _ = try await DirectoryLister(backend: backend).load("~/docs")
        XCTAssertEqual(backend.calls, ["realpath:.", "realpath:/home/me/docs", "readdir:/home/me/docs"])
    }

    func testListingKeepsEntryMetadata() async throws {
        let backend = FakeDirectoryBackend()
        backend.canonicalByInput["."] = "/srv"
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        backend.rawEntries = [RawDirectoryEntry(name: "f", kind: .file, size: 42, modified: date, permissions: 0x81ed)]
        let listing = try await DirectoryLister(backend: backend).load(".")
        let entry = try XCTUnwrap(listing.entries.first)
        XCTAssertEqual(entry.size, 42)
        XCTAssertEqual(entry.modified, date)
        XCTAssertEqual(entry.permissions, 0x81ed)
        XCTAssertTrue(entry.isFile)
        XCTAssertFalse(entry.isDirectory)
    }
}
