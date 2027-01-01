import Foundation
import XCTest
@testable import Folio

@MainActor
final class FolderOperationsTests: XCTestCase {
    private var base: URL!
    private var library: LibraryStore!
    private var project: SavedFolder!
    private var root: URL!
    private let manager = FileManager.default

    override func setUp() async throws {
        base = manager.temporaryDirectory.appendingPathComponent("FolioFolders-\(UUID())").resolvingSymlinksInPath()
        library = LibraryStore(base: base)
        root = base.appendingPathComponent("Project", isDirectory: true)
        try manager.createDirectory(at: root.appendingPathComponent("Archive"), withIntermediateDirectories: true)
        project = try await library.add(root)
    }

    override func tearDown() async throws { try manager.removeItem(at: base) }

    private func entry(_ path: String, directory: Bool = false) -> Entry {
        Entry(name: URL(fileURLWithPath: path).lastPathComponent, path: path, directory: directory, kind: nil)
    }

    private func reject(_ operation: () async throws -> Void, file: StaticString = #filePath, line: UInt = #line) async {
        do {
            try await operation()
            XCTFail("Unexpectedly accepted an unsafe operation.", file: file, line: line)
        } catch {}
    }

    func testCreateNestedFolderRejectsInvalidNamesAndDuplicates() async throws {
        try await library.createFolder(named: "  笔记  ", in: project, path: "Archive", connection: nil)
        let entries = try await WorkspaceIO.list(project, path: "Archive")
        XCTAssertEqual(entries.filter(\.directory).map(\.name), ["笔记"])
        for name in ["", "  ", "../Escape", "A/B", "A\\B", ".hidden", "笔记"] {
            await reject { try await library.createFolder(named: name, in: project, path: "Archive", connection: nil) }
        }
        await reject { try await library.createFolder(named: "Escape", in: project, path: "..", connection: nil) }
        XCTAssertFalse(manager.fileExists(atPath: base.appendingPathComponent("Escape").path))
    }

    func testMoveMarkdownPreservesAssetsAndRecentAcrossLibraries() async throws {
        let destination = base.appendingPathComponent("Other")
        try manager.createDirectory(at: destination, withIntermediateDirectories: false)
        let other = try await library.add(destination)
        let article = Data("![Photo](Story.assets/image.png)".utf8)
        let photo = Data([1, 2, 3])
        try article.write(to: root.appendingPathComponent("Story.md"))
        try manager.createDirectory(at: root.appendingPathComponent("Story.assets"), withIntermediateDirectories: false)
        try photo.write(to: root.appendingPathComponent("Story.assets/image.png"))
        library.record(project, path: "Story.md")
        let opened = library.recent.first?.opened
        try await library.move(entry("Story.md"), from: project, to: other, path: "", connection: nil) { _ in false }
        XCTAssertEqual(try Data(contentsOf: destination.appendingPathComponent("Story.md")), article)
        XCTAssertEqual(try Data(contentsOf: destination.appendingPathComponent("Story.assets/image.png")), photo)
        XCTAssertFalse(manager.fileExists(atPath: root.appendingPathComponent("Story.assets").path))
        let recent = try XCTUnwrap(LibraryStore(base: base).recent.first)
        XCTAssertEqual(recent.folderID, other.id)
        XCTAssertEqual(recent.path, "Story.md")
        XCTAssertEqual(recent.opened, opened)
    }

