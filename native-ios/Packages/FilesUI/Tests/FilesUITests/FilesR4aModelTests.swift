import Foundation
import XCTest
@testable import FilesUI
import ShinFiles

@MainActor
final class FilesR4aModelTests: XCTestCase {
    private func entry(_ name: String, _ kind: RemoteEntryKind, path: String, size: UInt64? = nil, date: Date? = nil) -> RemoteEntry {
        RemoteEntry(name: name, path: path, kind: kind, size: size, modified: date)
    }

    private func backend() -> FakeBrowserBackend {
        let b = FakeBrowserBackend()
        b.dirs["/home/user"] = [
            entry("docs", .directory, path: "/home/user/docs"),
            entry("alpha.txt", .file, path: "/home/user/alpha.txt", size: 100, date: Date(timeIntervalSince1970: 1000)),
            entry("photo.jpg", .file, path: "/home/user/photo.jpg", size: 2048, date: Date(timeIntervalSince1970: 2000)),
            entry("notes.md", .file, path: "/home/user/notes.md", size: 512, date: Date(timeIntervalSince1970: 3000)),
        ]
        return b
    }

    func testSearchFiltersVisibleEntriesCaseInsensitivelyAndKeepsSort() async {
        let m = FileBrowserModel(backend: backend(), startPath: "/home/user")
        await m.load()
        XCTAssertEqual(m.visibleEntries.count, 4)
        m.setSearch("ALP")
        XCTAssertEqual(m.visibleEntries.map(\.name), ["alpha.txt"])
        m.setSearch("o")
        XCTAssertEqual(m.visibleEntries.map(\.name), ["docs", "notes.md", "photo.jpg"])
        m.setSearch("  doc ")
        XCTAssertEqual(m.visibleEntries.map(\.name), ["docs"])
        m.setSearch("")
        XCTAssertEqual(m.visibleEntries.map(\.name), ["docs", "alpha.txt", "notes.md", "photo.jpg"])
    }

    func testSearchNotifiesObserver() async {
        let m = FileBrowserModel(backend: backend(), startPath: "/home/user")
        await m.load()
        var changes = 0
        m.onChange = { changes += 1 }
        m.setSearch("pho")
        XCTAssertEqual(changes, 1)
        XCTAssertEqual(m.searchQuery, "pho")
    }

    func testMetadataTextUsesTabularSizeAndModifiedJoinedByMiddleDot() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        let photo = entry("photo.jpg", .file, path: "/home/user/photo.jpg", size: 2048, date: date)
        XCTAssertEqual(
            FileBrowserModel.metadataText(for: photo),
            "2 KB · \(formatter.string(from: date))")
        XCTAssertEqual(FileBrowserModel.metadataText(for: entry("docs", .directory, path: "/home/user/docs")), "")
    }
}
