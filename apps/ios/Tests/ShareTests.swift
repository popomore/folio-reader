import Foundation
import UniformTypeIdentifiers
import UIKit
import XCTest
@testable import Folio

@MainActor
final class ShareTests: XCTestCase {
    private var base: URL!
    override func setUp() async throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("ShareTests-\(UUID())")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    }
    override func tearDown() async throws { try FileManager.default.removeItem(at: base) }

    func testClipboardUsesOneRepresentationAndNeverSchedulesWebImports() async throws {
        let inbox = try ShareInbox(root: base.appendingPathComponent("Group"))
        let store = LibraryStore(base: base.appendingPathComponent("App"))
        let source = "# Shared Link\n\n<https://example.invalid/article>\n"
        let rich = NSItemProvider(object: source as NSString)
        rich.registerDataRepresentation(forTypeIdentifier: UTType.html.identifier, visibility: .all) { completion in
            completion(Data("<p>Different HTML</p>".utf8), nil)
            return nil
        }
        let link = try XCTUnwrap(URL(string: "https://example.invalid/link"))
        try await store.paste([rich, NSItemProvider(object: link as NSURL), NSItemProvider(object: "# More" as NSString)],
                              into: inbox, account: "original-account")
        XCTAssertTrue(try inbox.pending().isEmpty)
        let restored = LibraryStore(base: base.appendingPathComponent("App"))
        XCTAssertEqual(Set(restored.inboxFiles.map(\.name)), ["Clipboard.md", "Clipboard 2.md", "Clipboard Link.md"])
        XCTAssertTrue(restored.inboxFiles.allSatisfy { $0.webURL == nil && $0.clipState == nil && $0.destination == "original-account" })
        let note = try XCTUnwrap(restored.inboxFiles.first { $0.name == "Clipboard.md" })
        XCTAssertEqual(try Data(contentsOf: restored.entry(note).url), Data(source.utf8))
    }

    func testClipboardCopiesFilesAndKeepsImageBytes() async throws {
        let inbox = try ShareInbox(root: base.appendingPathComponent("Group"))
        let store = LibraryStore(base: base.appendingPathComponent("App"))
        let source = base.appendingPathComponent("Note.md")
        try Data("# Original".utf8).write(to: source)
        let png = UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).pngData { _ in }
        let image = NSItemProvider(object: "Image caption" as NSString)
        image.registerDataRepresentation(forTypeIdentifier: UTType.png.identifier, visibility: .all) { completion in
            completion(png, nil)
            return nil
        }
        try await store.paste([NSItemProvider(object: source as NSURL), image], into: inbox, account: nil)
        try FileManager.default.removeItem(at: source)
        let copied = try XCTUnwrap(store.inboxFiles.first { $0.name == "Note.md" })
        let photo = try XCTUnwrap(store.inboxFiles.first { $0.name == "Clipboard.png" })
        XCTAssertEqual(try Data(contentsOf: store.entry(copied).url), Data("# Original".utf8))
        XCTAssertEqual(try Data(contentsOf: store.entry(photo).url), png)
    }

    func testPasteLeavesPendingShareNavigationForTheRegularReceiver() async throws {
        let inbox = try ShareInbox(root: base.appendingPathComponent("Group"))
        let store = LibraryStore(base: base.appendingPathComponent("App"))
        let shared = try inbox.stage()
        try shared.text("From another app", name: "Shared.txt")
        try inbox.commit(shared)
        try await store.paste([NSItemProvider(object: "Pasted" as NSString)], into: inbox, account: nil)
        XCTAssertEqual(store.inboxFiles.map(\.name), ["Clipboard.txt"])
        XCTAssertEqual(try inbox.pending().map(\.id), [shared.id])
        let received = try await store.receiveShares(in: inbox)
        XCTAssertEqual(received?.count, 1)
        XCTAssertEqual(Set(store.inboxFiles.map(\.name)), ["Shared.txt", "Clipboard.txt"])
        XCTAssertTrue(try inbox.pending().isEmpty)
    }

    func testOverlappingPastesAreVisibleAsSoonAsEachReturns() async throws {
        let inbox = try ShareInbox(root: base.appendingPathComponent("Group"))
        let store = LibraryStore(base: base.appendingPathComponent("App"))
        let tasks = (1...3).map { index in
            Task { @MainActor in
                let text = "Note \(index)"
                try await store.paste([NSItemProvider(object: text as NSString)], into: inbox, account: nil)
                let contents = try store.inboxFiles.map { try Data(contentsOf: store.entry($0).url) }
                XCTAssertTrue(contents.contains(Data(text.utf8)))
            }
        }
        for task in tasks { try await task.value }
        XCTAssertEqual(store.inboxFiles.count, tasks.count)
        XCTAssertTrue(try inbox.pending().isEmpty)
    }

    func testPastingOneItemAgainFindsItsNumberedCopyFromABatch() async throws {
        let inbox = try ShareInbox(root: base.appendingPathComponent("Group"))
        let store = LibraryStore(base: base.appendingPathComponent("App"))
        let batch = ["Alpha", "Beta"].map { NSItemProvider(object: $0 as NSString) }
        try await store.paste(batch, into: inbox, account: nil)
        XCTAssertEqual(Set(store.inboxFiles.map(\.name)), ["Clipboard.txt", "Clipboard 2.txt"])

        let skipped = try await store.paste([NSItemProvider(object: "Beta" as NSString)], into: inbox, account: nil)
        XCTAssertEqual(skipped, 1)
        XCTAssertEqual(store.inboxFiles.count, 2)
    }

    func testBatchPasteChecksTheNameBeforeStagingAddsANumber() async throws {
        let inbox = try ShareInbox(root: base.appendingPathComponent("Group"))
        let store = LibraryStore(base: base.appendingPathComponent("App"))
        try await store.paste([NSItemProvider(object: "Alpha" as NSString)], into: inbox, account: nil)
        let batch = ["Beta", "Alpha"].map { NSItemProvider(object: $0 as NSString) }
        let skipped = try await store.paste(batch, into: inbox, account: nil)
        XCTAssertEqual(skipped, 1)
        let contents = try store.inboxFiles.map { try String(contentsOf: store.entry($0).url, encoding: .utf8) }
        XCTAssertEqual(contents.sorted(), ["Alpha", "Beta"])

        let numbered = base.appendingPathComponent("Clipboard 2.txt")
        try Data("Alpha".utf8).write(to: numbered)
        let distinct = try await store.paste([NSItemProvider(object: numbered as NSURL)], into: inbox, account: nil)
        XCTAssertEqual(distinct, 0, "A real number in a file name must not be stripped.")
        XCTAssertEqual(store.inboxFiles.count, 3)
    }

    func testRepeatedPastesSkipOnlyMatchingContentInTheSameDestination() async throws {
        let inbox = try ShareInbox(root: base.appendingPathComponent("Group"))
        let app = base.appendingPathComponent("App")
        let store = LibraryStore(base: app)
        let tasks = (1...3).map { _ in
            Task { @MainActor in
                try await store.paste([NSItemProvider(object: "Hello" as NSString)], into: inbox, account: nil)
            }
        }
        var skipped = 0
        for task in tasks { skipped += try await task.value }
        XCTAssertEqual(skipped, 2)
        XCTAssertEqual(store.inboxFiles.count, 1)
        let restored = LibraryStore(base: app)
        let original = try XCTUnwrap(restored.inboxFiles.first)
        let mixed = try await restored.paste([NSItemProvider(object: "Hello" as NSString),
                                              NSItemProvider(object: "# New" as NSString)], into: inbox, account: nil)
        XCTAssertEqual(mixed, 1)
        XCTAssertEqual(restored.inboxFiles.count, 2)
        try Data("World".utf8).write(to: restored.entry(original).url)
        let changed = try await restored.paste([NSItemProvider(object: "Hello" as NSString)], into: inbox, account: nil)
        XCTAssertEqual(changed, 0)
        XCTAssertEqual(restored.inboxFiles.count, 3)
        let copy = try XCTUnwrap(restored.inboxFiles.first)
        _ = try await restored.relocate(restored.entry(copy), file: copy, to: nil, connection: nil) { false }
        let again = try await restored.paste([NSItemProvider(object: "Hello" as NSString)], into: inbox, account: nil)
        XCTAssertEqual(again, 0)
        let cloud = try CloudFixture.library(storage: base.appendingPathComponent("Cloud"), device: "Phone")
        await cloud.refresh()
        let connection = try XCTUnwrap(cloud.inboxConnection)
        let other = try await restored.paste([NSItemProvider(object: "Hello" as NSString)], into: inbox,
                                              account: connection.account, connection: connection)
        XCTAssertEqual(other, 0)
        _ = try await restored.syncInbox(connection) { _ in false }
        let remote = try await restored.paste([NSItemProvider(object: "Hello" as NSString)], into: inbox,
                                               account: connection.account, connection: connection)
        XCTAssertEqual(remote, 1)
        XCTAssertTrue(try inbox.pending().isEmpty)
    }

    func testCommittedPasteRecoversOnceWithoutTriggeringShareNavigation() async throws {
        let inbox = try ShareInbox(root: base.appendingPathComponent("Group"))
        let store = LibraryStore(base: base.appendingPathComponent("App"))
        let state = store.storage.appendingPathComponent("library.json")
        try FileManager.default.createDirectory(at: state, withIntermediateDirectories: true)
        do {
            try await store.paste([NSItemProvider(object: "Saved" as NSString)], into: inbox, account: nil)
            XCTFail("A pending paste must explain how to recover it.")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("saved on this device"))
        }
        XCTAssertEqual(try inbox.pending().count, 1)
        try FileManager.default.removeItem(at: state)
        for _ in 0..<2 {
            let received = try await store.receiveShares(in: inbox)
            XCTAssertNil(received)
            XCTAssertEqual(store.inboxFiles.map(\.name), ["Clipboard.txt"])
        }
        XCTAssertTrue(try inbox.pending().isEmpty)
    }

    func testClipboardFailureDropsTheWholeBatch() async throws {
        let inbox = try ShareInbox(root: base.appendingPathComponent("Group"))
        let store = LibraryStore(base: base.appendingPathComponent("App"))
        let first = NSItemProvider(object: "First" as NSString)
        for providers in [[], [first, NSItemProvider(object: " \n" as NSString)], [first, NSItemProvider()]] {
            do {
                try await store.paste(providers, into: inbox, account: nil)
                XCTFail("A failed paste must not publish any files.")
            } catch {}
            XCTAssertTrue(try inbox.pending().isEmpty)
            XCTAssertTrue(store.inboxFiles.isEmpty)
            XCTAssertFalse(FileManager.default.fileExists(atPath: inbox.files.path))
        }
    }

    func testProviderFilesRemainReadableAfterTheSourceIsGoneAndReceiptAcknowledgementIsIdempotent() async throws {
        let source = base.appendingPathComponent("Note.md")
        try Data("# Shared Original\n".utf8).write(to: source)
        let inbox = try ShareInbox(root: base.appendingPathComponent("Group"))
        let stage = try inbox.stage()
        let provider = try XCTUnwrap(NSItemProvider(contentsOf: source))
        try await ShareReceiver.receive(provider, into: stage)
        try FileManager.default.removeItem(at: source)
        try inbox.commit(stage)
        let receipt = try XCTUnwrap(inbox.pending().first)
        XCTAssertEqual(receipt.names, ["Note.md"])
        let appRoot = base.appendingPathComponent("App")
        let store = LibraryStore(base: appRoot)
        let imported = try await store.receiveShares(in: inbox)
        let received = try XCTUnwrap(imported)
        XCTAssertEqual(received.count, 1)
        XCTAssertTrue(try inbox.pending().isEmpty)
        let next = try await store.receiveShares(in: inbox)
        XCTAssertNil(next)
        let restored = LibraryStore(base: appRoot)
        let folder = try XCTUnwrap(restored.folders.first)
        let opened = try await WorkspaceIO.open(folder, path: "\(receipt.directory)/Note.md")
        XCTAssertEqual(opened.document.source, "# Shared Original\n")
        XCTAssertTrue(FileManager.default.fileExists(atPath: inbox.files.appendingPathComponent("\(receipt.directory)/Note.md").path))
    }

    func testDuplicateNamesDoNotOverwriteAndSymlinksAreRejected() throws {
        let source = base.appendingPathComponent("note.md")
        try Data("original".utf8).write(to: source)
        let inbox = try ShareInbox(root: base.appendingPathComponent("Group"))
        let stage = try inbox.stage()
        try stage.copy(source)
        try stage.copy(source, suggestedName: "NOTE.md")
        let link = base.appendingPathComponent("link.md")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: source)
        XCTAssertThrowsError(try stage.copy(link))
        try inbox.commit(stage)
        XCTAssertEqual(Set(try XCTUnwrap(inbox.pending().first).names), ["note.md", "NOTE 2.md"])
        XCTAssertEqual(try String(contentsOf: source, encoding: .utf8), "original")
        XCTAssertEqual(ShareInbox.name("../escape.txt"), ".._escape.txt")
    }

    func testFailedLibraryPersistenceKeepsTheReceiptAndPayloadForRetry() async throws {
        let inbox = try ShareInbox(root: base.appendingPathComponent("Group"))
        let stage = try inbox.stage()
        try stage.text("Keep me", name: "note.txt")
        try inbox.commit(stage)
        let store = LibraryStore(base: base.appendingPathComponent("App"))
        let state = store.storage.appendingPathComponent("library.json")
        try FileManager.default.createDirectory(at: state, withIntermediateDirectories: true)
        do { _ = try await store.receiveShares(in: inbox); XCTFail("A failed state write must not consume the share") }
        catch {}
        XCTAssertEqual(try inbox.pending().count, 1)
        XCTAssertTrue(store.folders.isEmpty)
        try FileManager.default.removeItem(at: state)
        let retried = try await store.receiveShares(in: inbox)
        XCTAssertNotNil(retried)
        XCTAssertTrue(try inbox.pending().isEmpty)
    }

    func testForeignInboxAndExcessAttachmentCountAreRejected() throws {
        let inbox = try ShareInbox(root: base.appendingPathComponent("Group"))
        let other = try ShareInbox(root: base.appendingPathComponent("Other"))
        let stage = try inbox.stage()
        defer { stage.discard() }
        for index in 0..<20 { try stage.text("Text", name: "\(index).txt") }
        XCTAssertThrowsError(try stage.text("Too many", name: "21.txt"))
        XCTAssertThrowsError(try other.commit(stage))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: stage.directory.path).count, 20)
    }

    func testAuthorizedAppGroupOutsideHomeNeedsNoSecurityScopeAndRejectsAdjacentOrEscapedPaths() throws {
        let home = base.appendingPathComponent("AppHome")
        let group = base.appendingPathComponent("SharedGroup")
        let outside = base.appendingPathComponent("OtherGroup")
        for folder in [home, group, outside] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        let shared = group.appendingPathComponent("Shared Files")
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        XCTAssertTrue(FolderAccess.permits(shared, scoped: false, home: home, appGroup: group))
        XCTAssertTrue(FolderAccess.permits(group, scoped: false, home: home, appGroup: group))
        XCTAssertFalse(FolderAccess.permits(shared, scoped: false, home: home, appGroup: nil))
        XCTAssertFalse(FolderAccess.permits(base.appendingPathComponent("SharedGroup-sibling"), scoped: false, home: home, appGroup: group))
        XCTAssertFalse(FolderAccess.permits(outside, scoped: false, home: home, appGroup: group))
        let link = group.appendingPathComponent("escape")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        XCTAssertFalse(FolderAccess.permits(link, scoped: false, home: home, appGroup: group))
        XCTAssertTrue(FolderAccess.permits(outside, scoped: true, home: home, appGroup: group))
    }

    func testWebURLTakesPriorityOverAnAlternativeBinaryRepresentation() async throws {
        let inbox = try ShareInbox(root: base.appendingPathComponent("Group"))
        let stage = try inbox.stage()
        let url = try XCTUnwrap(URL(string: "https://example.invalid/article"))
        let provider = NSItemProvider(object: url as NSURL)
        provider.registerDataRepresentation(forTypeIdentifier: UTType.data.identifier, visibility: .all) { completion in
            completion(Data([1, 2, 3]), nil)
            return nil
        }
        try await ShareReceiver.receive(provider, into: stage)
        try inbox.commit(stage)
        let receipt = try XCTUnwrap(inbox.pending().first)
        XCTAssertEqual(receipt.names, ["Shared Link.md"])
        XCTAssertEqual(WebArticleImporter.sharedURL(at: inbox.files.appendingPathComponent(receipt.directory).appendingPathComponent("Shared Link.md")), url)
    }

    func testSharePreviewReadsTheURLAndHostTitleWithoutLoadingAnAlternativeFile() async throws {
        let url = try XCTUnwrap(URL(string: "https://mp.weixin.qq.com/s/example"))
        let provider = NSItemProvider(object: url as NSURL)
        provider.registerDataRepresentation(forTypeIdentifier: UTType.data.identifier, visibility: .all) { completion in
            XCTFail("The preview must not load an alternative file representation")
            completion(nil, nil)
            return nil
        }
        let unnamed = await SharePreview.load(provider)
        XCTAssertEqual(unnamed.title, "Web Link")
        XCTAssertEqual(unnamed.detail, url.absoluteString)
        XCTAssertEqual(unnamed.url, url)
        let named = await SharePreview.load(provider, title: "公众号文章：阅读与同步 📖")
        XCTAssertEqual(named.title, "公众号文章：阅读与同步 📖")
        XCTAssertEqual(named.detail, url.absoluteString)
        XCTAssertEqual(named.url, url)
    }

    func testExtractedArticlePreviewParsesMetadataAndSavesWithoutLinkPlaceholder() throws {
        let url = try XCTUnwrap(URL(string: "https://example.invalid/blog/batched"))
        let markdown = """
        # Batched Writes: A/B \\*Guide\\*

        Source: <https://example.invalid/blog/batched>

        Author: Jane Doe · 2026-05-04

        First paragraph of the extracted article body.

        Second paragraph with more offline notes.
        """
        let article = WebArticleImporter.parsePreview(markdown: markdown, source: url)
        XCTAssertEqual(article.title, "Batched Writes: A/B *Guide*")
        XCTAssertEqual(article.byline, "Jane Doe · 2026-05-04")
        XCTAssertTrue(article.bodyPreview.hasPrefix("First paragraph of the extracted article body."))
        XCTAssertEqual(article.source, url)

        let authorOnly = WebArticleImporter.parsePreview(
            markdown: "# Author Only\n\nSource: <https://example.invalid/a>\n\nAuthor: Jane Doe\n\nFirst body paragraph.\n",
            source: url
        )
        XCTAssertEqual(authorOnly.byline, "Jane Doe")
        XCTAssertEqual(authorOnly.bodyPreview, "First body paragraph.")

        let noMetadata = WebArticleImporter.parsePreview(
            markdown: "# Short Prose\n\nSource: <https://example.invalid/b>\n\nHello world\n\nSecond paragraph.\n",
            source: url
        )
        XCTAssertNil(noMetadata.byline)
        XCTAssertTrue(noMetadata.bodyPreview.hasPrefix("Hello world"))

        let inbox = try ShareInbox(root: base.appendingPathComponent("Group"))
        let stage = try inbox.stage()
        try ShareReceiver.saveExtractedArticle(article, into: stage)
        let longCJKTitle = String(repeating: "文", count: 66) + "AB"
        let longArticle = WebArticleImporter.ExtractedArticle(
            title: longCJKTitle,
            byline: nil,
            source: url,
            bodyPreview: "Body",
            markdown: "# \(longCJKTitle)\n\nSource: <\(url.absoluteString)>\n\nBody\n",
            characterCount: 4
        )
        try ShareReceiver.saveExtractedArticle(longArticle, into: stage)
        try inbox.commit(stage)
        let receipt = try XCTUnwrap(inbox.pending().first)
        XCTAssertEqual(receipt.names.count, 2)
        XCTAssertTrue(receipt.names.contains("Batched Writes_ A_B *Guide*.md"))
        let longName = try XCTUnwrap(receipt.names.first { $0.hasPrefix("文") })
        XCTAssertTrue(longName.hasSuffix(".md"), "Long UTF-8 title must keep the .md extension: \(longName)")
        XCTAssertLessThanOrEqual(longName.utf8.count, 200)
        let saved = inbox.files.appendingPathComponent(receipt.directory).appendingPathComponent("Batched Writes_ A_B *Guide*.md")
        XCTAssertNil(WebArticleImporter.sharedURL(at: saved), "An extracted article must not be re-queued as an unclipped link.")
        XCTAssertEqual(try String(contentsOf: saved, encoding: .utf8), markdown)
    }

    func testTextWebLinksAndImagesUseTheSameDurableInbox() async throws {
        let inbox = try ShareInbox(root: base.appendingPathComponent("Group"))
        let stage = try inbox.stage()
        let text = NSItemProvider(object: "Shared text from another app" as NSString)
        text.suggestedName = "Text.txt"
        try await ShareReceiver.receive(text, into: stage)
        let link = NSItemProvider(object: try XCTUnwrap(URL(string: "https://example.invalid/article")) as NSURL)
        try await ShareReceiver.receive(link, into: stage)
        let samples = try TestProject.url
        let image = try XCTUnwrap(UIImage(contentsOfFile: samples.appendingPathComponent("Images/folio.png").path))
        let photo = NSItemProvider(object: image)
        photo.suggestedName = "Photo"
        try await ShareReceiver.receive(photo, into: stage)
        try inbox.commit(stage)
        let receipt = try XCTUnwrap(inbox.pending().first)
        let root = inbox.files.appendingPathComponent(receipt.directory)
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("Text.txt"), encoding: .utf8), "Shared text from another app")
        XCTAssertTrue(try String(contentsOf: root.appendingPathComponent("Shared Link.md"), encoding: .utf8).contains("<https://example.invalid/article>"))
        let photoName = try XCTUnwrap(receipt.names.first(where: { $0.hasPrefix("Photo.") }))
        XCTAssertNotNil(UIImage(contentsOfFile: root.appendingPathComponent(photoName).path))
    }

    func testVerificationRequiredShareSkipsRedundantBackgroundFetch() async throws {
        let inbox = try ShareInbox(root: base.appendingPathComponent("Group"))
        let stage = try inbox.stage()
        let url = try XCTUnwrap(URL(string: "https://mp.weixin.qq.com/s/verify-example"))
        try ShareReceiver.saveLink(url, into: stage)
        try inbox.commit(stage, verificationRequired: true)
        let receipt = try XCTUnwrap(inbox.pending().first)
        XCTAssertEqual(receipt.verificationRequired, true)

        let store = LibraryStore(base: base.appendingPathComponent("App"))
        let received = try await store.receiveShares(in: inbox)
        XCTAssertEqual(received?.count, 1)
        let entry = try XCTUnwrap(store.looseFiles.first)
        XCTAssertEqual(entry.webURL, url)
        XCTAssertEqual(entry.clipState, "verification")
        XCTAssertTrue(entry.clipError?.contains("verification") == true)

        var fetchCount = 0
        await store.processWebClips { _ in
            fetchCount += 1
            return "# Unexpected\n"
        }
        XCTAssertEqual(fetchCount, 0, "Verification-required links must not trigger a second background fetch.")
    }

    func testLocalizeImagesDownloadsValidImagesFallsBackOnFailureAndStagesAssets() async throws {
        let source = try XCTUnwrap(URL(string: "https://mp.weixin.qq.com/s/visual"))
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00])
        let svg = Data("<svg xmlns='http://www.w3.org/2000/svg'/>".utf8)
        let markdown = """
        # Visual Guide

        Source: <https://mp.weixin.qq.com/s/visual>

        Lead paragraph with ![Chart](<https://mmbiz.qpic.cn/chart?wx_fmt=png>) and ![Chart Again](<https://mmbiz.qpic.cn/chart?wx_fmt=png>).

        Unsupported ![Vector](<https://example.invalid/icon.svg>) and broken [![Thumb](<https://example.invalid/missing.jpg>)](<https://example.invalid/full>).

        ```md
        ![Literal](<https://example.invalid/fenced.png>)
        ```

        Inline `![Code](<https://example.invalid/inline.png>)`.
        """

        let (localized, images) = await WebArticleImporter.localizeImages(in: markdown, referer: source) { url, referer, _ in
            XCTAssertEqual(referer, source)
            if url.absoluteString == "https://mmbiz.qpic.cn/chart?wx_fmt=png" {
                return (png, "image/png")
            }
            if url.absoluteString == "https://example.invalid/icon.svg" {
                return (svg, "image/svg+xml")
            }
            return nil
        }

        XCTAssertEqual(images.count, 1)
        XCTAssertEqual(images.first?.filename, "image-01.png")
        XCTAssertEqual(images.first?.data, png)
        XCTAssertTrue(localized.contains("![Chart](__FOLIO_ASSETS__/image-01.png)"), localized)
        XCTAssertTrue(localized.contains("![Chart Again](__FOLIO_ASSETS__/image-01.png)"), localized)
        XCTAssertTrue(localized.contains("[Vector](<https://example.invalid/icon.svg>)"), localized)
        XCTAssertTrue(localized.contains("[Thumb](<https://example.invalid/full>)"), localized)
        XCTAssertTrue(localized.contains("![Literal](<https://example.invalid/fenced.png>)"), localized)
        XCTAssertTrue(localized.contains("`![Code](<https://example.invalid/inline.png>)`"), localized)

        let article = WebArticleImporter.parsePreview(markdown: localized, source: source, images: images)
        XCTAssertFalse(article.bodyPreview.contains("__FOLIO_ASSETS__"))
        let inbox = try ShareInbox(root: base.appendingPathComponent("Group"))
        let stage = try inbox.stage()
        try ShareReceiver.saveExtractedArticle(article, into: stage)
        try inbox.commit(stage)
        let receipt = try XCTUnwrap(inbox.pending().first)
        XCTAssertEqual(receipt.names, ["Visual Guide.md"])
        let dir = inbox.files.appendingPathComponent(receipt.directory)
        let savedMarkdown = try String(contentsOf: dir.appendingPathComponent("Visual Guide.md"), encoding: .utf8)
        XCTAssertTrue(savedMarkdown.contains("![Chart](Visual%20Guide.assets/image-01.png)"), savedMarkdown)
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent("Visual Guide.assets/image-01.png")), png)
    }

    func testImageImportSanitizesHiddenTitlesHeadersCookiesAndPreviewBrackets() async throws {
        XCTAssertEqual(WebArticleImporter.articleStem(for: ".NET Guide"), "NET Guide")
        XCTAssertEqual(WebArticleImporter.articleStem(for: "..."), "Saved Article")

        let articleURL = try XCTUnwrap(URL(string: "https://mp.weixin.qq.com/s/secret?token=123#frag"))
        XCTAssertEqual(WebArticleImporter.refererHeader(for: articleURL), "https://mp.weixin.qq.com/")

        let privateCookie = try XCTUnwrap(HTTPCookie(properties: [
            .domain: "example.org", .path: "/private", .name: "sid", .value: "secret", .secure: "TRUE"
        ]))
        let publicCookie = try XCTUnwrap(HTTPCookie(properties: [
            .domain: ".example.org", .path: "/", .name: "pub", .value: "ok"
        ]))
        let expiredCookie = try XCTUnwrap(HTTPCookie(properties: [
            .domain: "example.org", .path: "/", .name: "old", .value: "x", .expires: Date(timeIntervalSinceNow: -60)
        ]))
        let publicHTTPS = try XCTUnwrap(URL(string: "https://example.org/public/img.png"))
        let privateHTTP = try XCTUnwrap(URL(string: "http://example.org/private/img.png"))
        let privateHTTPS = try XCTUnwrap(URL(string: "https://example.org/private/img.png"))
        XCTAssertEqual(WebArticleImporter.matchingCookies([privateCookie, publicCookie, expiredCookie], for: publicHTTPS).map(\.name), ["pub"])
        XCTAssertEqual(WebArticleImporter.matchingCookies([privateCookie, publicCookie, expiredCookie], for: privateHTTP).map(\.name), ["pub"])
        XCTAssertEqual(Set(WebArticleImporter.matchingCookies([privateCookie, publicCookie, expiredCookie], for: privateHTTPS).map(\.name)), ["pub", "sid"])

        XCTAssertNil(WebArticleImporter.imageExtension(for: Data("<html>404</html>".utf8), mimeType: "image/png", url: publicHTTPS))

        let mixedMarkdown = "# Bracket Test\n\nSource: <https://example.org/post>\n\n[Read ![Icon](<https://example.invalid/miss.png>) guide](<https://example.org/doc>)\n"
        let (localized, images) = await WebArticleImporter.localizeImages(in: mixedMarkdown, referer: articleURL) { _, _, _ in nil }
        XCTAssertTrue(images.isEmpty)
        XCTAssertTrue(localized.contains("[Read Icon guide](<https://example.org/doc>)"), localized)

        let previewArticle = WebArticleImporter.parsePreview(
            markdown: "# Title\n\nSource: <https://example.org/p>\n\nSee ![Chart [A]](__FOLIO_ASSETS__/image-01.png) now.\n",
            source: articleURL
        )
        XCTAssertEqual(previewArticle.bodyPreview, "See [Chart [A]] now.")
    }
}
