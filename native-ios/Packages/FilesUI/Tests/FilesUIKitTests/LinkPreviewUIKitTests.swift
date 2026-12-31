import Foundation
#if canImport(UIKit)
import HostRender
import ShinDesign
import ShinFiles
import UIKit
import XCTest
@testable import FilesUI

// #958 PR D: the link's line in view and tinted, the Markdown line chip, read-only Not Found, and the mounted
// browser driven live (iPad two columns).

final class LinkUIKitPreviewBackend: FilePreviewBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var files: [String: Data] = [:]
    func seed(_ path: String, _ text: String) { lock.withLock { files[path] = Data(text.utf8) } }
    func credential() async throws -> String? { nil }
    func readBytes(path: String, secret: String?) async throws -> Data {
        guard let data = lock.withLock({ files[path] }) else { throw FilePreviewError.notFound(path) }
        return data
    }
    func writeText(path: String, content: String, secret: String?) async throws {}
    func createFile(path: String, secret: String?) async throws {}
    func stat(path: String) async throws -> RemoteEntry {
        guard let data = lock.withLock({ files[path] }) else { throw FilePreviewError.notFound(path) }
        return RemoteEntry(name: RemotePath.fileName(path), path: path, kind: .file, size: UInt64(data.count),
                           modified: Date(timeIntervalSince1970: 1))
    }
}

private final class LinkUIKitBrowserBackend: FileBrowserBackend, @unchecked Sendable {
    let dirs: [String: [RemoteEntry]]
    init(_ dirs: [String: [RemoteEntry]]) { self.dirs = dirs }
    func list(_ path: String, includeHidden: Bool) async throws -> DirectoryListing {
        DirectoryListing(path: path, entries: dirs[path] ?? [])
    }
    func rename(_ entry: RemoteEntry, to newName: String) async throws {}
    func delete(_ entry: RemoteEntry) async throws {}
    func upload(local: URL, toDirectory: String, progress: @escaping @Sendable (Int64) -> Void) async throws {}
    func download(remotePath: String, toLocal: URL, progress: @escaping @Sendable (Int64) -> Void) async throws -> URL { toLocal }
}

@MainActor
final class LinkPreviewUIKitTests: XCTestCase {
    private func numberedLines(_ count: Int) -> String {
        (1 ... count).map { "let line\($0) = \($0)" }.joined(separator: "\n") + "\n"
    }

    private func labels(in view: UIView) -> [UILabel] {
        var found: [UILabel] = []
        if let label = view as? UILabel { found.append(label) }
        for child in view.subviews { found += labels(in: child) }
        return found
    }

    private func settle(_ view: UIView) async {
        for _ in 0 ..< 5 {
            view.setNeedsLayout()
            view.layoutIfNeeded()
            await Task.yield()
        }
    }

    func testCodeLineTargetIsScrolledIntoViewAndHighlighted() async throws {
        let backend = LinkUIKitPreviewBackend()
        backend.seed("/srv/App.swift", numberedLines(400))
        let model = FilePreviewModel(backend: backend, directory: "/srv")
        model.allowsEditing = false
        let target = FilePreviewLineTarget(start: 300)
        model.beginLoading(RemoteEntry(name: "App.swift", path: "/srv/App.swift", kind: .file), lineTarget: target)
        let vc = FilePreviewViewController(model: model, theme: .shinphonyDark)
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        await model.open(RemoteEntry(name: "App.swift", path: "/srv/App.swift", kind: .file), lineTarget: target)
        await settle(vc.view)
        let range = try XCTUnwrap(vc.highlightedLineRange, "line 300 is highlighted")
        let code = vc.codeTextView
        XCTAssertGreaterThan(code.bounds.height, 0)
        let start = try XCTUnwrap(code.position(from: code.beginningOfDocument, offset: range.location))
        let end = try XCTUnwrap(code.position(from: start, offset: range.length))
        let rect = code.firstRect(for: try XCTUnwrap(code.textRange(from: start, to: end)))
        XCTAssertTrue(code.bounds.intersects(rect), "line 300 rect \(rect) must be inside visible bounds \(code.bounds)")
        XCTAssertGreaterThan(code.contentOffset.y, 0, "the view scrolled down to the line")
        let tint = code.attributedText.attribute(.backgroundColor, at: range.location, effectiveRange: nil) as? UIColor
        XCTAssertNotNil(tint, "the target line has the accent tint")
        let line = (code.text as NSString).substring(with: range)
        XCTAssertTrue(line.hasSuffix("let line300 = 300"), line)
        XCTAssertFalse(line.contains("\n"), "exactly one row")
        let chip = labels(in: vc.view).first { $0.accessibilityIdentifier == "preview.lineChip" }
        XCTAssertEqual(chip?.text, "L300")
    }

