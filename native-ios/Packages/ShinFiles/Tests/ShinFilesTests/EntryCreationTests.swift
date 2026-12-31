import Foundation
import ShinFiles
import ShinFilesSSH
import ShinSSH
import XCTest

/// Red tests for W1-f (#789): atomic remote create-file / create-folder with
/// strict entry-name validation and clean error mapping.
private final class FakeCreationBackend: RemoteEntryCreationBackend, @unchecked Sendable {
    var existing: Set<String> = []
    var injectedError: Error?
    private let lock = NSLock()
    private var files: [String] = []
    private var directories: [String] = []

    var createdFiles: [String] { lock.withLock { files } }
    var createdDirectories: [String] { lock.withLock { directories } }
    var callCount: Int { createdFiles.count + createdDirectories.count }

    func createFile(at path: String) async throws {
        if let injectedError { throw injectedError }
        if existing.contains(path) { throw SFTPError.fileExists(path: path) }
        lock.withLock { files.append(path) }
    }

    func createDirectory(at path: String) async throws {
        if let injectedError { throw injectedError }
        if existing.contains(path) { throw SFTPError.fileExists(path: path) }
        lock.withLock { directories.append(path) }
    }
}

private struct InjectedCreationError: Error, Equatable { let what: String }

final class EntryCreationTests: XCTestCase {
    private func creator(_ backend: FakeCreationBackend) -> RemoteEntryCreator<FakeCreationBackend> {
        RemoteEntryCreator(backend: backend)
    }

    private func nameError(_ name: String) -> RemoteEntryNameError? {
        do {
            try RemoteEntryName.validate(name)
            return nil
        } catch let error as RemoteEntryNameError {
            return error
        } catch {
            return nil
        }
    }

    func testCreateFileJoinsDirectoryAndReturnsFileEntry() async throws {
        let backend = FakeCreationBackend()
        let entry = try await creator(backend).createFile(named: "notes.txt", in: "/home/user")
        XCTAssertEqual(backend.createdFiles, ["/home/user/notes.txt"])
        XCTAssertEqual(backend.createdDirectories, [])
        XCTAssertEqual(entry.name, "notes.txt")
        XCTAssertEqual(entry.path, "/home/user/notes.txt")
        XCTAssertEqual(entry.kind, .file)
        XCTAssertTrue(entry.isFile)
    }

    func testCreateDirectoryUsesMkdirAndReturnsDirectoryEntry() async throws {
        let backend = FakeCreationBackend()
        let entry = try await creator(backend).createDirectory(named: "docs", in: "/home/user")
        XCTAssertEqual(backend.createdDirectories, ["/home/user/docs"])
        XCTAssertEqual(backend.createdFiles, [])
        XCTAssertEqual(entry.name, "docs")
        XCTAssertEqual(entry.path, "/home/user/docs")
        XCTAssertEqual(entry.kind, .directory)
        XCTAssertTrue(entry.isDirectory)
    }

    func testCreateInRootJoinsWithASingleSlash() async throws {
        let backend = FakeCreationBackend()
        let entry = try await creator(backend).createFile(named: "hosts", in: "/")
        XCTAssertEqual(backend.createdFiles, ["/hosts"])
        XCTAssertEqual(entry.path, "/hosts")
    }

    func testCreateFileRefusesToOverwriteExistingEntry() async {
        let backend = FakeCreationBackend()
        backend.existing = ["/home/user/notes.txt"]
        do {
            _ = try await creator(backend).createFile(named: "notes.txt", in: "/home/user")
            XCTFail("expected the collision to be refused")
        } catch {
            XCTAssertEqual(error as? RemoteEntryCreationError, .alreadyExists(path: "/home/user/notes.txt"))
        }
        XCTAssertEqual(backend.callCount, 0, "a refused create must not touch the remote")
    }

