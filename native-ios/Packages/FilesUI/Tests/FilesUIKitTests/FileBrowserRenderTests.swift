import Foundation
#if canImport(UIKit)
import FilesUI
import HostRender
import ShinDesign
import ShinFiles
import UIKit
import XCTest
@testable import FilesUI

final class FakeBrowserBackendUI: FileBrowserBackend, @unchecked Sendable {
    var dirs: [String: [RemoteEntry]] = [:]
    var deniedPaths: Set<String> = []
    var holdUpload = false
    private let lock = NSLock()
    private var uploadContinuations: [CheckedContinuation<Void, Error>] = []

    func list(_ path: String, includeHidden: Bool) async throws -> DirectoryListing {
        if deniedPaths.contains(path) { throw BrowserRenderError.denied }
        let p = path == "~" ? "/home/user" : path
        var entries = dirs[p] ?? []
        if !includeHidden { entries.removeAll { $0.name.hasPrefix(".") } }
        return DirectoryListing(path: p, entries: entries)
    }
    func rename(_ entry: RemoteEntry, to newName: String) async throws {}
    func delete(_ entry: RemoteEntry) async throws {}
    func upload(local: URL, toDirectory: String, progress: @escaping @Sendable (Int64) -> Void) async throws {
        progress(25)
        if holdUpload {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                lock.withLock { uploadContinuations.append(c) }
            }
        }
        progress(100)
    }
    var uploadContinuationCount: Int { lock.withLock { uploadContinuations.count } }
    func releaseUpload() {
        let cs = lock.withLock { uploadContinuations }
        lock.withLock { uploadContinuations = [] }
        cs.forEach { $0.resume() }
    }
    func download(remotePath: String, toLocal: URL, progress: @escaping @Sendable (Int64) -> Void) async throws -> URL { toLocal }
}

enum BrowserRenderError: Error { case denied }

@MainActor
final class FileBrowserRenderTests: XCTestCase {
    private func backend() -> FakeBrowserBackendUI {
        let b = FakeBrowserBackendUI()
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        b.dirs["/home/user"] = [
            RemoteEntry(name: "docs", path: "/home/user/docs", kind: .directory),
            RemoteEntry(name: "photo.jpg", path: "/home/user/photo.jpg", kind: .file, size: 2048, modified: date),
            RemoteEntry(name: "notes.txt", path: "/home/user/notes.txt", kind: .file, size: 512, modified: date),
            RemoteEntry(name: "clip.mp4", path: "/home/user/clip.mp4", kind: .file, size: 3 * 1024 * 1024, modified: date),
        ]
        b.dirs["/home/user/docs"] = []
        return b
    }

