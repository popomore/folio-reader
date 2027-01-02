import AppKit
import AVKit
import PDFKit
import SwiftUI
import WebKit

// Native checks use private fixtures and never persist a user's workspace.
enum InstanceMode { static let isSeparate = true }

@main
struct EbookCheck {
    static func require(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
        guard try condition() else { throw CoreError(message: message) }
    }

    @MainActor
    static func main() async throws {
        guard CommandLine.arguments.count == 3, let app = Bundle(path: CommandLine.arguments[1]) else {
            throw CoreError(message: "Usage: check-ebook-preview <app> <fixtures>")
        }
        let root = URL(fileURLWithPath: CommandLine.arguments[2])
        let original = try Data(contentsOf: root.appendingPathComponent("epub3.epub"))
        let temporary = try temporaryFolders()
        for name in ["epub3.epub", "svg-cover.epub", "epub2.epub", "fallback.epub", "utf16.epub", "obfuscated-font.epub", "no-toc.epub"] {
            try verifyBook(root.appendingPathComponent(name))
        }
        let invalid: [(String, String)] = [
            ("bad-mime.epub", "mimetype"), ("bad-package.epub", "XML"),
            ("missing-chapter.epub", "missing"), ("missing-spine.epub", "missing"),
            ("repeated-spine.epub", "repeats"), ("large-chapter.epub", "limit"),
            ("cycle.epub", "cyclic"), ("remote-spine.epub", "remote"),
            ("container-escape.epub", "package"), ("unsafe-path.epub", "unsafe"),
            ("entities.epub", "entit"), ("external-entity.epub", "entit"),
            ("deep-xml.epub", "complex"), ("large-xml.epub", "limit"),
            ("drm.epub", "DRM"), ("damaged.epub", "archive"),
        ]
        for (name, message) in invalid { try reject(root.appendingPathComponent(name), containing: message) }
        try require(try temporaryFolders() == temporary, "EPUB reads or failures leaked extracted files.")
        try require(EbookLink.resolve("../Text/章节%20一.xhtml#中文%25", from: "OEBPS/nav/toc.xhtml") ==
                    EbookLink(path: "OEBPS/Text/章节 一.xhtml", fragment: "中文%"), "Relative Unicode EPUB links did not resolve.")
        for href in ["../../../outside", "%2e%2e/%2e%2e/outside", "/etc/passwd", "file:///etc/passwd", "https://example.invalid/chapter", "..%5Coutside"] {
            try require(EbookLink.resolve(href, from: "OEBPS/book.opf") == nil, "Unsafe EPUB URL was accepted: \(href)")
        }
        let declarations = app.object(forInfoDictionaryKey: "CFBundleDocumentTypes") as? [[String: Any]] ?? []
        try require(declarations.contains { ($0["LSItemContentTypes"] as? [String] ?? []).contains("org.idpf.epub-container") }, "Missing EPUB Open With registration.")
        try require(app.bundleIdentifier == "org.popomore.folio.preview", "The development app identity changed.")
        if let samples = ProcessInfo.processInfo.environment["FOLIO_EPUB_SAMPLES"] {
            let folder = URL(fileURLWithPath: samples)
            for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) where file.pathExtension == "epub" {
                let book = try EbookContents.open(file)
                for chapter in book.chapters {
                    try require(try book.document(at: chapter.path).preview != nil, "An upstream chapter failed to render.")
                }
                print("Verified upstream \(file.lastPathComponent): \(book.chapters.count) chapters, \(book.navigation.count) contents entries")
            }
        }
        try await verifyNativeReader(root: root)
        for _ in 0..<40 {
            if try temporaryFolders() == temporary { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        try require(try temporaryFolders() == temporary, "Closing the native EPUB reader leaked extracted files.")
        try require(try Data(contentsOf: root.appendingPathComponent("epub3.epub")) == original, "Native reading changed the EPUB source.")
        print("Verified EPUB 2/3, Unicode, reading order, TOC, fallback, UTF-16, read-only behavior, deferred observed changes, draft protection, safety limits, cleanup, and native WebKit chapter navigation/images.")
    }

    static func temporaryFolders() throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path).filter { $0.hasPrefix("folio-archive-") })
    }

    static func verifyBook(_ file: URL) throws {
        let book = try EbookContents.open(file)
        try require(book.title == "Folio 电子书" && book.author == "Folio QA", "EPUB metadata was lost.")
        try require(book.chapters.map(\.path) == ["OEBPS/Text/chapter10.xhtml", "OEBPS/Text/chapter2.xhtml"], "The EPUB spine order was replaced by filename order or included a non-linear appendix.")
        if file.lastPathComponent != "no-toc.epub" {
            try require(book.navigation[0].title == "First chapter" && book.navigation[1].title == "中文目录", "EPUB navigation text or inline markup was lost.")
            try require(book.navigation[1].level == 1 && book.navigation[1].link.fragment == "中文%", "Nested EPUB navigation or percent fragments were lost for \(file.lastPathComponent): \(book.navigation[1])")
        }
        let first = try book.document(at: book.chapters[0].path)
        try require(first.preview?.html.contains("First chapter") == true, "The first EPUB chapter did not render.")
        try require(first.source == nil && first.revision == nil, "An EPUB chapter became editable.")
        try require(first.preview?.html.contains("<script") == false && first.preview?.html.contains("onclick") == false && first.preview?.html.contains("<iframe") == false, "Executable EPUB markup survived sanitization.")
        if file.lastPathComponent == "svg-cover.epub" {
            try require(first.preview?.html.contains("alt=\"Book illustration\"") == true, "Inline SVG cover images were lost.")
        }
        let second = try book.document(at: book.chapters[1].path)
        try require(second.preview?.html.contains("中文电子书内容") == true, "UTF-8/UTF-16 chapter content was lost.")
    }

    static func reject(_ file: URL, containing text: String) throws {
        do { _ = try EbookContents.open(file) }
        catch {
            try require(error.localizedDescription.localizedCaseInsensitiveContains(text), "Unexpected error for \(file.lastPathComponent): \(error.localizedDescription)")
            return
        }
        throw CoreError(message: "Expected rejection of \(file.lastPathComponent)")
    }

    @MainActor
    static func verifyNativeReader(root: URL) async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        try await verifyReaderPermissions(root: root)
        try await verifyCodeDefaultMode(root: root)
        try await verifyObservedEditing(root: root)
        let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 860, height: 680),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "Folio EPUB Check"
        try await verifyPDFRefresh(root: root, window: window)
        try await verifyVideoPlayback(root: root, window: window)
        try await verifySplitEditorFocus(root: root, window: window)
        try await verifyThemes(root: root, window: window)
        try await verifyHTML(in: root, window: window)
        try await verifyReadAloud(in: root, window: window)
        let parent = ReaderTab(location: FileLocation(root: root, path: "epub3.epub"))
        func reader() -> AnyView {
            AnyView(EbookReader(parent: parent, file: root.appendingPathComponent("epub3.epub"), depth: 0,
                               appearance: Appearance(), setMediaActivity: { _, _ in }))
        }
        let host = NSHostingView(rootView: reader())
        func remount() async throws {
            host.rootView = AnyView(EmptyView())
            try await Task.sleep(for: .milliseconds(150))
            host.rootView = reader()
        }
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.contentView = nil; window.close() }
        let first = try await webView(in: host, containing: "First chapter")
        let state = try await first.callAsyncJavaScript("""
            return {local: document.querySelector('#local-image')?.naturalWidth,
                    remote: document.querySelector('#remote-image')?.naturalWidth,
                    script: window.epubExecuted === true,
                    visible: getComputedStyle(document.body).display !== 'none',
                    scheme: location.protocol};
            """, contentWorld: .page) as? [String: Any]
        try require(state?["local"] as? Int == 220 && state?["remote"] as? Int == 0,
                    "Native WebKit must display local images and block remote images: \(state ?? [:])")
        try require(state?["script"] as? Bool == false && state?["visible"] as? Bool == true && state?["scheme"] as? String == "folio:", "EPUB content escaped the native reader policy.")
        let book = try EbookContents.open(root.appendingPathComponent("epub3.epub"))
        let tab = ReaderTab(location: FileLocation(root: book.root, path: book.chapters[0].path), readOnly: true)
        tab.showBookDocument(try book.document(at: book.chapters[0].path))
        tab.setMode(.source)
        try require(!tab.canEdit && !tab.editing && !tab.save(), "Native EPUB chapters must reject edits and saves.")
        let configuration = WKSnapshotConfiguration()
        let snapshot = try await first.takeSnapshot(configuration: configuration)
        if let png = snapshot.tiffRepresentation.flatMap({ NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) }) {
            try png.write(to: root.appendingPathComponent("epub-native-first.png"))
        }
        _ = try await first.callAsyncJavaScript("document.querySelector('#next-chapter').click()", contentWorld: .page)
        _ = try await webView(in: host, containing: "中文电子书内容")
        try require(parent.canFind && parent.findTarget !== parent, "Find in Document did not target the EPUB chapter.")
        // Workspace tab changes destroy the reading view while retaining its ReaderTab.
        try await remount()
        let secondView = try await webView(in: host, containing: "中文电子书内容")
        _ = try await secondView.callAsyncJavaScript("document.querySelector('a').click()", contentWorld: .page)
        _ = try await webView(in: host, containing: "First chapter")
        let scrolling = try await webView(in: host, containing: "First chapter")
        // Hidden CI web views suspend animation frames, so flush the page's scroll notification.
        _ = try await scrolling.callAsyncJavaScript("window.scrollTo(0, 550); window.webkit.messageHandlers.folioScroll.postMessage(window.scrollY)", contentWorld: .page)
        for _ in 0..<40 {
            if (parent.bookChapter?.scrollOffset ?? 0) > 400 { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        let scrolled = try await scrolling.callAsyncJavaScript("return window.scrollY", contentWorld: .page)
        try require((parent.bookChapter?.scrollOffset ?? 0) > 400,
                    "The native reader did not record scrolling: WebKit=\(String(describing: scrolled)), native=\(String(describing: parent.bookChapter?.scrollOffset))")
        try await remount()
        let restored = try await webView(in: host, containing: "First chapter")
        let y = try await restored.callAsyncJavaScript("return window.scrollY", contentWorld: .page)
        try require((y as? Double ?? 0) > 400, "Switching workspace tabs lost the EPUB scroll position.")
        window.setContentSize(NSSize(width: 380, height: 500))
        _ = try await webView(in: host, containing: "First chapter")
    }

    @MainActor
    static func verifyReaderPermissions(root: URL) async throws {
        for (name, protected) in [("reading-copy.md", true), ("editable-original.md", false)] {
            let file = root.appendingPathComponent(name)
            let original = Data("# Original fixture\n".utf8)
            let changed = "# Changed fixture\n"
            try original.write(to: file)
            let tab = ReaderTab(location: FileLocation(root: root, path: name))
            tab.cloudReadOnly = protected
            tab.load()
            let deadline = Date().addingTimeInterval(10)
            while tab.loading, Date() < deadline { try await Task.sleep(for: .milliseconds(50)) }
            try require(!tab.loading && tab.document?.source == String(decoding: original, as: UTF8.self),
                        "The native reader could not load its isolated Markdown fixture.")
            tab.setMode(.source)
            tab.draft = changed
            if protected {
                try require(!tab.canEdit && !tab.editing && !tab.save(), "Reading copies must reject edits and saves.")
                try require(try Data(contentsOf: file) == original, "Reading a protected copy changed its file.")
            } else {
                try require(tab.canEdit && tab.editing && tab.save(), "An editable original must remain editable.")
                try require(try String(contentsOf: file, encoding: .utf8) == changed, "The native reader did not save the editable fixture.")
            }
        }
    }

    @MainActor
    static func verifyCodeDefaultMode(root: URL) async throws {
        let cases: [(String, String, Bool, ReaderMode)] = [
            ("sample.swift", "let answer = 42\n", false, .source),
            ("config.json", "{\"ok\":true}\n", false, .source),
            ("Makefile", "all:\n\t@echo ok\n", false, .source),
            ("readonly.rs", "fn main() {}\n", true, .reading),
            ("notes.txt", "Plain text note\n", false, .reading),
            ("debug.log", "2026-12-25 OK\n", false, .reading),
            ("README", "Plain readme\n", false, .reading),
            ("guide.md", "# Guide\n", false, .reading),
        ]
        for (name, body, readOnly, expected) in cases {
            let file = root.appendingPathComponent(name)
            try Data(body.utf8).write(to: file)
            let tab = ReaderTab(location: FileLocation(root: root, path: name), readOnly: readOnly)
            tab.load()
            let deadline = Date().addingTimeInterval(10)
            while tab.loading, Date() < deadline { try await Task.sleep(for: .milliseconds(50)) }
            try require(!tab.loading && tab.document != nil, "Fixture \(name) failed to load.")
            try require(tab.mode == expected, "Expected \(name) to open in \(expected), got \(tab.mode).")
            try require(!tab.dirty, "Opening \(name) must not mark the tab dirty.")
            if expected == .source {
                try require(tab.canFind, "Default source mode for \(name) must keep Find available.")
                try require(!tab.blocksUpdateRestart, "Untouched default source tab \(name) must not block update restart.")
                if name == "sample.swift" {
                    let external = "let answer = 99\n"
                    try Data("let answer = 98\n".utf8).write(to: file)
                    tab.observedFileChanged(nil)
                    try Data(external.utf8).write(to: file)
                    tab.observedFileChanged(nil)
                    let obsDeadline = Date().addingTimeInterval(10)
                    while tab.loading, Date() < obsDeadline { try await Task.sleep(for: .milliseconds(50)) }
                    try require(!tab.loading && tab.mode == .source && tab.draft == external && !tab.dirty,
                                "Clean default-source tab must refresh overlapping external changes while staying in source mode.")
                    tab.draft = external + "// local draft\n"
                    try Data("let answer = 100\n".utf8).write(to: file)
                    tab.observedFileChanged(nil)
                    try require(tab.draft == external + "// local draft\n" && tab.error != nil,
                                "Dirty default-source tab must keep unsaved draft and warn on external changes.")
                    tab.error = nil
                    try Data(body.utf8).write(to: file)
                    tab.load()
                    let resetDeadline = Date().addingTimeInterval(10)
                    while tab.loading, Date() < resetDeadline { try await Task.sleep(for: .milliseconds(50)) }
                }
                tab.draft = body + "// edited\n"
                try require(tab.blocksUpdateRestart, "Dirty default source tab \(name) must block update restart.")
                try require(tab.save(), "Saving default-source code file \(name) failed.")
                try require(!tab.blocksUpdateRestart, "Saved default source tab \(name) must stop blocking update restart.")
                tab.setMode(.reading)
                let reloadDeadline = Date().addingTimeInterval(10)
                while tab.loading, Date() < reloadDeadline { try await Task.sleep(for: .milliseconds(50)) }
                try require(!tab.loading && tab.document != nil && tab.loadError == nil && tab.mode == .reading,
                            "Explicitly switching \(name) to Reading must finish loading in Reading.")
            }
        }
        let resumed = ReaderTab(location: FileLocation(root: root, path: "sample.swift"))
        resumed.resumePosition = CloudPosition(path: "sample.swift", heading: nil, block: 1, progress: 0.5, page: nil, revision: nil)
        resumed.load()
        let resumeDeadline = Date().addingTimeInterval(10)
        while resumed.loading, Date() < resumeDeadline { try await Task.sleep(for: .milliseconds(50)) }
        try require(!resumed.loading && resumed.document != nil && resumed.loadError == nil && resumed.mode == .reading,
                    "A code file with a pending cloud continuation position must stay in Reading to restore it.")

        let missingSwift = root.appendingPathComponent("retry-reading.swift")
        let retryTab = ReaderTab(location: FileLocation(root: root, path: missingSwift.lastPathComponent))
        retryTab.load(preferDefaultMode: false)
        let failDeadline = Date().addingTimeInterval(10)
        while retryTab.loading, Date() < failDeadline { try await Task.sleep(for: .milliseconds(50)) }
        try require(retryTab.loadError != nil, "Missing fixture should fail initial load.")
        try Data("let retried = true\n".utf8).write(to: missingSwift)
        retryTab.load()
        let retryDeadline = Date().addingTimeInterval(10)
        while retryTab.loading, Date() < retryDeadline { try await Task.sleep(for: .milliseconds(50)) }
        try require(!retryTab.loading && retryTab.document != nil && retryTab.mode == .reading,
                    "Retrying a failed reading-mode load via Reload from Disk must preserve Reading mode.")
    }

    @MainActor
    static func verifyPDFRefresh(root: URL, window: NSWindow) async throws {
        let file = root.appendingPathComponent("Observed.pdf")
        let document = PDFDocument()
        for index in 0..<3 {
            let label = NSTextField(labelWithString: "Page \(index + 1)")
            label.frame = NSRect(x: 0, y: 0, width: 612, height: 792)
            guard let page = PDFDocument(data: label.dataWithPDF(inside: label.bounds))?.page(at: 0) else {
                throw CoreError(message: "Could not create a PDF page.")
            }
            document.insert(page, at: index)
        }
        try require(document.write(to: file), "Could not write the PDF fixture.")
        let tab = ReaderTab(location: FileLocation(root: root, path: file.lastPathComponent))
        let host = NSHostingView(rootView: TabDocument(tab: tab, appearance: Appearance(),
            setMediaActivity: { _, _ in }, follow: { _ in }))
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.contentView = nil }

        func findPDF(_ view: NSView) -> PDFView? {
            if let pdf = view as? PDFView { return pdf }
            return view.subviews.lazy.compactMap { findPDF($0) }.first
        }
        func waitForPDF(pages: Int, replacing previous: PDFDocument? = nil) async throws -> PDFView {
            for _ in 0..<100 {
                if let view = findPDF(host), view.document?.pageCount == pages, view.document !== previous { return view }
                try await Task.sleep(for: .milliseconds(50))
            }
            throw CoreError(message: "The native PDF reader did not show \(pages) pages.")
        }
        tab.load()
        let view = try await waitForPDF(pages: 3)
        guard let original = view.document, let page = original.page(at: 1) else {
            throw CoreError(message: "Missing PDF page.")
        }
        view.go(to: page)
        for _ in 0..<100 where tab.readingPosition.page != 1 { try await Task.sleep(for: .milliseconds(20)) }
        try require(tab.readingPosition.page == 1, "Turning the page did not update the reading position.")
        for _ in 0..<8 { tab.observedFileChanged(nil) }
        try require(!tab.loading, "Repeated metadata notifications reloaded an unchanged PDF.")
        try await Task.sleep(for: .milliseconds(100))
        try require(findPDF(host) === view && view.document === original && view.currentPage === page,
                    "A metadata notification replaced the PDF view or lost the current page.")

        document.removePage(at: 2)
        guard let replacement = document.dataRepresentation() else { throw CoreError(message: "Missing replacement PDF.") }
        try replacement.write(to: file, options: .atomic)
        tab.observedFileChanged(nil)
        let replaced = try await waitForPDF(pages: 2, replacing: original)
        let previous = replaced.document
        tab.load()
        _ = try await waitForPDF(pages: 2, replacing: previous)
        print("Verified stable PDF reading, page changes, replacement and manual reload.")
    }

    @MainActor
    static func verifyVideoPlayback(root: URL, window: NSWindow) async throws {
        let source = URL(fileURLWithPath: "apps/ios/TestFixtures/Reading Project/Media/Sample.mp4")
        let file = root.appendingPathComponent("Observed.mp4")
        try FileManager.default.copyItem(at: source, to: file)
        let tab = ReaderTab(location: FileLocation(root: root, path: file.lastPathComponent))
        let host = NSHostingView(rootView: TabDocument(tab: tab, appearance: Appearance(),
            setMediaActivity: { _, _ in }, follow: { _ in }))
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.contentView = nil }

        func player(in view: NSView) -> AVPlayer? {
            if let video = view as? AVPlayerView, video.isReadyForDisplay { return video.player }
            return view.subviews.lazy.compactMap { player(in: $0) }.first
        }
        func waitForVideo(replacing previous: AVPlayer? = nil) async throws -> AVPlayer {
            for _ in 0..<100 {
                if let current = player(in: host), current !== previous { return current }
                try await Task.sleep(for: .milliseconds(50))
            }
            throw CoreError(message: "The video did not show a first frame.")
        }

        tab.load()
        let original = try await waitForVideo()
        original.play()
        for _ in 0..<100 where original.currentTime().seconds < 0.1 { try await Task.sleep(for: .milliseconds(30)) }
        let position = original.currentTime()
        try require(position.seconds >= 0.1, "Video playback did not start.")
        tab.observedFileChanged(nil)
        try require(!tab.loading, "A metadata notification reloaded an unchanged video.")
        for _ in 0..<50 where original.currentTime() <= position { try await Task.sleep(for: .milliseconds(20)) }
        try require(player(in: host) === original && original.currentTime() > position,
                    "An unchanged video restarted during playback.")
        original.pause()
        try Data(contentsOf: source).write(to: file, options: .atomic)
        tab.observedFileChanged(nil)
        let replacement = try await waitForVideo(replacing: original)
        try require(replacement.currentTime() == .zero, "A replacement video did not open paused.")
        print("Verified native video playback, unchanged notifications and replacement.")
    }

    @MainActor
    static func verifySplitEditorFocus(root: URL, window: NSWindow) async throws {
        let model = ReaderModel()
        let code = root.appendingPathComponent("background.swift")
        try Data("let value = 1\n".utf8).write(to: code)
        try Data("# Active\n".utf8).write(to: root.appendingPathComponent("active.md"))
        model.open(FileLocation(root: root, path: code.lastPathComponent))
        model.toggleSplit()
        model.open(FileLocation(root: root, path: "active.md"))
        guard let background = model.groups[.left]?.active, let active = model.active else {
            throw CoreError(message: "The split editor fixtures did not open.")
        }
        model.sidebar = false
        let host = NSHostingView(rootView: ReaderWindow(model: model))
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.contentView = nil }
        @MainActor func waitFor(_ condition: () -> Bool, _ message: String) async throws {
            let deadline = Date().addingTimeInterval(10)
            while !condition(), Date() < deadline { try await Task.sleep(for: .milliseconds(50)) }
            try require(condition(), message)
        }
        try await waitFor({ background.sourceView?.window === window && active.canEdit }, "Editors failed to load.")
        model.setMode(.source, for: active)
        try await waitFor({ active.sourceView != nil && window.firstResponder === active.sourceView },
                          "Explicit editing did not focus the active pane.")
        let updated = "let value = 2\n"
        try Data(updated.utf8).write(to: code)
        background.observedFileChanged(nil)
        host.layoutSubtreeIfNeeded()
        try await waitFor({ background.sourceView?.string == updated }, "The background editor did not refresh.")
        try require(model.active === active && window.firstResponder === active.sourceView,
                    "Refreshing a background source editor stole keyboard focus.")
    }

    @MainActor
    static func verifyReadAloud(in root: URL, window: NSWindow) async throws {
        let path = "Article.md"
        let original = Data("""
        # 晚间阅读

        Source: <https://example.org/clip>

        傍晚六点，雨终于停了。她把书翻到第十二页。

        ```
        print("skip")
        ```

        Read the next page.
        """.utf8)
        let file = root.appendingPathComponent(path)
        try original.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let tab = ReaderTab(location: FileLocation(root: root, path: path))
        let host = NSHostingView(rootView: TabDocument(tab: tab, appearance: Appearance(),
            setMediaActivity: { _, _ in }, follow: { _ in }))
        window.contentView = host
        defer { window.contentView = nil }
        tab.load()
        let web = try await webView(in: host, containing: "晚间阅读")
        try require(tab.speech.page === web && tab.document?.canReadAloud == true, "Read Aloud has no article.")
        let text = try await SpeechText.extract(from: web)
        try require(text == "晚间阅读\n傍晚六点，雨终于停了。她把书翻到第十二页。\nRead the next page.",
                    "Unexpected speech text: \(text)")
        // Keep CI offline. For a local playback check, copy just the two weights
        // into the fixture so the runtime never writes caches beside the originals.
        if let source = ProcessInfo.processInfo.environment["FOLIO_SPEECH_MODELS"] {
            let models = SpeechModels(directory: root.appendingPathComponent("Speech"))
            try FileManager.default.createDirectory(at: models.directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: models.directory) }
            for name in ["neutts-backbone-q8_0.gguf", "neutts-decoder-q8_0.gguf"] {
                try FileManager.default.copyItem(at: URL(fileURLWithPath: source).appendingPathComponent(name),
                                                 to: models.directory.appendingPathComponent(name))
            }
            let speech = ReadAloud(models: models)
            speech.page = web
            defer { speech.stop() }
            @MainActor func wait(_ phase: ReadAloud.Phase) async throws {
                for _ in 0..<400 {
                    if let message = speech.error { throw CoreError(message: message) }
                    if speech.phase == phase { return }
                    try await Task.sleep(for: .milliseconds(50))
                }
                throw CoreError(message: "Read Aloud did not reach \(phase).")
            }
            speech.read(chineseVoice: "lin")
            try await wait(.playing)
            speech.togglePause()
            try await Task.sleep(for: .milliseconds(300))
            try require(speech.phase == .paused, "Playback did not stay paused.")
            speech.togglePause()
            try await wait(.playing)
            try await wait(.idle)
            speech.read(chineseVoice: "wei")
            try await wait(.playing)
            speech.detach(web)
            try require(!speech.active && speech.page == nil, "Playback survived page detachment.")
            print("Verified offline NeuTTS playback, pause, resume, completion and stop.")
        }
        try require(try Data(contentsOf: file) == original, "Read Aloud changed the source.")
    }

    @MainActor
    static func verifyHTML(in folder: URL, window: NSWindow) async throws {
        let root = folder.appendingPathComponent("HTML-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let site = root.appendingPathComponent("Site")
        let path = "章节 one/Page #1.html"
        let original = """
        <!doctype html><html class="catalog"><head>
        <base href="https://example.invalid/">
        <meta http-equiv="refresh" content="0;url=https://example.invalid/">
        <link rel="preconnect" href="https://example.invalid/">
        <link rel="preload StyleSheet" as="style" href="../Styles/main%20file.css?v=1">
        <link rel="stylesheet" href="../escape.css">
        <link rel="stylesheet" href="https://example.invalid/tracker.css">
        <style>h1 { font-size: 31px }</style></head>
        <body class="issue" onload="window.authorRan=true">
        <header style="position:fixed;top:0"><p>Fixed label</p></header>
        <main><h1 style="color: #123456">HTML fixture</h1>
        <img id="local" src="./海%20岸.svg?v=2"><img id="remote" src="https://example.invalid/tracker.png">
        <img id="missing" src="missing.png"><img id="escape" src="../../outside.svg">
        <a href="../next.html#more">Next</a><a id="jump" href="#detail">Details</a>
        <h2 id="detail" style="margin:1000px 0">Details</h2></main>
        <script>window.authorRan=true</script><iframe src="https://example.invalid/"></iframe>
        </body></html>
        """
        let image = """
        <svg xmlns="http://www.w3.org/2000/svg" width="127" height="42"><rect width="127" height="42"/></svg>
        """
        let styles = """
        @import "./nested/layout.css";
        @font-face { font-family: Example; src: url("./local.woff2"); }
        html.catalog body.issue > main { padding: 23px; background-image: url("../Images/cover.svg"); }
        h1 { font-family: Example; }
        """
        func write(_ text: String, at path: String) throws {
            let file = site.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
        try write(original, at: path)
        try write(image, at: "章节 one/海 岸.svg")
        try write(image, at: "Images/cover.svg")
        try write(styles, at: "Styles/main file.css")
        try write("main {margin: 17px}", at: "Styles/nested/layout.css")
        guard let font = Bundle.main.url(forResource: "Newsreader-Regular", withExtension: "woff2", subdirectory: "Fonts")
        else { throw CoreError(message: "Missing font fixture.") }
        try Data(contentsOf: font).write(to: site.appendingPathComponent("Styles/local.woff2"))
        try Data(image.utf8).write(to: root.appendingPathComponent("outside.svg"))
        let outside = root.appendingPathComponent("outside.css")
        try Data("main {display:none}".utf8).write(to: outside)
        try FileManager.default.createSymbolicLink(at: site.appendingPathComponent("escape.css"), withDestinationURL: outside)

        let location = FileLocation(root: site, path: path)
        let tab = ReaderTab(location: location)
        var followed: URL?
        let host = NSHostingView(rootView: TabDocument(tab: tab, appearance: Appearance(),
            setMediaActivity: { _, _ in }, follow: { followed = $0 }))
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.contentView = nil }
        tab.load()
        let web = try await webView(in: host, containing: "HTML fixture")
        let result = try await web.callAsyncJavaScript("""
            await document.fonts.ready;
            const main = getComputedStyle(document.querySelector("main"));
            const title = getComputedStyle(document.querySelector("h1"));
            const bg = new Image();
            bg.src = main.backgroundImage.slice(5, -2);
            await bg.decode();
            return {
                layout: main.paddingTop === "23px" && main.marginLeft === "17px" && main.display !== "none",
                font: [...document.fonts].some(f => f.family === "Example" && f.status === "loaded"),
                style: title.fontSize === "31px" && title.color === "rgb(18, 52, 86)",
                images: document.querySelector("#local").naturalWidth === 127 && bg.naturalWidth === 127,
                blocked: ["#remote", "#missing", "#escape"].every(id => !document.querySelector(id).naturalWidth),
                inert: !window.authorRan && !document.querySelector("article, script, base, iframe, [onload], link[rel~=preload], link[rel=preconnect], link[href^=https]")
            };
            """, contentWorld: .page) as? [String: Bool]
        try require(result?.count == 6 && result?.values.allSatisfy { $0 } == true,
                    "Standalone HTML rendering or isolation failed: \(result ?? [:])")
        _ = try await web.evaluateJavaScript("document.getElementById('jump').click()")
        var jumped = false
        for _ in 0..<50 {
            if (try await web.evaluateJavaScript("""
                location.hash === '#detail' && window.scrollY > 500 &&
                window.folioReadingLocation().heading === 'detail' && window.folioReadingLocation().block === 1
                """)) as? Bool == true {
                jumped = true
                break
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        try require(jumped && followed == nil, "HTML anchors must scroll and track position without reopening the page.")
        _ = try await web.evaluateJavaScript("document.querySelector('a').click()")
        for _ in 0..<50 where followed == nil { try await Task.sleep(for: .milliseconds(50)) }
        try require(followed?.path == "/next.html" && followed?.fragment == "more", "The HTML link resolved incorrectly.")
        try require(tab.mode == .reading && tab.canEdit, "HTML must open in reading mode with source available.")
        tab.setMode(.source)
        for _ in 0..<50 where tab.sourceView == nil { try await Task.sleep(for: .milliseconds(50)) }
        try require(tab.sourceView?.string == original && !tab.dirty, "HTML source must preserve the original markup.")
        tab.setMode(.split)
        let split = try await webView(in: host, containing: "HTML fixture")
        tab.draft = original.replacingOccurrences(of: "31px", with: "38px")
        var updated = false
        for _ in 0..<100 {
            if (try? await split.evaluateJavaScript("getComputedStyle(document.querySelector('h1')).fontSize")) as? String == "38px" {
                updated = true
                break
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        try require(updated && tab.dirty && tab.sourceView != nil, "CSS-only edits failed to update the split preview.")
        try require(try Data(contentsOf: site.appendingPathComponent(path)) == Data(original.utf8),
                    "Previewing a draft modified the file.")
        tab.draft = original
        tab.setMode(.reading)
        _ = try await webView(in: host, containing: "HTML fixture")

        let saved = ReaderTab(location: FileLocation(root: site, path: "edit.htm"))
        try write(original, at: saved.location.path)
        saved.load()
        for _ in 0..<100 where saved.loading { try await Task.sleep(for: .milliseconds(50)) }
        saved.setMode(.source)
        let edited = original.replacingOccurrences(of: "HTML fixture", with: "Edited")
        saved.draft = edited
        try require(saved.save(), "Could not save the separate HTML fixture.")
        try require(try Data(contentsOf: site.appendingPathComponent("edit.htm")) == Data(edited.utf8),
                    "HTML save dropped source markup.")
        let protected = ReaderTab(location: location, readOnly: true)
        protected.load()
        for _ in 0..<100 where protected.loading { try await Task.sleep(for: .milliseconds(50)) }
        protected.setMode(.source)
        try require(protected.preview?.isHTML == true && !protected.canEdit && !protected.editing && !protected.save(),
                    "Read-only HTML previews must reject editing and saving.")
        print("Verified standalone HTML styles, relative assets, isolation, navigation, source, live preview and save.")
    }

    @MainActor
    static func verifyObservedEditing(root: URL) async throws {
        let file = root.appendingPathComponent("observed-original.md")
        try Data("# Original content\n".utf8).write(to: file)
        let tab = ReaderTab(location: FileLocation(root: root, path: file.lastPathComponent))
        @MainActor func finishLoading() async throws {
            let deadline = Date().addingTimeInterval(10)
            while tab.loading, Date() < deadline { try await Task.sleep(for: .milliseconds(50)) }
            try require(!tab.loading && tab.document != nil, "The observed native fixture did not finish loading.")
        }
        tab.load()
        try await finishLoading()
        tab.setMode(.source)
        try Data("# External content\n".utf8).write(to: file)
        tab.observedFileChanged(nil)
        try require(tab.editing && tab.draft == "# Original content\n", "Observation replaced an active editor.")
        try require(tab.leaveDraft(), "An unchanged editor could not return to reading.")
        try await finishLoading()
        try require(tab.document?.source == "# External content\n", "Leaving an unchanged editor must display the external change.")

        tab.setMode(.source)
        tab.draft = "# Keep my unsaved draft\n"
        try Data("# Another external change\n".utf8).write(to: file)
        tab.observedFileChanged(nil)
        try require(tab.draft == "# Keep my unsaved draft\n" && tab.error != nil, "An observed change must preserve an unsaved draft.")
        tab.draft = tab.document?.source ?? ""
        try require(tab.leaveDraft(), "Undoing the draft must permit deferred revalidation.")
        try await finishLoading()
        try require(tab.document?.source == "# Another external change\n", "Undoing a draft lost the pending external change.")
        try Data("# Changed in reading mode\n".utf8).write(to: file)
        tab.observedFileChanged(nil)
        try await finishLoading()
        try require(tab.document?.source == "# Changed in reading mode\n", "Reading-mode observation must still reload immediately.")
    }

    @MainActor
    static func webView(in root: NSView, containing text: String) async throws -> WKWebView {
        func views(_ view: NSView) -> [WKWebView] { (view as? WKWebView).map { [$0] } ?? view.subviews.flatMap(views) }
        for _ in 0..<300 {
            for view in views(root) {
                if !view.isLoading, let ready = try? await view.callAsyncJavaScript("return document.body?.innerText.includes(text) && [...document.images].every(i => i.complete)", arguments: ["text": text], contentWorld: .page), ready as? Bool == true {
                    return view
                }
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw CoreError(message: "Native reader did not display: \(text)")
    }

}
