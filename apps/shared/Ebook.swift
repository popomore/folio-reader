import Foundation

#if os(iOS)
typealias EbookArchive = ZIPContents

private extension ZIPItem {
    var unavailableReason: String? { unavailable }
}
#else
typealias EbookArchive = ArchiveContents

private extension ArchiveContents {
    var items: [ArchiveItem] { index.items }
}
#endif

struct EbookLink: Hashable, Sendable {
    let path: String
    let fragment: String?

    static func resolve(_ href: String, from document: String) -> EbookLink? {
        // Foundation otherwise double-encodes existing escapes in mixed Unicode IRIs.
        var allowed = CharacterSet.urlFragmentAllowed.union(.urlQueryAllowed)
        allowed.insert(charactersIn: "%#[]")
        guard let encoded = href.addingPercentEncoding(withAllowedCharacters: allowed),
              let url = URLComponents(string: encoded), url.scheme == nil, url.host == nil,
              !url.path.hasPrefix("/"), !url.path.contains("\\"),
              !url.path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
        var parts = document.split(separator: "/").dropLast().map(String.init)
        if url.path.isEmpty { return EbookLink(path: document, fragment: url.fragment) }
        for part in url.path.split(separator: "/") {
            switch part {
            case ".": continue
            case "..":
                guard !parts.isEmpty else { return nil }
                parts.removeLast()
            default: parts.append(String(part))
            }
        }
        guard !parts.isEmpty, !parts.contains(where: { $0.lowercased() == ".git" }) else { return nil }
        return EbookLink(path: parts.joined(separator: "/"), fragment: url.fragment)
    }
}

struct EbookChapter: Identifiable, Sendable {
    let path: String
    let title: String
    var id: String { path }
}

struct EbookNavigation: Identifiable, Sendable {
    let title: String
    let link: EbookLink
    let level: Int
    var id: EbookLink { link }
}

final class EbookContents: Sendable {
    let archive: EbookArchive
    let title: String
    let author: String
    let chapters: [EbookChapter]
    let navigation: [EbookNavigation]
    let documents: [String: String]
    var root: URL { archive.root }

    private init(archive: EbookArchive, title: String, author: String, chapters: [EbookChapter],
                 navigation: [EbookNavigation], documents: [String: String]) {
        self.archive = archive
        self.title = title
        self.author = author
        self.chapters = chapters
        self.navigation = navigation
        self.documents = documents
    }

