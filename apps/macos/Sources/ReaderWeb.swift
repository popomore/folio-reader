import AppKit
import CoreText
import SwiftUI
import WebKit

@MainActor
enum InstalledFonts {
    static let proseFamilies: [String] = {
        NSFontManager.shared.availableFontFamilies
            .filter { !$0.hasPrefix(".") }
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }()

    static let monoFamilies: [String] = {
        let manager = NSFontManager.shared
        return proseFamilies.filter { family in
            guard let font = NSFont(name: family, size: 13)
                ?? manager.font(withFamily: family, traits: [], weight: 5, size: 13) else { return false }
            return font.isFixedPitch || font.fontDescriptor.symbolicTraits.contains(.monoSpace)
        }
    }()
}

@MainActor
final class UserFontRegistry {
    static let shared = UserFontRegistry()
    private var filesByID: [String: URL] = [:]
    private var idsByPath: [String: String] = [:]

    struct ResolvedFonts {
        let prose: String?
        let code: String?
        let css: String

        var jsValue: [String: Any] {
            var dict: [String: Any] = ["css": css]
            if let prose { dict["prose"] = prose }
            if let code { dict["code"] = code }
            return dict
        }
    }

    func fileURL(for id: String) -> URL? { filesByID[id] }

    func resolve(proseFamily: String?, codeFamily: String?, blockFamily: String?) -> ResolvedFonts {
        var rules: [String] = []
        let prose = proseFamily.flatMap { resolveFamily($0, alias: "FolioUserProse", fallback: "var(--body-font)", rules: &rules) }
        let code = codeFamily.flatMap { resolveFamily($0, alias: "FolioUserCode", fallback: "var(--code-font)", rules: &rules) }
        if let blockFamily, let block = resolveFamily(blockFamily, alias: "FolioUserBlock", fallback: "var(--code-font)", rules: &rules) {
            rules.append(":root { --block-font: \(block) }")
        }
        return ResolvedFonts(prose: prose, code: code, css: rules.joined(separator: "\n"))
    }

    private func resolveFamily(_ raw: String, alias: String, fallback: String, rules: inout [String]) -> String? {
        let family = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !family.isEmpty, InstalledFonts.proseFamilies.contains(family) else { return nil }
        let escaped = family.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let descriptor = CTFontDescriptorCreateWithAttributes([kCTFontFamilyNameAttribute: family] as CFDictionary)
        let matches = (CTFontDescriptorCreateMatchingFontDescriptors(descriptor, nil) as? [CTFontDescriptor]) ?? []
        var addedFace = false
        var seenKey = Set<String>()
        for match in matches {
            guard let url = CTFontDescriptorCopyAttribute(match, kCTFontURLAttribute) as? URL else { continue }
            let ext = url.pathExtension.lowercased()
            guard let format = cssFormat(for: ext), !url.path.hasPrefix("/System/Library/Fonts/") else { continue }
            let traits = CTFontDescriptorCopyAttribute(match, kCTFontTraitsAttribute) as? [CFString: Any] ?? [:]
            let symbolic = (traits[kCTFontSymbolicTrait] as? UInt32).map(CTFontSymbolicTraits.init(rawValue:)) ?? []
            let slant = (traits[kCTFontSlantTrait] as? Double) ?? 0
            let isItalic = symbolic.contains(.traitItalic) || slant > 0.05
            let weightTrait = (traits[kCTFontWeightTrait] as? Double) ?? 0
            let weight = cssWeight(for: weightTrait)
            let dedup = "\(weight)-\(isItalic ? "i" : "n")"
            guard seenKey.insert(dedup).inserted else { continue }
            let id = register(url: url)
            rules.append("""
                @font-face {
                  font-family: "\(alias)";
                  src: url("folio://reader/user-fonts/\(id)") format("\(format)");
                  font-weight: \(weight);
                  font-style: \(isItalic ? "italic" : "normal");
                  font-display: swap;
                }
                """)
            addedFace = true
        }
        if addedFace {
            return "\"\(alias)\", \"\(escaped)\", \(fallback)"
        }
        return "\"\(escaped)\", \(fallback)"
    }

