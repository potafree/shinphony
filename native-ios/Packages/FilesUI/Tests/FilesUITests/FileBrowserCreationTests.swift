import Foundation
import ShinFiles
import XCTest
@testable import FilesUI

/// Red tests for W1-f (#789): the browser's New File / New Folder creation flow.
@MainActor
final class FileBrowserCreationTests: XCTestCase {
    private func entry(_ name: String, _ kind: RemoteEntryKind, path: String, size: UInt64? = nil) -> RemoteEntry {
        RemoteEntry(name: name, path: path, kind: kind, size: size)
    }

    private func backend() -> FakeBrowserBackend {
        let b = FakeBrowserBackend()
        b.dirs["/home/user"] = [
            entry("docs", .directory, path: "/home/user/docs"),
            entry("notes.txt", .file, path: "/home/user/notes.txt", size: 12),
        ]
        b.dirs["/home/user/docs"] = []
        return b
    }

    func testRequestCreationSelectsKindAndClearsPreviousError() async {
        let m = FileBrowserModel(backend: backend(), startPath: "/home/user")
        await m.load()
        m.requestCreation(of: .file)
        XCTAssertEqual(m.pendingCreationKind, .file)
        XCTAssertNil(m.pendingCreationError)
        m.requestCreation(of: .directory)
        XCTAssertEqual(m.pendingCreationKind, .directory)
        m.cancelCreation()
        XCTAssertNil(m.pendingCreationKind)
    }

    func testConfirmCreationCreatesFileThroughBackendRefreshesAndReveals() async {
        let b = backend()
        let m = FileBrowserModel(backend: b, startPath: "/home/user")
        await m.load()
        m.requestCreation(of: .file)
        await m.confirmCreation(named: "new.txt")
        XCTAssertEqual(b.createdFiles.map { "\($0.directory)/\($0.name)" }, ["/home/user/new.txt"])
        XCTAssertTrue(b.createdDirectories.isEmpty)
        XCTAssertNil(m.pendingCreationKind)
        XCTAssertNil(m.pendingCreationError)
        XCTAssertEqual(m.currentPath, "/home/user")
        XCTAssertTrue(m.visibleEntries.contains { $0.name == "new.txt" })
        XCTAssertEqual(m.lastCreatedEntry?.name, "new.txt")
        XCTAssertEqual(m.lastCreatedEntry?.kind, .file)
    }

    func testConfirmCreationCreatesDirectoryThroughBackend() async {
        let b = backend()
        let m = FileBrowserModel(backend: b, startPath: "/home/user")
        await m.load()
        m.requestCreation(of: .directory)
        await m.confirmCreation(named: "photos")
        XCTAssertEqual(b.createdDirectories.map { "\($0.directory)/\($0.name)" }, ["/home/user/photos"])
        XCTAssertTrue(b.createdFiles.isEmpty)
        XCTAssertTrue(m.visibleEntries.contains { $0.name == "photos" })
        XCTAssertEqual(m.lastCreatedEntry?.kind, .directory)
    }

    func testInvalidNamesAreRejectedWithoutABackendCallAndStayOpen() async {
        let b = backend()
        let m = FileBrowserModel(backend: b, startPath: "/home/user")
        await m.load()
        for bad in ["", ".", "..", "a/b", "a\\b", "a\u{0}b"] {
            m.requestCreation(of: .file)
            await m.confirmCreation(named: bad)
            XCTAssertNotNil(m.pendingCreationError, bad)
            XCTAssertEqual(m.pendingCreationKind, .file, "the prompt stays open for \(bad.debugDescription)")
            m.cancelCreation()
        }
        XCTAssertTrue(b.createdFiles.isEmpty)
        XCTAssertTrue(b.createdDirectories.isEmpty)
        XCTAssertEqual(m.currentPath, "/home/user")
    }

    func testCreationFailureIsSurfacedWithoutLosingDirectoryState() async {
        let b = backend()
        let m = FileBrowserModel(backend: b, startPath: "/home/user")
        await m.load()
        let before = m.visibleEntries
        b.createError = RemoteEntryCreationError.transport(message: "connection reset")
        m.requestCreation(of: .file)
        await m.confirmCreation(named: "new.txt")
        XCTAssertNotNil(m.pendingCreationError)
        XCTAssertEqual(m.pendingCreationKind, .file)
        XCTAssertEqual(m.currentPath, "/home/user")
        XCTAssertEqual(m.visibleEntries, before, "the directory listing is untouched by a failed create")
    }

    func testCancelCreationMakesNoBackendCall() async {
        let b = backend()
        let m = FileBrowserModel(backend: b, startPath: "/home/user")
        await m.load()
        m.requestCreation(of: .directory)
        m.cancelCreation()
        XCTAssertTrue(b.createdFiles.isEmpty)
        XCTAssertTrue(b.createdDirectories.isEmpty)
        XCTAssertNil(m.pendingCreationKind)
    }
}
