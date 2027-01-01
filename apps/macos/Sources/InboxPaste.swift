import AppKit
import UniformTypeIdentifiers

/// Snapshot one representation per item while the user's paste action is active.
enum InboxPaste: Sendable {
    case file(InboxEntry)
    case data(Data, UTType)

    @MainActor
    static func read(_ pasteboard: NSPasteboard) throws -> [Self] {
        let unsupported = CloudFailure.message("Copy text, a link, an image, a PDF, or a file and try again.")
        guard let items = pasteboard.pasteboardItems, !items.isEmpty else { throw unsupported }
        guard items.count <= 20 else { throw CloudFailure.message("Paste up to 20 items at a time.") }
        var remaining = 512 * 1_024 * 1_024
        return try items.map { item in
            guard let type = ClipboardDocument.preferredType(in: item.types.map(\.rawValue)) else { throw unsupported }
            let value: Self
            let size: Int
            if type == .fileURL {
                guard let path = item.string(forType: .fileURL), let url = URL(string: path),
                      url.isFileURL, !url.lastPathComponent.hasPrefix("."),
                      let entry = try? InboxEntry(url), let bytes = entry.size else {
                    throw CloudFailure.message("Copy individual, visible files and try again.")
                }
                value = .file(entry)
                size = bytes
            } else {
                guard let data = item.data(forType: .init(type.identifier)) else { throw unsupported }
                value = .data(data, type)
                size = data.count
            }
            guard size <= min(128 * 1_024 * 1_024, remaining) else {
                throw CloudFailure.message("Pasted items exceed the 128 MiB per file or 512 MiB total limit.")
            }
            remaining -= size
            return value
        }
    }

    func stage(in directory: URL) throws -> InboxEntry {
        switch self {
        case .file(let entry): return entry
        case .data(let data, let type):
            let document = try ClipboardDocument.decode(data, type: type)
            let folder = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let name = document.inboxName
            let url = folder.appendingPathComponent(name)
            try document.data.write(to: url)
            return try InboxEntry(url, inferredName: name != document.name)
        }
    }
}

extension ClipboardDocument {
    /// Only inspect content after an explicit paste. File URLs bypass this path.
    var inboxName: String {
        let ext = (name as NSString).pathExtension
        guard ["txt", "md", "html", "svg", "csv", "tsv", "json", "vl", "mmd"].contains(ext) else { return name }
        let sample = String(decoding: data.prefix(16 * 1_024), as: UTF8.self)
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(["\u{FEFF}"]))
        let lines = sample.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        var title: String?
        if name == "Clipboard Link.md" {
            title = URL(string: String(sample.dropFirst().dropLast()))?.host
        } else if ext == "html" || ext == "svg" {
            if let match = sample.firstMatch(of: /(?i)<(?:title|h1)\b[^>]*>([^<]+)<\/(?:title|h1)>/) {
                title = String(match.1).replacingOccurrences(of: "&amp;", with: "&")
            }
        } else if ext == "json" || ext == "vl" {
            if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                title = object["title"] as? String ?? object["name"] as? String
            }
        } else if ext == "mmd" {
            title = lines.first { $0.hasPrefix("title ") }.map { String($0.dropFirst(6)) }
        } else {
            if ext == "md" {
                title = lines.lazy.compactMap { line in
                    line.wholeMatch(of: /#{1,6}\s+(.+?)(?:\s+#+)?/).map { String($0.1) }
                }.first
            }
            title = title ?? lines.first { !$0.isEmpty && $0 != "---" && !$0.hasPrefix("```") }
        }
        guard var title else { return name }
        // Keep credentials and URL query strings out of visible file names.
        if title.contains(/(?i)^(?:password|token|secret|authorization|api[_ -]?key|密码|密钥)\s*[:=：]/)
            || title.contains(/^[A-Za-z0-9_+=\-]{32,}$/) { return name }
        title = title.replacing(/https?:\/\/\S+/) { URL(string: String($0.output))?.host ?? "" }
        let separators = CharacterSet(charactersIn: "/\\:").union(.controlCharacters).union(.whitespacesAndNewlines)
        let cleaned = title.components(separatedBy: separators).filter { !$0.isEmpty }.joined(separator: " ")
        var stem = ""
        for character in cleaned.prefix(60) {
            guard stem.utf8.count + character.utf8.count <= 176 else { break }
            stem.append(character)
        }
        stem = stem.trimmingCharacters(in: CharacterSet(charactersIn: " .#*`_>"))
        guard !stem.isEmpty else { return name }
        return stem.lowercased().hasSuffix("." + ext) ? stem : stem + "." + ext
    }
}
