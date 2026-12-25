import Foundation
import WebKit

@MainActor
enum WebArticleImporter {
    static let maximumBytes = 4 * 1_024 * 1_024

    struct ExtractedArticle: Sendable, Equatable {
        let title: String
        let byline: String?
        let source: URL
        let bodyPreview: String
        let markdown: String
        let characterCount: Int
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

    static func fetchArticle(_ url: URL) async throws -> ExtractedArticle {
        let markdown = try await fetch(url)
        return parsePreview(markdown: markdown, source: url)
    }

    static func parsePreview(markdown: String, source: URL) -> ExtractedArticle {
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
        let preview = body.isEmpty ? normalized.trimmingCharacters(in: .whitespacesAndNewlines) : body
        return ExtractedArticle(
            title: title,
            byline: byline,
            source: source,
            bodyPreview: preview,
            markdown: markdown,
            characterCount: preview.count
        )
    }

    private static func unescapeInlineMarkdown(_ text: String) -> String {
        text.replacingOccurrences(of: #"\\([\\`*_\[\]<>])"#, with: "$1", options: .regularExpression)
    }

    static func fetch(_ url: URL) async throws -> String {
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
        return try await extract(html: html, source: finalURL, citation: url)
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
