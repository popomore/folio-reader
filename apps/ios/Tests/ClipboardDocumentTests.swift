import Foundation
import UniformTypeIdentifiers
import XCTest
@testable import Folio

final class ClipboardDocumentTests: XCTestCase {
    func testClipboardSuggestionsUseTypesOnlyAndDismissThePastedRevision() {
        var board = InboxClipboard()
        board.detect(1, types: [UTType.plainText.identifier, UTType.url.identifier])
        XCTAssertEqual(board.suggestion, "Link on clipboard")
        board.didPaste(1, skipped: 0)
        board.detect(1, types: [UTType.url.identifier])
        XCTAssertNil(board.suggestion)
        board.detect(2, types: [UTType.plainText.identifier, UTType.png.identifier])
        board.didPaste(1, skipped: 1)
        XCTAssertEqual(board.suggestion, "Image on clipboard")
        board.detect(3, types: [UTType.pdf.identifier])
        XCTAssertEqual(board.suggestion, "PDF on clipboard")
        board.detect(4, types: [UTType.fileURL.identifier, UTType.pdf.identifier])
        XCTAssertEqual(board.suggestion, "File on clipboard")
        board.detect(5, types: [UTType.utf8PlainText.identifier])
        XCTAssertEqual(board.suggestion, "Text on clipboard")
        board.detect(6, types: [UTType.plainText.identifier, "org.nspasteboard.ConcealedType"])
        XCTAssertNil(board.suggestion)
        board.detect(7, types: [UTType.audio.identifier])
        XCTAssertNil(board.suggestion)
        board.detect(8, types: [])
        XCTAssertNil(board.suggestion)
    }

    func testRecognizedTextKeepsItsBytesAndOpensInTheExpectedReader() throws {
        let examples: [(String, String, FileKind)] = [
            (" \r\n# 剪贴板\r\n\r\n正文  \r\n", "md", .markdown),
            ("Prose\n\n- [ ] Follow up", "md", .markdown),
            ("[Folio](https://example.org/)", "md", .markdown),
            ("\u{FEFF}<!DOCTYPE html><html lang='en'></html>", "html", .html),
            ("<h1>Heading</h1>", "html", .html),
            ("<svg viewBox=\"0 0 1 1\"></svg>", "svg", .image),
            ("<?xml version=\"1.0\"?><a/>", "xml", .text),
            ("{\"a\":[1,2]}", "json", .text),
            ("[1, 2, 3]", "json", .text),
            (#"{"$schema":"https://vega.github.io/schema/vega-lite/v6.json","mark":"point"}"#, "vl", .vega),
            ("flowchart TD\nA --> B", "mmd", .mermaid),
            ("sequenceDiagram\nA->>B: Hello", "mmd", .mermaid),
            ("name,number\r\nFolio,1\r\n", "csv", .table),
            ("name,number\n\"a,b\",2", "csv", .table),
            ("name\tvalue\n张三\t2\n", "tsv", .table),
            ("{broken JSON}", "txt", .text),
            ("file:///tmp/note.md", "txt", .text),
            ("See https://example.org.  \n", "txt", .text),
            ("Hello, world!\nAnother line.", "txt", .text),
            ("  这是普通文本。\n", "txt", .text)
        ]
        for (source, ext, kind) in examples {
            let file = try ClipboardDocument.text(source)
            XCTAssertEqual(file.name, "Clipboard.\(ext)", source)
            XCTAssertEqual(file.data, Data(source.utf8), source)
            XCTAssertEqual(try Core.kind(of: file.name), kind, source)
        }
    }

    func testSingleWebAddressMakesALinkAndExplicitHTMLCanBeAFragment() throws {
        let url = "https://example.org/a?b=1&c=2#d"
        let link = try ClipboardDocument.text(" \(url)\n")
        XCTAssertEqual(link.name, "Clipboard Link.md")
        XCTAssertEqual(link.data, Data("<\(url)>\n".utf8))
        let fragment = try ClipboardDocument.decode(Data("<p>Text</p>".utf8), type: .html)
        XCTAssertEqual(fragment.name, "Clipboard.html")
        XCTAssertEqual(fragment.data, Data("<p>Text</p>".utf8))
    }

    func testInvalidOrOversizedPayloadsCannotProduceFiles() throws {
        for source in ["", "\u{FEFF} \t\n", "\0", "ab\0cd", String(repeating: "字", count: 1_400_000)] {
            XCTAssertThrowsError(try ClipboardDocument.text(source))
        }
        XCTAssertThrowsError(try ClipboardDocument.decode(Data("  ".utf8), type: .html))
        XCTAssertThrowsError(try ClipboardDocument.decode(Data(), type: .png))
        XCTAssertThrowsError(try ClipboardDocument.decode(Data([1]), type: .image))
    }

    func testOneRepresentationPerItemAndUTF16Text() throws {
        let choices: [UTType] = [.html, .utf8PlainText, .url, .png, .pdf, .fileURL]
        for index in choices.indices {
            let identifiers = choices[...index].map(\.identifier)
            XCTAssertEqual(ClipboardDocument.preferredType(in: identifiers), choices[index])
        }
        XCTAssertNil(ClipboardDocument.preferredType(in: [UTType.audio.identifier]))
        let source = "# 笔记"
        let encodings: [(UTType, String.Encoding)] = [
            (.utf16PlainText, .utf16LittleEndian), (.utf16PlainText, .utf16),
            (.utf16ExternalPlainText, .utf16BigEndian), (.utf16ExternalPlainText, .utf16)
        ]
        for (type, encoding) in encodings {
            let file = try ClipboardDocument.decode(XCTUnwrap(source.data(using: encoding)), type: type)
            XCTAssertEqual(file.name, "Clipboard.md")
            XCTAssertEqual(file.data, Data(source.utf8))
        }
    }

    func testBinaryDocumentsKeepTheirEncoding() throws {
        let examples: [(UTType, String, Data)] = [
            (.pdf, "pdf", Data("%PDF-1.4\n%âãÏÓ\n%%EOF".utf8)),
            (.rtf, "rtf", Data(#"{\rtf1\ansi Folio}"#.utf8)),
            (.image, "png", try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")))
        ]
        for (type, ext, data) in examples {
            let document = try ClipboardDocument.decode(data, type: type)
            XCTAssertEqual(document.name, "Clipboard.\(ext)")
            XCTAssertEqual(document.data, data)
        }
    }

    @MainActor
    func testPastingOneFileDoesNotCopySiblingsOrReplaceAnExistingFile() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let source = base.appendingPathComponent("Note.md")
        let assets = base.appendingPathComponent("Note.assets")
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        try Data("other content".utf8).write(to: assets.appendingPathComponent("private.txt"))
        let inbox = base.appendingPathComponent("Inbox")
        try InboxIO.prepare(inbox, connection: nil)
        let original = inbox.appendingPathComponent("Note.md")
        try Data("original".utf8).write(to: original)
        try Data("pasted".utf8).write(to: source)
        let result = try await InboxIO.transfer(InboxEntry(source), to: inbox, copy: true, includeAssets: false)
        XCTAssertEqual(result?.lastPathComponent, "Note (2).md")
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(result)), Data("pasted".utf8))
        XCTAssertEqual(try Data(contentsOf: original), Data("original".utf8))
        XCTAssertEqual(try Data(contentsOf: source), Data("pasted".utf8))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: inbox.path).sorted(), ["Note (2).md", "Note.md"])
    }
}
