import Observation
import SwiftUI
import WebKit

@MainActor @Observable
final class WebImportPage: NSObject, WKNavigationDelegate {
    let source: URL
    let web: WKWebView
    private(set) var loading = false
    private(set) var hasPage = false
    private(set) var host: String
    var error: String?

    init(source: URL) {
        self.source = source
        host = source.host ?? "Web Page"
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        web = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        web.navigationDelegate = self
        web.allowsBackForwardNavigationGestures = true
    }

    func load() {
        guard ["http", "https"].contains(source.scheme?.lowercased() ?? ""), source.user == nil, source.password == nil else {
            error = "Use an HTTP or HTTPS article link."
            return
        }
        error = nil
        web.load(URLRequest(url: source, timeoutInterval: 30))
    }

    func article() async throws -> String {
        guard hasPage, !loading else { throw CoreError(message: "Wait for the article to finish loading.") }
        let documentURL = web.url ?? source
        try WebArticleImporter.validatePage(documentURL)
        let capture: (String, String?) = try await withCheckedThrowingContinuation { continuation in
            let script = """
                const html = document.documentElement.outerHTML;
                if (html.length > limit || new TextEncoder().encode(html).byteLength > limit) return {tooLarge: true};
                return {html, base: document.baseURI};
                """
            web.callAsyncJavaScript(script, arguments: ["limit": WebArticleImporter.maximumBytes], in: nil, in: .defaultClient) { result in
                switch result {
                case .success(let value):
                    let result = value as? [String: Any]
                    if result?["tooLarge"] as? Bool == true { continuation.resume(throwing: CoreError(message: "This page exceeds the 4 MiB web-import limit.")) }
                    else if let html = result?["html"] as? String { continuation.resume(returning: (html, result?["base"] as? String)) }
                    else { continuation.resume(throwing: CoreError(message: "This page could not be read. Reload it and try again.")) }
                case .failure(let error): continuation.resume(throwing: error)
                }
            }
        }
        try Task.checkCancellation()
        guard !loading, hasPage, (web.url ?? source) == documentURL else {
            throw CoreError(message: "The page changed while importing. Wait for it to finish loading and try again.")
        }
        let base = capture.1.flatMap(URL.init(string:)).flatMap { ["http", "https"].contains($0.scheme?.lowercased() ?? "") ? $0 : nil } ?? documentURL
        try WebArticleImporter.validatePage(documentURL, html: capture.0)
        return try await WebArticleImporter.extract(html: capture.0, source: base, citation: source)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        loading = true
        hasPage = false
        error = nil
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loading = false
        hasPage = true
        host = webView.url?.host ?? source.host ?? "Web Page"
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { failed(error) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { failed(error) }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        loading = false
        hasPage = false
        error = "The page stopped. Reload it to try again."
    }
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let scheme = navigationAction.request.url?.scheme?.lowercased(), ["https", "http", "about"].contains(scheme) else { return .cancel }
        return .allow
    }
    private func failed(_ failure: any Error) {
        loading = false
        hasPage = false
        error = "The page could not be loaded. Check your connection and reload it."
    }
}

struct WebArticleImportView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var page: WebImportPage
    @State private var saving = false
    @State private var task: Task<Void, Never>?
    let save: (String) throws -> Void

    init(source: URL, save: @escaping (String) throws -> Void) {
        _page = State(initialValue: WebImportPage(source: source))
        self.save = save
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack {
                    Label(page.host, systemImage: "globe").font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength: 8)
                    Button("Reload Page", systemImage: "arrow.clockwise") { page.load() }
                        .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44).disabled(page.loading || saving)
                }.padding(.leading, 16).padding(.trailing, 8).background(.bar)
                if page.loading { ProgressView().frame(maxWidth: .infinity).padding(8) }
                PageView(web: page.web)
                VStack(alignment: .leading, spacing: 8) {
                    Text(page.error ?? "Once the article is visible, choose Save Article.")
                        .font(.footnote).foregroundStyle(.secondary)
                    if saving { HStack { ProgressView(); Text("Saving Article…") }.font(.footnote) }
                }.padding().frame(maxWidth: .infinity, alignment: .leading).background(.bar)
            }
            .navigationTitle("Import Article")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItemGroup(placement: .confirmationAction) {
                    Button("Save Article") {
                        saving = true
                        page.error = nil
                        task = Task {
                            defer { saving = false }
                            do {
                                let markdown = try await page.article()
                                try Task.checkCancellation()
                                try save(markdown)
                                dismiss()
                            } catch is CancellationError { }
                            catch { page.error = error.localizedDescription }
                        }
                    }.disabled(page.loading || !page.hasPage || saving)
                }
            }
            .task { page.load() }
            .onDisappear { task?.cancel(); page.web.stopLoading() }
        }
    }
}

private struct PageView: UIViewRepresentable {
    let web: WKWebView
    func makeUIView(context: Context) -> WKWebView { web }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
