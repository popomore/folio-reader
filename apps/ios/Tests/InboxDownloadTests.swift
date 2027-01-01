import Foundation
import os
import XCTest
@testable import Folio

// Leave the files in place so each rescan sees the same metadata as an iCloud placeholder.
private struct TestInboxDrive: Sendable {
    private struct Records: Sendable {
        var states: [URL: InboxDownloadProvider.State] = [:]
        var failOnce: Set<URL> = []
        var requests: [URL] = []
        var evictions: [URL] = []
    }

    private let records = OSAllocatedUnfairLock(initialState: Records())
    var requests: [URL] { records.withLock { $0.requests } }
    var evictions: [URL] { records.withLock { $0.evictions } }

    func set(_ url: URL, _ state: InboxDownloadProvider.State) {
        records.withLock { $0.states[url] = state }
    }

    func failNextRequest(_ url: URL) {
        records.withLock { _ = $0.failOnce.insert(url) }
    }

    var provider: InboxDownloadProvider {
        InboxDownloadProvider(state: { url in
            records.withLock { $0.states[url] ?? .remote }
        }, request: { url in
            try records.withLock {
                $0.requests.append(url)
                if $0.failOnce.remove(url) != nil { throw URLError(.notConnectedToInternet) }
            }
        }, evict: { url in
            records.withLock {
                $0.evictions.append(url)
                $0.states[url] = .remote
            }
        })
    }
}

@MainActor
final class InboxDownloadTests: XCTestCase {
    private var base: URL!
    private var connection: CloudConnection!
    private let drive = TestInboxDrive()

