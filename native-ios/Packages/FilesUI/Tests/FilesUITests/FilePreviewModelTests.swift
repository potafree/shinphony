import Foundation
import XCTest
@testable import FilesUI
import ShinFiles

final class FakePreviewBackend: FilePreviewBackend, @unchecked Sendable {
    enum Failure: Error, LocalizedError {
        case denied
        case exists
        case offline

        var errorDescription: String? {
            switch self {
            case .denied: return "Permission denied"
            case .exists: return "File already exists"
            case .offline: return "Host unreachable"
            }
        }
    }

    private let lock = NSLock()
    private var storage: [String: Data] = [:]
    private var readLog: [String] = []
    private var writeLog: [(path: String, content: String, secret: String?)] = []
    private var creates: [String] = []
    private var readGates: Set<String> = []
    private var readContinuations: [String: CheckedContinuation<Data, Error>] = [:]
    private var holdWrites = false
    private var writeContinuations: [CheckedContinuation<Void, Error>] = []
    private var credentialHeld = false
    private var credentialContinuation: CheckedContinuation<String?, Error>?
    private var errors: [String: Error] = [:]
    var credentialValue: String? = ""
    var writeStarted: [String] {
        lock.withLock { writeLog.map(\.path) }
    }

    func seed(_ path: String, text: String) {
        lock.withLock { storage[path] = Data(text.utf8) }
    }

    func seed(_ path: String, data: Data) {
        lock.withLock { storage[path] = data }
    }

    func content(_ path: String) -> String? {
        lock.withLock { storage[path].flatMap { String(data: $0, encoding: .utf8) } }
    }

    func data(_ path: String) -> Data? {
        lock.withLock { storage[path] }
    }

    var readPaths: [String] {
        lock.withLock { readLog }
    }

    var writes: [(path: String, content: String, secret: String?)] {
        lock.withLock { writeLog }
    }

    var createPaths: [String] {
        lock.withLock { creates }
    }

    func fail(_ path: String, with error: Error) {
        lock.withLock { errors[path] = error }
    }

    func gateReads(_ path: String) {
        lock.withLock { readGates.insert(path) }
    }

    var hasReadWaiter: Bool {
        lock.withLock { !readContinuations.isEmpty }
    }

    func completeRead(_ path: String, text: String) {
        completeRead(path, data: Data(text.utf8))
    }

    func completeRead(_ path: String, data: Data) {
        let continuation = lock.withLock { readContinuations.removeValue(forKey: path) }
        continuation?.resume(returning: data)
    }

    func failRead(_ path: String, error: Error) {
        let continuation = lock.withLock { readContinuations.removeValue(forKey: path) }
        continuation?.resume(throwing: error)
    }

    func holdNextWrites() {
        lock.withLock { holdWrites = true }
    }

    var hasWriteWaiter: Bool {
        lock.withLock { !writeContinuations.isEmpty }
    }

    func releaseWrite() {
        let continuations = lock.withLock { () -> [CheckedContinuation<Void, Error>] in
            let found = writeContinuations
            writeContinuations = []
            return found
        }
        continuations.forEach { $0.resume() }
    }

    func holdCredential() {
        lock.withLock { credentialHeld = true }
    }

    var hasCredentialWaiter: Bool {
        lock.withLock { credentialContinuation != nil }
    }

    func releaseCredential(_ value: String? = "") {
        let continuation = lock.withLock { () -> CheckedContinuation<String?, Error>? in
            let found = credentialContinuation
            credentialContinuation = nil
            return found
        }
        continuation?.resume(returning: value)
    }

    func credential() async throws -> String? {
        let shouldHold = lock.withLock { () -> Bool in
            let armed = credentialHeld
            credentialHeld = false
            return armed
        }
        guard shouldHold else { return credentialValue }
        return try await withCheckedThrowingContinuation { continuation in
            lock.withLock { credentialContinuation = continuation }
        }
    }

