import AVFoundation
import SwiftUI
import PDFKit
import WebKit
import XCTest
@testable import Folio

@MainActor
final class RendererTests: XCTestCase {
    func testVideoPlaybackUsesMovieAudioAndRestoresThePreviousSession() throws {
        let session = AVAudioSession.sharedInstance()
        let category = session.category
        let mode = session.mode
        let playback = try MediaAudioSession(audio: false)
        XCTAssertEqual(session.category, .playback)
        XCTAssertEqual(session.mode, .moviePlayback)
        playback.end()
        XCTAssertEqual(session.category, category)
        XCTAssertEqual(session.mode, mode)
    }

    func testHTMLKeepsAuthorLayoutAndResolvesNestedAssets() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FolioHTML-\(UUID())")
        try FileManager.default.copyItem(at: TestProject.url, to: root)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try await WorkspaceIO.remember(root)
        let path = "Notes/Coast.html"
        let opened = try await WorkspaceIO.open(folder, path: path)
        let reader = ReaderWeb(access: opened.access, path: path, page: try XCTUnwrap(opened.document.readerPage),
                               size: 24, fontStyle: .editorial, heading: nil, error: .constant(nil), follow: { _, _ in })
        let controller = UIHostingController(rootView: reader)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKeyAndVisible() }
        let web = try await waitForWebView(in: controller.view)
        let loaded = try await waitForScript("""
            document.images[0]?.naturalWidth > 0 &&
            getComputedStyle(document.querySelector("main")).paddingTop === "28px"
            """, in: web)
        XCTAssertTrue(loaded)
        let layout = try await web.evaluateJavaScript("""
            !document.querySelector("article") &&
            getComputedStyle(document.querySelector("h1")).fontSize === "32px" &&
            getComputedStyle(document.querySelector("p")).color === "rgb(25, 74, 100)" &&
            getComputedStyle(document.querySelector("main")).backgroundImage.includes("folio://files/Images/folio.png")
            """) as? Bool
        XCTAssertEqual(layout, true)
        XCTAssertFalse(web.configuration.defaultWebpagePreferences.allowsContentJavaScript)
    }

    func testHTMLRestoresTheScrollableMainColumnPastPinnedHeaders() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FolioScroll-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let paragraphs = (0..<30).map { "<p>Section \($0)</p>" }.joined()
        let source = """
        <style>
          body { margin: 0; padding-top: 60px }
          main { overflow: auto; height: 250px }
          header { position: sticky; top: 0; height: 40px }
          p { height: 100px; margin: 0 }
        </style>
        <main><header><p>Toolbar</p></header>\(paragraphs)</main>
        """
        var saved: CloudPosition?
        let reader = ReaderWeb(access: try FolderAccess(url: root), path: "scroll.html", page: .html(source),
                               size: 17, fontStyle: .system, heading: nil, error: .constant(nil), follow: { _, _ in },
                               revision: "original", positionChanged: { saved = $0 })
        let controller = UIHostingController(rootView: reader)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKeyAndVisible() }
        let web = try await waitForWebView(in: controller.view)
        let ready = try await waitForScript("document.querySelector('main')?.scrollHeight > 2000", in: web)
        XCTAssertTrue(ready)
        _ = try await web.evaluateJavaScript("document.querySelector('main').scrollTop = 960")
        for _ in 0..<50 where (saved?.progress ?? 0) == 0 { try await Task.sleep(for: .milliseconds(100)) }
        let position = try XCTUnwrap(saved)
        XCTAssertEqual(position.block, 9)
        XCTAssertEqual(position.blockOffset, 0.2, accuracy: 0.02)
        let coordinator = try XCTUnwrap(web.navigationDelegate as? ReaderWeb.Coordinator)
        XCTAssertEqual(coordinator.scroll, 960, accuracy: 1)
        let restored = try await web.callAsyncJavaScript("""
            window.folioScrollTo(0);
            window.folioResumeReading(position, sameRevision);
            return document.querySelector('main').scrollTop;
            """, arguments: CloudReadingScript.arguments(position, revision: "original"), in: nil, contentWorld: .page)
        XCTAssertEqual(restored as? Double, 960)
    }

    func testOfflineChartsLocalImagesAndSanitizedHTMLRenderInWebKit() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FolioRenderer-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let samples = try TestProject.url
        let png = try Data(contentsOf: samples.appendingPathComponent("Images/folio.png"))
        try png.write(to: root.appendingPathComponent("local.png"))
        let source = """
        # Offline fixtures

        ![local](local.png)
        ![blocked](https://example.invalid/tracker.png)

        <script>window.folioAttack = true</script>

        ```mermaid
        flowchart LR
            Read --> Write
        ```

        ```vega-lite
        {"data":{"values":[{"name":"Notes","count":3}]},"mark":"bar","encoding":{"x":{"field":"name","type":"nominal"},"y":{"field":"count","type":"quantitative"}}}
        ```
        """
        try Data(source.utf8).write(to: root.appendingPathComponent("note.md"))
        let folder = try await WorkspaceIO.remember(root)
        let opened = try await WorkspaceIO.open(folder, path: "note.md")
        let preview = try XCTUnwrap(opened.document.preview)
        let reader = ReaderWeb(access: opened.access, path: "note.md", page: .fragment(preview),
                               size: 18, fontStyle: .system, heading: nil, error: .constant(nil), follow: { _, _ in })
        let controller = UIHostingController(rootView: reader.environment(\.colorScheme, .dark))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKeyAndVisible() }

        var view: WKWebView?
        for _ in 0..<50 {
            view = webView(in: controller.view)
            if view != nil { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        let web = try XCTUnwrap(view)
        let condition = """
        document.readyState === 'complete' &&
        document.querySelectorAll('.diagram svg').length === 2 &&
        document.querySelector('img[alt="local"]')?.naturalWidth > 0
        """
        let complete = try await waitForScript(condition, in: web)
        let diagnostics = (try? await web.evaluateJavaScript("document.body.innerText")) as? String ?? "No page"
        XCTAssertTrue(complete, diagnostics)
        let safe = try await web.evaluateJavaScript("window.folioAttack !== true && document.querySelectorAll('.diagram-error').length === 0 && document.querySelector('img[alt=blocked]').naturalWidth === 0")
        XCTAssertEqual(safe as? Bool, true)
        let appearance = try await web.evaluateJavaScript("document.documentElement.dataset.colorScheme")
        XCTAssertEqual(appearance as? String, "dark")
    }

    func testCrossDocumentUnicodeFragmentReachesTheHeadingAfterLoading() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FolioLinks-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("# Start\n\n[Details](destination.md#%E8%AF%A6%E6%83%85)".utf8)
            .write(to: root.appendingPathComponent("start.md"))
        let padding = String(repeating: "A paragraph that makes the target heading require scrolling.\n\n", count: 36)
        try Data(("# Overview\n\n" + padding + "# 详情\n\nTarget section.\n\n" + padding).utf8)
            .write(to: root.appendingPathComponent("destination.md"))
        let folder = try await WorkspaceIO.remember(root)
        let opened = try await WorkspaceIO.open(folder, path: "start.md")
        var followed: (path: String, fragment: String?)?
        let source = ReaderWeb(access: opened.access, path: "start.md", page: try XCTUnwrap(opened.document.readerPage),
                               size: 17, fontStyle: .system, heading: nil, error: .constant(nil),
                               follow: { followed = ($0, $1) })
        let controller = UIHostingController(rootView: source)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKeyAndVisible() }
        let web = try await waitForWebView(in: controller.view)
        let sourceReady = try await waitForScript("document.readyState === 'complete' && !!document.querySelector('a')", in: web)
        XCTAssertTrue(sourceReady, "The source page must finish loading before its link is clicked.")
        guard sourceReady else { return }
        _ = try await web.evaluateJavaScript("document.querySelector('a').click()")
        for _ in 0..<50 {
            if followed != nil { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        let link = try XCTUnwrap(followed)
        XCTAssertEqual(link.path, "destination.md")
        XCTAssertEqual(link.fragment, "详情")
        let selection = FileSelection(folder: folder, path: link.path, fragment: link.fragment)
        let destination = UIHostingController(rootView: DocumentReader(selection: selection, follow: { _, _ in })
            .environment(LibraryStore(base: root.appendingPathComponent("App")))
            .environment(ReaderPreferences(defaults: UserDefaults(suiteName: "FolioLinks.\(UUID())")!)))
        window.rootViewController = destination
        let destinationWeb = try await waitForWebView(in: destination.view)
        let landed = try await waitForScript("""
            (() => {
              const heading = document.getElementById('详情');
              return !!heading && window.scrollY > 300 && heading.getBoundingClientRect().top >= 0 && heading.getBoundingClientRect().top < 100;
            })()
            """, in: destinationWeb)
        XCTAssertTrue(landed, "The destination reader must scroll to the decoded heading after its page loads.")
    }

    func testPendingHeadingWinsOverScrollRestorationDuringReload() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FolioReload-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let padding = String(repeating: "A paragraph that provides enough space to scroll.\n\n", count: 36)
        try Data(("# Top\n\n" + padding + "# Target\n\n" + padding).utf8).write(to: root.appendingPathComponent("note.md"))
        let folder = try await WorkspaceIO.remember(root)
        let opened = try await WorkspaceIO.open(folder, path: "note.md")
        let html = try XCTUnwrap(opened.document.preview).html
        func reader(_ html: String, heading: HeadingTarget? = nil) -> ReaderWeb {
            ReaderWeb(access: opened.access, path: "note.md", page: .fragment(.init(html: html, headings: [])), size: 17, fontStyle: .system,
                      heading: heading, error: .constant(nil), follow: { _, _ in })
        }
        let controller = UIHostingController(rootView: reader(html))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKeyAndVisible() }
        let web = try await waitForWebView(in: controller.view)
        let ready = try await waitForScript("!!document.getElementById('target') && typeof window.folioHeading === 'function'", in: web)
        XCTAssertTrue(ready)
        guard ready else { return }
        let coordinator = try XCTUnwrap(web.navigationDelegate as? ReaderWeb.Coordinator)
        _ = try await web.evaluateJavaScript("window.scrollTo(0, 600)")
        for _ in 0..<100 {
            if abs(coordinator.scroll - 600) < 5 { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertEqual(coordinator.scroll, 600, accuracy: 5)
        let heading = HeadingTarget(fragment: "target")
        controller.rootView = reader(html + "<p>First reload</p>", heading: heading)
        let landed = try await waitForScript("""
            document.body.innerText.includes('First reload') &&
            Math.abs(document.getElementById('target')?.getBoundingClientRect().top) < 100 &&
            window.scrollY > 600
            """, in: web)
        XCTAssertTrue(landed, "A new heading request must take priority over the saved scroll position.")
        guard landed else { return }
        _ = try await web.evaluateJavaScript("window.scrollTo(0, 600)")
        for _ in 0..<100 {
            if abs(coordinator.scroll - 600) < 5 { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        controller.rootView = reader(html + "<p>Second reload</p>", heading: heading)
        let restored = try await waitForScript("""
            document.body.innerText.includes('Second reload') && Math.abs(window.scrollY - 600) < 5
            """, in: web)
        XCTAssertTrue(restored, "A reload with no new heading request must retain ordinary scroll restoration.")
    }

    func testCloudReadingPositionSurvivesReflowAndUsesAHeadingForChangedContent() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        let controller = UIViewController()
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addUserScript(WKUserScript(source: CloudReadingScript.tracking,
            injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 600), configuration: configuration)
        controller.view.addSubview(web)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKeyAndVisible() }
        let paragraphs = (0..<80).map { "<h2 id='part-\($0)'>Part \($0)</h2><p>\(String(repeating: "Reading at another width preserves a meaningful place. ", count: 8))</p>" }.joined()
        web.loadHTMLString("<style>article{font:18px/1.6 system-ui;padding:16px}</style><article>\(paragraphs)</article>", baseURL: nil)
        let ready = try await waitForScript("typeof window.folioReadingLocation === 'function'", in: web)
        XCTAssertTrue(ready)
        guard ready else { return }
        _ = try await web.evaluateJavaScript("document.querySelector('article').style.marginTop='80px'; window.scrollTo(0,0)")
        let topRaw = try await web.evaluateJavaScript("window.folioReadingLocation()")
        let top = try XCTUnwrap(CloudReadingScript.position(topRaw as Any, revision: "original-revision"))
        _ = try await web.evaluateJavaScript("window.scrollTo(0,800)")
        _ = try await web.callAsyncJavaScript("window.folioResumeReading(position, sameRevision)",
            arguments: CloudReadingScript.arguments(top, revision: "original-revision"), in: nil, contentWorld: .page)
        let stayedAtTop = try await waitForScript("window.scrollY === 0", in: web)
        XCTAssertTrue(stayedAtTop, "A saved top position must not jump to the first block's margin.")
        _ = try await web.evaluateJavaScript("document.querySelector('article').style.marginTop='0px'")
        _ = try await web.evaluateJavaScript("window.scrollTo(0, 2400)")
        let raw = try await web.evaluateJavaScript("window.folioReadingLocation()")
        let body = try XCTUnwrap(raw)
        let saved = try XCTUnwrap(CloudReadingScript.position(body, revision: "original-revision"))
        XCTAssertGreaterThan(saved.progress, 0)
        let block = try XCTUnwrap(saved.block)
        web.frame.size.width = 820
        _ = try await web.evaluateJavaScript("document.querySelector('article').style.fontSize='24px'; window.scrollTo(0,0)")
        _ = try await web.callAsyncJavaScript("window.folioResumeReading(position, sameRevision)",
            arguments: CloudReadingScript.arguments(saved, revision: "original-revision"), in: nil, contentWorld: .page)
        let restored = try await waitForScript("window.folioReadingLocation().block === \(block)", in: web)
        XCTAssertTrue(restored)
        let changed = CloudPosition(heading: "part-40", block: 0, progress: 0, revision: "old-revision")
        _ = try await web.callAsyncJavaScript("window.folioResumeReading(position, sameRevision)",
            arguments: CloudReadingScript.arguments(changed, revision: "new-revision"), in: nil, contentWorld: .page)
        let heading = try await waitForScript("Math.abs(document.getElementById('part-40').getBoundingClientRect().top) < 5", in: web)
        XCTAssertTrue(heading)
    }

    func testNativePDFRestoresAndReportsThePage() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("FolioPages-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: file) }
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792))
        try renderer.writePDF(to: file) { context in
            for page in 0..<3 {
                context.beginPage()
                ("Page \(page + 1)" as NSString).draw(at: CGPoint(x: 30, y: 30), withAttributes: [.font: UIFont.systemFont(ofSize: 24)])
            }
        }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        let probe = CloudPageProbe()
        let controller = UIHostingController(rootView: NativeReader(file: file, kind: .pdf,
            initialPosition: CloudPosition(page: 1), positionChanged: { probe.page = $0.page }))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKeyAndVisible() }
        @MainActor func find(_ view: UIView) -> PDFView? {
            if let pdf = view as? PDFView { return pdf }
            return view.subviews.lazy.compactMap { find($0) }.first
        }
        var pdf: PDFView?
        for _ in 0..<100 {
            pdf = find(controller.view)
            if let pdf, let document = pdf.document, let page = pdf.currentPage, document.index(for: page) == 1 { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        let view = try XCTUnwrap(pdf)
        let document = try XCTUnwrap(view.document)
        XCTAssertEqual(document.index(for: try XCTUnwrap(view.currentPage)), 1)
        view.go(to: try XCTUnwrap(document.page(at: 2)))
        for _ in 0..<100 {
            if probe.page == 2 { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(probe.page, 2)
    }

    func testMermaidDiagramOpensZoomsAndClosesFullscreenViewer() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FolioMermaidFullscreen-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = """
        # Architecture

        ```mermaid
        flowchart LR
            Client --> Gateway --> Worker
        ```
        """
        try Data(source.utf8).write(to: root.appendingPathComponent("diagram.md"))
        let folder = try await WorkspaceIO.remember(root)
        let opened = try await WorkspaceIO.open(folder, path: "diagram.md")
        let preview = try XCTUnwrap(opened.document.preview)
        let reader = ReaderWeb(access: opened.access, path: "diagram.md", page: .fragment(preview),
                               size: 17, fontStyle: .system, heading: nil, error: .constant(nil), follow: { _, _ in })
        let controller = UIHostingController(rootView: reader.environment(\.colorScheme, .light))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKeyAndVisible() }

        let web = try await waitForWebView(in: controller.view)
        let rendered = try await waitForScript("""
            document.readyState === 'complete' &&
            document.querySelectorAll('.diagram.diagram-mermaid svg').length === 1 &&
            document.querySelectorAll('.diagram-expand').length === 1
            """, in: web)
        XCTAssertTrue(rendered, "Mermaid diagram should render with a full-screen expand button.")
        guard rendered else { return }

        _ = try await web.evaluateJavaScript("document.querySelector('.diagram-expand').click()")
        let openedFullscreen = try await waitForScript("""
            document.documentElement.classList.contains('diagram-lightbox-open') &&
            document.querySelectorAll('.diagram-lightbox .diagram-canvas > svg').length === 1
            """, in: web)
        XCTAssertTrue(openedFullscreen, "Clicking Full Screen must open the lightbox with the Mermaid SVG.")

        let initialZoom = try await web.evaluateJavaScript("document.querySelector('.diagram-lightbox-zoom')?.textContent") as? String
        _ = try await web.evaluateJavaScript("document.querySelector('.diagram-lightbox-btn[aria-label=\"Zoom in\"]').click()")
        let zoomedIn = try await web.evaluateJavaScript("document.querySelector('.diagram-lightbox-zoom')?.textContent") as? String
        XCTAssertNotEqual(initialZoom, zoomedIn, "Zoom in must update the fullscreen zoom level.")

        let beforeSvgIdValue = try await web.evaluateJavaScript("document.querySelector('.diagram-lightbox .diagram-canvas > svg')?.id") as? String
        let beforeSvgId = try XCTUnwrap(beforeSvgIdValue)
        XCTAssertFalse(beforeSvgId.isEmpty, "Fullscreen Mermaid SVG must have a non-empty ID before theme redraw.")
        _ = try await web.evaluateJavaScript("window.folioAppearance('dark', 17, 700, 'system', {})")
        let refreshed = try await waitForScript("""
            (() => {
              const svg = document.querySelector('.diagram-lightbox .diagram-canvas > svg');
              return document.documentElement.classList.contains('diagram-lightbox-open') &&
                Boolean(svg?.id) &&
                svg.id !== \(String(reflecting: beforeSvgId));
            })()
            """, in: web)
        XCTAssertTrue(refreshed, "Color scheme changes must refresh the fullscreen Mermaid SVG while keeping the viewer open.")

        _ = try await web.evaluateJavaScript("window.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape' }))")
        let closed = try await waitForScript("""
            !document.documentElement.classList.contains('diagram-lightbox-open') &&
            document.querySelector('.diagram-lightbox') === null
            """, in: web)
        XCTAssertTrue(closed, "Pressing Escape must close the fullscreen Mermaid lightbox.")
    }

    func testCompactReaderKeepsPunctuationAndWideContentInsideViewport() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FolioCompact-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = """
        # 今天的潮水很安静。

        海湾里只有一条船。

        ## 沿岸观测记录。

        - 退潮以后，沿着岸边走了一圈。
        - 潮水慢慢地退到了防波堤的另一边。

        # 这里的潮水今天还是很安静。

        ```text
        \(String(repeating: "tide ", count: 40))
        ```

        | Station | 06:00 | 08:00 | 10:00 | 12:00 | 14:00 | 16:00 | 18:00 | Reference |
        | --- | --- | --- | --- | --- | --- | --- | --- | --- |
        | East | 0.8 | 1.4 | 2.1 | 2.6 | 2.2 | 1.5 | 0.9 | ChartDatum-01 |
        """
        try Data(source.utf8).write(to: root.appendingPathComponent("coast.md"))
        let folder = try await WorkspaceIO.remember(root)
        let opened = try await WorkspaceIO.open(folder, path: "coast.md")
        let reader = ReaderWeb(access: opened.access, path: "coast.md", page: try XCTUnwrap(opened.document.readerPage),
                               size: 17, fontStyle: .system, heading: nil, error: .constant(nil), follow: { _, _ in })
        let controller = UIHostingController(rootView: reader.frame(width: 402, height: 600))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKeyAndVisible() }
        let web = try await waitForWebView(in: controller.view)
        let ready = try await waitForScript("document.readyState === 'complete' && !!document.querySelector('.prose-table')", in: web)
        XCTAssertTrue(ready)
        guard ready else { return }

        for size in [17, 24] {
            let raw = try await web.callAsyncJavaScript("""
                window.folioAppearance('light', size, 700, 'system', {});
                await document.fonts.ready;
                const root = document.documentElement;
                const font = selector => parseFloat(getComputedStyle(document.querySelector(selector)).fontSize);
                const pan = selector => {
                  const element = document.querySelector(selector);
                  element.scrollLeft = 32;
                  return element.scrollLeft;
                };
                return {
                  viewport: root.clientWidth, page: root.scrollWidth,
                  body: font('p'), title: font('h1'), subtitle: font('h2'),
                  code: pan('pre'), table: pan('.prose-table')
                };
                """, arguments: ["size": size], in: nil, contentWorld: .page)
            let metrics = try XCTUnwrap(raw as? [String: Double])
            XCTAssertEqual(metrics["viewport"], 402)
            XCTAssertEqual(metrics["page"], metrics["viewport"], "Only the code and table should pan at \(size)px.")
            XCTAssertEqual(metrics["body"], Double(size))
            let title = try XCTUnwrap(metrics["title"])
            let subtitle = try XCTUnwrap(metrics["subtitle"])
            XCTAssertLessThanOrEqual(title, Double(size) * 2)
            XCTAssertLessThanOrEqual(subtitle, Double(size) * 1.5)
            XCTAssertGreaterThan(title, subtitle)
            XCTAssertGreaterThan(subtitle, Double(size))
            XCTAssertGreaterThan(try XCTUnwrap(metrics["code"]), 0)
            XCTAssertGreaterThan(try XCTUnwrap(metrics["table"]), 0)
        }
    }

    func testWideTableDoesNotInflateTextSizeOnIOS() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FolioWideTable-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = """
        # Architecture

        In the v2 architecture, tools converge into three clear layers.

        | Layer | Module | Implementation | Notes |
        | --- | --- | --- | --- |
        | Built-in | `crates/tool` + `extension/tool-builtin` | Directly implements `core` `Read`/`Write`/`Edit` and orchestration (`Agent`/`Task`) | Keeps media tooling independent from the video gateway |
        | Extension | `crates/tool-provider` | Implements `ToolProvider` with unified permissions (`SkillControl` / `AgentDirectory` / `MCP`) | Loaded dynamically without duplicating core model tools |
        """
        try Data(source.utf8).write(to: root.appendingPathComponent("table.md"))
        let folder = try await WorkspaceIO.remember(root)
        let opened = try await WorkspaceIO.open(folder, path: "table.md")
        let preview = try XCTUnwrap(opened.document.preview)
        let reader = ReaderWeb(access: opened.access, path: "table.md", page: .fragment(preview),
                               size: 17, fontStyle: .system, heading: nil, error: .constant(nil), follow: { _, _ in })
        let controller = UIHostingController(rootView: reader.environment(\.colorScheme, .dark))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKeyAndVisible() }

        let web = try await waitForWebView(in: controller.view)
        let ready = try await waitForScript("document.readyState === 'complete' && !!document.querySelector('table td')", in: web)
        XCTAssertTrue(ready)
        guard ready else { return }

        let rawMetrics = try await web.evaluateJavaScript("""
            (() => {
              const p = document.querySelector('article > p');
              const td = document.querySelector('table td');
              const scroller = td.closest('.prose-table');
              const pRange = document.createRange();
              pRange.selectNodeContents(p.firstChild);
              const tdRange = document.createRange();
              tdRange.selectNodeContents(td.firstChild);
              return {
                adjust: getComputedStyle(document.documentElement).webkitTextSizeAdjust,
                pFont: parseFloat(getComputedStyle(p).fontSize),
                tdFont: parseFloat(getComputedStyle(td).fontSize),
                pRectHeight: pRange.getClientRects()[0]?.height || 0,
                tdRectHeight: tdRange.getClientRects()[0]?.height || 0,
                overflows: scroller.scrollWidth > scroller.clientWidth,
                pageFits: document.documentElement.scrollWidth === document.documentElement.clientWidth
              };
            })()
            """)
        let metrics = try XCTUnwrap(rawMetrics as? [String: Any])
        XCTAssertEqual(metrics["adjust"] as? String, "100%")
        XCTAssertEqual(metrics["overflows"] as? Bool, true)
        XCTAssertEqual(metrics["pageFits"] as? Bool, true)
        let pFont = try XCTUnwrap(metrics["pFont"] as? Double)
        let tdFont = try XCTUnwrap(metrics["tdFont"] as? Double)
        let pRectHeight = try XCTUnwrap(metrics["pRectHeight"] as? Double)
        let tdRectHeight = try XCTUnwrap(metrics["tdRectHeight"] as? Double)
        XCTAssertLessThan(tdFont, pFont, "Table cells must stay smaller than surrounding body prose.")
        XCTAssertLessThanOrEqual(tdRectHeight, pRectHeight, "iOS WebKit must not inflate glyph height in wide scrollable tables.")
    }

    func testGaussianPLYDrawsAColoredEllipseInIOSWebKit() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).ply")
        defer { try? FileManager.default.removeItem(at: file) }
        let fields = "x y z f_dc_0 f_dc_1 f_dc_2 opacity scale_0 scale_1 scale_2 rot_0 rot_1 rot_2 rot_3"
        var ply = Data("ply\nformat binary_little_endian 1.0\nelement vertex 1\n".utf8)
        for field in fields.split(separator: " ") { ply.append(Data("property float \(field)\n".utf8)) }
        ply.append(Data("end_header\n".utf8))
        for value: Float in [0, 0, 0, 1.7, -1.7, -1.7, 8, -1, -2, -2, 1, 0, 0, 0] {
            withUnsafeBytes(of: value.bitPattern.littleEndian) { ply.append(contentsOf: $0) }
        }
        try ply.write(to: file)
        let session = ModelPreviewSession(file: file, snapshot: true)
        let web = session.makeView(size: CGSize(width: 360, height: 480))
        defer { session.dispose(web) }
        let ready = try await waitForScript("window.folioModelState?.state === 'ready'", in: web)
        XCTAssertTrue(ready)
        let result = try await web.callAsyncJavaScript("""
            const gl = document.querySelector('canvas').getContext('webgl2');
            const rgba = new Uint8Array(4);
            gl.readPixels(gl.drawingBufferWidth >> 1, gl.drawingBufferHeight >> 1, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, rgba);
            return window.folioModelState.splats === 1 && document.querySelector('#wireframe').hidden
                && rgba[0] > 200 && rgba[1] < 60 && rgba[2] < 60;
            """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(result as? Bool, true)
    }

    func testEveryBundledModelFormatRendersOfflineInIOSWebKit() async throws {
        let root = try TestProject.url.appendingPathComponent("3D Models")
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true; previous?.makeKeyAndVisible() }
        for name in ["cube-ascii.stl", "cube.obj", "cube.ply", "cube.gltf", "cube.glb", "assembly.3mf"] {
            let session = ModelPreviewSession(file: root.appendingPathComponent(name))
            let web = session.makeView()
            let controller = UIViewController()
            controller.view = web
            window.rootViewController = controller
            window.makeKeyAndVisible()
            let ready = try await waitForScript("window.folioModelState?.state === 'ready' || window.folioModelState?.state === 'error'", in: web)
            XCTAssertTrue(ready, name)
            let state = try await web.evaluateJavaScript("window.folioModelState || {}") as? [String: Any]
            XCTAssertEqual(state?["state"] as? String, "ready", "\(name): \(state ?? [:])")
            XCTAssertGreaterThan(state?["triangles"] as? Int ?? 0, 0, name)
            let canvas = try await web.evaluateJavaScript("document.querySelector('canvas').width > 0 && document.querySelector('canvas').height > 0") as? Bool
            XCTAssertEqual(canvas, true)
            session.dispose(web)
        }
    }

    private func waitForScript(_ condition: String, in web: WKWebView) async throws -> Bool {
        let deadline = ContinuousClock.now.advanced(by: .seconds(60))
        repeat {
            if (try? await web.evaluateJavaScript(condition)) as? Bool == true { return true }
            try await Task.sleep(for: .milliseconds(100))
        } while ContinuousClock.now < deadline
        return false
    }

    private func waitForWebView(in view: UIView) async throws -> WKWebView {
        for _ in 0..<50 {
            if let web = webView(in: view) { return web }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw CoreError(message: "The reader did not create its WebKit view.")
    }

    private func webView(in view: UIView) -> WKWebView? {
        if let web = view as? WKWebView { return web }
        return view.subviews.lazy.compactMap { self.webView(in: $0) }.first
    }
}

@MainActor
private final class CloudPageProbe {
    var page: Int?
}
