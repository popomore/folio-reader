import Foundation
import XCTest
@testable import Folio

private actor ControlledRead<Value: Sendable> {
    private var requests: [CheckedContinuation<Value, Error>?] = []

    func read() async throws -> Value {
        try await withCheckedThrowingContinuation { requests.append($0) }
    }

    func waitForRequests(_ count: Int) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while requests.count < count {
            guard ContinuousClock.now < deadline else { throw CoreError(message: "The expected read did not start.") }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    func finish(_ index: Int, with result: Result<Value, Error>) {
        requests[index]?.resume(with: result)
        requests[index] = nil
    }
}

@MainActor
final class AsyncStateTests: XCTestCase {
    private var base: URL!

    override func setUp() async throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("FolioAsync-\(UUID())")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try FileManager.default.removeItem(at: base) }

    func testFailedObservedInitializationRetriesAndRecoversTheDraft() async throws {
        let file = base.appendingPathComponent("note.md")
        try Data("# Original".utf8).write(to: file)
        let folder = try await WorkspaceIO.remember(base)
        let opened = try await WorkspaceIO.open(folder, path: "note.md")
        let revision = try XCTUnwrap(opened.document.revision)
        let storage = base.appendingPathComponent("State")
        let drafts = DraftStore.shared(directory: storage.appendingPathComponent("Drafts"))
        try await drafts.write(DraftRecord(source: "# Recovered draft", revision: revision), key: "\(folder.id)/note.md")
        let reads = ControlledRead<OpenedFile>()
        let session = DocumentSession(folder: folder, path: "note.md", storage: storage,
                                      readFile: { _, _ in try await reads.read() }, shouldObserveFile: { _ in true })
        await session.resumeObservation()
        let initial = Task { await session.loadIfNeeded() }
        try await reads.waitForRequests(1)
        await reads.finish(0, with: .success(opened))
        try await reads.waitForRequests(2)
        await reads.finish(1, with: .failure(CoreError(message: "The observed read failed.")))
        await initial.value
        XCTAssertNil(session.opened, "A failed initialization must not publish a completed document.")
        XCTAssertFalse(session.canEdit)
        XCTAssertEqual(session.error, "The observed read failed.")
        let retry = Task { await session.loadIfNeeded() }
        do {
            try await reads.waitForRequests(3)
        } catch {
            await retry.value
            return XCTFail("A failed observed initialization must retry through loadIfNeeded().")
        }
        await reads.finish(2, with: .success(opened))
        try await reads.waitForRequests(4)
        await reads.finish(3, with: .success(opened))
        await retry.value
        XCTAssertTrue(session.canEdit)
        XCTAssertTrue(session.recovered)
        XCTAssertEqual(session.draft, "# Recovered draft")
        XCTAssertEqual(session.revision, revision)
        XCTAssertNil(session.error)
        session.stopObservation()
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "# Original")
    }

    func testReloadBlocksEditorEntryAndStillAppliesAnUneditedResult() async throws {
        let file = base.appendingPathComponent("note.md")
        try Data("# Original".utf8).write(to: file)
        let folder = try await WorkspaceIO.remember(base)
        let first = try await WorkspaceIO.open(folder, path: "note.md")
        let reads = ControlledRead<OpenedFile>()
        let session = DocumentSession(folder: folder, path: "note.md", storage: base.appendingPathComponent("State"),
                                      readFile: { _, _ in try await reads.read() })
        let initial = Task { await session.load() }
        try await reads.waitForRequests(1)
        await reads.finish(0, with: .success(first))
        await initial.value
        XCTAssertTrue(session.canEdit)
        try Data("# Reloaded".utf8).write(to: file)
        let next = try await WorkspaceIO.open(folder, path: "note.md")
        let reload = Task { await session.load() }
        try await reads.waitForRequests(2)
        XCTAssertFalse(session.canEdit)
        session.beginEditing()
        XCTAssertFalse(session.editing)
        await reads.finish(1, with: .success(next))
        await reload.value
        XCTAssertEqual(session.draft, "# Reloaded")
        XCTAssertTrue(session.canEdit)
    }

    func testLayoutReplacementKeepsTheUnpersistedEditorSession() async throws {
        try Data("# Original".utf8).write(to: base.appendingPathComponent("note.md"))
        let folder = try await WorkspaceIO.remember(base)
        let selection = FileSelection(folder: folder, path: "note.md")
        var navigation = LibraryNavigation()
        navigation.open(selection, compact: true)
        let storage = base.appendingPathComponent("State")
        let original = selection.session(storage: storage)
        await original.loadIfNeeded()
        original.beginEditing()
        original.draft = "# Latest unsaved keystroke"
        navigation.adapt(toCompact: false)
        let replacement = try XCTUnwrap(navigation.selected).session(storage: storage)
        XCTAssertTrue(original === replacement)
        await replacement.loadIfNeeded()
        XCTAssertEqual(replacement.draft, "# Latest unsaved keystroke")
        XCTAssertTrue(replacement.editing)
        navigation.adapt(toCompact: true)
        guard case .file(let compact)? = navigation.routes.last else { return XCTFail("The reader route must survive.") }
        XCTAssertTrue(compact.session(storage: storage) === original)
    }

    func testUnchangedVideoKeepsItsPlaybackFileUntilReplaced() async throws {
        let source = try TestProject.url.appendingPathComponent("Media/Sample.mp4")
        let file = base.appendingPathComponent("Video.mp4")
        try FileManager.default.copyItem(at: source, to: file)
        let folder = try await WorkspaceIO.remember(base)
        let session = DocumentSession(folder: folder, path: file.lastPathComponent, storage: base)
        await session.resumeObservation()
        await session.loadIfNeeded()
        let original = try XCTUnwrap(session.opened?.preview)
        await session.revalidateObservedFile()
        XCTAssertTrue(session.opened?.preview === original)

        try Data(contentsOf: source).write(to: file, options: .atomic)
        await session.revalidateObservedFile()
        let replacement = try XCTUnwrap(session.opened?.preview)
        XCTAssertFalse(replacement === original)
    }

    func testObservationResumeReloadsCleanContentAndPreservesAnUnsavedDraft() async throws {
        let file = base.appendingPathComponent("note.md")
        try Data("# First".utf8).write(to: file)
        let folder = try await WorkspaceIO.remember(base)
        let session = DocumentSession(folder: folder, path: "note.md", storage: base.appendingPathComponent("State"))
        await session.resumeObservation()
        await session.loadIfNeeded()
        session.stopObservation()
        try Data("# Changed while away".utf8).write(to: file)
        await session.resumeObservation()
        XCTAssertEqual(session.draft, "# Changed while away")
        session.beginEditing()
        session.draft = "# Keep my draft"
        session.stopObservation()
        try Data("# Another external change".utf8).write(to: file)
        await session.resumeObservation()
        XCTAssertEqual(session.draft, "# Keep my draft")
        XCTAssertNotNil(session.error)
    }

    func testCleanEditorDismissalAppliesTheObservedRevision() async throws {
        let file = base.appendingPathComponent("note.md")
        try Data("# Original".utf8).write(to: file)
        let folder = try await WorkspaceIO.remember(base)
        let session = DocumentSession(folder: folder, path: "note.md", storage: base.appendingPathComponent("State"),
                                      shouldObserveFile: { _ in true })
        defer { session.stopObservation() }
        await session.resumeObservation()
        await session.loadIfNeeded()
        session.beginEditing()
        try Data("# Changed elsewhere".utf8).write(to: file)
        let latest = try await WorkspaceIO.open(folder, path: "note.md")
        await session.revalidateObservedFile()
        XCTAssertTrue(session.editing)
        XCTAssertFalse(session.hasChanges)
        XCTAssertEqual(session.draft, "# Original")
        session.editing = false
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while session.opened?.document.revision != latest.document.revision, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(session.opened?.document.source, "# Changed elsewhere",
                       "Closing an unchanged editor must display the deferred external change.")
        XCTAssertEqual(session.revision, latest.document.revision)
        session.beginEditing()
        session.draft = "# A new local edit"
        let saved = await session.save()
        XCTAssertTrue(saved, "The next edit must use the refreshed revision rather than fail with an obsolete conflict.")
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "# A new local edit")
    }

    func testClosingAnObservedDirtyEditorKeepsItsDraftUntilDiscard() async throws {
        let file = base.appendingPathComponent("note.md")
        try Data("# Original".utf8).write(to: file)
        let folder = try await WorkspaceIO.remember(base)
        let session = DocumentSession(folder: folder, path: "note.md", storage: base.appendingPathComponent("State"),
                                      shouldObserveFile: { _ in true })
        defer { session.stopObservation() }
        await session.resumeObservation()
        await session.loadIfNeeded()
        session.beginEditing()
        session.draft = "# Keep my unsaved draft"
        try Data("# External content".utf8).write(to: file)
        await session.revalidateObservedFile()
        session.editing = false
        await session.persistDraft()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(session.hasChanges)
        XCTAssertEqual(session.draft, "# Keep my unsaved draft")
        XCTAssertEqual(session.opened?.document.source, "# Original")
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "# External content")
        await session.discard()
        XCTAssertFalse(session.hasChanges)
        XCTAssertEqual(session.opened?.document.source, "# External content")
    }

    func testUndoingARecoveredDraftAllowsDeferredRevalidationAfterDismissal() async throws {
        let file = base.appendingPathComponent("note.md")
        try Data("# Original".utf8).write(to: file)
        let folder = try await WorkspaceIO.remember(base)
        let opened = try await WorkspaceIO.open(folder, path: "note.md")
        let revision = try XCTUnwrap(opened.document.revision)
        let storage = base.appendingPathComponent("State")
        let drafts = DraftStore.shared(directory: storage.appendingPathComponent("Drafts"))
        let key = "\(folder.id)/note.md"
        try await drafts.write(DraftRecord(source: "# Recovered draft", revision: revision), key: key)
        let session = DocumentSession(folder: folder, path: "note.md", storage: storage,
                                      shouldObserveFile: { _ in true })
        defer { session.stopObservation() }
        await session.resumeObservation()
        await session.loadIfNeeded()
        XCTAssertTrue(session.recovered)
        session.beginEditing()
        try Data("# External content".utf8).write(to: file)
        await session.revalidateObservedFile()
        XCTAssertEqual(session.draft, "# Recovered draft")
        session.draft = "# Original"
        session.editing = false
        await session.persistDraft()
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while session.opened?.document.source != "# External content", ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(session.opened?.document.source, "# External content")
        XCTAssertEqual(session.draft, "# External content")
        XCTAssertFalse(session.recovered)
        let recovery = try await drafts.read(key)
        XCTAssertNil(recovery, "Undoing a recovery draft must not resurrect its old contents during reload.")
    }

    func testEditorDismissalBeforeTheObservationReadFinishesStillReloads() async throws {
        let file = base.appendingPathComponent("note.md")
        try Data("# Original".utf8).write(to: file)
        let folder = try await WorkspaceIO.remember(base)
        let first = try await WorkspaceIO.open(folder, path: "note.md")
        try Data("# Latest content".utf8).write(to: file)
        let latest = try await WorkspaceIO.open(folder, path: "note.md")
        let reads = ControlledRead<OpenedFile>()
        let session = DocumentSession(folder: folder, path: "note.md", storage: base.appendingPathComponent("State"),
                                      readFile: { _, _ in try await reads.read() })
        defer { session.stopObservation() }
        await session.resumeObservation()
        let initial = Task { await session.loadIfNeeded() }
        try await reads.waitForRequests(1)
        await reads.finish(0, with: .success(first))
        await initial.value
        session.beginEditing()
        let probe = Task { await session.revalidateObservedFile() }
        try await reads.waitForRequests(2)
        session.editing = false
        await reads.finish(1, with: .success(latest))
        await probe.value
        do {
            try await reads.waitForRequests(3)
        } catch {
            return XCTFail("A probe that finishes after editor dismissal must still schedule revalidation.")
        }
        await reads.finish(2, with: .success(latest))
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while session.opened?.document.revision != latest.document.revision, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(session.opened?.document.source, "# Latest content")
        XCTAssertEqual(session.revision, latest.document.revision)
        XCTAssertNil(session.error)
    }

    func testObservationNotificationDuringLoadTriggersADeferredRecheck() async throws {
        let file = base.appendingPathComponent("note.md")
        try Data("# First".utf8).write(to: file)
        let folder = try await WorkspaceIO.remember(base)
        let first = try await WorkspaceIO.open(folder, path: "note.md")
        try Data("# Latest".utf8).write(to: file)
        let latest = try await WorkspaceIO.open(folder, path: "note.md")
        let reads = ControlledRead<OpenedFile>()
        let session = DocumentSession(folder: folder, path: "note.md", storage: base.appendingPathComponent("State"),
            readFile: { _, _ in try await reads.read() })
        await session.resumeObservation()
        let initial = Task { await session.load() }
        try await reads.waitForRequests(1)
        await reads.finish(0, with: .success(first))
        await initial.value
        let reload = Task { await session.load() }
        try await reads.waitForRequests(2)
        await session.revalidateObservedFile()
        await reads.finish(1, with: .success(first))
        await reload.value
        try await reads.waitForRequests(3)
        await reads.finish(2, with: .success(latest))
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while session.draft != "# Latest", ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(session.draft, "# Latest")
        XCTAssertFalse(session.loading)
    }

    func testOlderRefreshCannotHideNewFilesOrPublishAnOldError() async throws {
        let reads = ControlledRead<[Entry]>()
        let listing = FolderListing(read: { _, _ in try await reads.read() })
        let folder = SavedFolder(id: UUID(), name: "Project", bookmark: Data())
        let old = Entry(name: "old.md", path: "old.md", directory: false, kind: .other)
        let added = Entry(name: "added.md", path: "added.md", directory: false, kind: .other)
        let initial = Task { await listing.reload(folder, path: "") }
        try await reads.waitForRequests(1)
        await reads.finish(0, with: .success([old]))
        await initial.value
        let older = Task { await listing.reload(folder, path: "") }
        try await reads.waitForRequests(2)
        let newer = Task { await listing.reload(folder, path: "") }
        try await reads.waitForRequests(3)
        await reads.finish(2, with: .success([old, added]))
        await newer.value
        await reads.finish(1, with: .success([old]))
        await older.value
        XCTAssertEqual(listing.entries.map(\.path), ["old.md", "added.md"])
        let failing = Task { await listing.reload(folder, path: "") }
        try await reads.waitForRequests(4)
        let latest = Task { await listing.reload(folder, path: "") }
        try await reads.waitForRequests(5)
        await reads.finish(4, with: .success([added]))
        await latest.value
        await reads.finish(3, with: .failure(CoreError(message: "An obsolete error")))
        await failing.value
        XCTAssertNil(listing.failure)
        XCTAssertEqual(listing.entries.map(\.path), ["added.md"])
        XCTAssertFalse(listing.loading)
    }
}