    func readBytes(path: String, secret: String?) async throws -> Data {
        let gate = lock.withLock { () -> Bool in
            readLog.append(path)
            return readGates.contains(path)
        }
        if gate {
            return try await withCheckedThrowingContinuation { continuation in
                lock.withLock { readContinuations[path] = continuation }
            }
        }
        if let error = lock.withLock({ errors[path] }) { throw error }
        return lock.withLock { storage[path] ?? Data() }
    }

    func writeText(path: String, content: String, secret: String?) async throws {
        let hold = lock.withLock { () -> Bool in
            writeLog.append((path, content, secret))
            let armed = holdWrites
            holdWrites = false
            return armed
        }
        if hold {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                lock.withLock { writeContinuations.append(continuation) }
            }
        }
        if let error = lock.withLock({ errors[path] }) { throw error }
        lock.withLock { storage[path] = Data(content.utf8) }
    }

    func createFile(path: String, secret: String?) async throws {
        if let error = lock.withLock({ errors[path] }) { throw error }
        try lock.withLock {
            creates.append(path)
            guard storage[path] == nil else { throw Failure.exists }
            storage[path] = Data()
        }
    }
}

@MainActor
final class FilePreviewModelTests: XCTestCase {
    private let imageBytes = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
    )!

    private func entry(_ name: String, size: UInt64? = nil, path: String? = nil) -> RemoteEntry {
        RemoteEntry(name: name, path: path ?? "/workspace/\(name)", kind: .file, size: size)
    }

    private func model(_ backend: FakePreviewBackend, directory: String = "/workspace") -> FilePreviewModel {
        FilePreviewModel(backend: backend, directory: directory)
    }

    private func waitUntil(_ what: String, _ condition: () -> Bool) async {
        for _ in 0..<300 {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("timed out waiting for \(what)")
    }


    func testProtectsLargeAndBinaryFiles() async {
        let backend = FakePreviewBackend()
        backend.seed("/workspace/large.bin", text: "ignored")
        backend.seed("/workspace/binary.dat", data: Data([0x00, 0x01, 0x02]))
        backend.seed("/workspace/notes.txt", text: "hello")
        let m = model(backend)

        await m.open(entry("large.bin", size: 2 * 1024 * 1024))
        XCTAssertTrue(m.errorMessage?.contains("larger than 1 MB") == true, m.errorMessage ?? "nil")
        XCTAssertFalse(backend.readPaths.contains("/workspace/large.bin"))
        XCTAssertFalse(m.canSave)

        await m.open(entry("binary.dat"))
        XCTAssertTrue(m.errorMessage?.contains("looks binary") == true, m.errorMessage ?? "nil")
        XCTAssertEqual(backend.readPaths.last, "/workspace/binary.dat")
        XCTAssertFalse(m.canSave)

        await m.open(entry("notes.txt"))
        XCTAssertEqual(m.draft, "hello")
        XCTAssertTrue(m.canSave)
    }

    func testOpensRemoteMediaThroughTemporaryLocalCopy() async {
        let backend = FakePreviewBackend()
        for name in ["clip.mp4", "manual.pdf", "archive.zip"] {
            backend.seed("/workspace/\(name)", data: Data([0x01, 0x02, 0x03]))
        }
        let m = model(backend)
        var writes: [String: Int] = [:]
        m.temporaryCopyWriter = { entry, data in
            writes[entry.path] = data.count
            return URL(fileURLWithPath: "/tmp/\(entry.name)")
        }
        for name in ["clip.mp4", "manual.pdf", "archive.zip"] {
            let e = entry(name)
            await m.open(e)
            XCTAssertTrue(remoteFilePreviewOpensLocally(m.kind?.previewType ?? .text), name)
            let url = await m.openLocally()
            XCTAssertEqual(url?.lastPathComponent, name)
        }
        XCTAssertEqual(backend.readPaths, [
            "/workspace/clip.mp4", "/workspace/manual.pdf", "/workspace/archive.zip",
        ])
        XCTAssertEqual(writes.keys.sorted(), ["/workspace/archive.zip", "/workspace/clip.mp4", "/workspace/manual.pdf"])
        XCTAssertTrue(writes.values.allSatisfy { $0 > 0 })
    }

    func testReportsReadFailuresInTheEditor() async {
        let backend = FakePreviewBackend()
        backend.fail("/workspace/secret.txt", with: FakePreviewBackend.Failure.denied)
        let m = model(backend)
        await m.open(entry("secret.txt"))
        XCTAssertEqual(backend.readPaths, ["/workspace/secret.txt"])
        XCTAssertTrue(m.errorMessage?.contains("Permission denied") == true, m.errorMessage ?? "nil")
        XCTAssertFalse(m.canSave)
        XCTAssertFalse(m.isLoading)
    }

    func testRendersGitHubFlavoredMarkdownPreview() async {
        let markdown = """
        # Files

        | Feature | Status |
        | --- | --- |
        | Copy paste | Done |

        Some **bold text** and `code`.
        """
        let blocks = MarkdownPreviewRenderer.blocks(from: markdown)
        let text = MarkdownPreviewRenderer.plainText(blocks)
        XCTAssertTrue(text.contains("Feature"))
        XCTAssertTrue(text.contains("Status"))
        XCTAssertTrue(text.contains("Copy paste"))
        XCTAssertTrue(text.contains("Done"))
        XCTAssertTrue(text.contains("bold text"))
        XCTAssertFalse(text.contains("**"))
    }

    func testRenamingOpenFileClosesEditorAndDisablesActions() async {
        let backend = FakePreviewBackend()
        backend.seed("/workspace/notes.txt", text: "hello")
        let m = model(backend)
        await m.open(entry("notes.txt"))
        XCTAssertTrue(m.canSave)
        var invalidations = 0
        m.onSelectionInvalidated = { invalidations += 1 }

        m.noteRenamed(from: "/workspace/notes.txt", to: entry("renamed.txt", path: "/workspace/renamed.txt"))
        XCTAssertNil(m.current)
        XCTAssertFalse(m.canSave)
        XCTAssertEqual(invalidations, 1)

        backend.seed("/workspace/renamed.txt", text: "hello")
        await m.open(entry("renamed.txt"))
        XCTAssertTrue(m.canSave)
        XCTAssertEqual(m.draft, "hello")
    }

    func testOpensEditableFileAndSavesOnCompactWidth() async {
        let backend = FakePreviewBackend()
        backend.seed("/workspace/notes.txt", text: "hello")
        let m = model(backend)
        await m.open(entry("notes.txt"))
        XCTAssertEqual(m.draft, "hello")
        m.setDraft("updated")
        await m.save()
        XCTAssertEqual(backend.content("/workspace/notes.txt"), "updated")
        XCTAssertFalse(m.isDirty)
        XCTAssertFalse(m.isSaving)
    }

    func testRefreshesDirectoryMetadataAfterSavingFile() async {
        let backend = FakePreviewBackend()
        backend.seed("/workspace/notes.txt", text: "hello")
        let m = model(backend)
        var saved: [String] = []
        m.onSaved = { saved.append($0.path) }
        await m.open(entry("notes.txt"))
        m.setDraft("updated")
        await m.save()
        XCTAssertEqual(saved, ["/workspace/notes.txt"])
    }

    func testClearsStaleEditorWhenChangingDirectories() async {
        let backend = FakePreviewBackend()
        backend.seed("/workspace/notes.txt", text: "hello")
        let m = model(backend)
        await m.open(entry("notes.txt"))
        XCTAssertTrue(m.canSave)
        m.changeDirectory(to: "/workspace/src")
        XCTAssertNil(m.current)
        XCTAssertEqual(m.draft, "")
        XCTAssertFalse(m.canSave)
        XCTAssertEqual(m.directory, "/workspace/src")
    }

    func testImagePreviewCachesBytesAcrossOpens() async {
        let backend = FakePreviewBackend()
        backend.seed("/workspace/photo.png", data: imageBytes)
        let cache = ImagePreviewCache()
        let first = FilePreviewModel(backend: backend, directory: "/workspace", imageCache: cache)
        await first.open(entry("photo.png"))
        XCTAssertEqual(first.imageData, imageBytes)
        XCTAssertEqual(first.metadata?.width, 1)
        XCTAssertEqual(first.metadata?.height, 1)
        let second = FilePreviewModel(backend: backend, directory: "/workspace", imageCache: cache)
        await second.open(entry("photo.png"))
        XCTAssertEqual(second.imageData, imageBytes)
        XCTAssertEqual(backend.readPaths, ["/workspace/photo.png"], "cached image must not be read twice")
        XCTAssertEqual(cache.count, 1)
    }


    func testSaveCompletionPreservesEditsMadeDuringTheWrite() async {
        let backend = FakePreviewBackend()
        backend.seed("/workspace/A.note", text: "original-A")
        let m = model(backend)
        await m.open(entry("A.note"))
        m.setDraft("version-1")
        backend.holdNextWrites()
        let save = Task { await m.save() }
        await waitUntil("write waiter") { backend.hasWriteWaiter }
        m.setDraft("version-2")
        backend.releaseWrite()
        await save.value
        XCTAssertEqual(backend.content("/workspace/A.note"), "version-1")
        XCTAssertEqual(m.draft, "version-2")
        XCTAssertTrue(m.isDirty)
        XCTAssertTrue(m.canSave)

        await m.save()
        XCTAssertEqual(backend.content("/workspace/A.note"), "version-2")
        XCTAssertFalse(m.isDirty)
    }

    func testSwitchingFilesPreservesEachUnsavedDraft() async {
        let backend = FakePreviewBackend()
        backend.seed("/workspace/A.note", text: "original-A")
        backend.seed("/workspace/B.note", text: "original-B")
        let m = model(backend)

        await m.open(entry("A.note"))
        m.setDraft("unsaved-A")
        await m.open(entry("B.note"))
        m.setDraft("unsaved-B")
        await m.open(entry("A.note"))
        XCTAssertEqual(m.draft, "unsaved-A")
        await m.open(entry("B.note"))
        XCTAssertEqual(m.draft, "unsaved-B")
        XCTAssertTrue(m.isDirty)
    }

    func testLateReadErrorsDoNotDisableTheNewerEditor() async {
        let backend = FakePreviewBackend()
        backend.seed("/workspace/B.note", text: "original-B")
        backend.gateReads("/workspace/A.note")
        let m = model(backend)
        let openA = Task { await m.open(entry("A.note")) }
        await waitUntil("A read waiter") { backend.hasReadWaiter }
        await m.open(entry("B.note"))
        m.setDraft("unsaved-B")
        backend.failRead("/workspace/A.note", error: FakePreviewBackend.Failure.denied)
        await openA.value
        XCTAssertEqual(m.draft, "unsaved-B")
        XCTAssertTrue(m.canSave)
        XCTAssertNil(m.errorMessage)
        await m.save()
        XCTAssertEqual(backend.content("/workspace/B.note"), "unsaved-B")
    }

    func testDisposedEditorIgnoresALateReadResponse() async {
        let backend = FakePreviewBackend()
        backend.gateReads("/workspace/A.note")
        let m = model(backend)
        let openA = Task { await m.open(entry("A.note")) }
        await waitUntil("A read waiter") { backend.hasReadWaiter }
        m.clearSelection()
        backend.completeRead("/workspace/A.note", text: "late")
        await openA.value
        XCTAssertNil(m.current)
        XCTAssertNil(m.errorMessage)
        XCTAssertEqual(m.draft, "")
        XCTAssertFalse(m.canSave)
    }

    func testNewFileMustNotSilentlyEmptyAnExistingSameNameFile() async {
        let backend = FakePreviewBackend()
        backend.seed("/workspace/A.note", text: "original-A")
        let m = model(backend)
        await m.createFile(named: "A.note")
        XCTAssertEqual(backend.content("/workspace/A.note"), "original-A")
        XCTAssertTrue(m.errorMessage?.contains("exists") == true, m.errorMessage ?? "nil")
        XCTAssertEqual(backend.writes.count, 0)
    }

    func testSaveMustSnapshotItsContentBeforeAsyncCredentialLookup() async {
        let backend = FakePreviewBackend()
        backend.seed("/workspace/A.note", text: "original-A")
        backend.seed("/workspace/B.note", text: "original-B")
        let m = model(backend)
        await m.open(entry("A.note"))
        m.setDraft("draft-for-A")
        backend.holdCredential()
        let save = Task { await m.save() }
        await waitUntil("credential waiter") { backend.hasCredentialWaiter }
        await m.open(entry("B.note"))
        m.setDraft("editing-B-during-A-save")
        backend.releaseCredential("")
        await save.value
        XCTAssertEqual(backend.writes.map(\.path), ["/workspace/A.note"])
        XCTAssertEqual(backend.writes.first?.content, "draft-for-A")
        XCTAssertEqual(m.draft, "editing-B-during-A-save")
    }

    func testLateTextPreviewMustNotReplaceANewerEditedFile() async {
        let backend = FakePreviewBackend()
        backend.seed("/workspace/B.note", text: "original-B")
        backend.gateReads("/workspace/A.note")
        let m = model(backend)
        let openA = Task { await m.open(entry("A.note")) }
        await waitUntil("A read waiter") { backend.hasReadWaiter }
        await m.open(entry("B.note"))
        m.setDraft("unsaved-B")
        backend.completeRead("/workspace/A.note", text: "original-A")
        await openA.value
        XCTAssertEqual(m.draft, "unsaved-B")
        XCTAssertTrue(m.isDirty)
    }

    func testTemporaryCopyNameCannotEscapePreviewDirectory() async throws {
        let names = [".", "..", "../../etc/passwd", "..\\..\\evil.txt", "/tmp/escape.png", ".hidden"]
        for name in names {
            let entry = RemoteEntry(name: name, path: "/workspace/\(name)", kind: .file)
            let url = try await FilePreviewModel.writeTemporaryCopy(entry: entry, data: Data([1]))
            defer { try? FileManager.default.removeItem(at: url) }
            let directory = url.deletingLastPathComponent().standardizedFileURL
            XCTAssertEqual(directory.lastPathComponent, "shinphony-preview", name)
            XCTAssertFalse(url.lastPathComponent.isEmpty, name)
            XCTAssertFalse(url.lastPathComponent.contains("/"), name)
            XCTAssertNotEqual(url.lastPathComponent, "..", name)
            XCTAssertFalse(url.path.contains("../"), name)
        }
    }

    func testLateLocalCopyDoesNotAttachToNewSelection() async {
        let backend = FakePreviewBackend()
        backend.seed("/workspace/clip.mp4", data: Data([1]))
        backend.seed("/workspace/B.note", text: "original-B")
        backend.gateReads("/workspace/clip.mp4")
        let m = model(backend)
        await m.open(entry("clip.mp4"))
        let local = Task { await m.openLocally() }
        await waitUntil("clip read waiter") { backend.hasReadWaiter }
        await m.open(entry("B.note"))
        backend.completeRead("/workspace/clip.mp4", data: Data([1, 2]))
        let url = await local.value
        XCTAssertNil(url)
        XCTAssertNil(m.localOpenURL)
        XCTAssertNil(m.errorMessage)
    }

}
