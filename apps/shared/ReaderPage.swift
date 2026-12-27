import Foundation
import WebKit

extension Document {
    var readerPage: ReaderPage? {
        // EPUB chapters provide only a sanitized fragment, never a standalone source.
        if kind == .html, let source { return .html(source) }
        return preview.map(ReaderPage.fragment)
    }
}

enum ReaderPage: Equatable, Sendable {
    case fragment(Document.Preview)
    case html(String)

    var headings: [Heading] {
        if case .fragment(let preview) = self { return preview.headings }
        return []
    }

    var isHTML: Bool {
        if case .html = self { return true }
        return false
    }

    func url(for path: String) -> URL {
        guard isHTML else { return URL(string: "folio://reader/index.html")! }
        // Keep the document and its assets on one origin. WebKit resolves each
        // stylesheet's imports and url() references relative to that stylesheet.
        var parts = URLComponents()
        parts.scheme = "folio"
        parts.host = "files"
        parts.path = "/" + path
        return parts.url!
    }

    @MainActor
    static func allowsNavigation(_ action: WKNavigationAction, documentURL: URL?) -> Bool {
        guard let documentURL, let url = action.request.url, action.targetFrame?.isMainFrame == true else {
            return false
        }
        if action.navigationType == .other { return url == documentURL }
        // Leave same-page anchors in WebKit, including CSS :target behavior.
        guard action.navigationType == .linkActivated, documentURL.host == "files",
              var target = URLComponents(url: url, resolvingAgainstBaseURL: false), target.fragment != nil
        else { return false }
        target.fragment = nil
        return target.url == documentURL
    }

    private static let htmlRenderer = Bundle.main.url(forResource: "static-html", withExtension: "js")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }

    @MainActor
    func configure(_ configuration: WKWebViewConfiguration) {
        guard isHTML else { return }
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        if let script = Self.htmlRenderer {
            configuration.userContentController.addUserScript(
                WKUserScript(source: script, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        }
    }

    func data(fragment: (String) -> String) throws -> Data {
        switch self {
        case .fragment(let preview):
            return Data(fragment(preview.html).utf8)
        case .html(let source):
            guard Self.htmlRenderer != nil else { throw URLError(.fileDoesNotExist) }
            // Keep author markup inert until the bundled user script sanitizes it.
            let escaped = source.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
            return Data("""
            <!doctype html>
            <html><head>
            <meta charset="utf-8">
            <meta name="viewport" content="width=device-width, initial-scale=1">
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline' folio://files; img-src folio://files data:; font-src folio://files data:; base-uri 'none'; form-action 'none'">
            </head><body><template>\(escaped)</template></body></html>
            """.utf8)
        }
    }

    // Call only after resolving the file within the selected folder and, on
    // iOS, rechecking the coordinated URL.
    static func resource(at file: URL, forHTML: Bool) throws -> (Data, String) {
        let mime: String
        switch file.pathExtension.lowercased() {
        case "png": mime = "image/png"
        case "jpg", "jpeg": mime = "image/jpeg"
        case "gif": mime = "image/gif"
        case "webp": mime = "image/webp"
        case "avif": mime = "image/avif"
        case "bmp": mime = "image/bmp"
        case "svg": mime = "image/svg+xml"
        case "css" where forHTML: mime = "text/css"
        case "woff" where forHTML: mime = "font/woff"
        case "woff2" where forHTML: mime = "font/woff2"
        case "ttf" where forHTML: mime = "font/ttf"
        case "otf" where forHTML: mime = "font/otf"
        default: throw URLError(.noPermissionsToReadFile)
        }
        let values = try file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, let size = values.fileSize, size <= 24 * 1024 * 1024 else {
            throw URLError(.dataLengthExceedsMaximum)
        }
        return (try Data(contentsOf: file), mime)
    }
}