    static func open(_ file: URL) throws -> EbookContents {
        let archive = try EbookArchive.open(file)
        func xml(_ path: String) throws -> BookElement { try BookXML.parse(data(path, in: archive, limit: 4 * 1024 * 1024)) }
        guard try data("mimetype", in: archive, limit: 64) == Data("application/epub+zip".utf8) else {
            throw CoreError(message: "This file is not an EPUB book (missing or invalid mimetype).")
        }
        let container = try xml("META-INF/container.xml")
        guard container.name == "container",
              let packageReference = container.descendants("rootfile").first(where: {
                  $0.attributes["media-type"] == "application/oebps-package+xml"
              })?.attributes["full-path"],
              let packageLink = EbookLink.resolve(packageReference, from: "container.xml"), packageLink.fragment == nil else {
            throw CoreError(message: "This EPUB does not identify a valid package document.")
        }
        if archive.items.contains(where: { $0.path == "META-INF/encryption.xml" }) {
            let encryption = try xml("META-INF/encryption.xml")
            let algorithms = encryption.descendants("EncryptionMethod").compactMap { $0.attributes["Algorithm"] }
            let obfuscation = ["http://www.idpf.org/2008/embedding", "http://ns.adobe.com/pdf/enc#RC"]
            guard !algorithms.isEmpty, algorithms.count == encryption.descendants("EncryptedData").count,
                  algorithms.allSatisfy(obfuscation.contains) else {
                throw CoreError(message: "DRM-protected or encrypted EPUB books are not supported.")
            }
        }
        let package = try xml(packageLink.path)
        guard package.name == "package", let manifest = package.children.first(where: { $0.name == "manifest" }),
              let spine = package.children.first(where: { $0.name == "spine" }) else {
            throw CoreError(message: "This EPUB package is missing its manifest or reading order.")
        }
        struct Item {
            let path: String?
            let type: String
            let properties: [Substring]
            let fallback: String?
        }
        var items: [String: Item] = [:]
        for node in manifest.children where node.name == "item" {
            guard let id = node.attributes["id"], !id.isEmpty, items[id] == nil,
                  let href = node.attributes["href"], let type = node.attributes["media-type"] else {
                throw CoreError(message: "This EPUB manifest contains an invalid or duplicate item.")
            }
            items[id] = Item(path: EbookLink.resolve(href, from: packageLink.path)?.path, type: type,
                             properties: (node.attributes["properties"] ?? "").split(whereSeparator: \.isWhitespace),
                             fallback: node.attributes["fallback"])
        }
        let supported = ["application/xhtml+xml", "text/html", "image/svg+xml"]
        var documents: [String: String] = [:]
        for item in items.values where supported.contains(item.type) {
            if let path = item.path { documents[path] = item.type }
        }
        var paths: [String] = []
        for reference in spine.children where reference.name == "itemref" && reference.attributes["linear"] != "no" {
            var id = reference.attributes["idref"] ?? ""
            var visited = Set<String>()
            while true {
                guard visited.insert(id).inserted, let item = items[id] else {
                    throw CoreError(message: "This EPUB reading order references a missing or cyclic manifest item.")
                }
                if supported.contains(item.type), let path = item.path {
                    guard !paths.contains(path) else {
                        throw CoreError(message: "This EPUB reading order repeats a chapter.")
                    }
                    _ = try data(path, in: archive, limit: 8 * 1024 * 1024)
                    paths.append(path)
                    break
                }
                guard let fallback = item.fallback else {
                    throw CoreError(message: "This EPUB contains an unsupported chapter or a remote chapter without a local fallback.")
                }
                id = fallback
            }
        }
        guard !paths.isEmpty else { throw CoreError(message: "This EPUB has no readable chapters.") }
        var navigation: [EbookNavigation] = []
        // A malformed optional table of contents must not hide readable chapters.
        if let nav = items.values.first(where: { $0.properties.contains("nav") }), let path = nav.path,
           let document = try? xml(path),
           let toc = document.descendants("nav").first(where: { $0.attribute("type").split(whereSeparator: \.isWhitespace).contains("toc") }) {
            func entries(_ node: BookElement, level: Int) {
                if node.name == "li" {
                    if let anchor = node.children.first(where: { $0.name == "a" }),
                       let href = anchor.attributes["href"], let link = EbookLink.resolve(href, from: path), documents[link.path] != nil {
                        navigation.append(EbookNavigation(title: anchor.label, link: link, level: level))
                    }
                    for child in node.children where child.name == "ol" { entries(child, level: level + 1) }
                } else {
                    for child in node.children { entries(child, level: level) }
                }
            }
            entries(toc, level: 0)
        }
        if navigation.isEmpty, let ncxID = spine.attributes["toc"], let path = items[ncxID]?.path,
           let ncx = try? xml(path), let map = ncx.children.first(where: { $0.name == "navMap" }) {
            func entries(_ node: BookElement, level: Int) {
                for point in node.children where point.name == "navPoint" {
                    if let href = point.children.first(where: { $0.name == "content" })?.attributes["src"],
                       let link = EbookLink.resolve(href, from: path), documents[link.path] != nil {
                        let title = point.children.first(where: { $0.name == "navLabel" })?.label ?? ""
                        navigation.append(EbookNavigation(title: title, link: link, level: level))
                    }
                    entries(point, level: level + 1)
                }
            }
            entries(map, level: 0)
        }
        var seen = Set<EbookLink>()
        navigation = navigation.filter { !$0.title.isEmpty && seen.insert($0.link).inserted }
        let chapters = paths.enumerated().map { index, path in
            EbookChapter(path: path, title: navigation.first(where: { $0.link.path == path })?.title ?? "Chapter \(index + 1)")
        }
        if navigation.isEmpty {
            navigation = chapters.map { EbookNavigation(title: $0.title, link: EbookLink(path: $0.path, fragment: nil), level: 0) }
        }
        let metadata = package.children.first(where: { $0.name == "metadata" })
        let title = metadata?.descendants("title").first?.label ?? ""
        let author = (metadata?.descendants("creator") ?? []).map(\.label).filter { !$0.isEmpty }.joined(separator: ", ")
        return EbookContents(archive: archive, title: title.isEmpty ? file.deletingPathExtension().lastPathComponent : title,
                             author: author, chapters: chapters, navigation: navigation, documents: documents)
    }

