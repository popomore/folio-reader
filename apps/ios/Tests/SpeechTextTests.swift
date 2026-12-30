import WebKit
import XCTest
@testable import Folio

@MainActor
final class SpeechTextTests: XCTestCase {
    func testExtractsVisibleArticleWithoutChangingThePage() async throws {
        let view = try await load("""
            <style>.invisible { display: none }</style>
            <nav>Menu</nav>
            <article>
              <h1>Trip notes</h1>
              <p>Source: <a href="https://example.org/story">https://example.org/story</a></p>
              <p>See <a href="https://example.org/">the <em>whole</em> story</a>.<br>Day two.</p>
              <pre><code>let debug = true</code></pre>
              <figure class="diagram">Diagram controls</figure>
              <p hidden>Hidden</p><div class="invisible"><p>Invisible</p></div>
              <aside>Related</aside><button>Copy</button><span aria-hidden="true">Icon</span>
              <p>Try <code>Folio</code> today.</p>
            </article>
            <footer>Outside the article</footer>
            """)
        let before = try await view.evaluateJavaScript("document.body.innerHTML") as? String
        let text = try await SpeechText.extract(from: view)
        XCTAssertEqual(text, "Trip notes\nSee the whole story.\nDay two.\nTry Folio today.")
        let after = try await view.evaluateJavaScript("document.body.innerHTML") as? String
        XCTAssertEqual(before, after)
    }

    func testPlainTextAndStandaloneHTML() async throws {
        let text = try await SpeechText.extract(from: load("<article><pre class='plain'>First line\n第二行</pre></article>"))
        XCTAssertEqual(text, "First line\n第二行")
        let html = try await SpeechText.extract(from: load("<header>Site</header><main><h2>Title</h2><p>Body.</p></main>"))
        XCTAssertEqual(html, "Title\nBody.")
    }

    func testMixedArticleSwitchesAtSentenceBoundaries() throws {
        let passages = try SpeechText.passages("在 Folio 中阅读 HTML 文档。This sentence is in English.\n接下来读中文。")
        XCTAssertEqual(passages.map(\.language), ["zh", "en", "zh"])
        XCTAssertEqual(passages.first?.text, "在 Folio 中阅读 HTML 文档。")
    }

    func testLongSentencesStayBoundedAndInOrder() throws {
        let chinese = String(repeating: "穿过车站，继续向前走", count: 45) + "。"
        let english = String(repeating: "The path continues across the fields ", count: 30) + "until sunset."
        let passages = try SpeechText.passages(chinese + "\n" + english)
        let zh = passages.filter { $0.language == "zh" }.map(\.text)
        let en = passages.filter { $0.language == "en" }.map(\.text)
        XCTAssertTrue(zh.allSatisfy { $0.count <= 65 })
        XCTAssertTrue(en.allSatisfy { $0.count <= 200 })
        XCTAssertEqual(zh.joined(), chinese)
        XCTAssertEqual(en.joined(separator: " "), english)
    }

    func testEmptyAndUnsupportedDocumentsGiveAnError() {
        XCTAssertThrowsError(try SpeechText.passages("  \n — … 🗞️ "))
        XCTAssertThrowsError(try SpeechText.passages("今日は公園に行きました。とても楽しかったです。"))
    }

    func testReadAloudRequiresConsentAndDetachesFromTheOldPage() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let speech = ReadAloud(models: SpeechModels(directory: folder))
        let view = try await load("<article>A local article.</article>")
        speech.page = view
        speech.read(chineseVoice: "lin")
        XCTAssertTrue(speech.confirmDownload)
        XCTAssertFalse(speech.active)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        speech.detach(view)
        XCTAssertFalse(speech.confirmDownload)
        XCTAssertNil(speech.page)
    }

    func testRejectsCorruptModelBeforeOpeningIt() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("neutts-backbone-q8_0.gguf")
        try Data("not a model".utf8).write(to: file)
        do {
            try await SpeechModels(directory: folder).prepare(allowDownload: false)
            XCTFail("A corrupt model was accepted.")
        } catch is CoreError {
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        }
    }

    private func load(_ html: String) async throws -> WKWebView {
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
        view.loadHTMLString(html, baseURL: nil)
        for _ in 0..<100 where view.isLoading { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertFalse(view.isLoading)
        return view
    }
}