    private func wrap(_ vc: UIViewController, theme: ShinTheme, titleText: String) -> UIViewController {
        let container = UIViewController()
        container.view.backgroundColor = theme.canvas.uiColor
        let header = UIView()
        header.backgroundColor = theme.canvas.uiColor
        header.translatesAutoresizingMaskIntoConstraints = false
        container.view.addSubview(header)
        let title = UILabel()
        title.text = titleText
        title.font = ShinTypography.font(for: .headline)
        title.textColor = theme.text.uiColor
        title.textAlignment = .center
        title.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(title)
        let hairline = UIView()
        hairline.backgroundColor = theme.hairline.uiColor
        hairline.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(hairline)
        container.addChild(vc)
        vc.view.translatesAutoresizingMaskIntoConstraints = false
        container.view.addSubview(vc.view)
        vc.didMove(toParent: container)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: container.view.topAnchor),
            header.leadingAnchor.constraint(equalTo: container.view.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: container.view.trailingAnchor),
            header.heightAnchor.constraint(equalToConstant: 60),
            title.centerXAnchor.constraint(equalTo: header.centerXAnchor),
            title.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            hairline.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            hairline.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            hairline.bottomAnchor.constraint(equalTo: header.bottomAnchor),
            hairline.heightAnchor.constraint(equalToConstant: 1),
            vc.view.topAnchor.constraint(equalTo: header.bottomAnchor),
            vc.view.leadingAnchor.constraint(equalTo: container.view.leadingAnchor),
            vc.view.trailingAnchor.constraint(equalTo: container.view.trailingAnchor),
            vc.view.bottomAnchor.constraint(equalTo: container.view.bottomAnchor),
        ])
        container.view.layoutIfNeeded()
        return container
    }

    private func listVC(theme: ShinTheme, backend: FakeBrowserBackendUI) async -> FileBrowserViewController {
        let model = FileBrowserModel(backend: backend, startPath: "/home/user")
        let vc = FileBrowserViewController(model: model, theme: theme)
        await model.load()
        return vc
    }

    func testHostRendersFiveScenesBothThemes() async throws {
        let themes: [(String, ShinTheme, HostRender.Theme)] = [
            ("dark", .appDark, .dark),
            ("light", .appLight, .light),
        ]
        var written = 0
        func scene(_ name: String, _ vc: UIViewController, _ themeName: String, _ hostTheme: HostRender.Theme) throws {
            let data = try HostRender.png(of: vc, size: HostRender.Device.iPhone.size, theme: hostTheme, contentSizeCategory: .large)
            XCTAssertGreaterThan(data.count, 3000, "\(name)-\(themeName)")
            if let directory = HostRender.outputDirectory {
                try HostRender.write(data, name: "nr73b-files-\(name)-\(themeName)", to: directory)
                written += 1
            }
        }
        for (themeName, theme, hostTheme) in themes {
            // list
            let list = await listVC(theme: theme, backend: backend())
            try scene("list", wrap(list, theme: theme, titleText: "user"), themeName, hostTheme)

            // empty
            let emptyBackend = backend(); emptyBackend.dirs["/home/user"] = []
            let empty = await listVC(theme: theme, backend: emptyBackend)
            try scene("empty", wrap(empty, theme: theme, titleText: "user"), themeName, hostTheme)

            // error (denied docs keeps parent listing, banner + Retry)
            let deniedBackend = backend(); deniedBackend.deniedPaths = ["/home/user/docs"]
            let errVC = await listVC(theme: theme, backend: deniedBackend)
            await errVC.model.open(RemoteEntry(name: "docs", path: "/home/user/docs", kind: .directory))
            try scene("error", wrap(errVC, theme: theme, titleText: "user"), themeName, hostTheme)

            // transfer in progress
            let transferBackend = backend(); transferBackend.holdUpload = true
            let transferVC = await listVC(theme: theme, backend: transferBackend)
            let task = Task { await transferVC.model.startUpload(local: URL(fileURLWithPath: "/tmp/movie.mp4"), total: 100) }
            for _ in 0..<300 where transferBackend.uploadContinuationCount == 0 {
                try? await Task.sleep(nanoseconds: 10_000_000)
            }
            try scene("transfer", wrap(transferVC, theme: theme, titleText: "user"), themeName, hostTheme)
            transferVC.model.cancelTransfer()
            transferBackend.releaseUpload()
            await task.value

            // rename sheet (nav bar Cancel/Rename items do not render in
            // the offscreen HostRender harness — no window drives nav-bar
            // layout even with an appearance transition; see STATE round 2)
            let renameModel = FileBrowserModel(backend: backend(), startPath: "/home/user")
            await renameModel.load()
            renameModel.requestRename(RemoteEntry(name: "notes.txt", path: "/home/user/notes.txt", kind: .file))
            let renameVC = FileBrowserRenameViewController(model: renameModel, theme: theme)
            renameVC.loadViewIfNeeded()
            try scene("rename", wrap(renameVC, theme: theme, titleText: "Rename"), themeName, hostTheme)
        }
        if HostRender.outputDirectory != nil { XCTAssertEqual(written, 10) }
    }

    func testPerfListing2000EntriesFirstLayoutWithin16ms() async throws {
        guard ProcessInfo.processInfo.environment["SHINPHONY_PERF_BUDGET"] == "1" else {
            throw XCTSkip("perf budget gated")
        }
        let b = backend()
        b.dirs["/home/user"] = (0..<2000).map {
            RemoteEntry(name: "file\($0).txt", path: "/home/user/file\($0).txt", kind: .file, size: UInt64($0))
        }
        let vc = await listVC(theme: .shinphonyDark, backend: b)
        var best = TimeInterval.greatestFiniteMagnitude
        for _ in 0..<5 {
            let start = Date()
            vc.view.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
            vc.view.setNeedsLayout()
            vc.view.layoutIfNeeded()
            best = min(best, Date().timeIntervalSince(start))
        }
        let line = "PERF_BUDGET filesui-listing-2000-first-layout budget_ms=16 best_ms=\(best * 1000)"
        print(line)
        print("NR73B_PERF_MS", best * 1000)
        if let path = ProcessInfo.processInfo.environment["PERF_BUDGET_REPORT"], !path.isEmpty {
            try? Data((line + "\n").utf8).write(to: URL(fileURLWithPath: path))
        }
        XCTAssertLessThanOrEqual(best * 1000, 16, "first layout of 2000 entries took \(best * 1000) ms")
    }

    // Audit #604 (NA-P0-1 pattern): the browser VC and the rename sheet must
    // not be kept alive by the model, its onChange chain, menus or controls.
    func testBrowserAndRenameViewControllersDeallocateWhenReleased() async {
        weak var weakBrowser: FileBrowserViewController?
        weak var weakRename: FileBrowserRenameViewController?
        do {
            let model = FileBrowserModel(backend: backend(), startPath: "/home/user")
            await model.load()
            let browser = FileBrowserViewController(model: model, theme: .shinphonyDark)
            browser.loadViewIfNeeded()
            weakBrowser = browser
            model.requestRename(RemoteEntry(name: "notes.txt", path: "/home/user/notes.txt", kind: .file))
            let rename = FileBrowserRenameViewController(model: model, theme: .shinphonyDark)
            rename.loadViewIfNeeded()
            weakRename = rename
            XCTAssertNotNil(weakBrowser)
            XCTAssertNotNil(weakRename)
        }
        // UIKit may autorelease transient objects from loadView/layout; poll
        // briefly (ShinPairing lifetime-test pattern) instead of asserting
        // against a pool that has not drained yet.
        for _ in 0..<200 where weakBrowser != nil || weakRename != nil {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertNil(weakBrowser, "FileBrowserViewController leaked after release")
        XCTAssertNil(weakRename, "FileBrowserRenameViewController leaked after release")
    }

    // Round 2: the rename sheet chains the browser's onChange while open
    // and must restore it on close, so after N open/close cycles one model
    // change still reaches the browser observer exactly once (no deep chain).
    func testRenameSheetRestoresBrowserObserverAcrossOpenCloseCycles() async {
        let model = FileBrowserModel(backend: backend(), startPath: "/home/user")
        await model.load()
        let browser = FileBrowserViewController(model: model, theme: .shinphonyDark)
        browser.loadViewIfNeeded()
        var browserChanges = 0
        let browserObserver = model.onChange
        model.onChange = { browserChanges += 1; browserObserver?() }
        func changes(_ body: () -> Void) -> Int {
            let before = browserChanges
            body()
            return browserChanges - before
        }
        let entry = RemoteEntry(name: "notes.txt", path: "/home/user/notes.txt", kind: .file)
        for cycle in 0..<3 {
            model.requestRename(entry)
            let rename = FileBrowserRenameViewController(model: model, theme: .shinphonyDark)
            rename.loadViewIfNeeded()
            XCTAssertEqual(changes { model.setSort(.size, ascending: true) }, 1, "cycle \(cycle): while sheet open")
            rename.cancelTapped()
            XCTAssertEqual(changes { model.setSort(.name, ascending: true) }, 1, "cycle \(cycle): after cancel")
        }
        // Success path also restores.
        model.requestRename(entry)
        let rename = FileBrowserRenameViewController(model: model, theme: .shinphonyDark)
        rename.loadViewIfNeeded()
        rename.textField.text = "renamed.txt"
        rename.renameTapped()
        for _ in 0..<100 where model.pendingRename != nil {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertNil(model.pendingRename)
        XCTAssertEqual(changes { model.setSort(.date, ascending: true) }, 1, "after successful rename")
    }



    func testTableShowsEntriesAndPullRefreshInstalled() async {
        let vc = await listVC(theme: .shinphonyDark, backend: backend())
        vc.loadViewIfNeeded()
        XCTAssertEqual(vc.model.visibleEntries.count, 4)
        let table = vc.tableView
        XCTAssertNotNil(table.refreshControl)
    }
}
#endif
