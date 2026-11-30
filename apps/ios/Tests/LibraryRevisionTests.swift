import Foundation
import XCTest
@testable import Folio

@MainActor
final class LibraryRevisionTests: XCTestCase {
    private var base: URL!
    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("LibraryRevision-\(UUID())")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: base) }

    func testImportIsAnIndividualCopyAndRemovedEntriesStayRemovedWithoutDeletingBytes() async throws {
        let source = base.appendingPathComponent("note.md")
        try Data("# Note".utf8).write(to: source)
        let store = LibraryStore(base: base.appendingPathComponent("App"))
        let folder = try await store.importFiles([source])
        XCTAssertTrue(store.listedFolders.isEmpty)
        XCTAssertEqual(store.looseFiles.map(\.path), ["note.md"])
        let file = try XCTUnwrap(store.looseFiles.first)
        store.remove(file)
        let restored = LibraryStore(base: base.appendingPathComponent("App"))
        XCTAssertTrue(restored.looseFiles.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: try FolderAccess(folder: folder).root.appendingPathComponent(file.path).path))
    }

    func testReadOnlyCloudVisitsPersistWithAccountAndGenerationSeparatelyFromTheOriginal() async throws {
        let store = LibraryStore(base: base.appendingPathComponent("App"))
        let folder = try await store.add(base)
        let item = CloudItem(id: UUID(), generation: UUID(), name: "note.md", sourceDevice: "Other iPhone", created: Date(),
            storage: .copy, path: "note.md", folderName: "Project", folderCopy: false, byteCount: 10, fileCount: 1, revision: "revision")
        store.record(folder, path: "note.md")
        store.record(folder, path: "note.md", cloud: item, account: "account-a")
        let restored = LibraryStore(base: base.appendingPathComponent("App"))
        XCTAssertEqual(restored.recent.count, 2)
        XCTAssertEqual(restored.recent.first?.cloud, item.identity)
        XCTAssertEqual(restored.recent.first?.account, "account-a")
        XCTAssertNil(restored.recent.last?.cloud)
    }

    func testPublishingAnOriginalDoesNotTurnItsRecentEntryIntoAReadOnlyCopy() {
        let folder = SavedFolder(id: UUID(), name: "Project", bookmark: Data())
        let item = CloudItem(id: UUID(), generation: UUID(), name: "note.md", sourceDevice: "This iPhone", created: Date(),
            storage: .copy, path: "note.md", folderName: "Project", folderCopy: true, byteCount: 10, fileCount: 1, revision: "revision")
        let original = FileSelection(folder: folder, path: "note.md")
        original.session(storage: base).sharedItem = item
        XCTAssertNil(original.historyItem)
        let followedOriginal = FileSelection(folder: folder, path: "other.md", cloudItem: item, readOnly: false)
        XCTAssertNil(followedOriginal.historyItem)
        let copy = FileSelection(folder: folder, path: "note.md", cloudItem: item)
        XCTAssertEqual(copy.historyItem?.identity, item.identity)
    }

    func testSourceAndDownloadFiltersComposeWithoutMergingOriginalsAndCopies() {
        var filter = LibraryFilter()
        filter.source = .readingCopy
        filter.downloadedOnly = true
        XCTAssertFalse(filter.includes(.local, downloaded: true, name: "same.md"))
        XCTAssertFalse(filter.includes(.readingCopy, downloaded: false, name: "same.md"))
        XCTAssertTrue(filter.includes(.readingCopy, downloaded: true, name: "same.md"))
        filter.query = "other"
        XCTAssertFalse(filter.includes(.readingCopy, downloaded: true, name: "same.md"))
        filter = LibraryFilter()
        XCTAssertTrue(filter.includes(.iCloud, downloaded: false, name: "same.md"))
    }

    func testSharedWebLinkSurvivesFailureAndRetrySavesArticleLocally() async throws {
        let store = LibraryStore(base: base.appendingPathComponent("App"))
        let inbox = try ShareInbox(root: base.appendingPathComponent("Group"))
        let stage = try inbox.stage()
        try stage.text("# Shared Link\n\n<https://example.invalid/article>\n", name: "Shared Link.md")
        try inbox.commit(stage)
        let result = try await store.receiveShares(in: inbox)
        let received = try XCTUnwrap(result)
        XCTAssertEqual(store.looseFiles.first?.webURL?.absoluteString, "https://example.invalid/article")
        await store.processWebClips { _ in throw URLError(.notConnectedToInternet) }
        let failed = try XCTUnwrap(store.looseFiles.first)
        XCTAssertEqual(failed.clipState, "failed")
        let file = try FolderAccess(folder: received.folder).root.appendingPathComponent(failed.path)
        XCTAssertTrue(try String(contentsOf: file, encoding: .utf8).contains("https://example.invalid/article"))
        let article = "# Article Title\n\nSource: <https://example.invalid/article>\n\nOffline article body.\n"
        // A relaunched pending import follows the same durable path as a user retry.
        var state = try JSONSerialization.jsonObject(with: Data(contentsOf: store.storage.appendingPathComponent("library.json"))) as! [String: Any]
        var files = state["loose"] as! [[String: Any]]
        files[0]["clipState"] = "pending"
        state["loose"] = files
        try JSONSerialization.data(withJSONObject: state).write(to: store.storage.appendingPathComponent("library.json"))
        let restored = LibraryStore(base: base.appendingPathComponent("App"))
        await restored.processWebClips { _ in article }
        XCTAssertEqual(restored.looseFiles.first?.clipState, "saved")
        XCTAssertEqual(restored.looseFiles.first?.name, "Article Title")
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), article)
        XCTAssertTrue(try inbox.pending().isEmpty)
    }

    func testDownloadedFilterTracksOnlyCompletedCopiesAndEvictionKeepsTheLibraryItem() async throws {
        let library = try CloudFixture.library(storage: base.appendingPathComponent("Cloud"), device: "This iPhone")
        await library.refresh()
        let item = try XCTUnwrap(library.continuing.first)
        XCTAssertFalse(library.downloaded(item))
        let opened = try await library.open(item)
        XCTAssertTrue(library.downloaded(item))
        XCTAssertTrue(FileManager.default.fileExists(atPath: opened.access.root.appendingPathComponent(item.path).path))
        await library.removeDownload(item)
        XCTAssertFalse(library.downloaded(item))
        XCTAssertTrue(library.continuing.contains(where: { $0.identity == item.identity }))
        let reopened = try await library.open(item)
        XCTAssertTrue(FileManager.default.fileExists(atPath: reopened.access.root.appendingPathComponent(item.path).path))
    }

    func testLegacyExampleRetirementKeepsEditedFilesAndRemovesOnlyItsBookmark() async throws {
        let app = base.appendingPathComponent("App")
        let store = LibraryStore(base: app)
        let project = store.documents.appendingPathComponent("Sample Project")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let file = project.appendingPathComponent("edited.md")
        try Data("User edits must survive.".utf8).write(to: file)
        let folder = try await store.add(project)
        store.record(folder, path: "edited.md")
        let restored = LibraryStore(base: app)
        XCTAssertTrue(restored.folders.isEmpty)
        XCTAssertTrue(restored.recent.isEmpty)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "User edits must survive.")
    }

    func testEditsDuringWebExtractionAreKeptInsteadOfBeingOverwritten() async throws {
        let store = LibraryStore(base: base.appendingPathComponent("App"))
        let inbox = try ShareInbox(root: base.appendingPathComponent("Group"))
        let stage = try inbox.stage()
        try stage.text("# Shared Link\n\n<https://example.invalid/article>\n", name: "Shared Link.md")
        try inbox.commit(stage)
        let received = try await store.receiveShares(in: inbox)
        let folder = try XCTUnwrap(received?.folder)
        let entry = try XCTUnwrap(store.looseFiles.first)
        let file = try FolderAccess(folder: folder).root.appendingPathComponent(entry.path)
        await store.processWebClips { _ in
            try Data("My notes while waiting.".utf8).write(to: file)
            return "# Downloaded Article\n\nAn article body."
        }
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "My notes while waiting.")
        XCTAssertEqual(store.looseFiles.first?.clipState, "failed")
    }

    func testWebExtractionPreservesContentAndSourceWithoutRunningPageScripts() async throws {
        let paragraphs = (1...8).map { "<p>Paragraph \($0). This article describes reading documents across your personal devices, preserving the original source and keeping a readable offline copy.</p>" }.joined()
        let html = "<html><head><title>Offline Article</title><script>document.title='ATTACK'</script></head><body><nav>Menu</nav><article><h1>Offline Article</h1>\(paragraphs)<p><a href='/related'>Related article</a><a href='javascript:alert(1)'>Unsafe</a></p><img src='https://example.invalid/tracker.png'></article></body></html>"
        let markdown = try await WebArticleImporter.extract(html: html, source: URL(string: "https://example.invalid/article")!)
        XCTAssertTrue(markdown.contains("Offline Article"))
        XCTAssertTrue(markdown.contains("Paragraph 8"))
        XCTAssertTrue(markdown.contains("Source: <https://example.invalid/article>"))
        XCTAssertTrue(markdown.contains("https://example.invalid/related"))
        XCTAssertFalse(markdown.contains("ATTACK"))
        XCTAssertFalse(markdown.contains("javascript:"))
        XCTAssertFalse(markdown.contains("<script"))
        do {
            _ = try await WebArticleImporter.extract(html: "<title>Sign In</title><form>Log in</form>", source: URL(string: "https://example.invalid/login")!)
            XCTFail("A login-only page must not become an article")
        } catch { }
    }
}