    private func register(url: URL) -> String {
        if let existing = idsByPath[url.path] { return existing }
        let ext = url.pathExtension.lowercased()
        let id = "u\(filesByID.count).\(ext)"
        idsByPath[url.path] = id
        filesByID[id] = url
        return id
    }

    private func cssFormat(for ext: String) -> String? {
        switch ext {
        case "woff2": "woff2"
        case "woff": "woff"
        case "ttf": "truetype"
        case "otf": "opentype"
        default: nil
        }
    }

    private func cssWeight(for trait: Double) -> Int {
        switch trait {
        case ..<(-0.5): 200
        case ..<(-0.2): 300
        case ..<0.15: 400
        case ..<0.32: 500
        case ..<0.5: 600
        case ..<0.7: 700
        default: 800
        }
    }
}

struct ReaderWeb: NSViewRepresentable {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var tab: ReaderTab
    let follow: (URL) -> Void
    let root: URL
    let path: String
    let page: ReaderPage
    let appearance: Appearance
    let theme: FolioTheme

    func makeCoordinator() -> Coordinator {
        Coordinator(tab: tab, root: root, follow: follow)
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        page.configure(config)
        config.setURLSchemeHandler(context.coordinator, forURLScheme: "folio")
        config.userContentController.add(context.coordinator, name: "folioScroll")
        config.userContentController.add(context.coordinator, name: "folioReading")
        config.userContentController.addUserScript(WKUserScript(source: CloudReadingScript.tracking,
            injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        if !page.isHTML { view.setValue(false, forKey: "drawsBackground") }
        context.coordinator.view = view
        tab.web = context.coordinator
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        context.coordinator.update(root: root, path: path, page: page, appearance: appearance,
                                   colorScheme: colorScheme, theme: theme)
    }

    static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) {
        coordinator.tab?.speech.detach(view)
        view.configuration.userContentController.removeScriptMessageHandler(forName: "folioScroll")
        view.configuration.userContentController.removeScriptMessageHandler(forName: "folioReading")
        if coordinator.tab?.web === coordinator {
            coordinator.tab?.web = nil
        }
    }

    @MainActor
    final class Coordinator: NSObject, WKURLSchemeHandler, WKNavigationDelegate, WKScriptMessageHandler {
        weak var tab: ReaderTab?
        let follow: (URL) -> Void
        weak var view: WKWebView?
        private var root: URL
        private var path = ""
        private var page: ReaderPage?
        private var documentURL: URL?
        private var appearance: Appearance?
        private var theme = FolioTheme.system
        private var colorScheme: ColorScheme = .light
        private var webColorScheme: String { colorScheme == .dark ? "dark" : "light" }
        private var pending = true
        private var headingID: String?
        private var navigation: WKNavigation?

        init(tab: ReaderTab, root: URL, follow: @escaping (URL) -> Void) {
            self.tab = tab
            self.root = root
            self.follow = follow
        }

        func update(root: URL, path: String, page: ReaderPage, appearance: Appearance, colorScheme: ColorScheme, theme: FolioTheme) {
            let change = self.appearance != appearance || self.colorScheme != colorScheme || self.theme != theme
            self.appearance = appearance
            self.colorScheme = colorScheme
            self.theme = theme
            if self.root != root || self.path != path || self.page != page {
                if let view { tab?.speech.detach(view) }
                self.root = root
                self.path = path
                self.page = page
                pending = true
                headingID = tab?.pendingFragment
                tab?.pendingFragment = nil
                let url = page.url(for: path)
                documentURL = url
                navigation = view?.load(URLRequest(url: url))
            } else if change && !pending {
                applyAppearance()
            }
        }

        func heading(_ id: String) {
            if pending {
                headingID = id
            } else {
                view?.callAsyncJavaScript("window.folioHeading(id)", arguments: ["id": id], in: nil, in: .page)
            }
        }

        func find(_ query: String, backwards: Bool = false) {
            guard let view, !query.isEmpty else { return }
            let config = WKFindConfiguration()
            config.backwards = backwards
            config.wraps = true
            view.find(query, configuration: config) { result in
                if !result.matchFound { NSSound.beep() }
            }
        }

        private func effectiveFonts(for appearance: Appearance) -> UserFontRegistry.ResolvedFonts {
            let prose = appearance.proseFont.trimmingCharacters(in: .whitespacesAndNewlines)
            let code = appearance.codeFont.trimmingCharacters(in: .whitespacesAndNewlines)
            return UserFontRegistry.shared.resolve(
                proseFamily: prose.isEmpty ? theme.typography.proseFont : prose,
                codeFamily: code.isEmpty ? theme.typography.codeFont : code,
                blockFamily: code.isEmpty ? theme.typography.block : code
            )
        }

        private func applyAppearance() {
            guard let appearance, page?.isHTML == false else { return }
            let fonts = effectiveFonts(for: appearance)
            view?.callAsyncJavaScript("window.folioAppearance(scheme, size, width, font, colors, fonts)", arguments: [
                "scheme": webColorScheme, "size": appearance.size, "width": appearance.width,
                "font": appearance.fontStyle.rawValue,
                "colors": theme.readerVariables,
                "fonts": fonts.jsValue,
            ], in: nil, in: .page)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard navigation == self.navigation else { return }
            pending = false
            tab?.speech.page = webView
            applyAppearance()
            if let headingID {
                self.headingID = nil
                heading(headingID)
            } else if let y = tab?.scrollOffset, y > 0 {
                webView.callAsyncJavaScript("window.folioScrollTo(y)", arguments: ["y": y], in: nil, in: .page)
            } else if let position = tab?.resumePosition {
                tab?.resumePosition = nil
                webView.callAsyncJavaScript("window.folioResumeReading(position, sameRevision)",
                    arguments: CloudReadingScript.arguments(position, revision: tab?.document?.revision), in: nil, in: .page)
            }
            webView.callAsyncJavaScript("window.webkit.messageHandlers.folioReading.postMessage(window.folioReadingLocation())",
                arguments: [:], in: nil, in: .page)
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            if !pending, message.frameInfo.isMainFrame, message.name == "folioReading",
               let position = CloudReadingScript.position(message.body, revision: tab?.document?.revision) {
                tab?.updateReadingPosition(position)
                return
            }
            if !pending, message.frameInfo.isMainFrame, let offset = message.body as? Double, offset.isFinite {
                tab?.scrollOffset = max(0, offset)
            }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            if navigation == self.navigation && (error as NSError).code != NSURLErrorCancelled {
                tab?.loadError = error.localizedDescription
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let url = action.request.url else { return .cancel }
            if ReaderPage.allowsNavigation(action, documentURL: documentURL) { return .allow }
            if action.navigationType == .linkActivated {
                if url.scheme == "folio", url.host == "files" {
                    follow(url)
                } else if ["https", "http", "mailto"].contains(url.scheme ?? "") {
                    NSWorkspace.shared.open(url)
                }
            }
            return .cancel
        }

        func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
            guard let url = task.request.url else {
                task.didFailWithError(URLError(.badURL))
                return
            }
            do {
                let (data, mime) = try resource(url)
                let response = URLResponse(url: url, mimeType: mime, expectedContentLength: data.count,
                                           textEncodingName: mime.hasPrefix("text/") ? "utf-8" : nil)
                task.didReceive(response)
                task.didReceive(data)
                task.didFinish()
            } catch {
                task.didFailWithError(error)
            }
        }

        func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}

        private func resource(_ url: URL) throws -> (Data, String) {
            if url == documentURL, let page {
                return (try page.data(fragment: fragmentPage), "text/html")
            }
            switch (url.host, url.path) {
            case ("reader", "/reader.css"), ("reader", "/reader.js"), ("reader", "/page.js"):
                guard let resource = Bundle.main.url(forResource: url.deletingPathExtension().lastPathComponent,
                                                     withExtension: url.pathExtension)
                else { throw URLError(.fileDoesNotExist) }
                return (try Data(contentsOf: resource), url.pathExtension == "css" ? "text/css" : "text/javascript")
            case ("reader", let p) where p.hasPrefix("/fonts/"):
                let name = String(p.dropFirst("/fonts/".count))
                guard !name.contains("/"), !name.contains(".."),
                      let resource = Bundle.main.url(forResource: (name as NSString).deletingPathExtension,
                                                     withExtension: (name as NSString).pathExtension,
                                                     subdirectory: "Fonts")
                else { throw URLError(.fileDoesNotExist) }
                return (try Data(contentsOf: resource), "font/woff2")
            case ("reader", let p) where p.hasPrefix("/user-fonts/"):
                let id = String(p.dropFirst("/user-fonts/".count))
                guard let file = UserFontRegistry.shared.fileURL(for: id) else { throw URLError(.fileDoesNotExist) }
                let mime: String = switch file.pathExtension.lowercased() {
                case "woff2": "font/woff2"
                case "woff": "font/woff"
                case "otf": "font/otf"
                default: "font/ttf"
                }
                return (try Data(contentsOf: file), mime)
            case ("files", _):
                let relative = String(url.path.dropFirst())
                guard let resource = Core.file(relative, in: root) else { throw URLError(.noPermissionsToReadFile) }
                return try ReaderPage.resource(at: resource, forHTML: page?.isHTML == true)
            default:
                throw URLError(.unsupportedURL)
            }
        }

        private func fragmentPage(_ html: String) -> String {
            var base = URLComponents()
            base.scheme = "folio"
            base.host = "files"
            let folder = path.split(separator: "/").dropLast().joined(separator: "/")
            base.path = folder.isEmpty ? "/" : "/\(folder)/"
            let escapedBase = (base.url?.absoluteString ?? "folio://files/")
                .replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "\"", with: "&quot;")
            let a = appearance ?? Appearance()
            let fonts = effectiveFonts(for: a)
            let widthEm = a.width / 16.0
            let proseScale = a.fontStyle == .editorial ? 1.06 : 1.0
            var customFontDecls = ""
            if let prose = fonts.prose { customFontDecls += "--custom-prose-font:\(prose);" }
            if let code = fonts.code { customFontDecls += "--custom-code-font:\(code);" }
            customFontDecls = customFontDecls.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "\"", with: "&quot;")
            let userFontStyle = fonts.css.isEmpty ? "" : "<style id=\"folio-user-fonts\">\(fonts.css)</style>"
            let charts = html.contains("language-mermaid") || html.contains("language-vega-lite")
            let scripts = charts
                ? "<script defer src=\"folio://reader/reader.js\"></script>"
                : ""
            return """
            <!doctype html>
            <html data-color-scheme="\(webColorScheme)" data-font="\(a.fontStyle.rawValue)" data-serif="\(a.fontStyle.isSerif)" style="--text-size:\(a.size)px;--reading-width:\(widthEm * a.size * proseScale)px;\(theme.readerDeclarations)\(customFontDecls)">
            <head>
            <meta charset="utf-8">
            <meta name="viewport" content="width=device-width, initial-scale=1">
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src folio://reader; style-src folio://reader 'unsafe-inline'; font-src folio://reader; img-src folio://files; base-uri folio://files">
            <base href="\(escapedBase)">
            <link rel="stylesheet" href="folio://reader/reader.css">
            <style>
            pre:not(.plain) {
              background: var(--block-background, var(--inset));
              color: var(--block-foreground, var(--ink));
              border-color: var(--block-border, var(--line-muted));
              font-family: var(--block-font, var(--code-font));
            }
            pre:not(.plain) code { font-family: inherit; }
            pre:not(.plain) .code-line-number::before { color: var(--block-foreground, var(--muted)); }
            </style>
            \(userFontStyle)
            <script defer src="folio://reader/page.js"></script>
            \(scripts)
            </head>
            <body><article>\(html)</article></body>
            </html>
            """
        }
    }
}
