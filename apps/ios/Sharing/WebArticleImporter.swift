import Foundation
import WebKit

@MainActor
enum WebArticleImporter {
    nonisolated static let maximumBytes = 4 * 1_024 * 1_024
    nonisolated static let maximumImages = 30
    nonisolated static let maximumImageBytes = 4 * 1_024 * 1_024
    nonisolated static let maximumTotalImageBytes = 24 * 1_024 * 1_024
    nonisolated static let assetPlaceholderDirectory = "__FOLIO_ASSETS__"

    struct DownloadedImage: Sendable, Equatable {
        let filename: String
        let data: Data
    }

    struct ExtractedArticle: Sendable, Equatable {
        let title: String
        let byline: String?
        let source: URL
        let bodyPreview: String
        let markdown: String
        let characterCount: Int
        let images: [DownloadedImage]

        init(title: String, byline: String?, source: URL, bodyPreview: String, markdown: String,
             characterCount: Int, images: [DownloadedImage] = []) {
            self.title = title
            self.byline = byline
            self.source = source
            self.bodyPreview = bodyPreview
            self.markdown = markdown
            self.characterCount = characterCount
            self.images = images
        }
    }

    enum Failure: LocalizedError, Equatable {
        case verificationRequired
        case message(String)

        var errorDescription: String? {
            switch self {
            case .verificationRequired:
                return "This site requires verification. Open the page, complete verification, then save the article."
            case .message(let text):
                return text
            }
        }
    }

