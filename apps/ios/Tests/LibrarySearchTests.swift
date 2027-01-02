import Foundation
import XCTest
@testable import Folio

@MainActor
final class LibrarySearchTests: XCTestCase {
    func testNestedNamesAndTextRespectScopeAndHidePairedAssets() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Notes/Log.assets"), withIntermediateDirectories: true)
        let folder = try await WorkspaceIO.remember(root)
        for (path, body) in [
            ("Log.txt", "海岛日记"),
            ("Notes/Log.md", "# 海岛日记"),
            ("Notes/Log.assets/Log.txt", "海岛日记"),
            ("Notes/.Log.md", "海岛日记"),
            ("Notes/Photo.png", "海岛日记"),
        ] {
            try Data(body.utf8).write(to: root.appendingPathComponent(path))
        }
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("Notes/Log.link"),
                                                   withDestinationURL: root.appendingPathComponent("Log.txt"))
        var search = LibrarySearch(filter: LibraryFilter(query: "  lOG "), roots: [.saved(folder)])
        let names = try await search.run()
        XCTAssertEqual(names.matches.map(\.entry.path), ["Log.txt", "Notes/Log.md"])
        XCTAssertFalse(names.incomplete)
        search.path = "Notes"
        search.filter.query = " 海岛 "
        let text = try await search.run()
        XCTAssertEqual(text.matches.map(\.entry.path), ["Notes/Log.md"])
        XCTAssertEqual(text.matches.first?.inText, true)
        XCTAssertTrue(text.matches.first?.subtitle.contains("Notes") == true)
        search.filter.query = "   "
        XCTAssertTrue(try search.scan().matches.isEmpty)
        try Data((String(repeating: "x", count: 256 * 1024) + "beyondLimit").utf8)
            .write(to: root.appendingPathComponent("Notes/Large.txt"))
        search.filter.query = "beyondLimit"
        let partial = try search.scan()
        XCTAssertTrue(partial.matches.isEmpty)
        XCTAssertTrue(partial.incomplete)
    }

    func testCloudRootRespectsSourceAndDownloadedFiltersAndDoesNotDuplicateResults() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Pages"), withIntermediateDirectories: true)
        try Data("# Cloud".utf8).write(to: root.appendingPathComponent("Pages/Guide.md"))
        let folder = try await WorkspaceIO.remember(root)
        var search = LibrarySearch(filter: LibraryFilter(source: .local, query: "guide"), roots: [.cloud(root)])
        XCTAssertTrue(try search.scan().matches.isEmpty)
        search.filter.source = .iCloud
        let evicted = try search.scan(downloaded: { _ in false })
        XCTAssertEqual(evicted.matches.map(\.entry.path), ["Pages/Guide.md"])
        search.filter.query = "Cloud"
        XCTAssertTrue(try search.scan(downloaded: { _ in false }).matches.isEmpty)
        search.filter.query = "guide"
        search.filter.downloadedOnly = true
        XCTAssertTrue(try search.scan(downloaded: { _ in false }).matches.isEmpty)
        XCTAssertEqual(try search.scan().matches.map(\.entry.path), ["Pages/Guide.md"])
        search.roots.append(.saved(folder))
        search.filter.source = .all
        XCTAssertEqual(try search.scan().matches.count, 1)
        search.filter.query = "Cloud"
        let task = Task { try await search.run() }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Cancelled searches should stop")
        } catch is CancellationError {}
    }

    func testInboxAndImportsOnlySearchListedItemsByFileNameTitleLinkAndText() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("Low tide".utf8).write(to: root.appendingPathComponent("Record.md"))
        try Data("Low tide".utf8).write(to: root.appendingPathComponent("Unlisted.md"))
        let file = LibrarySearch.File(id: "item", root: .cloud(root), path: "Record.md", title: "Field Notes",
                                      link: URL(string: "https://example.org/coast"), source: .webClip)
        var search = LibrarySearch(filter: LibraryFilter(), files: [file])
        for query in ["Record", " notes ", "example.org", "low tide"] {
            search.filter.query = query
            let result = try search.scan()
            XCTAssertEqual(result.files, ["item"])
            XCTAssertTrue(result.matches.isEmpty)
        }
        search.filter.source = .local
        XCTAssertTrue(try search.scan().files.isEmpty)
        search.filter = LibraryFilter(query: "Unlisted")
        XCTAssertTrue(try search.scan().files.isEmpty)
    }
}
