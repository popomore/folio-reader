import Foundation
import XCTest
@testable import Folio

@MainActor
final class ZIPTests: XCTestCase {
    private var base: URL!
    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("ZIPTests-\(UUID())")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: base) }

    private func fixture(_ key: String) throws -> URL {
        let data = try XCTUnwrap(Data(base64Encoded: try XCTUnwrap(ZIPFixtures.data[key])))
        let url = base.appendingPathComponent("\(key).zip")
        try data.write(to: url)
        return url
    }

    func testExtractsNestedUnicodeFilesWithoutChangingTheArchiveAndCleansOnlyItsTemporaryCopy() throws {
        let file = try fixture("valid")
        let original = try Data(contentsOf: file)
        var contents: ZIPContents? = try ZIPContents.open(file)
        let root = try XCTUnwrap(contents?.root)
        XCTAssertEqual(contents?.items.count, 3)
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("中文/笔记.txt"), encoding: .utf8), "正文")
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("Notes/table.csv"), encoding: .utf8), "Name,Value\nFolio,42\n")
        XCTAssertEqual(try Data(contentsOf: file), original)
        contents = nil
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
        XCTAssertEqual(try Data(contentsOf: file), original)
        XCTAssertTrue(try ZIPContents.open(fixture("empty")).items.isEmpty)
    }

    func testRejectsUnsafeConflictingDamagedAndEncryptedArchives() throws {
        for key in ["traversal", "absolute", "backslash", "duplicate", "conflict", "encrypted", "checksum", "truncated"] {
            XCTAssertThrowsError(try ZIPContents.open(fixture(key)), key)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: base.deletingLastPathComponent().appendingPathComponent("outside.txt").path))
    }

    func testLinksAndGitMetadataAreListedButNeverMaterialized() throws {
        for (key, path) in [("metadata", ".git/config"), ("symlink", "link")] {
            let contents = try ZIPContents.open(fixture(key))
            XCTAssertNotNil(contents.items.first(where: { $0.path == path })?.unavailable)
            XCTAssertFalse(FileManager.default.fileExists(atPath: contents.root.appendingPathComponent(path).path))
            XCTAssertEqual(try String(contentsOf: contents.root.appendingPathComponent("note.md"), encoding: .utf8), "note")
        }
    }

    func testExpansionCountAndTimeLimitsFailBeforeAnOversizedPreviewIsPublished() throws {
        let file = try fixture("valid")
        var limits = ZIPContents.Limits()
        limits.fileBytes = 4
        XCTAssertThrowsError(try ZIPContents.open(file, limits: limits))
        limits = ZIPContents.Limits(); limits.totalBytes = 20
        XCTAssertThrowsError(try ZIPContents.open(file, limits: limits))
        limits = ZIPContents.Limits(); limits.entries = 1
        XCTAssertThrowsError(try ZIPContents.open(file, limits: limits))
        limits = ZIPContents.Limits(); limits.seconds = 0
        XCTAssertThrowsError(try ZIPContents.open(file, limits: limits))
    }

    func testAnOpenEntryRetainsItsPayloadWhenTheParentArchiveReloads() async throws {
        var contents: ZIPContents? = try ZIPContents.open(fixture("valid"))
        let root = try XCTUnwrap(contents?.root)
        let folder = try await WorkspaceIO.remember(root)
        var selected: ZIPSelection? = ZIPSelection(file: FileSelection(folder: folder, path: "Read Me.md", readOnly: true),
                                                   contents: try XCTUnwrap(contents))
        contents = try ZIPContents.open(fixture("empty"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.path))
        let file = try XCTUnwrap(selected?.file)
        let opened = try await WorkspaceIO.open(file.folder, path: file.path)
        XCTAssertEqual(opened.document.source, "# ZIP Welcome\n")
        selected = nil
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
    }
}
