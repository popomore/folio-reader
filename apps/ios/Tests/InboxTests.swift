import Foundation
import XCTest
@testable import Folio

@MainActor
final class InboxTests: XCTestCase {
    func testNewFileNamesAreVisibleEditableAndStayInInbox() throws {
        XCTAssertEqual(try InboxIO.newFileName("  "), "Untitled.md")
        XCTAssertEqual(try InboxIO.newFileName("  笔记  "), "笔记.md")
        XCTAssertEqual(try InboxIO.newFileName("Notes.TXT"), "Notes.TXT")
        for name in ["../escape", "sub/file", "a\\b", "a:b", ".git", ".hidden.md", "a\0b", "a\nb",
                     "file.", "photo.png", String(repeating: "字", count: 67)] {
            XCTAssertThrowsError(try InboxIO.newFileName(name), name)
        }
    }

    func testNewFileOpensInEditorAfterRetryingAFailedRead() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let folder = try await WorkspaceIO.remember(base)
        let session = DocumentSession(folder: folder, path: "Note.md", storage: base)
        session.editOnOpen = true
        await session.loadIfNeeded()
        XCTAssertNotNil(session.error)
        XCTAssertTrue(session.editOnOpen)
        XCTAssertFalse(session.editing)

        try Data().write(to: base.appendingPathComponent("Note.md"))
        await session.load()
        XCTAssertNil(session.error)
        XCTAssertTrue(session.editing)
        XCTAssertFalse(session.editOnOpen)
        session.editing = false
        await session.load()
        XCTAssertFalse(session.editing)
    }

    func testCreateEditReopenAndDeleteInboxFileWithoutLosingOtherShares() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let inbox = try ShareInbox(root: base.appendingPathComponent("Group"))
        let shared = try inbox.stage()
        try shared.text("Shared", name: "Note.md")
        try inbox.commit(shared)
        let store = LibraryStore(base: base)
        let created = try await store.createInboxFile(named: "Note", in: inbox, account: "Account")
        XCTAssertEqual(try inbox.pending().map(\.id), [shared.id])
        let session = created.session(storage: store.storage)
        await session.loadIfNeeded()
        XCTAssertTrue(session.editing)
        XCTAssertEqual(session.draft, "")
        session.draft = "# First note"
        let saved = await session.save()
        XCTAssertTrue(saved, session.error ?? "")
        session.editing = false
        await session.loadIfNeeded()
        XCTAssertFalse(session.editing)
        let other = try await store.createInboxFile(named: "Note.md", in: inbox, account: nil)
        XCTAssertNotEqual(created.path, other.path)
        let received = try await store.receiveShares(in: inbox)
        XCTAssertEqual(received?.count, 1)
        let restored = LibraryStore(base: base)
        XCTAssertEqual(restored.inboxFiles.count, 3)
        let file = try XCTUnwrap(restored.inboxFiles.first { $0.path == created.path })
        XCTAssertEqual(file.destination, "Account")
        let entry = try restored.entry(file)
        XCTAssertEqual(try String(contentsOf: entry.url, encoding: .utf8), "# First note")
        _ = try await restored.relocate(entry, file: file, to: nil, connection: nil) { false }
        XCTAssertFalse(FileManager.default.fileExists(atPath: entry.url.path))
        XCTAssertEqual(LibraryStore(base: base).inboxFiles.count, 2)
    }

    func testSharedFoldersAndInboxUseOriginalFilesAndIsolateAccounts() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let first = try CloudFixture.library(storage: base, device: "Phone")
        let second = try CloudFixture.library(storage: base, device: "Mac")
        await first.refresh()
        let connection = try XCTUnwrap(first.inboxConnection)
        try await first.refreshFolders(creating: "Notes")
        await second.refresh()
        XCTAssertEqual(second.sharedFolders.map(\.lastPathComponent), ["Notes"])
        do {
            try await first.refreshFolders(creating: "../escape")
            XCTFail("Invalid folder created")
        } catch {}
        let folder = try XCTUnwrap(second.sharedFolders.first)
        let source = base.appendingPathComponent("note.md")
        try Data("First".utf8).write(to: source)
        try InboxIO.prepare(connection.inbox, connection: connection)
        try await InboxIO.transfer(InboxEntry(source), to: connection.inbox, copy: true, connection: connection)
        let entries = try await InboxIO.list(connection.inbox, connection: connection)
        let entry = try XCTUnwrap(entries.first)
        XCTAssertEqual(try String(contentsOf: source, encoding: .utf8), "First")
        let wrong = CloudConnection(account: "Other", root: connection.root, metadata: connection.metadata, isCurrent: { true })
        do {
            try await InboxIO.transfer(entry, to: nil, connection: wrong)
            XCTFail("Deleted across accounts")
        } catch CloudFailure.accountChanged {}
        try Data("Other".utf8).write(to: folder.appendingPathComponent("note.md"))
        try await InboxIO.transfer(entry, to: folder, connection: connection)
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("note (2).md"), encoding: .utf8), "First")
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("note.md"), encoding: .utf8), "Other")
        let remaining = try await InboxIO.list(connection.inbox, connection: connection)
        XCTAssertTrue(remaining.isEmpty)
    }

    func testOnlyQueuedSharesMoveAfterRelaunchWithTheMatchingAccountAndClosedReader() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let cloud = try CloudFixture.library(storage: base.appendingPathComponent("Cloud"), device: "Phone")
        await cloud.refresh()
        let connection = try XCTUnwrap(cloud.inboxConnection)
        let inbox = try ShareInbox(root: base.appendingPathComponent("Group"))
        for (name, account) in [("Private", nil), ("Queued", connection.account), ("Other", "OtherAccount")] {
            let stage = try inbox.stage()
            try stage.text(name, name: name + ".md")
            try inbox.commit(stage, account: account)
        }
        _ = try await LibraryStore(base: base).receiveShares(in: inbox)
        let store = LibraryStore(base: base)
        _ = try await store.syncInbox(connection) { _ in true }
        XCTAssertEqual(store.inboxFiles.count, 3)
        let failure = try await store.syncInbox(connection) { _ in false }
        XCTAssertNil(failure)
        let files = try await InboxIO.list(connection.inbox, connection: connection)
        XCTAssertEqual(files.map(\.name), ["Queued.md"])
        XCTAssertEqual(try String(contentsOf: files[0].url, encoding: .utf8), "Queued")
        XCTAssertEqual(LibraryStore(base: base).inboxFiles.map(\.name).sorted(), ["Other.md", "Private.md"])
    }

    func testSharesRetainDestinationAndProtectDraftsAndChangedFiles() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let inbox = try ShareInbox(root: base.appendingPathComponent("Group"))
        let stage = try inbox.stage()
        try stage.text("Original", name: "Test.md")
        try inbox.commit(stage, account: "DeviceAccount")
        let store = LibraryStore(base: base)
        _ = try await store.receiveShares(in: inbox)
        let file = try XCTUnwrap(LibraryStore(base: base).inboxFiles.first)
        XCTAssertEqual(file.destination, "DeviceAccount")
        let entry = try store.entry(file)
        do {
            _ = try await store.relocate(entry, file: file, to: nil, connection: nil) { true }
            XCTFail("Deleted protected draft")
        } catch CloudFailure.protectedDraft {}
        try Data("Edited after confirmation".utf8).write(to: entry.url)
        do {
            try await InboxIO.transfer(entry, to: nil)
            XCTFail("Deleted changed file")
        } catch {}
        _ = try await store.relocate(store.entry(file), file: file, to: nil, connection: nil) { false }
        XCTAssertFalse(FileManager.default.fileExists(atPath: entry.url.path))
        XCTAssertTrue(LibraryStore(base: base).inboxFiles.isEmpty)
    }

    func testInboxTransferMovesRenamesAndDeletesCompanionAssetsDirectory() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let cloud = try CloudFixture.library(storage: base.appendingPathComponent("Cloud"), device: "Phone")
        await cloud.refresh()
        let connection = try XCTUnwrap(cloud.inboxConnection)
        try await cloud.refreshFolders(creating: "Articles")
        let folder = try XCTUnwrap(cloud.sharedFolders.first)

        let staging = base.appendingPathComponent("Stage")
        try FileManager.default.createDirectory(at: staging.appendingPathComponent("Guide.assets"), withIntermediateDirectories: true)
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        try png.write(to: staging.appendingPathComponent("Guide.assets/image-01.png"))
        let source = staging.appendingPathComponent("Guide.md")
        try Data("# Guide\n\n![Pic](Guide.assets/image-01.png)\n![Angle](<Guide.assets/image-01.png>)\n".utf8).write(to: source)

        try InboxIO.prepare(connection.inbox, connection: connection)
        _ = try await InboxIO.transfer(InboxEntry(source), to: connection.inbox, connection: connection)
        let listed = try await InboxIO.list(connection.inbox, connection: connection)
        XCTAssertEqual(listed.map(\.name), ["Guide.md"])
        XCTAssertEqual(try Data(contentsOf: connection.inbox.appendingPathComponent("Guide.assets/image-01.png")), png)

        try Data("# Existing\n".utf8).write(to: folder.appendingPathComponent("Guide.md"))
        let movedURL = try await InboxIO.transfer(listed[0], to: folder, connection: connection)
        let moved = try XCTUnwrap(movedURL)
        XCTAssertEqual(moved.lastPathComponent, "Guide (2).md")
        let movedText = try String(contentsOf: moved, encoding: .utf8)
        XCTAssertTrue(movedText.contains("![Pic](Guide%20%282%29.assets/image-01.png)"), movedText)
        XCTAssertTrue(movedText.contains("![Angle](<Guide (2).assets/image-01.png>)"), movedText)
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("Guide (2).assets/image-01.png")), png)
        XCTAssertFalse(FileManager.default.fileExists(atPath: connection.inbox.appendingPathComponent("Guide.assets").path))

        _ = try await InboxIO.transfer(InboxEntry(moved), to: nil, connection: nil)
        XCTAssertFalse(FileManager.default.fileExists(atPath: moved.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("Guide (2).assets").path))
    }

    func testSendToCloudInboxCopiesFileAndCompanionAssetsWhileKeepingOriginal() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let cloud = try CloudFixture.library(storage: base.appendingPathComponent("Cloud"), device: "Mac")
        await cloud.refresh()
        let connection = try XCTUnwrap(cloud.inboxConnection)

        let project = base.appendingPathComponent("Project")
        try FileManager.default.createDirectory(at: project.appendingPathComponent("Spec.assets"), withIntermediateDirectories: true)
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        try png.write(to: project.appendingPathComponent("Spec.assets/diagram.png"))
        let source = project.appendingPathComponent("Spec.md")
        try Data("# Spec\n\n![Diagram](Spec.assets/diagram.png)\n".utf8).write(to: source)

        let saved = try await InboxIO.sendToCloudInbox(source, connection: connection)
        XCTAssertEqual(saved.lastPathComponent, "Spec.md")
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        XCTAssertEqual(try String(contentsOf: saved, encoding: .utf8), "# Spec\n\n![Diagram](Spec.assets/diagram.png)\n")
        XCTAssertEqual(try Data(contentsOf: connection.inbox.appendingPathComponent("Spec.assets/diagram.png")), png)

        let entries = try await InboxIO.list(connection.inbox, connection: connection)
        XCTAssertEqual(entries.map(\.name), ["Spec.md"])

        // Sending a colliding copy with inline ./ and reference-style links rewrites all forms.
        try Data("# Spec\n\n![Rel](./Spec.assets/diagram.png)\n![AngleRel](<./Spec.assets/diagram.png>)\n![Diagram][diagram]\n\n[diagram]: Spec.assets/diagram.png\n[relref]: ./Spec.assets/diagram.png\n[angle]: <Spec.assets/diagram.png>\n[anglerel]: <./Spec.assets/diagram.png>\n".utf8).write(to: source)
        let second = try await InboxIO.sendToCloudInbox(source, connection: connection)
        XCTAssertEqual(second.lastPathComponent, "Spec (2).md")
        let secondText = try String(contentsOf: second, encoding: .utf8)
        XCTAssertTrue(secondText.contains("![Rel](./Spec%20%282%29.assets/diagram.png)"), secondText)
        XCTAssertTrue(secondText.contains("![AngleRel](<./Spec (2).assets/diagram.png>)"), secondText)
        XCTAssertTrue(secondText.contains("[diagram]: Spec%20%282%29.assets/diagram.png"), secondText)
        XCTAssertTrue(secondText.contains("[relref]: ./Spec%20%282%29.assets/diagram.png"), secondText)
        XCTAssertTrue(secondText.contains("[angle]: <Spec (2).assets/diagram.png>"), secondText)
        XCTAssertTrue(secondText.contains("[anglerel]: <./Spec (2).assets/diagram.png>"), secondText)
        XCTAssertEqual(try Data(contentsOf: connection.inbox.appendingPathComponent("Spec (2).assets/diagram.png")), png)

        // Alternate Markdown extensions include companion assets on copy and subsequent Move to Folder when sole owner.
        let markdownSource = project.appendingPathComponent("Guide.markdown")
        try FileManager.default.createDirectory(at: project.appendingPathComponent("Guide.assets"), withIntermediateDirectories: true)
        try png.write(to: project.appendingPathComponent("Guide.assets/photo.png"))
        try Data("# Guide\n\n![Photo](Guide.assets/photo.png)\n".utf8).write(to: markdownSource)
        let copiedMarkdown = try await InboxIO.sendToCloudInbox(markdownSource, connection: connection)
        XCTAssertEqual(copiedMarkdown.lastPathComponent, "Guide.markdown")
        XCTAssertEqual(try Data(contentsOf: connection.inbox.appendingPathComponent("Guide.assets/photo.png")), png)

        try await cloud.refreshFolders(creating: "Guides")
        let guidesFolder = try XCTUnwrap(cloud.sharedFolders.first(where: { $0.lastPathComponent == "Guides" }))
        let movedMarkdownURL = try await InboxIO.transfer(InboxEntry(copiedMarkdown, account: connection.account), to: guidesFolder, connection: connection)
        let movedMarkdown = try XCTUnwrap(movedMarkdownURL)
        XCTAssertEqual(movedMarkdown.lastPathComponent, "Guide.markdown")
        XCTAssertEqual(try Data(contentsOf: guidesFolder.appendingPathComponent("Guide.assets/photo.png")), png)
        XCTAssertFalse(FileManager.default.fileExists(atPath: connection.inbox.appendingPathComponent("Guide.assets").path))

        // Deleting Guide.markdown from Inbox must not delete Guide.assets if a same-stem .md sibling shares it.
        let secondCopy = try await InboxIO.sendToCloudInbox(markdownSource, connection: connection)
        try Data("# Sibling\n".utf8).write(to: connection.inbox.appendingPathComponent("Guide.md"))
        _ = try await InboxIO.transfer(InboxEntry(secondCopy, account: connection.account), to: nil, connection: connection)
        XCTAssertTrue(FileManager.default.fileExists(atPath: connection.inbox.appendingPathComponent("Guide.assets/photo.png").path))
    }
}
