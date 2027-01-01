import SwiftUI
import WebKit

struct HeadingTarget: Equatable {
    let id = UUID()
    let fragment: String
}

struct ReaderWeb: UIViewRepresentable {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.folioColorPalette) private var colorPalette
    let access: FolderAccess
    let path: String
    let page: ReaderPage
    let size: Double
    let fontStyle: ReaderFontStyle
    let heading: HeadingTarget?
    @Binding var error: String?
    let follow: (String, String?) -> Void
    var initialPosition: CloudPosition? = nil
    var revision: String? = nil
    var positionChanged: (CloudPosition) -> Void = { _ in }
    var speech: ReadAloud?
    var onFindAvailable: ((UIFindInteraction) -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator(owner: self) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        page.configure(configuration)
        configuration.setURLSchemeHandler(context.coordinator, forURLScheme: "folio")
        configuration.userContentController.add(context.coordinator, name: "folioScroll")
        configuration.userContentController.add(context.coordinator, name: "folioReading")
        configuration.userContentController.addUserScript(WKUserScript(source: CloudReadingScript.tracking,
            injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        if !page.isHTML {
            view.isOpaque = false
            view.backgroundColor = FolioPalette.paperUIColor
            view.scrollView.backgroundColor = FolioPalette.paperUIColor
        }
        view.allowsLinkPreview = false
        view.isFindInteractionEnabled = onFindAvailable != nil
        view.accessibilityIdentifier = "document-preview"
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        context.coordinator.update(self, in: view)
    }

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        coordinator.owner.speech?.detach(view)
        view.findInteraction?.dismissFindNavigator()
        view.configuration.userContentController.removeScriptMessageHandler(forName: "folioScroll")
        view.configuration.userContentController.removeScriptMessageHandler(forName: "folioReading")
        view.stopLoading()
        coordinator.cancel()
    }

    @MainActor
    final class Coordinator: NSObject, WKURLSchemeHandler, WKNavigationDelegate, WKScriptMessageHandler {
        var owner: ReaderWeb
        private var documentURL: URL?
        private var navigation: WKNavigation?
        private var style = ""
        private var heading: HeadingTarget?
        private var ready = false
        private(set) var scroll: Double = 0
        private var tasks: [ObjectIdentifier: Task<Void, Never>] = [:]

        init(owner: ReaderWeb) { self.owner = owner }

        func update(_ owner: ReaderWeb, in view: WKWebView) {
            let url = owner.page.url(for: owner.path)
            let reload = documentURL != url || self.owner.page != owner.page ||
                self.owner.path != owner.path || self.owner.access.root != owner.access.root
            self.owner = owner
            if reload {
                owner.speech?.detach(view)
                documentURL = url
                ready = false
                navigation = view.load(URLRequest(url: url))
            } else if ready {
                appearance(in: view)
                navigateHeading(in: view)
            }
        }

        private var scheme: String { owner.colorScheme == .dark ? "dark" : "light" }

        private var theme: FolioTheme {
            let mode: ThemeMode = scheme == "dark" ? .dark : .light
            guard let url = try? FolioTheme.bundledURL(for: mode, in: .main), let theme = try? FolioTheme.read(url) else {
                return .system
            }
            return theme
        }

        private func readerColors() -> [String: String] {
            var colors = theme.readerVariables
            if scheme == "light", owner.colorPalette == .slate {
                colors["--paper"] = "#fcfcfd"
                colors["--ink"] = "#1c2129"
                colors["--muted"] = "#5a6373"
                colors["--line"] = "#dde2ea"
                colors["--line-muted"] = "#e8edf5"
                colors["--inset"] = "#f3f5f9"
                colors["--inline-code"] = "#33589214"
                colors["--link"] = "#335892"
            }
            return colors
        }

        private func appearance(in view: WKWebView) {
            guard !owner.page.isHTML else { return }
            let next = "\(scheme)/\(owner.colorPalette.rawValue)/\(owner.size)/\(owner.fontStyle.rawValue)"
            guard style != next else { return }
            style = next
            view.backgroundColor = FolioPalette.paperUIColor
            view.scrollView.backgroundColor = FolioPalette.paperUIColor
            view.callAsyncJavaScript("window.folioAppearance(scheme, size, 700, font, colors)", arguments: [
                "scheme": scheme, "size": owner.size, "font": owner.fontStyle.rawValue, "colors": readerColors()
            ], in: nil, in: .page)
        }

        private func navigateHeading(in view: WKWebView) {
            guard let target = owner.heading, target != heading else { return }
            heading = target
            view.callAsyncJavaScript("window.folioHeading(id)", arguments: ["id": target.fragment], in: nil, in: .page)
        }

        func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) {
            guard navigation == self.navigation else { return }
            owner.speech?.page = view
            if let interaction = view.findInteraction { owner.onFindAvailable?(interaction) }
            ready = true
            style = ""
            appearance(in: view)
            let headingPending = owner.heading != nil && owner.heading != heading
            navigateHeading(in: view)
            if !headingPending, scroll > 0 {
                view.callAsyncJavaScript("window.folioScrollTo(y)", arguments: ["y": scroll], in: nil, in: .page)
            } else if !headingPending, let position = owner.initialPosition {
                view.callAsyncJavaScript("window.folioResumeReading(position, sameRevision)",
                    arguments: CloudReadingScript.arguments(position, revision: owner.revision), in: nil, in: .page)
            }
            view.callAsyncJavaScript("window.webkit.messageHandlers.folioReading.postMessage(window.folioReadingLocation())",
                arguments: [:], in: nil, in: .page)
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            if ready, message.frameInfo.isMainFrame, message.name == "folioReading",
               let position = CloudReadingScript.position(message.body, revision: owner.revision) {
                owner.positionChanged(position)
                return
            }
            if ready, message.frameInfo.isMainFrame, let y = message.body as? Double, y.isFinite {
                scroll = max(0, y)
            }
        }

        func webView(_ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            if (error as NSError).code != NSURLErrorCancelled { owner.error = error.localizedDescription }
        }

        func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let url = action.request.url else { return .cancel }
            if ReaderPage.allowsNavigation(action, documentURL: documentURL) { return .allow }
            if action.navigationType == .linkActivated {
                if url.scheme == "folio", url.host == "files" {
                    let relative = String(url.path.dropFirst())
                    if (try? WorkspaceIO.file(relative, in: owner.access)) != nil {
                        owner.follow(relative, URLComponents(url: url, resolvingAgainstBaseURL: false)?.fragment)
                    }
                } else if ["http", "https", "mailto"].contains(url.scheme ?? "") {
                    await UIApplication.shared.open(url)
                }
            }
            return .cancel
        }

        func webView(_ view: WKWebView, start task: any WKURLSchemeTask) {
            let id = ObjectIdentifier(task)
            tasks[id] = Task {
                defer { tasks[id] = nil }
                do {
                    guard let url = task.request.url else { throw URLError(.badURL) }
                    let (data, mime) = try await resource(url)
                    guard !Task.isCancelled else { return }
                    task.didReceive(URLResponse(url: url, mimeType: mime, expectedContentLength: data.count,
                                                textEncodingName: mime.hasPrefix("text/") ? "utf-8" : nil))
                    task.didReceive(data)
                    task.didFinish()
                } catch {
                    if !Task.isCancelled { task.didFailWithError(error) }
                }
            }
        }

        func webView(_ view: WKWebView, stop task: any WKURLSchemeTask) {
            tasks.removeValue(forKey: ObjectIdentifier(task))?.cancel()
        }

        func cancel() {
            for task in tasks.values { task.cancel() }
            tasks.removeAll()
        }

        private func resource(_ url: URL) async throws -> (Data, String) {
            if url == documentURL { return (try owner.page.data(fragment: fragmentPage), "text/html") }
            if url.host == "reader", ["/reader.css", "/reader.js", "/page.js"].contains(url.path) {
                guard let file = Bundle.main.url(forResource: url.deletingPathExtension().lastPathComponent,
                                                 withExtension: url.pathExtension) else { throw URLError(.fileDoesNotExist) }
                let data = try await Task.detached { try Data(contentsOf: file) }.value
                return (data, url.pathExtension == "css" ? "text/css" : "text/javascript")
            }
            if url.host == "reader", url.path.hasPrefix("/fonts/") {
                let name = String(url.path.dropFirst("/fonts/".count))
                guard !name.contains("/"), !name.contains(".."),
                      let file = Bundle.main.url(forResource: (name as NSString).deletingPathExtension,
                                                 withExtension: (name as NSString).pathExtension,
                                                 subdirectory: "Fonts") else { throw URLError(.fileDoesNotExist) }
                let data = try await Task.detached { try Data(contentsOf: file) }.value
                return (data, "font/woff2")
            }
            if url.host == "files" {
                let access = owner.access
                let html = owner.page.isHTML
                return try await Task.detached {
                    try WorkspaceIO.readerResource(String(url.path.dropFirst()), access: access, forHTML: html)
                }.value
            }
            throw URLError(.unsupportedURL)
        }

        private func fragmentPage(_ html: String) -> String {
            var base = URLComponents()
            base.scheme = "folio"
            base.host = "files"
            let folder = owner.path.split(separator: "/").dropLast().joined(separator: "/")
            base.path = folder.isEmpty ? "/" : "/\(folder)/"
            let escapedBase = (base.url?.absoluteString ?? "folio://files/")
                .replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;")
            let widthEm = 700.0 / 16.0
            let proseScale = owner.fontStyle == .editorial ? 1.06 : 1.0
            let charts = html.contains("language-mermaid") || html.contains("language-vega-lite")
            return """
            <!doctype html>
            <html data-color-scheme="\(scheme)" data-font="\(owner.fontStyle.rawValue)" data-serif="\(owner.fontStyle.isSerif)" style="--text-size:\(owner.size)px;--reading-width:\(widthEm * owner.size * proseScale)px;\(theme.readerDeclarations)">
            <head>
            <meta charset="utf-8">
            <meta name="viewport" content="width=device-width, initial-scale=1">
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src folio://reader; style-src folio://reader 'unsafe-inline'; font-src folio://reader; img-src folio://files; base-uri folio://files">
            <base href="\(escapedBase)">
            <link rel="stylesheet" href="folio://reader/reader.css">
            <script defer src="folio://reader/page.js"></script>
            \(charts ? "<script defer src=\"folio://reader/reader.js\"></script>" : "")
            <title>\(owner.path.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;"))</title>
            </head>
            <body><article>\(html)</article></body>
            </html>
            """
        }
    }
}
