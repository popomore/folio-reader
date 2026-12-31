import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Track only advertised types. Reading the payload still requires a paste action.
struct InboxClipboard {
    private(set) var revision: Int?
    private(set) var suggestion: String?
    var notice: String?

    mutating func detect(_ changeCount: Int, types: @autoclosure () -> [String]) {
        guard revision != changeCount else { return }
        revision = changeCount
        suggestion = nil
        notice = nil
        let identifiers = types()
        guard !identifiers.contains("org.nspasteboard.ConcealedType"),
              !identifiers.contains("org.nspasteboard.TransientType"),
              let type = ClipboardDocument.preferredType(in: identifiers) else { return }
        if type.conforms(to: .fileURL) { suggestion = "File on clipboard" }
        else if type.conforms(to: .pdf) { suggestion = "PDF on clipboard" }
        else if type.conforms(to: .image) { suggestion = "Image on clipboard" }
        else if type.conforms(to: .url) { suggestion = "Link on clipboard" }
        else { suggestion = "Text on clipboard" }
    }

    mutating func didPaste(_ changeCount: Int, skipped: Int) {
        guard revision == changeCount else { return }
        suggestion = nil
        notice = skipped == 0 ? nil : (skipped == 1 ? "Already in Inbox" : "Skipped \(skipped) duplicates")
    }
}

/// A new document made from one pasteboard item. Real files keep their original names.
struct ClipboardDocument: Sendable {
    let name: String
    let data: Data
    private static let sampleSize = 16 * 1_024
    static let types: [UTType] = [.fileURL, .pdf, .image, .url, .plainText, .html, .rtf, .text]

    // One copy can offer a file, a preview, and a text alternative. Save it only once.
    static func preferredType(in identifiers: [String]) -> UTType? {
        let available = identifiers.compactMap { UTType($0) }
        for requested in types {
            if let type = available.first(where: { $0.conforms(to: requested) }) { return type }
        }
        return nil
    }

    static func decode(_ data: Data, type: UTType) throws -> Self {
        if type.conforms(to: .image) && type != .svg {
            var format = type
            if type == .image, let image = CGImageSourceCreateWithData(data as CFData, nil),
               let actual = CGImageSourceGetType(image) {
                format = UTType(actual as String) ?? type
            }
            return try binary(data, fileExtension: format.preferredFilenameExtension ?? "")
        }
        if type.conforms(to: .pdf) || type.conforms(to: .rtf) {
            return try binary(data, fileExtension: type.preferredFilenameExtension ?? "")
        }
        let encoding: String.Encoding
        if type == .utf16PlainText && !data.starts(with: [0xFF, 0xFE]) && !data.starts(with: [0xFE, 0xFF]) {
            // Native UTF-16 uses host byte order. External UTF-16 defaults to big-endian.
            encoding = UInt16(littleEndian: 1) == 1 ? .utf16LittleEndian : .utf16BigEndian
        } else {
            encoding = type == .utf16ExternalPlainText || type == .utf16PlainText ? .utf16 : .utf8
        }
        guard let source = String(data: data, encoding: encoding) else {
            throw Failure("The clipboard text could not be read. Copy it as plain text and try again.")
        }
        return try type.conforms(to: .html) ? html(source) : text(source)
    }

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    private static func binary(_ data: Data, fileExtension: String) throws -> Self {
        let ext = fileExtension.lowercased()
        guard !data.isEmpty, ["png", "jpg", "jpeg", "gif", "webp", "heic", "tif", "tiff",
                              "bmp", "avif", "pdf", "rtf"].contains(ext) else {
            throw Failure("Copy a supported image, PDF, file, or text and try again.")
        }
        guard data.count <= 128 * 1_024 * 1_024 else { throw Failure("Pasted files cannot exceed 128 MiB.") }
        return Self(name: "Clipboard.\(ext)", data: data)
    }

    static func html(_ source: String) throws -> Self {
        try Self(name: "Clipboard.html", data: checkedText(source))
    }

    static func text(_ source: String) throws -> Self {
        let data = try checkedText(source)
        // Inspect a bounded sample, but never normalize the saved document.
        let sample = String(decoding: data.prefix(sampleSize), as: UTF8.self)
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(["\u{FEFF}"]))
        if data.count <= sampleSize, sample.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
           !sample.contains("<"), !sample.contains(">"), let url = URL(string: sample),
           ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host?.isEmpty == false {
            return Self(name: "Clipboard Link.md", data: Data("<\(sample)>\n".utf8))
        }
        let ext = fileExtension(sample: sample, data: data)
        return Self(name: "Clipboard.\(ext)", data: data)
    }

    private static func checkedText(_ source: String) throws -> Data {
        guard source.utf8.count <= 4 * 1_024 * 1_024 else { throw Failure("Pasted text cannot exceed 4 MiB.") }
        guard !source.utf8.contains(0), source.unicodeScalars.contains(where: {
            $0 != "\u{FEFF}" && !CharacterSet.whitespacesAndNewlines.contains($0)
        }) else { throw Failure("Copy some text and try again.") }
        return Data(source.utf8)
    }

    private static func fileExtension(sample: String, data: Data) -> String {
        func matches(_ pattern: String) -> Bool {
            sample.range(of: pattern, options: .regularExpression) != nil
        }
        if sample.hasPrefix("{") || sample.hasPrefix("["),
           let json = try? JSONSerialization.jsonObject(with: data) {
            if let schema = (json as? [String: Any])?["$schema"] as? String,
               schema.contains("/schema/vega-lite/") { return "vl" }
            return "json"
        }
        if matches(#"(?i)^(?:<!doctype\s+html\b|<html[\s>]|<(body|article|div|h[1-6]|p|table)\b[^>]*>[\s\S]*</\1>)"#) {
            return "html"
        }
        if matches(#"(?i)^(?:<\?xml[^>]*>\s*)?<svg[\s>]"#) { return "svg" }
        if sample.hasPrefix("<?xml ") { return "xml" }
        if matches(#"^(?:(?:graph|flowchart)\s+(?:TB|TD|BT|LR|RL)\b|(?:sequenceDiagram|classDiagram|stateDiagram(?:-v2)?|erDiagram|gantt|journey|mindmap|gitGraph|pie|timeline)\s*\R)"#) {
            return "mmd"
        }
        if matches(#"(?m)^ {0,3}(?:#{1,6}[ \t]+\S|`{3}|~{3}|> |[-*+] \S|\d+\. \S|\|?\s*:?-{3,}:?\s*\|)"#)
            || matches(#"\[[^\]\r\n]+\]\([^\s)]+\)|\*\*[^*\r\n]+\*\*"#) {
            return "md"
        }
        // Ignore incomplete rows and separators inside quoted fields.
        let lines = sample.split(maxSplits: 12, whereSeparator: \.isNewline)
        let rows = lines.dropLast(data.count > sampleSize ? 1 : 0).prefix(12)
        if rows.count >= 2 {
            for delimiter: Character in ["\t", ","] {
                let counts = rows.map { row -> Int in
                    var quoted = false
                    var count = 0
                    for character in row {
                        if character == "\"" { quoted.toggle() }
                        if !quoted && character == delimiter { count += 1 }
                    }
                    return quoted ? 0 : count
                }
                if let first = counts.first, first > 0, counts.allSatisfy({ $0 == first }) {
                    return delimiter == "\t" ? "tsv" : "csv"
                }
            }
        }
        return "txt"
    }
}
