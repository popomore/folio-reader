import Foundation

enum FileKind: String, Decodable, Sendable {
    case markdown, text, html, rtf, pdf, image, audio, video, model, archive, ebook, table, mermaid, vega, other

    var label: String {
        switch self {
        case .html: "HTML"
        case .pdf: "PDF"
        case .rtf: "RTF"
        case .vega: "Vega-Lite"
        case .model: "3D Model"
        case .ebook: "Ebook"
        default: rawValue.capitalized
        }
    }

    var icon: String {
        switch self {
        case .markdown: "text.book.closed"
        case .html: "globe"
        case .text, .rtf: "doc.text"
        case .pdf: "doc.richtext"
        case .image: "photo"
        case .audio: "waveform"
        case .video: "film"
        case .model: "cube"
        case .archive: "archivebox"
        case .ebook: "book.closed"
        case .table: "tablecells"
        case .mermaid: "point.3.connected.trianglepath.dotted"
        case .vega: "chart.bar.xaxis"
        case .other: "doc"
        }
    }
}

struct Entry: Decodable, Identifiable, Sendable {
    let name: String
    let path: String
    let directory: Bool
    let kind: FileKind?
    var id: String { path }
}

struct Heading: Decodable, Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let level: Int
}

struct Document: Decodable, Sendable {
    struct Preview: Decodable, Equatable, Sendable {
        let html: String
        let headings: [Heading]
    }

    let kind: FileKind
    let bytes: Int64
    let source: String?
    let revision: String?
    let preview: Preview?
}

struct SourceHighlight: Decodable, Sendable {
    enum Token: String, Decodable, Sendable {
        case comment, string, keyword, constant, function, type, tag, added, removed
    }

    let start: Int
    let end: Int
    let token: Token
}

struct History: Decodable {
    struct Commit: Decodable, Identifiable {
        let id: String
        let summary: String
        let author: String
        let timestamp: Double
        var date: Date { Date(timeIntervalSince1970: timestamp) }
    }

    let staged: String?
    let unstaged: String?
    let commits: [Commit]
    let limited: Bool
}

struct Patch: Decodable {
    let text: String
    let truncated: Bool
}

struct CoreError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

struct Core {
    private struct Response<T: Decodable>: Decodable {
        let error: String?
        let value: T?
    }

    static func request<T: Decodable>(_ operation: String, root: URL, path: String,
                                      values: [String: String] = [:]) throws -> T? {
        var body = values
        body["op"] = operation
        body["root"] = root.path
        body["path"] = path
        return try call(body)
    }

    private struct PlaintextPreviewRequest: Encodable {
        let op: String
        let path: String
        let max_bytes: Int
    }

    static func kind(of name: String) throws -> FileKind {
        let kind: FileKind? = try call(["op": "file_kind", "name": name])
        return kind ?? .other
    }

    static func detectKind(at file: URL) throws -> FileKind {
        let kind: FileKind? = try call(["op": "detect_file_kind", "path": file.path])
        return kind ?? .other
    }

    static func textPreview(for name: String, source: String) throws -> Document.Preview? {
        try call(["op": "render_text_preview", "name": name, "source": source])
    }

    static func plaintextPreview(at file: URL, maxBytes: Int) throws -> Document.Preview? {
        try call(PlaintextPreviewRequest(op: "read_plaintext_preview", path: file.path, max_bytes: maxBytes))
    }

    static func sourceHighlights(for name: String, source: String) throws -> [SourceHighlight] {
        try call(["op": "highlight_source", "name": name, "source": source]) ?? []
    }

    private static func call<Body: Encodable, T: Decodable>(_ body: Body) throws -> T? {
        let data = try JSONEncoder().encode(body)
        let json = String(decoding: data, as: UTF8.self)
        guard let result = json.withCString({ folio_call($0) }) else {
            throw CoreError(message: "The reader did not return a result.")
        }
        defer { folio_free(result) }
        let response = try JSONDecoder().decode(Response<T>.self, from: Data(String(cString: result).utf8))
        if let error = response.error {
            throw CoreError(message: error)
        }
        return response.value
    }

    static func file(_ path: String, in root: URL) -> URL? {
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !components.isEmpty,
              !components.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." || $0.lowercased() == ".git" })
        else { return nil }
        let resolved = root.appendingPathComponent(path).resolvingSymlinksInPath().standardizedFileURL
        let prefix = root.pathComponents
        guard resolved.pathComponents.count > prefix.count,
              resolved.pathComponents.starts(with: prefix),
              !resolved.pathComponents.dropFirst(prefix.count).contains(where: { $0.lowercased() == ".git" })
        else { return nil }
        return resolved
    }
}
