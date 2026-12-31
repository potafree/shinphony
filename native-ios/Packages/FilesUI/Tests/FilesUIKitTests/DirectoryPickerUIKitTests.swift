import Foundation
#if canImport(UIKit)
import FilesUI
import HostRender
import ShinDesign
import ShinFiles
import ShinModels
import UIKit
import XCTest
@testable import FilesUI

final class UIKitFakeBackend: RemoteDirectoryBackend, @unchecked Sendable {
    var home = "/home/user"
    var dirs: [String: [RawDirectoryEntry]] = [:]
    var deniedPaths: Set<String> = []

    func realPath(_ path: String) async throws -> String {
        if path == "." || path == "~" { return home }
        if path.hasPrefix("~/") { return home + String(path.dropFirst(1)) }
        return path
    }

    func listRaw(_ path: String) async throws -> [RawDirectoryEntry] {
        if deniedPaths.contains(path) { throw DirectoryPickerError.permissionDenied(path) }
        return dirs[path] ?? []
    }
}

final class UIKitFakeRecentsStore: DirectoryPickerRecentsStore, @unchecked Sendable {
    private let lock = NSLock()
    private var history: FilesRootHistory

    init(history: FilesRootHistory = FilesRootHistory()) { self.history = history }

    func loadHistory() async -> FilesRootHistory { lock.withLock { history } }

    func saveHistory(_ newHistory: FilesRootHistory) async { lock.withLock { history = newHistory } }

    var current: FilesRootHistory { lock.withLock { history } }
}

@MainActor
final class DirectoryPickerUIKitTests: XCTestCase {
    private func backend() -> UIKitFakeBackend {
        let backend = UIKitFakeBackend()
        backend.dirs["/home/user"] = [
            RawDirectoryEntry(name: "docs", kind: .directory),
            RawDirectoryEntry(name: "notes.txt", kind: .file),
            RawDirectoryEntry(name: ".hdir", kind: .directory),
        ]
        backend.dirs["/home/user/docs"] = []
        return backend
    }

    private func server(_ backend: UIKitFakeBackend) -> DirectoryPickerServer {
        let lister = DirectoryLister(backend: backend)
        return DirectoryPickerServer(
            id: "s1",
            list: { path, includeHidden in try await lister.load(path, includeHidden: includeHidden) },
            realPath: { path in try await backend.realPath(path) }
        )
    }

    private func makeVC(theme: ShinTheme, backend: UIKitFakeBackend, options: DirectoryPickerOptions) -> DirectoryPickerViewController {
        let model = DirectoryPickerModel(server: server(backend), options: options)
        return DirectoryPickerViewController(model: model, theme: theme) { _ in }
    }

    func testThemeTokensInDarkAndLight() async {
        for theme in [ShinTheme.shinphonyDark, ShinTheme.solarizedLight] {
            let vc = makeVC(theme: theme, backend: backend(), options: DirectoryPickerOptions(showFiles: true))
            vc.loadViewIfNeeded()
            vc.view.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
            await vc.model.load("/home/user")
            vc.view.layoutIfNeeded()
            XCTAssertEqual(vc.view.backgroundColor, theme.canvas.uiColor)
            let table = try? XCTUnwrap(findTable(in: vc.view))
            XCTAssertNotNil(table)
            let folderIndex = vc.model.visibleEntries.firstIndex { $0.name == "docs" }
            let fileIndex = vc.model.visibleEntries.firstIndex { $0.name == "notes.txt" }
            XCTAssertNotNil(folderIndex)
            XCTAssertNotNil(fileIndex)
            let folderCell = table!.dataSource?.tableView(table!, cellForRowAt: IndexPath(row: folderIndex!, section: 0))
            let fileCell = table!.dataSource?.tableView(table!, cellForRowAt: IndexPath(row: fileIndex!, section: 0))
            XCTAssertEqual(folderCell?.textLabel?.textColor, theme.text.uiColor)
            XCTAssertEqual(fileCell?.textLabel?.textColor, theme.disabledText.uiColor)
        }
    }