    override func setUp() async throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("FolioDownloads-\(UUID())")
        let cloud = try CloudFixture.library(storage: base.appendingPathComponent("Cloud"), device: "Phone")
        await cloud.refresh()
        connection = try XCTUnwrap(cloud.inboxConnection)
        try InboxIO.prepare(connection.inbox, connection: connection)
    }

    override func tearDown() async throws {
        try FileManager.default.removeItem(at: base)
    }

    private func downloads() -> InboxDownloads {
        InboxDownloads(connection: connection, local: base.appendingPathComponent("State"), provider: drive.provider)
    }

    @discardableResult
    private func add(_ path: String, _ state: InboxDownloadProvider.State = .remote, text: String = "ABC") throws -> URL {
        let file = connection.inbox.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file, options: .atomic)
        drive.set(file, state)
        return file
    }

    func testPrefetchSkipsBacklogAndRequestsNewArticleAndLateAssetsOnlyOnce() async throws {
        try add("Old.md")
        try add("Old.assets/photo.png")
        let manager = downloads()
        try await manager.prefetch()
        XCTAssertTrue(drive.requests.isEmpty)

        let article = try add("New.md")
        try add("Local.txt", .current)
        try add("Upload.md", .protected)
        try add("Loading.pdf", .downloading)
        try await manager.prefetch()
        XCTAssertEqual(drive.requests, [article])
        let image = try add("New.assets/figures/chart.png")
        try await manager.prefetch()
        try await manager.prefetch()
        XCTAssertEqual(drive.requests, [article, image])

        drive.set(article, .current)
        drive.set(image, .current)
        try await manager.prefetch()
        drive.set(article, .remote)
        try await downloads().prefetch()
        XCTAssertEqual(drive.requests, [article, image])
    }

    func testOfflineRequestRetriesAndChangedVersionDownloadsAgain() async throws {
        let manager = downloads()
        try await manager.prefetch()
        let article = try add("Retry.md")
        drive.failNextRequest(article)
        try await manager.prefetch()
        XCTAssertEqual(drive.requests, [article])
        try await manager.prefetch()
        XCTAssertEqual(drive.requests, [article, article])
        drive.set(article, .current)
        try await manager.prefetch()
        try add("Retry.md", text: "New version")
        try await manager.prefetch()
        XCTAssertEqual(drive.requests, [article, article, article])
    }

    func testSymlinksHiddenFilesAndOrphanAssetsAreExcludedFromBothOperations() async throws {
        let manager = downloads()
        try await manager.prefetch()
        let article = try add("Guide.md")
        let second = try add("Second.md")
        let orphan = try add("NoOwner.assets/photo.png")
        try add(".private.md")
        try add("Guide.assets/.hidden.png")
        for (path, target) in [("Alias.md", orphan), ("Guide.assets/link.png", orphan),
                               ("Second.assets", orphan.deletingLastPathComponent())] {
            try FileManager.default.createSymbolicLink(at: connection.inbox.appendingPathComponent(path),
                                                       withDestinationURL: target)
        }
        try await manager.prefetch()
        XCTAssertEqual(Set(drive.requests), [article, second])
        drive.set(orphan, .current)
        let removed = try await manager.cache(removing: true) { _ in false }
        XCTAssertEqual(removed.count, 0)
        XCTAssertTrue(drive.evictions.isEmpty)
    }

    func testClearSkipsUnsafeFilesAndStaysClearedAcrossRefreshAndRestart() async throws {
        let manager = downloads()
        try await manager.prefetch()
        let article = try add("New.md", .current)
        let image = try add("New.assets/plot.png", .current, text: "plot")
        try add("Uploading.md", .protected)
        try add("Uploading.assets/unsaved.png", .current)
        try add("StillLoading.pdf", .downloading)
        let active = try add("Editing.txt", .current)
        let expected = InboxCacheSummary(count: 2, bytes: 7, skipped: 4)
        let summary = try await manager.cache(removing: false) { $0 == active }
        XCTAssertEqual(summary, expected)
        XCTAssertTrue(drive.evictions.isEmpty)
        let removed = try await manager.cache(removing: true) { $0 == active }
        XCTAssertEqual(removed, expected)
        XCTAssertEqual(Set(drive.evictions), [article, image])
        XCTAssertEqual(try Data(contentsOf: article), Data("ABC".utf8))
        try await manager.prefetch()
        let restarted = downloads()
        try await restarted.prefetch()
        XCTAssertTrue(drive.requests.isEmpty)
        let next = try add("Next.txt")
        try await restarted.prefetch()
        XCTAssertEqual(drive.requests, [next])
    }

    func testPersistedDraftProtectsArticleAndAssetsSharedWithAnotherMarkdownFile() async throws {
        let article = try add("Shared.md", .current)
        try add("Shared.markdown", .remote)
        try add("Shared.assets/plot.png", .current)
        let app = base.appendingPathComponent("App")
        let library = LibraryStore(base: app)
        let folder = try await library.add(connection.inbox, listed: false)
        let drafts = DraftStore.shared(directory: library.storage.appendingPathComponent("Drafts"))
        let key = "\(folder.id)/\(article.lastPathComponent)"
        try await drafts.write(DraftRecord(source: "Unsaved", revision: "old"), key: key)
        let restored = LibraryStore(base: app)
        let removed = try await downloads().cache(removing: true) { try await restored.protectsInboxDownload($0) }
        XCTAssertEqual(removed, InboxCacheSummary(count: 0, bytes: 0, skipped: 2))
        XCTAssertTrue(drive.evictions.isEmpty)
        let saved = try await drafts.read(key)
        XCTAssertEqual(saved?.source, "Unsaved")
    }

    func testReplacementDuringProtectionCheckIsSkippedAndRescanned() async throws {
        let file = try add("Changing.md", .current)
        let manager = downloads()
        let removed = try await manager.cache(removing: true) { _ in
            try Data("Replacement".utf8).write(to: file, options: .atomic)
            return false
        }
        XCTAssertEqual(removed, InboxCacheSummary(count: 0, bytes: 0, skipped: 1))
        XCTAssertTrue(drive.evictions.isEmpty)
        drive.set(file, .remote)
        try await manager.prefetch()
        XCTAssertEqual(drive.requests, [file])
    }

    func testAccountChangeDuringClearInvalidatesBothOperations() async throws {
        let current = OSAllocatedUnfairLock(initialState: true)
        connection = CloudConnection(account: connection.account, root: connection.root, metadata: connection.metadata,
                                     isCurrent: { current.withLock { $0 } }, testOnly: true)
        let manager = downloads()
        try await manager.prefetch()
        try add("Ready.txt", .current)
        do {
            _ = try await manager.cache(removing: true) { _ in
                current.withLock { $0 = false }
                return false
            }
            XCTFail("Cache removal continued after switching accounts.")
        } catch CloudFailure.accountChanged {}
        do {
            try await manager.prefetch()
            XCTFail("Prefetch continued after switching accounts.")
        } catch CloudFailure.accountChanged {}
        XCTAssertTrue(drive.evictions.isEmpty)
        XCTAssertTrue(drive.requests.isEmpty)
    }
}
