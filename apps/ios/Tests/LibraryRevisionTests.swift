import Foundation
import WebKit
import XCTest
@testable import Folio

@MainActor
final class LibraryRevisionTests: XCTestCase {
    private var base: URL!
    override func setUp() async throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("LibraryRevision-\(UUID())")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    }
    override func tearDown() async throws { try FileManager.default.removeItem(at: base) }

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
        let savedEntry = try XCTUnwrap(restored.looseFiles.first)
        XCTAssertEqual(savedEntry.clipState, "saved")
        XCTAssertEqual(savedEntry.name, "Article Title")
        XCTAssertTrue(savedEntry.path.hasSuffix("/Article Title.md"), savedEntry.path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        let renamedFile = try FolderAccess(folder: received.folder).root.appendingPathComponent(savedEntry.path)
        XCTAssertEqual(try String(contentsOf: renamedFile, encoding: .utf8), article)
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
        let html = "<html><head><title>Offline Article</title><script>document.title='ATTACK'</script></head><body><nav>Menu</nav><article><h1>Offline Article</h1>\(paragraphs)<p>Read the <a href='/related'>Related article</a> or <a href='javascript:alert(1)'>Unsafe</a> link.</p><img src='https://example.invalid/tracker.png'></article></body></html>"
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

    func testWeChatVerificationRequiresUserActionInsteadOfReportingNoArticle() async throws {
        let html = "<html><body><h2>环境异常</h2><p>当前环境异常，完成验证后即可继续访问。</p><a id='js_verify'>去验证</a></body></html>"
        for value in ["https://mp.weixin.qq.com/mp/wappoc_appmsgcaptcha", "https://mp.weixin.qq.com/s/example"] {
            let source = try XCTUnwrap(URL(string: value))
            do {
                _ = try await WebArticleImporter.extract(html: html, source: source)
                XCTFail("A verification page must not be saved as the article")
            } catch {
                XCTAssertEqual(error as? WebArticleImporter.Failure, .verificationRequired)
            }
        }
    }

    func testManualWebImportPreservesEditsThenPersistsTheArticleWhenRetried() async throws {
        let store = LibraryStore(base: base.appendingPathComponent("App"))
        let inbox = try ShareInbox(root: base.appendingPathComponent("Group"))
        let stage = try inbox.stage()
        let placeholder = "# Shared Link\n\n<https://mp.weixin.qq.com/s/example>\n"
        try stage.text(placeholder, name: "Shared Link.md")
        try inbox.commit(stage)
        _ = try await store.receiveShares(in: inbox)
        await store.processWebClips { _ in throw WebArticleImporter.Failure.verificationRequired }
        let entry = try XCTUnwrap(store.looseFiles.first)
        XCTAssertEqual(entry.clipState, "verification")
        let original = try store.webImportOriginal(entry)
        let folder = try XCTUnwrap(store.folders.first)
        let target = try FolderAccess(folder: folder).root.appendingPathComponent(entry.path)
        try Data("My notes while the page was open.".utf8).write(to: target)
        let article = "# Visible Article\n\nSource: <https://mp.weixin.qq.com/s/example>\n\nSaved article body.\n"
        XCTAssertThrowsError(try store.saveWebArticle(article, for: entry, original: original))
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "My notes while the page was open.")
        try Data(placeholder.utf8).write(to: target)
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x01])
        let articleWithImage = "# Visible Article\n\nSource: <https://mp.weixin.qq.com/s/example>\n\n![Photo](__FOLIO_ASSETS__/image-01.png)\n\nSaved article body.\n"
        let updated = try store.saveWebArticle(articleWithImage, images: [.init(filename: "image-01.png", data: png)],
                                               for: entry, original: store.webImportOriginal(entry))
        XCTAssertTrue(updated.path.hasSuffix("/Visible Article.md"), updated.path)
        let renames = store.consumePendingRenames()
        XCTAssertEqual(renames.count, 1)
        XCTAssertEqual(renames.first?.oldPath, entry.path)
        XCTAssertEqual(renames.first?.newPath, updated.path)
        let restored = LibraryStore(base: base.appendingPathComponent("App"))
        XCTAssertEqual(restored.looseFiles.first?.clipState, "saved")
        XCTAssertEqual(restored.looseFiles.first?.name, "Visible Article")
        XCTAssertEqual(restored.looseFiles.first?.path, updated.path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path), "Shared Link.md must be renamed to the article title.")
        let renamedURL = try FolderAccess(folder: folder).root.appendingPathComponent(updated.path)
        let savedText = try String(contentsOf: renamedURL, encoding: .utf8)
        XCTAssertTrue(savedText.contains("![Photo](Visible%20Article.assets/image-01.png)"), savedText)
        let assetURL = renamedURL.deletingLastPathComponent().appendingPathComponent("Visible Article.assets/image-01.png")
        XCTAssertEqual(try Data(contentsOf: assetURL), png)
    }

    func testUserOpenedPageExportsRenderedContentThroughTheInertParser() async throws {
        let source = try XCTUnwrap(URL(string: "https://example.invalid/article"))
        let documentURL = try XCTUnwrap(URL(string: "https://example.invalid/redirected/index.html"))
        let page = WebImportPage(source: source)
        let paragraphs = (1...8).map { "<p>Paragraph \($0). A reader can save the visible article after opening the source page and completing any requested verification.</p>" }.joined() + "<p><a href='related'>Related</a></p>"
        page.web.loadHTMLString("<title>Visible Article</title><article><h1>Visible Article</h1><div id='content'></div></article><script>document.getElementById('content').innerHTML=\(String(reflecting: paragraphs));</script>", baseURL: documentURL)
        for _ in 0..<250 where !page.hasPage { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(page.hasPage)
        XCTAssertTrue(page.web.configuration.websiteDataStore.isPersistent)
        XCTAssertTrue(page.web.configuration.websiteDataStore === WebImportPage.sessionDataStore)
        XCTAssertTrue(page.web.configuration.websiteDataStore !== WKWebsiteDataStore.default())
        let markdown = try await page.article()
        XCTAssertTrue(markdown.contains("Visible Article"))
        XCTAssertTrue(markdown.contains("Paragraph 8"))
        XCTAssertTrue(markdown.contains("Source: <https://example.invalid/article>"))
        XCTAssertTrue(markdown.contains("https://example.invalid/redirected/related"))
        XCTAssertFalse(markdown.contains("<script"))
    }

    func testManualImportWaitsForACoordinatedEditAndReportsAConflict() async throws {
        let store = LibraryStore(base: base.appendingPathComponent("App"))
        let inbox = try ShareInbox(root: base.appendingPathComponent("Group"))
        let stage = try inbox.stage()
        try stage.text("# Shared Link\n\n<https://example.invalid/article>\n", name: "Shared Link.md")
        try inbox.commit(stage)
        _ = try await store.receiveShares(in: inbox)
        let entry = try XCTUnwrap(store.looseFiles.first)
        let original = try store.webImportOriginal(entry)
        let folder = try XCTUnwrap(store.folders.first)
        let target = try FolderAccess(folder: folder).root.appendingPathComponent(entry.path)
        let entered = expectation(description: "Other editor owns the write coordination")
        let editor = Task.detached {
            let coordinator = NSFileCoordinator()
            var coordinationError: NSError?
            var writeError: (any Error)?
            coordinator.coordinate(writingItemAt: target, options: .forReplacing, error: &coordinationError) { url in
                entered.fulfill()
                Thread.sleep(forTimeInterval: 0.5)
                do { try Data("Coordinated user edit.".utf8).write(to: url, options: .atomic) }
                catch { writeError = error }
            }
            if let error = writeError ?? coordinationError { throw error }
        }
        await fulfillment(of: [entered], timeout: 3)
        XCTAssertThrowsError(try store.saveWebArticle("# Downloaded Article\n", for: entry, original: original))
        try await editor.value
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "Coordinated user edit.")
        XCTAssertNotEqual(store.looseFiles.first?.clipState, "saved")
    }

    func testRenderedPageRejectsOversizedUTF8BeforeReturningHTMLToTheApp() async throws {
        let source = try XCTUnwrap(URL(string: "https://example.invalid/article"))
        let page = WebImportPage(source: source)
        page.web.loadHTMLString("<title>Large Article</title><body><script>document.body.textContent='文'.repeat(2 * 1024 * 1024);</script></body>", baseURL: source)
        let deadline = Date().addingTimeInterval(30)
        while !page.hasPage, page.error == nil, Date() < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        guard page.hasPage else {
            XCTFail(page.error ?? "The rendered page did not finish loading before the test deadline.")
            return
        }
        do {
            _ = try await page.article()
            XCTFail("An oversized rendered page must not cross the capture boundary")
        } catch { XCTAssertTrue(error.localizedDescription.contains("4 MiB"), error.localizedDescription) }
    }

    func testRenderedPageDropsLargeScriptsBeforeCapturingArticleHTML() async throws {
        let source = try XCTUnwrap(URL(string: "https://example.invalid/article"))
        let page = WebImportPage(source: source)
        let text = String(repeating: "A small readable article remains useful even when its website includes large client scripts. ", count: 5)
        page.web.loadHTMLString("<title>Small Article</title><article><h1>Small Article</h1><p>\(text)</p></article><script>const noise=document.createElement('script');noise.id='page-data';noise.type='application/json';noise.textContent='x'.repeat(5 * 1024 * 1024);document.head.appendChild(noise);</script>", baseURL: source)
        let deadline = Date().addingTimeInterval(30)
        while !page.hasPage, page.error == nil, Date() < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(page.hasPage, page.error ?? "The fixture page must finish loading.")
        do {
            let markdown = try await page.article()
            XCTAssertTrue(markdown.contains(text.trimmingCharacters(in: .whitespacesAndNewlines)))
        } catch {
            XCTFail("A small article must survive large page scripts: \(error.localizedDescription)")
        }
        let retained = try await page.web.evaluateJavaScript("document.getElementById('page-data').textContent.length") as? Int
        XCTAssertEqual(retained, 5 * 1024 * 1024, "Capturing must not modify the live page.")
    }

    func testUserOpenedPageCanSaveAShortChineseArticle() async throws {
        let source = try XCTUnwrap(URL(string: "https://mp.weixin.qq.com/s/short-fixture"))
        let page = WebImportPage(source: source)
        let text = "今日，日韩股市开盘涨跌不一。韩国KOSPI指数开盘上涨1.04%；日经225指数开盘低开0.04%。"
        page.web.loadHTMLString("<title>韩国股市，高开</title><div class='rich_media'><h1 id='activity-name'>韩国股市，高开</h1><div id='js_content' class='rich_media_content'><p>\(text)</p></div><button id='js_verify' hidden>去验证</button></div>", baseURL: source)
        let deadline = Date().addingTimeInterval(30)
        while !page.hasPage, page.error == nil, Date() < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(page.hasPage, page.error ?? "The fixture page must finish loading.")
        do {
            let markdown = try await page.article()
            XCTAssertTrue(markdown.contains(text))
            XCTAssertTrue(markdown.contains("# 韩国股市，高开"))
            XCTAssertTrue(markdown.contains("Source: <\(source.absoluteString)>"))
        } catch {
            XCTFail("A user-selected short article must be saved: \(error.localizedDescription)")
        }
    }

    func testManualCaptureRejectsVerificationMarkersBeforePruning() async throws {
        let source = try XCTUnwrap(URL(string: "https://mp.weixin.qq.com/s/verification-fixture"))
        for marker in ["<button id='js_verify'>去验证</button>", "<form><a id='js_verify'>去验证</a></form>"] {
            let page = WebImportPage(source: source)
            page.web.loadHTMLString("<title>环境异常</title><article><h1>环境异常</h1><p>当前环境异常，完成验证后即可继续访问。请点击下方按钮完成验证，然后重新加载文章。</p>\(marker)</article>", baseURL: source)
            let deadline = Date().addingTimeInterval(30)
            while !page.hasPage, page.error == nil, Date() < deadline {
                try await Task.sleep(for: .milliseconds(50))
            }
            guard page.hasPage else {
                XCTFail(page.error ?? "The verification fixture must finish loading.")
                return
            }
            do {
                _ = try await page.article()
                XCTFail("Pruning must not hide an inline verification requirement.")
            } catch {
                XCTAssertEqual(error as? WebArticleImporter.Failure, .verificationRequired)
            }
        }
    }

    func testAutomaticImportStillRejectsVeryShortPages() async throws {
        let source = try XCTUnwrap(URL(string: "https://example.invalid/article"))
        let html = "<title>Sign In</title><article><p>Sign in to read this page.</p></article>"
        do {
            _ = try await WebArticleImporter.extract(html: html, source: source)
            XCTFail("Automatic imports must retain their original minimum-content guard.")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("No readable article"))
        }
    }

    func testWebImportPreservesIndentationBlankLinesAndBackticksInCode() async throws {
        let code = "if ready:\n    run()\n\n\n    finish()\n\tprint(\"```\")\n"
        let prose = String(repeating: "This article explains how to read and preserve code examples in an offline project document. ", count: 4)
        let html = "<title>Code Article</title><article><h1>Code Article</h1><p>\(prose)</p><pre><code>\(code)</code></pre><p>End of the example.</p></article>"
        let markdown = try await WebArticleImporter.extract(html: html, source: URL(string: "https://example.invalid/code")!)
        XCTAssertTrue(markdown.contains(code), markdown)
        XCTAssertTrue(markdown.contains("````\n"), "A fence must remain longer than backticks inside the example")
    }

    func testRetryQueuedDuringAnotherImportIsDrainedWithoutAppReactivation() async throws {
        let store = LibraryStore(base: base.appendingPathComponent("App"))
        let inbox = try ShareInbox(root: base.appendingPathComponent("Group"))
        let first = try inbox.stage()
        try first.text("# Shared Link\n\n<https://example.invalid/a>\n", name: "Shared Link.md")
        try inbox.commit(first)
        _ = try await store.receiveShares(in: inbox)
        await store.processWebClips { _ in throw URLError(.notConnectedToInternet) }
        let failed = try XCTUnwrap(store.looseFiles.first)
        let second = try inbox.stage()
        try second.text("# Shared Link\n\n<https://example.invalid/b>\n", name: "Shared Link.md")
        try inbox.commit(second)
        _ = try await store.receiveShares(in: inbox)
        var requests: [String] = []
        await store.processWebClips { url in
            requests.append(url.lastPathComponent)
            if url.lastPathComponent == "b" {
                store.retryClip(failed)
                try await Task.sleep(for: .milliseconds(20))
            }
            return "# Article \(url.lastPathComponent)\n\nSaved article body.\n"
        }
        XCTAssertEqual(requests, ["b", "a"])
        XCTAssertTrue(store.looseFiles.allSatisfy { $0.clipState == "saved" })
    }

    func testBackgroundWebImportDefersWhenPlaceholderHasProtectedDraft() async throws {
        let store = LibraryStore(base: base.appendingPathComponent("App"))
        let inbox = try ShareInbox(root: base.appendingPathComponent("Group"))
        let stage = try inbox.stage()
        let placeholder = "# Shared Link\n\n<https://example.invalid/protected>\n"
        try stage.text(placeholder, name: "Shared Link.md")
        try inbox.commit(stage)
        _ = try await store.receiveShares(in: inbox)
        let entry = try XCTUnwrap(store.looseFiles.first)
        let folder = try XCTUnwrap(store.folders.first)
        let target = try FolderAccess(folder: folder).root.appendingPathComponent(entry.path)
        store.isProtected = { folderID, path in
            folderID == entry.folderID && path == entry.path
        }

        await store.processWebClips { _ in
            "# Downloaded Article\n\nSource: <https://example.invalid/protected>\n\nBody.\n"
        }

        XCTAssertTrue(FileManager.default.fileExists(atPath: target.path), "Protected placeholder must not be renamed or deleted.")
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), placeholder)
        XCTAssertEqual(store.looseFiles.first?.path, entry.path)
        XCTAssertEqual(store.looseFiles.first?.clipState, "failed")
        XCTAssertTrue(store.pendingRenames.isEmpty)
    }

    func testMultipleSharedLinksInSingleStageAllRenameToArticleTitles() async throws {
        XCTAssertTrue(LibraryStore.isDefaultSharedLinkPlaceholder("Shared Link.md"))
        XCTAssertTrue(LibraryStore.isDefaultSharedLinkPlaceholder("Shared Link 2.md"))
        XCTAssertTrue(LibraryStore.isDefaultSharedLinkPlaceholder("Shared Link 12.md"))
        XCTAssertFalse(LibraryStore.isDefaultSharedLinkPlaceholder("Shared Link 1.md"))
        XCTAssertFalse(LibraryStore.isDefaultSharedLinkPlaceholder("Shared Link 02.md"))
        XCTAssertFalse(LibraryStore.isDefaultSharedLinkPlaceholder("Shared Link Notes.md"))

        let store = LibraryStore(base: base.appendingPathComponent("App"))
        let inbox = try ShareInbox(root: base.appendingPathComponent("Group"))
        let stage = try inbox.stage()
        try stage.text("# Shared Link\n\n<https://example.invalid/one>\n", name: "Shared Link.md")
        try stage.text("# Shared Link\n\n<https://example.invalid/two>\n", name: "Shared Link.md")
        try inbox.commit(stage)
        _ = try await store.receiveShares(in: inbox)

        await store.processWebClips { url in
            let title = url.lastPathComponent == "one" ? "First Article" : "Second Article"
            return "# \(title)\n\nSource: <\(url.absoluteString)>\n\nBody.\n"
        }

        let filenames = Set(store.looseFiles.map { URL(fileURLWithPath: $0.path).lastPathComponent })
        XCTAssertEqual(filenames, ["First Article.md", "Second Article.md"])
        XCTAssertEqual(store.consumePendingRenames().count, 2)
    }
}
