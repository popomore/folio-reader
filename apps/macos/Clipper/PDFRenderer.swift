import AppKit
import Foundation
@preconcurrency import WebKit

@MainActor
final class PDFRenderer: NSObject, WKNavigationDelegate {
    private var continuation: CheckedContinuation<Void, any Error>?

    static func render(html: String, baseURL: URL?, layout: String) async throws -> Data {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.websiteDataStore = .nonPersistent()

        let pageWidth: CGFloat = layout == "a4" ? 595.2 : 840
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: pageWidth, height: 1120), configuration: config)
        let renderer = PDFRenderer()
        webView.navigationDelegate = renderer

        try await withCheckedThrowingContinuation { continuation in
            renderer.continuation = continuation
            if webView.loadHTMLString(html, baseURL: baseURL) == nil {
                renderer.finish(CocoaError(.fileReadCorruptFile))
            }
        }

        let pdfConfig = WKPDFConfiguration()
        let data = try await webView.pdf(configuration: pdfConfig)
        guard data.starts(with: Data("%PDF-".utf8)) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return data
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        if navigationAction.navigationType == .other {
            decisionHandler(.allow)
        } else {
            decisionHandler(.cancel)
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finish(nil)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        finish(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        finish(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        finish(CocoaError(.fileReadCorruptFile))
    }

    private func finish(_ error: (any Error)?) {
        guard let continuation else { return }
        self.continuation = nil
        if let error {
            continuation.resume(throwing: error)
        } else {
            continuation.resume()
        }
    }
}