    func testCreateDirectoryRefusesToOverwriteExistingEntry() async {
        let backend = FakeCreationBackend()
        backend.existing = ["/home/user/docs"]
        do {
            _ = try await creator(backend).createDirectory(named: "docs", in: "/home/user")
            XCTFail("expected the collision to be refused")
        } catch {
            XCTAssertEqual(error as? RemoteEntryCreationError, .alreadyExists(path: "/home/user/docs"))
        }
        XCTAssertEqual(backend.callCount, 0)
    }

    func testShinFilesFileExistsMapsToAlreadyExists() async {
        let backend = FakeCreationBackend()
        backend.injectedError = ShinFilesError.fileExists("/home/user/notes.txt")
        do {
            _ = try await creator(backend).createFile(named: "notes.txt", in: "/home/user")
            XCTFail("expected throw")
        } catch {
            XCTAssertEqual(error as? RemoteEntryCreationError, .alreadyExists(path: "/home/user/notes.txt"))
        }
    }

    func testInvalidNamesAreRejectedBeforeAnyBackendCall() async {
        let backend = FakeCreationBackend()
        let badNames = ["", ".", "..", "a/b", "a\\b", "a\u{0}b", "a\u{1}b", "line\nbreak", "carriage\rreturn"]
        for bad in badNames {
            do {
                _ = try await creator(backend).createFile(named: bad, in: "/home/user")
                XCTFail("file accepted \(bad.debugDescription)")
            } catch let error as RemoteEntryCreationError {
                guard case .invalidName = error else {
                    XCTFail("wrong error for \(bad.debugDescription): \(error)")
                    continue
                }
            } catch {
                XCTFail("unexpected error for \(bad.debugDescription): \(error)")
            }
            do {
                _ = try await creator(backend).createDirectory(named: bad, in: "/home/user")
                XCTFail("directory accepted \(bad.debugDescription)")
            } catch let error as RemoteEntryCreationError {
                guard case .invalidName = error else {
                    XCTFail("wrong error for \(bad.debugDescription): \(error)")
                    continue
                }
            } catch {
                XCTFail("unexpected error for \(bad.debugDescription): \(error)")
            }
        }
        XCTAssertEqual(backend.callCount, 0, "invalid names never reach the backend")
    }

    func testRemoteEntryNameValidationRules() {
        XCTAssertNil(nameError("notes.txt"))
        XCTAssertNil(nameError("a b"))
        XCTAssertNil(nameError("naïve — note"))
        XCTAssertNil(nameError(String(repeating: "x", count: 255)))
        XCTAssertEqual(nameError(""), .empty)
        XCTAssertEqual(nameError("."), .dot)
        XCTAssertEqual(nameError(".."), .dotDot)
        XCTAssertEqual(nameError("a/b"), .pathSeparator)
        XCTAssertEqual(nameError("a\\b"), .pathSeparator)
        XCTAssertEqual(nameError("a\u{0}b"), .controlCharacter)
        XCTAssertEqual(nameError("a\u{7F}b"), .controlCharacter)
        XCTAssertEqual(nameError(String(repeating: "x", count: 256)), .tooLong(utf8Bytes: 255))
    }

    func testPermissionDeniedMapsCleanly() async {
        let backend = FakeCreationBackend()
        backend.injectedError = SFTPError.status(.permissionDenied, path: "/home/user/notes.txt")
        do {
            _ = try await creator(backend).createFile(named: "notes.txt", in: "/home/user")
            XCTFail("expected throw")
        } catch {
            XCTAssertEqual(error as? RemoteEntryCreationError, .permissionDenied(path: "/home/user/notes.txt"))
        }
    }

    func testTransportErrorMapsCleanly() async {
        let backend = FakeCreationBackend()
        backend.injectedError = InjectedCreationError(what: "socket closed")
        do {
            _ = try await creator(backend).createFile(named: "notes.txt", in: "/home/user")
            XCTFail("expected throw")
        } catch {
            guard case .transport = error as? RemoteEntryCreationError else {
                return XCTFail("expected transport, got \(error)")
            }
        }
    }
}