    func testTextRangeTargetHighlightsEveryLineInTheRange() async throws {
        let backend = LinkUIKitPreviewBackend()
        backend.seed("/srv/notes.txt", numberedLines(60))
        let model = FilePreviewModel(backend: backend, directory: "/srv")
        let vc = FilePreviewViewController(model: model, theme: .appLight)
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .light)
        await model.open(RemoteEntry(name: "notes.txt", path: "/srv/notes.txt", kind: .file),
                         lineTarget: FilePreviewLineTarget(start: 40, end: 42))
        await settle(vc.view)
        let range = try XCTUnwrap(vc.highlightedLineRange)
        let rows = (vc.codeTextView.text as NSString).substring(with: range).components(separatedBy: "\n")
        XCTAssertEqual(rows.count, 3, "\(rows)")
        XCTAssertTrue(rows[0].hasSuffix("let line40 = 40"), rows[0])
        XCTAssertTrue(rows[2].hasSuffix("let line42 = 42"), rows[2])
        XCTAssertEqual(labels(in: vc.view).first { $0.accessibilityIdentifier == "preview.lineChip" }?.text, "L40–42")
    }

    func testMarkdownShowsTheLineChipAndOpensAtTheTop() async throws {
        let backend = LinkUIKitPreviewBackend()
        backend.seed("/srv/README.md", (1 ... 120).map { "Paragraph \($0)\n" }.joined(separator: "\n"))
        let model = FilePreviewModel(backend: backend, directory: "/srv")
        let vc = FilePreviewViewController(model: model, theme: .shinphonyDark)
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        await model.open(RemoteEntry(name: "README.md", path: "/srv/README.md", kind: .file),
                         lineTarget: FilePreviewLineTarget(start: 42))
        await settle(vc.view)
        let chip = try XCTUnwrap(labels(in: vc.view).first { $0.accessibilityIdentifier == "preview.lineChip" })
        XCTAssertEqual(chip.text, "L42")
        XCTAssertFalse(chip.isHidden)
        XCTAssertNil(vc.highlightedLineRange, "Markdown opens at the top (no line mapping in 1.3.2)")
    }

    func testNotFoundIsReadOnlyWithTheResolvedPath() async throws {
        let backend = LinkUIKitPreviewBackend()
        let model = FilePreviewModel(backend: backend, directory: "/srv")
        model.allowsEditing = false
        let vc = FilePreviewViewController(model: model, theme: .shinphonyDark)
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        model.showNotFound(path: "/srv/app/docs/missing.md")
        await settle(vc.view)
        XCTAssertTrue(vc.editButton.isHidden, "Edit is hidden on Not Found")
        let texts = labels(in: vc.view).filter { !$0.isHidden }.compactMap(\.text)
        XCTAssertTrue(texts.contains("File not found"), "\(texts)")
        XCTAssertTrue(texts.contains { $0.contains("/srv/app/docs/missing.md") }, "\(texts)")
    }

    func testMountedBrowserNavigatesLiveAndPreviewsTheHighlightedFileInTwoColumns() async throws {
        let docs = RemoteEntry(name: "docs", path: "/srv/docs", kind: .directory)
        let readme = RemoteEntry(name: "README.md", path: "/srv/docs/README.md", kind: .file, size: 5,
                                 modified: Date(timeIntervalSince1970: 1))
        let other = RemoteEntry(name: "a.txt", path: "/srv/docs/a.txt", kind: .file, size: 1,
                                modified: Date(timeIntervalSince1970: 1))
        let browser = LinkUIKitBrowserBackend(["/srv": [docs], "/srv/docs": [other, readme]])
        let preview = LinkUIKitPreviewBackend()
        preview.seed("/srv/docs/README.md", "hello")
        let model = FileBrowserModel(backend: browser, startPath: "/srv")
        let vc = FileBrowserViewController(model: model, theme: .appLight, previewBackend: preview)
        HostRender.host(vc, size: CGSize(width: 1024, height: 1366), theme: .light)
        for _ in 0 ..< 100 where model.state != .loaded { try? await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertTrue(vc.isTwoColumnActive)
        vc.navigateTo(path: "/srv/docs", highlightFile: "/srv/docs/README.md")
        for _ in 0 ..< 200 where vc.selectedRowPath != "/srv/docs/README.md" {
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTAssertEqual(model.currentPath, "/srv/docs", "the same mounted browser navigated")
        XCTAssertEqual(vc.selectedRowPath, "/srv/docs/README.md")
        XCTAssertEqual(vc.selectedEntry?.path, "/srv/docs/README.md", "the preview column shows the linked file")
        XCTAssertTrue(vc.previewEmptyState.isHidden)
        XCTAssertNil(model.highlightedPath)
    }
}
#endif
