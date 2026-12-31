import AppKit
import CoreGraphics
import Foundation
@preconcurrency import WebKit

@MainActor
final class PDFRenderer: NSObject, WKNavigationDelegate {
    private static let a4Width: CGFloat = 595.2
    private static let a4Height: CGFloat = 841.8
    private static let a4Margin: CGFloat = 36

    private var continuation: CheckedContinuation<Void, any Error>?

    static func render(html: String, baseURL: URL?, layout: String) async throws -> Data {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.websiteDataStore = .nonPersistent()

        let isA4 = layout == "a4"
        let contentWidth: CGFloat = isA4 ? (a4Width - 2 * a4Margin) : 840
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: contentWidth, height: 1120), configuration: config)
        let renderer = PDFRenderer()
        webView.navigationDelegate = renderer

        try await withCheckedThrowingContinuation { continuation in
            renderer.continuation = continuation
            if webView.loadHTMLString(html, baseURL: baseURL) == nil {
                renderer.finish(CocoaError(.fileReadCorruptFile))
            }
        }

        let rawPDF = try await webView.pdf(configuration: WKPDFConfiguration())
        guard rawPDF.starts(with: Data("%PDF-".utf8)) else {
            throw CocoaError(.fileWriteUnknown)
        }
        guard isA4 else {
            return rawPDF
        }
        return try paginateToA4(rawPDF)
    }

    private static func paginateToA4(_ continuousPDF: Data) throws -> Data {
        guard let provider = CGDataProvider(data: continuousPDF as CFData),
              let sourceDocument = CGPDFDocument(provider),
              let sourcePage = sourceDocument.page(at: 1) else {
            throw CocoaError(.fileReadCorruptFile)
        }

        let sourceBox = sourcePage.getBoxRect(.mediaBox)
        let printableWidth = a4Width - 2 * a4Margin
        let printableHeight = a4Height - 2 * a4Margin
        guard sourceBox.width > 0, sourceBox.height > 0 else {
            throw CocoaError(.fileReadCorruptFile)
        }

        let scale = min(1, printableWidth / sourceBox.width)
        let scaledHeight = sourceBox.height * scale
        let pageCount = max(1, Int(ceil(scaledHeight / printableHeight)))

        let output = NSMutableData()
        var mediaBox = CGRect(x: 0, y: 0, width: a4Width, height: a4Height)
        guard let consumer = CGDataConsumer(data: output as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }

        let clipRect = CGRect(x: a4Margin, y: a4Margin, width: printableWidth, height: printableHeight)
        for index in 0..<pageCount {
            context.beginPDFPage(nil)
            context.saveGState()
            context.clip(to: clipRect)
            // PDF coordinates start at bottom-left; align top of page 0 to top of printable rect and step downward.
            let sliceTopFromTop = CGFloat(index) * printableHeight
            let translateY = a4Height - a4Margin - scaledHeight + sliceTopFromTop
            context.translateBy(x: a4Margin - sourceBox.minX * scale, y: translateY - sourceBox.minY * scale)
            context.scaleBy(x: scale, y: scale)
            context.drawPDFPage(sourcePage)
            context.restoreGState()
            context.endPDFPage()
        }
        context.closePDF()

        let result = output as Data
        guard result.starts(with: Data("%PDF-".utf8)) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return result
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
