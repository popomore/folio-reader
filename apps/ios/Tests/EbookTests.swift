import Foundation
import XCTest
@testable import Folio

@MainActor
final class EbookTests: XCTestCase {
    private func fixture(_ name: String) throws -> URL {
        #if DEBUG && targetEnvironment(simulator)
        try XCTUnwrap(Bundle.main.url(forResource: name, withExtension: "epub", subdirectory: "Testing/Ebooks"), name)
        #else
        throw XCTSkip("EPUB fixtures are included only in Debug simulator builds.")
        #endif
    }

    func testEPUB2And3ReadInSpineOrderWithNestedUnicodeNavigation() throws {
        for name in ["epub2", "epub3", "fallback", "utf16", "obfuscated-font"] {
            let book = try EbookContents.open(fixture(name))
            XCTAssertEqual(book.title, "Folio 电子书")
            XCTAssertEqual(book.author, "Folio QA")
            XCTAssertEqual(book.chapters.map(\.path), ["OEBPS/Text/chapter10.xhtml", "OEBPS/Text/chapter2.xhtml"])
            XCTAssertEqual(book.navigation.map(\.title), name == "epub2"
                           ? ["First chapter", "中文目录"] : ["First chapter", "中文目录", "Appendix"])
            XCTAssertEqual(book.navigation.map(\.level).prefix(2), [0, 1])
            let link = try XCTUnwrap(book.navigation.first { $0.title == "中文目录" }?.link)
            XCTAssertEqual(link, EbookLink(path: "OEBPS/Text/chapter2.xhtml", fragment: "中文%"))
            let second = try book.document(at: link.path)
            XCTAssertTrue(try XCTUnwrap(second.preview).html.contains("中文电子书内容"))
            XCTAssertThrowsError(try book.document(at: "META-INF/container.xml"))
        }
        let fallback = try EbookContents.open(fixture("no-toc"))
        XCTAssertEqual(fallback.navigation.map(\.title), ["Chapter 1", "Chapter 2"])
    }

    func testChapterIsSanitizedReadOnlyAndResourcesAreReleasedWithBook() throws {
        let file = try fixture("svg-cover")
        let original = try Data(contentsOf: file)
        var book: EbookContents? = try EbookContents.open(file)
        let root = try XCTUnwrap(book?.root)
        let chapter = try XCTUnwrap(book?.document(at: "OEBPS/Text/chapter10.xhtml"))
        let html = try XCTUnwrap(chapter.preview).html
        XCTAssertTrue(html.contains("First chapter"))
        XCTAssertTrue(html.contains("alt=\"Book illustration\""))
        XCTAssertTrue(html.contains("../Images/pixel.png"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("OEBPS/Images/pixel.png").path))
        for forbidden in ["<script", "onclick", "<iframe", "epubExecuted"] {
            XCTAssertFalse(html.contains(forbidden), forbidden)
        }
        XCTAssertNil(chapter.source)
        XCTAssertNil(chapter.revision)
        book = nil
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
        XCTAssertEqual(try Data(contentsOf: file), original)
    }

    func testDamagedUnsafeEncryptedAndOversizedBooksFail() throws {
        for (name, reason) in [
            ("bad-mime", "mimetype"), ("bad-package", "XML"), ("missing-chapter", "missing"),
            ("missing-spine", "missing"), ("cycle", "cyclic"), ("repeated-spine", "repeats"),
            ("remote-spine", "remote"), ("container-escape", "package"), ("unsafe-path", "unsafe"),
            ("entities", "entit"), ("external-entity", "entit"), ("deep-xml", "complex"),
            ("large-xml", "limit"), ("large-chapter", "limit"), ("drm", "DRM"), ("damaged", "archive"),
        ] {
            let file = try fixture(name)
            XCTAssertThrowsError(try EbookContents.open(file), name) { error in
                XCTAssertTrue(error.localizedDescription.localizedCaseInsensitiveContains(reason),
                              "\(name) failed with an unexpected error: \(error.localizedDescription)")
            }
        }
    }

    func testLinksStayInsideTheBook() {
        XCTAssertEqual(EbookLink.resolve("../Text/章节%20一.xhtml#中文%25", from: "OEBPS/nav/toc.xhtml"),
                       EbookLink(path: "OEBPS/Text/章节 一.xhtml", fragment: "中文%"))
        for href in ["../../outside", "%2e%2e/%2e%2e/outside", "/absolute", "file:///outside",
                     "https://example.invalid/chapter", "..%5Coutside", ".git/config"] {
            XCTAssertNil(EbookLink.resolve(href, from: "OEBPS/book.opf"), href)
        }
    }
}