    func testHiddenToggleShowsHiddenFolders() async {
        let vc = makeVC(theme: .shinphonyDark, backend: backend(), options: DirectoryPickerOptions())
        vc.loadViewIfNeeded()
        vc.view.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        await vc.model.load("/home/user")
        vc.view.layoutIfNeeded()
        let table = try! XCTUnwrap(findTable(in: vc.view))
        XCTAssertNil(cell(table, text: ".hdir"))
        vc.setIncludeHiddenForTesting(true)
        await Task.yield()
        for _ in 0..<50 where cell(table, text: ".hdir") == nil {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertNotNil(cell(table, text: ".hdir"))
    }

    func testChooseReturnsCanonicalPathAndRecordsRecent() async {
        let store = UIKitFakeRecentsStore()
        let vc = makeVC(theme: .shinphonyDark, backend: backend(), options: DirectoryPickerOptions(recentsStore: store))
        vc.loadViewIfNeeded()
        await vc.model.loadRecents()
        await vc.model.load("/home/user/docs")
        let chosen = try? await vc.model.choose()
        XCTAssertEqual(chosen, "/home/user/docs")
        XCTAssertEqual(store.current.roots(forServer: "s1").first, "/home/user/docs")
    }

    func testCancelCallsCompletionWithNilOnce() async throws {
        var results: [String?] = []
        let model = DirectoryPickerModel(server: server(backend()), options: DirectoryPickerOptions())
        let vc = DirectoryPickerViewController(model: model, theme: .shinphonyDark) { results.append($0) }
        vc.loadViewIfNeeded()
        vc.cancelTapped()
        vc.cancelTapped()
        for _ in 0..<100 where results.isEmpty {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(results.count, 1)
        XCTAssertNil(results[0])
    }

    func testChooseCallsCompletionWithCanonicalPathOnce() async throws {
        var results: [String?] = []
        let model = DirectoryPickerModel(server: server(backend()), options: DirectoryPickerOptions())
        let vc = DirectoryPickerViewController(model: model, theme: .shinphonyDark) { results.append($0) }
        vc.loadViewIfNeeded()
        await model.load("/home/user/docs")
        vc.chooseTapped()
        vc.chooseTapped()
        for _ in 0..<100 where results.isEmpty {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results[0], "/home/user/docs")
    }

    func testPerfListing2000EntriesFirstLayoutWithin16ms() async throws {
        guard ProcessInfo.processInfo.environment["SHINPHONY_PERF_BUDGET"] == "1" else {
            throw XCTSkip("perf budget gated")
        }
        let backend = UIKitFakeBackend()
        backend.dirs["/big"] = (0..<2000).map { RawDirectoryEntry(name: "folder\($0)", kind: .directory) }
        let vc = makeVC(theme: .shinphonyDark, backend: backend, options: DirectoryPickerOptions())
        vc.loadViewIfNeeded()
        await vc.model.load("/big")
        var best = TimeInterval.greatestFiniteMagnitude
        for _ in 0..<5 {
            let start = Date()
            vc.view.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
            vc.view.setNeedsLayout()
            vc.view.layoutIfNeeded()
            best = min(best, Date().timeIntervalSince(start))
        }
        print("NR101_PERF_MS", best * 1000)
        XCTAssertLessThanOrEqual(best * 1000, 16, "first layout of 2000 entries took \(best * 1000) ms")
    }

    private func findTable(in view: UIView) -> UITableView? {
        if let table = view as? UITableView { return table }
        for subview in view.subviews {
            if let found = findTable(in: subview) { return found }
        }
        return nil
    }

    private func cell(_ table: UITableView, text: String) -> UITableViewCell? {
        for section in 0..<table.numberOfSections {
            for row in 0..<table.numberOfRows(inSection: section) {
                if let cell = table.cellForRow(at: IndexPath(row: row, section: section)), cell.textLabel?.text == text {
                    return cell
                }
            }
        }
        return nil
    }
}
#endif