    static func validatePage(_ url: URL, html: String? = nil) throws {
        guard url.host?.lowercased() == "mp.weixin.qq.com" else { return }
        let verificationRoute = url.path.lowercased().hasPrefix("/mp/") && url.path.lowercased().contains("captcha")
        let verificationBody = html.map {
            $0.range(of: #"id\s*=\s*["']js_verify["']"#, options: .regularExpression) != nil &&
            $0.range(of: #"id\s*=\s*["']js_content["']"#, options: .regularExpression) == nil
        } ?? false
        if verificationRoute || verificationBody {
            throw Failure.verificationRequired
        }
    }

    static func sharedURL(at file: URL) -> URL? {
        guard let values = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
              values.isRegularFile == true, (values.fileSize ?? Int.max) < 8_192,
              let text = try? String(contentsOf: file, encoding: .utf8), text.hasPrefix("# Shared Link\n\n<"),
              let end = text.firstIndex(of: ">"), let start = text.firstIndex(of: "<"), start < end,
              let url = URL(string: String(text[text.index(after: start)..<end])),
              ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        return url
    }

    static func articleStem(for title: String) -> String {
        var stem = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if stem.lowercased().hasSuffix(".md") {
            stem = String(stem.dropLast(3)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // Strip leading dots so titles like ".NET Guide" never become hidden dotfiles skipped by Inbox enumeration.
        while stem.hasPrefix(".") {
            stem = String(stem.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if stem.isEmpty { stem = "Saved Article" }
        // Reserve space for ".assets" (7 bytes) and collision suffixes like " (99)" within the 200-byte filename cap.
        let sanitized = ShareInbox.name(stem, maxBytes: 185)
        let visible = String(sanitized.drop(while: { $0 == "." })).trimmingCharacters(in: .whitespacesAndNewlines)
        return visible.isEmpty ? "Saved Article" : visible
    }

    static func articleFilename(for title: String) -> String {
        "\(articleStem(for: title)).md"
    }

    nonisolated static func encodeAssetPathComponent(_ component: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return component.addingPercentEncoding(withAllowedCharacters: allowed) ?? component
    }

    nonisolated static func materializeMarkdown(_ markdown: String, assetsDirectoryName: String) -> String {
        guard markdown.contains(assetPlaceholderDirectory) else { return markdown }
        let encoded = encodeAssetPathComponent(assetsDirectoryName)
        return markdown.replacingOccurrences(of: "(\(assetPlaceholderDirectory)/", with: "(\(encoded)/")
    }

    static func fetchArticle(_ url: URL) async throws -> ExtractedArticle {
        let (markdown, images) = try await fetchWithImages(url)
        return parsePreview(markdown: markdown, source: url, images: images)
    }

    static func parsePreview(markdown: String, source: URL, images: [DownloadedImage] = []) -> ExtractedArticle {
        let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        let blocks = normalized.components(separatedBy: "\n\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        var title = "Saved Article"
        var index = 0
        if index < blocks.count, blocks[index].hasPrefix("# ") {
            let raw = String(blocks[index].dropFirst(2)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !raw.isEmpty { title = unescapeInlineMarkdown(raw) }
            index += 1
        }
        if index < blocks.count, blocks[index].hasPrefix("Source: <") {
            index += 1
        }
        var byline: String?
        if index + 1 < blocks.count {
            let candidate = blocks[index]
            let isSingleLine = !candidate.contains("\n") && candidate.count <= 160
            if isSingleLine && candidate.hasPrefix("Author: ") {
                byline = unescapeInlineMarkdown(String(candidate.dropFirst("Author: ".count)))
                index += 1
            } else if isSingleLine && candidate.hasPrefix("Published: ") {
                byline = unescapeInlineMarkdown(String(candidate.dropFirst("Published: ".count)))
                index += 1
            } else {
                let isMetadataLine = isSingleLine
                    && !candidate.hasPrefix("#")
                    && !candidate.hasPrefix(">")
                    && !candidate.hasPrefix("```")
                    && !candidate.hasPrefix("~~~")
                    && !candidate.hasPrefix("- ")
                    && !candidate.hasPrefix("| ")
                    && !candidate.contains("](")
                if isMetadataLine && (candidate.contains(" · ") || candidate.range(of: #"\b\d{4}-\d{2}-\d{2}\b"#, options: .regularExpression) != nil) {
                    byline = unescapeInlineMarkdown(candidate)
                    index += 1
                }
            }
        }
        let body = blocks.dropFirst(index).joined(separator: "\n\n")
        let rawPreview = body.isEmpty ? normalized.trimmingCharacters(in: .whitespacesAndNewlines) : body
        let preview = stripAssetPlaceholders(from: rawPreview)
        return ExtractedArticle(
            title: title,
            byline: byline,
            source: source,
            bodyPreview: preview,
            markdown: markdown,
            characterCount: preview.count,
            images: images
        )
    }

    private static func stripAssetPlaceholders(from text: String) -> String {
        guard text.contains(assetPlaceholderDirectory) else { return text }
        var output = ""
        var index = text.startIndex
        while index < text.endIndex {
            if text[index] == "!" {
                let next = text.index(after: index)
                if next < text.endIndex, text[next] == "[",
                   let (alt, closeBracket) = parseBracketedAlt(in: text, openBracket: next, end: text.endIndex) {
                    let openParen = text.index(after: closeBracket)
                    let prefix = "(\(assetPlaceholderDirectory)/"
                    if openParen < text.endIndex, text[openParen...].hasPrefix(prefix),
                       let closeParen = text[text.index(openParen, offsetBy: prefix.count)...].firstIndex(of: ")") {
                        output += "[\(alt)]"
                        index = text.index(after: closeParen)
                        continue
                    }
                }
            }
            output.append(text[index])
            index = text.index(after: index)
        }
        return output
    }

    private static func parseBracketedAlt(in text: String, openBracket: String.Index, end: String.Index) -> (String, String.Index)? {
        var index = text.index(after: openBracket)
        var depth = 1
        while index < end {
            let ch = text[index]
            if ch == "\\" {
                let next = text.index(after: index)
                index = next < end ? text.index(after: next) : end
                continue
            }
            if ch == "[" { depth += 1 }
            else if ch == "]" {
                depth -= 1
                if depth == 0 {
                    return (String(text[text.index(after: openBracket)..<index]), index)
                }
            }
            index = text.index(after: index)
        }
        return nil
    }

    private static func unescapeInlineMarkdown(_ text: String) -> String {
        text.replacingOccurrences(of: #"\\([\\`*_\[\]<>])"#, with: "$1", options: .regularExpression)
    }

    static func fetch(_ url: URL) async throws -> String {
        let (html, finalURL) = try await fetchHTML(url)
        return try await extract(html: html, source: finalURL, citation: url)
    }

    static func fetchWithImages(_ url: URL) async throws -> (markdown: String, images: [DownloadedImage]) {
        let (html, finalURL) = try await fetchHTML(url)
        return try await extractWithImages(html: html, source: finalURL, citation: url)
    }

    static func extractWithImages(html: String, source: URL, citation: URL? = nil, allowShortArticle: Bool = false,
                                  cookies: [HTTPCookie] = []) async throws -> (markdown: String, images: [DownloadedImage]) {
        let markdown = try await extract(html: html, source: source, citation: citation, allowShortArticle: allowShortArticle)
        return await localizeImages(in: markdown, referer: source, cookies: cookies)
    }

    private static func fetchHTML(_ url: URL) async throws -> (html: String, finalURL: URL) {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil,
              url.user == nil, url.password == nil else { throw Failure.message("Use an HTTP or HTTPS article link.") }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 30
        configuration.httpCookieAcceptPolicy = .never
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")
        let (stream, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let finalURL = http.url, ["https", "http"].contains(finalURL.scheme?.lowercased() ?? ""),
              ["text/html", "application/xhtml+xml"].contains(http.mimeType?.lowercased() ?? "") else {
            throw Failure.message("The page did not return a readable article. Open the original link to view it.")
        }
        try validatePage(finalURL)
        guard response.expectedContentLength <= maximumBytes else { throw Failure.message("This page exceeds the 4 MiB web-import limit.") }
        var data = Data()
        let deadline = Date().addingTimeInterval(30)
        for try await byte in stream {
            data.append(byte)
            if data.count % 32_768 == 0 {
                try Task.checkCancellation()
                guard data.count <= maximumBytes, Date() < deadline else { throw Failure.message("The page was too large or took too long. The original link is kept.") }
            }
        }
        guard data.count <= maximumBytes else { throw Failure.message("This page exceeds the 4 MiB web-import limit.") }
        let encoding: String.Encoding
        if let name = response.textEncodingName {
            let value = CFStringConvertIANACharSetNameToEncoding(name as CFString)
            encoding = value == kCFStringEncodingInvalidId ? .utf8 : String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(value))
        } else { encoding = .utf8 }
        guard let html = String(data: data, encoding: encoding) ?? String(data: data, encoding: .utf8) else {
            throw Failure.message("This page's text encoding could not be read.")
        }
        return (html, finalURL)
    }

    static func localizeImages(
        in markdown: String,
        referer: URL,
        cookies: [HTTPCookie] = [],
        downloader: (@Sendable (URL, URL, [HTTPCookie]) async -> (Data, String?)?)? = nil
    ) async -> (markdown: String, images: [DownloadedImage]) {
        let matches = scanImageReferences(in: markdown)
        guard !matches.isEmpty else { return (markdown, []) }

        var uniqueURLs: [URL] = []
        var seen = Set<String>()
        for match in matches {
            if seen.insert(match.url.absoluteString).inserted, uniqueURLs.count < maximumImages {
                uniqueURLs.append(match.url)
            }
        }

        let fetchImage = downloader ?? { url, referer, cookies in
            await downloadImage(url, referer: referer, cookies: cookies)
        }
        var retainedByURL: [String: (Data, String)] = [:]
        var retainedBytes = 0
        await withTaskGroup(of: (String, (Data, String))?.self) { group in
            var next = 0
            let concurrency = min(4, uniqueURLs.count)
            for _ in 0..<concurrency {
                let target = uniqueURLs[next]
                next += 1
                group.addTask {
                    guard let (data, mime) = await fetchImage(target, referer, cookies),
                          let ext = imageExtension(for: data, mimeType: mime, url: target),
                          data.count <= maximumImageBytes else { return nil }
                    return (target.absoluteString, (data, ext))
                }
            }
            while let result = await group.next() {
                if let (key, payload) = result {
                    if retainedBytes + payload.0.count <= maximumTotalImageBytes {
                        retainedBytes += payload.0.count
                        retainedByURL[key] = payload
                    }
                }
                if retainedBytes >= maximumTotalImageBytes {
                    group.cancelAll()
                    break
                }
                if next < uniqueURLs.count {
                    let target = uniqueURLs[next]
                    next += 1
                    group.addTask {
                        guard let (data, mime) = await fetchImage(target, referer, cookies),
                              let ext = imageExtension(for: data, mimeType: mime, url: target),
                              data.count <= maximumImageBytes else { return nil }
                        return (target.absoluteString, (data, ext))
                    }
                }
            }
        }

        var images: [DownloadedImage] = []
        var filenameByURL: [String: String] = [:]
        for url in uniqueURLs {
            guard let (data, ext) = retainedByURL[url.absoluteString] else { continue }
            let filename = String(format: "image-%02d.%@", images.count + 1, ext)
            images.append(DownloadedImage(filename: filename, data: data))
            filenameByURL[url.absoluteString] = filename
        }

        var rewritten = ""
        var cursor = markdown.startIndex
        for match in matches {
            rewritten += markdown[cursor..<match.range.lowerBound]
            if let filename = filenameByURL[match.url.absoluteString] {
                rewritten += "![\(match.alt)](\(assetPlaceholderDirectory)/\(filename))"
            } else if match.insideLink {
                rewritten += match.alt
            } else {
                rewritten += "[\(match.alt)](<\(match.url.absoluteString)>)"
            }
            cursor = match.range.upperBound
        }
        rewritten += markdown[cursor...]
        return (rewritten, images)
    }

    private struct ImageReference {
        let range: Range<String.Index>
        let alt: String
        let url: URL
        let insideLink: Bool
    }

    private static func scanImageReferences(in markdown: String) -> [ImageReference] {
        var results: [ImageReference] = []
        var fence: (char: Character, length: Int, quoteDepth: Int)?
        var lineStart = markdown.startIndex
        while lineStart < markdown.endIndex {
            let lineEnd = markdown[lineStart...].firstIndex(of: "\n") ?? markdown.endIndex
            let line = markdown[lineStart..<lineEnd]
            let (depth, textStart) = quotePrefix(in: markdown, range: lineStart..<lineEnd)
            let stripped = markdown[textStart..<lineEnd]

            if let active = fence {
                if active.quoteDepth > 0 && depth < active.quoteDepth {
                    fence = nil
                } else {
                    if let close = closingFence(in: stripped), close.char == active.char && close.length >= active.length {
                        fence = nil
                    }
                    lineStart = lineEnd < markdown.endIndex ? markdown.index(after: lineEnd) : markdown.endIndex
                    continue
                }
            }
            if let open = openingFence(in: stripped) {
                fence = (open.char, open.length, depth)
                lineStart = lineEnd < markdown.endIndex ? markdown.index(after: lineEnd) : markdown.endIndex
                continue
            }

            var index = line.startIndex
            var linkDepth = 0
            while index < line.endIndex {
                let ch = markdown[index]
                if ch == "\\" {
                    let next = markdown.index(after: index)
                    index = next < line.endIndex ? markdown.index(after: next) : line.endIndex
                    continue
                }
                if ch == "`" {
                    var tickEnd = index
                    while tickEnd < line.endIndex, markdown[tickEnd] == "`" {
                        tickEnd = markdown.index(after: tickEnd)
                    }
                    let count = markdown.distance(from: index, to: tickEnd)
                    if let close = findClosingTicks(in: markdown, from: tickEnd, end: line.endIndex, count: count) {
                        index = close
                    } else {
                        index = tickEnd
                    }
                    continue
                }
                if ch == "!" {
                    let bracketStart = markdown.index(after: index)
                    if bracketStart < line.endIndex, markdown[bracketStart] == "[",
                       let parsed = parseAngleImage(in: markdown, bang: index, lineEnd: line.endIndex) {
                        results.append(ImageReference(range: parsed.range, alt: parsed.alt, url: parsed.url, insideLink: linkDepth > 0))
                        index = parsed.range.upperBound
                        continue
                    }
                }
                if ch == "[" {
                    linkDepth += 1
                } else if ch == "]" && linkDepth > 0 {
                    linkDepth -= 1
                }
                index = markdown.index(after: index)
            }
            lineStart = lineEnd < markdown.endIndex ? markdown.index(after: lineEnd) : markdown.endIndex
        }
        return results
    }

    private static func quotePrefix(in text: String, range: Range<String.Index>) -> (Int, String.Index) {
        var depth = 0
        var index = range.lowerBound
        while index < range.upperBound {
            var probe = index
            var spaces = 0
            while probe < range.upperBound, text[probe] == " ", spaces < 3 {
                probe = text.index(after: probe)
                spaces += 1
            }
            guard probe < range.upperBound, text[probe] == ">" else { break }
            depth += 1
            index = text.index(after: probe)
            if index < range.upperBound, text[index] == " " || text[index] == "\t" {
                index = text.index(after: index)
            }
        }
        return (depth, index)
    }

    private static func openingFence(in line: Substring) -> (char: Character, length: Int)? {
        var index = line.startIndex
        var spaces = 0
        while index < line.endIndex, line[index] == " ", spaces < 3 {
            index = line.index(after: index)
            spaces += 1
        }
        guard index < line.endIndex, line[index] == "`" || line[index] == "~" else { return nil }
        let char = line[index]
        var end = index
        while end < line.endIndex, line[end] == char { end = line.index(after: end) }
        let length = line.distance(from: index, to: end)
        guard length >= 3 else { return nil }
        if char == "`", line[end...].contains("`") { return nil }
        return (char, length)
    }

    private static func closingFence(in line: Substring) -> (char: Character, length: Int)? {
        guard let fence = openingFence(in: line) else { return nil }
        var index = line.startIndex
        while index < line.endIndex, line[index] == " " { index = line.index(after: index) }
        while index < line.endIndex, line[index] == fence.char { index = line.index(after: index) }
        while index < line.endIndex, line[index] == " " || line[index] == "\t" { index = line.index(after: index) }
        return index == line.endIndex ? fence : nil
    }

    private static func findClosingTicks(in text: String, from start: String.Index, end: String.Index, count: Int) -> String.Index? {
        var index = start
        while index < end {
            if text[index] == "`" {
                var runEnd = index
                while runEnd < end, text[runEnd] == "`" { runEnd = text.index(after: runEnd) }
                if text.distance(from: index, to: runEnd) == count { return runEnd }
                index = runEnd
                continue
            }
            index = text.index(after: index)
        }
        return nil
    }

    private static func parseAngleImage(in text: String, bang: String.Index, lineEnd: String.Index) -> (range: Range<String.Index>, alt: String, url: URL)? {
        let openBracket = text.index(after: bang)
        var index = text.index(after: openBracket)
        var depth = 1
        while index < lineEnd {
            let ch = text[index]
            if ch == "\\" {
                let next = text.index(after: index)
                index = next < lineEnd ? text.index(after: next) : lineEnd
                continue
            }
            if ch == "[" { depth += 1 }
            else if ch == "]" {
                depth -= 1
                if depth == 0 { break }
            }
            index = text.index(after: index)
        }
        guard depth == 0, index < lineEnd else { return nil }
        let alt = String(text[text.index(after: openBracket)..<index])
        let openParen = text.index(after: index)
        guard openParen < lineEnd, text[openParen] == "(" else { return nil }
        let angleOpen = text.index(after: openParen)
        guard angleOpen < lineEnd, text[angleOpen] == "<" else { return nil }
        let urlStart = text.index(after: angleOpen)
        guard let angleClose = text[urlStart..<lineEnd].firstIndex(of: ">") else { return nil }
        let closeParen = text.index(after: angleClose)
        guard closeParen < lineEnd, text[closeParen] == ")" else { return nil }
        let rawURL = String(text[urlStart..<angleClose])
        guard let url = URL(string: rawURL), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        return (bang..<text.index(after: closeParen), alt, url)
    }

    nonisolated static func refererHeader(for url: URL) -> String? {
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host, !host.isEmpty else { return nil }
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        components.port = url.port
        components.path = "/"
        return components.url?.absoluteString
    }

    nonisolated static func matchingCookies(_ cookies: [HTTPCookie], for url: URL, now: Date = Date()) -> [HTTPCookie] {
        guard let host = url.host?.lowercased(), !host.isEmpty else { return [] }
        let isHTTPS = url.scheme?.lowercased() == "https"
        let requestPath = url.path.isEmpty ? "/" : url.path
        return cookies.filter { cookie in
            if let expires = cookie.expiresDate, expires <= now { return false }
            if cookie.isSecure && !isHTTPS { return false }
            let domain = cookie.domain.lowercased()
            let domainMatches: Bool
            if domain.hasPrefix(".") {
                let bare = String(domain.dropFirst())
                domainMatches = host == bare || host.hasSuffix(domain)
            } else {
                domainMatches = host == domain
            }
            guard domainMatches else { return false }
            let cookiePath = cookie.path.isEmpty ? "/" : cookie.path
            if cookiePath == "/" || requestPath == cookiePath { return true }
            let prefix = cookiePath.hasSuffix("/") ? cookiePath : cookiePath + "/"
            return requestPath.hasPrefix(prefix)
        }
    }

    private nonisolated static func downloadImage(_ url: URL, referer: URL, cookies: [HTTPCookie]) async -> (Data, String?)? {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil,
              url.user == nil, url.password == nil else { return nil }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 12
        configuration.timeoutIntervalForResource = 15
        configuration.httpCookieAcceptPolicy = .never
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.setValue("image/avif,image/webp,image/png,image/jpeg,image/gif,*/*;q=0.8", forHTTPHeaderField: "Accept")
        if let originReferer = refererHeader(for: referer) {
            request.setValue(originReferer, forHTTPHeaderField: "Referer")
        }
        if !cookies.isEmpty {
            let matching = matchingCookies(cookies, for: url)
            if !matching.isEmpty {
                for (field, value) in HTTPCookie.requestHeaderFields(with: matching) {
                    request.setValue(value, forHTTPHeaderField: field)
                }
            }
        }
        do {
            let (stream, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let finalURL = http.url, ["http", "https"].contains(finalURL.scheme?.lowercased() ?? ""),
                  response.expectedContentLength <= Int64(maximumImageBytes) else { return nil }
            var data = Data()
            for try await byte in stream {
                data.append(byte)
                if data.count > maximumImageBytes { return nil }
            }
            guard !data.isEmpty else { return nil }
            return (data, http.mimeType?.lowercased())
        } catch {
            return nil
        }
    }

    nonisolated static func imageExtension(for data: Data, mimeType: String?, url: URL) -> String? {
        // Require a recognized raster file signature so mislabeled SVG/HTML responses fall back to clickable links.
        sniffImageExtension(data)
    }

    private nonisolated static func sniffImageExtension(_ data: Data) -> String? {
        let bytes = [UInt8](data.prefix(12))
        if bytes.count >= 8, bytes[0...7] == [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] { return "png" }
        if bytes.count >= 3, bytes[0] == 0xFF, bytes[1] == 0xD8, bytes[2] == 0xFF { return "jpg" }
        if bytes.count >= 6, bytes[0...2] == [0x47, 0x49, 0x46], bytes[3] == 0x38, (bytes[4] == 0x37 || bytes[4] == 0x39), bytes[5] == 0x61 { return "gif" }
        if bytes.count >= 12, bytes[0...3] == [0x52, 0x49, 0x46, 0x46], bytes[8...11] == [0x57, 0x45, 0x42, 0x50] { return "webp" }
        if bytes.count >= 2, bytes[0] == 0x42, bytes[1] == 0x4D { return "bmp" }
        if bytes.count >= 12, bytes[4...7] == [0x66, 0x74, 0x79, 0x70] {
            let brand = String(bytes: bytes[8...11], encoding: .ascii)
            if brand == "avif" || brand == "avis" { return "avif" }
        }
        return nil
    }

    static func extract(html: String, source: URL, citation: URL? = nil, allowShortArticle: Bool = false) async throws -> String {
        guard html.utf8.count <= maximumBytes,
              let scriptURL = Bundle.main.url(forResource: "web-import", withExtension: "js") else {
            throw Failure.message("The web importer is unavailable or the page is too large.")
        }
        try validatePage(source, html: html)
        let rules = try await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "FolioWebImportOffline",
            encodedContentRuleList: "[{\"trigger\":{\"url-filter\":\".*\"},\"action\":{\"type\":\"block\"}}]")
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        if let rules { configuration.userContentController.add(rules) }
        let parser = ArticleParser(configuration: configuration)
        try await parser.load()
        defer { parser.web.stopLoading(); parser.web.navigationDelegate = nil }
        try Task.checkCancellation()
        let script = try String(contentsOf: scriptURL, encoding: .utf8)
        let markdown: String = try await withCheckedThrowingContinuation { continuation in
            // ArticleParser loads only an empty offline shell, so .page avoids WebKit's
            // cross-realm ArrayBuffer TypeError in .defaultClient when using DecompressionStream.
            parser.web.callAsyncJavaScript(script + "; return globalThis.FolioWebImport(html, source, citation, allowShortArticle);",
                arguments: ["html": html, "source": source.absoluteString, "citation": (citation ?? source).absoluteString,
                            "allowShortArticle": allowShortArticle], in: nil, in: .page) { result in
                switch result {
                case .success(let value):
                    if let markdown = value as? String, markdown.utf8.count <= maximumBytes { continuation.resume(returning: markdown) }
                    else { continuation.resume(throwing: Failure.message("No readable article was found. Open the original link instead.")) }
                case .failure: continuation.resume(throwing: Failure.message("No readable article was found. Open the original link instead."))
                }
            }
        }
        return markdown
    }
}

@MainActor
private final class ArticleParser: NSObject, WKNavigationDelegate {
    let web: WKWebView
    private var ready: CheckedContinuation<Void, any Error>?
    init(configuration: WKWebViewConfiguration) {
        web = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        web.navigationDelegate = self
    }
    func load() async throws {
        try await withCheckedThrowingContinuation { continuation in
            ready = continuation
            web.loadHTMLString("<!doctype html><meta http-equiv='Content-Security-Policy' content=\"default-src 'none'\"><title>Import</title>", baseURL: nil)
        }
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { ready?.resume(); ready = nil }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { ready?.resume(throwing: error); ready = nil }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { ready?.resume(throwing: error); ready = nil }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { ready?.resume(throwing: WebArticleImporter.Failure.message("The web importer stopped. Retry the saved link.")); ready = nil }
}