    func testCollisionWithFileOrAssetsNeverOverwritesOrRenames() async throws {
        try Data("source".utf8).write(to: root.appendingPathComponent("Story.md"))
        try manager.createDirectory(at: root.appendingPathComponent("Story.assets"), withIntermediateDirectories: false)
        for name in ["Story.md", "Story.assets"] {
            let existing = root.appendingPathComponent("Archive/\(name)")
            try Data("existing".utf8).write(to: existing)
            await reject {
                try await library.move(entry("Story.md"), from: project, to: project, path: "Archive", connection: nil) { _ in false }
            }
            XCTAssertEqual(try Data(contentsOf: existing), Data("existing".utf8))
            XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("Story.md")), Data("source".utf8))
            XCTAssertTrue(manager.fileExists(atPath: root.appendingPathComponent("Story.assets").path))
            XCTAssertFalse(manager.fileExists(atPath: root.appendingPathComponent("Archive/Story (2).md").path))
            try manager.removeItem(at: existing)
        }
    }

    func testRejectsDescendantDestinationAndSymlinkEscapes() async throws {
        let child = root.appendingPathComponent("Archive/Child")
        try manager.createDirectory(at: child, withIntermediateDirectories: false)
        let nested = try await library.add(child)
        await reject {
            try await library.move(entry("Archive", directory: true), from: project, to: nested, path: "", connection: nil) { _ in false }
        }
        try manager.createSymbolicLink(at: root.appendingPathComponent("Alias"), withDestinationURL: base)
        await reject { try await library.createFolder(named: "Bad", in: project, path: "Alias", connection: nil) }
        await reject {
            try await library.move(entry("Archive", directory: true), from: project, to: project, path: "Alias", connection: nil) { _ in false }
        }
        await reject {
            try await library.move(entry("Alias", directory: true), from: project, to: project, path: "Archive", connection: nil) { _ in false }
        }
        XCTAssertTrue(manager.fileExists(atPath: child.path))
        XCTAssertFalse(manager.fileExists(atPath: base.appendingPathComponent("Bad").path))
    }

    func testOpenFileAndPersistedNestedDraftBlockDirectoryMove() async throws {
        let notes = root.appendingPathComponent("Notes")
        try manager.createDirectory(at: notes, withIntermediateDirectories: false)
        let saved = try await library.add(notes)
        try Data("original".utf8).write(to: notes.appendingPathComponent("File.md"))
        let folder = entry("Notes", directory: true)
        await reject {
            try await library.move(folder, from: project, to: project, path: "Archive", connection: nil) { $0.path == notes.path }
        }
        let drafts = DraftStore.shared(directory: library.storage.appendingPathComponent("Drafts"))
        let key = "\(saved.id)/File.md"
        try await drafts.write(DraftRecord(source: "draft", revision: "old"), key: key)
        let restored = LibraryStore(base: base)
        do {
            try await restored.move(folder, from: project, to: project, path: "Archive", connection: nil) { _ in false }
            XCTFail("Moved a directory containing an unsaved draft.")
        } catch CloudFailure.protectedDraft {}
        let draft = try await drafts.read(key)
        XCTAssertEqual(draft?.source, "draft")
        XCTAssertEqual(try Data(contentsOf: notes.appendingPathComponent("File.md")), Data("original".utf8))
    }

    func testCloudTopLevelMoveRebindsNestedBookmarkAndRecordsAccount() async throws {
        let cloud = try CloudFixture.library(storage: base.appendingPathComponent("Cloud"), device: "Phone")
        await cloud.refresh()
        let connection = try XCTUnwrap(cloud.inboxConnection)
        try InboxIO.prepare(connection.folders, connection: connection)
        let container = try await library.add(connection.folders, listed: false)
        try await library.createFolder(named: "Notes", in: container, path: "", connection: connection)
        let notes = connection.folders.appendingPathComponent("Notes")
        let saved = try await library.add(notes, listed: false)
        try Data("text".utf8).write(to: notes.appendingPathComponent("File.md"))
        library.record(saved, path: "File.md", account: connection.account, managed: true)
        let stale = CloudConnection(account: connection.account, root: connection.root, metadata: connection.metadata,
                                    isCurrent: { false }, testOnly: true)
        let folder = entry("Notes", directory: true)
        await reject { try await library.createFolder(named: "Invalid", in: saved, path: "", connection: nil) }
        await reject {
            try await library.move(folder, from: container, to: project, path: "Archive", connection: stale) { _ in false }
        }
        try await library.move(folder, from: container, to: project, path: "Archive", connection: connection) { _ in false }
        let restored = LibraryStore(base: base)
        let updated = try XCTUnwrap(restored.folders.first { $0.id == saved.id })
        XCTAssertEqual(try FolderAccess(folder: updated).root.path, root.appendingPathComponent("Archive/Notes").path)
        XCTAssertEqual(restored.recent.first?.folderID, updated.id)
        XCTAssertNil(restored.recent.first?.account)
        try await restored.move(entry("Archive/Notes", directory: true), from: project, to: container,
                                path: "", connection: connection) { _ in false }
        XCTAssertEqual(restored.recent.first?.account, connection.account)
        XCTAssertEqual(try Data(contentsOf: notes.appendingPathComponent("File.md")), Data("text".utf8))
    }
}