    func document(at path: String) throws -> Document {
        guard let type = documents[path] else { throw CoreError(message: "This link does not point to a chapter in this book.") }
        let bytes = try Self.data(path, in: archive, limit: 8 * 1024 * 1024)
        let preview: Document.Preview?
        if type == "image/svg+xml" {
            var url = URLComponents()
            url.scheme = "folio"
            url.host = "files"
            url.path = "/" + path
            let source = "<img alt=\"Book illustration\" src=\"\(url.url!.absoluteString.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;"))\">"
            preview = Document.Preview(html: source, headings: [])
        } else {
            let encoding: String.Encoding = bytes.starts(with: [0xFF, 0xFE]) || bytes.starts(with: [0xFE, 0xFF]) ? .utf16 : .utf8
            guard let source = String(data: bytes, encoding: encoding) else {
                throw CoreError(message: "This EPUB chapter is not valid UTF-8 or UTF-16 text.")
            }
            // Many EPUB covers wrap their raster illustration in an inline SVG.
            // Translate those image elements before the shared HTML sanitizer.
            let markup = source.localizedCaseInsensitiveContains("<svg")
                ? (try? BookXML.parse(bytes).markup) ?? source : source
            preview = try Core.textPreview(for: "chapter.html", source: markup)
        }
        return Document(kind: .html, bytes: Int64(bytes.count), source: nil, revision: nil, preview: preview)
    }

    private static func data(_ path: String, in archive: EbookArchive, limit: Int) throws -> Data {
        try Task<Never, Never>.checkCancellation()
        guard let item = archive.items.first(where: { $0.path == path }), !item.directory,
              item.unavailableReason == nil, let file = Core.file(path, in: archive.root) else {
            throw CoreError(message: "This EPUB is missing a required file: \(path)")
        }
        guard item.bytes <= limit else { throw CoreError(message: "An EPUB document exceeds its reading limit: \(path)") }
        return try Data(contentsOf: file)
    }
}

private final class BookElement {
    let name: String
    let namespace: String?
    let attributes: [String: String]
    var children: [BookElement] = []
    var chunks = [""]

    init(name: String, namespace: String?, attributes: [String: String]) {
        self.name = name; self.namespace = namespace; self.attributes = attributes
    }
    var label: String {
        String(rawText.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(512))
    }
    private var rawText: String {
        var text = chunks[0]
        for (index, child) in children.enumerated() { text += child.rawText + chunks[index + 1] }
        return text
    }
    var markup: String {
        if namespace == "http://www.w3.org/2000/svg", name == "image" {
            return "<img src=\"\(Self.escape(attribute("href")))\" alt=\"Book illustration\">"
        }
        var body = Self.escape(chunks[0])
        for (index, child) in children.enumerated() { body += child.markup + Self.escape(chunks[index + 1]) }
        if namespace == "http://www.w3.org/2000/svg" { return body }
        let attributes = attributes.map { " \($0.key)=\"\(Self.escape($0.value))\"" }.joined()
        return "<\(name)\(attributes)>\(body)</\(name)>"
    }
    private static func escape(_ value: String) -> String {
        value.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
    func attribute(_ name: String) -> String { attributes[name] ?? attributes.first(where: { $0.key.hasSuffix(":" + name) })?.value ?? "" }
    func descendants(_ name: String) -> [BookElement] {
        children.flatMap { ($0.name == name ? [$0] : []) + $0.descendants(name) }
    }
}

private final class BookXML: NSObject, XMLParserDelegate {
    private var root: BookElement?
    private var stack: [BookElement] = []
    private var count = 0
    private var failure: String?
    private var textBytes = 0

    static func parse(_ data: Data) throws -> BookElement {
        let encoding: String.Encoding = data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) ? .utf16 : .utf8
        guard let source = String(data: data, encoding: encoding) else {
            throw CoreError(message: "This EPUB XML document is not valid UTF-8 or UTF-16 text.")
        }
        guard !source.localizedCaseInsensitiveContains("<!ENTITY") else {
            throw CoreError(message: "EPUB XML entity declarations are not supported.")
        }
        let delegate = BookXML()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        parser.delegate = delegate
        guard parser.parse(), delegate.failure == nil, let root = delegate.root else {
            throw CoreError(message: delegate.failure ?? "This EPUB contains a damaged XML document.")
        }
        return root
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        count += 1
        guard count <= 50_000, stack.count < 64 else { fail(parser, "This EPUB XML document is too complex."); return }
        if Task<Never, Never>.isCancelled { fail(parser, "Opening this EPUB was cancelled."); return }
        let node = BookElement(name: name, namespace: namespaceURI, attributes: attributes)
        if let parent = stack.last {
            parent.children.append(node)
            parent.chunks.append("")
        } else { root = node }
        stack.append(node)
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { append(string, parser: parser) }
    func parser(_ parser: XMLParser, foundCDATA data: Data) { append(String(decoding: data, as: UTF8.self), parser: parser) }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        _ = stack.popLast()
    }
    private func append(_ string: String, parser: XMLParser) {
        textBytes += string.utf8.count
        guard textBytes <= 16 * 1024 * 1024 else { fail(parser, "This EPUB XML document contains too much text."); return }
        if let node = stack.last { node.chunks[node.chunks.count - 1] += string }
    }
    func parser(_ parser: XMLParser, foundInternalEntityDeclarationWithName name: String, value: String?) {
        fail(parser, "EPUB XML entity declarations are not supported.")
    }
    func parser(_ parser: XMLParser, foundExternalEntityDeclarationWithName name: String, publicID: String?, systemID: String?) {
        fail(parser, "EPUB XML external entities are not supported.")
    }
    private func fail(_ parser: XMLParser, _ message: String) { failure = message; parser.abortParsing() }
}
