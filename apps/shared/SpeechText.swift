import Foundation
import NaturalLanguage
import WebKit

enum SpeechText {
    struct Passage: Equatable, Sendable {
        let text: String
        let language: String
    }

    @MainActor
    static func extract(from view: WKWebView) async throws -> String {
        let value = try await view.callAsyncJavaScript(extraction, arguments: [:], in: nil, contentWorld: .defaultClient)
        guard let text = value as? String, !text.isEmpty else {
            throw CoreError(message: "This document has no readable text.")
        }
        return text
    }

    // Traverse the rendered page without removing elements, changing selection or reading the Markdown source.
    private static let extraction = #"""
    const articles = document.querySelectorAll("article");
    const root = document.querySelector("main, [role=main]") ??
      (articles.length === 1 ? articles[0] : document.body);
    const skip = "nav, aside, [role=navigation], script, style, noscript, template, svg, canvas, " +
      "audio, video, button, input, select, textarea, [role=button], [hidden], [aria-hidden=true], " +
      "figure.diagram, pre:not(.plain), details:not([open]) > :not(summary)";
    function hidden(node) {
      const style = getComputedStyle(node);
      return node.matches(skip) || style.display === "none" || style.visibility === "hidden" || style.opacity === "0";
    }
    for (let parent = root?.parentElement; parent; parent = parent.parentElement) {
      if (hidden(parent)) return "";
    }
    const parts = [];
    function visit(node, preserve) {
      if (node.nodeType === Node.TEXT_NODE) {
        parts.push(preserve ? node.data : node.data.replace(/\s+/g, " "));
        return;
      }
      if (node.nodeType !== Node.ELEMENT_NODE || hidden(node)) return;
      const style = getComputedStyle(node);
      if (node.matches("p") && /^Source:\s*https?:\/\/\S+$/i.test(node.textContent.trim())) return;
      const block = node.matches("br, p, h1, h2, h3, h4, h5, h6, li, td, th") || style.display === "block";
      if (block) parts.push("\n");
      if (node.matches("details:not([open])")) {
        const summary = node.querySelector(":scope > summary");
        if (summary) visit(summary, false);
      } else {
        for (const child of node.childNodes) visit(child, style.whiteSpace.startsWith("pre"));
      }
      if (block) parts.push("\n");
    }
    if (root) visit(root);
    return parts.join("").split("\n").map(line => line.trim().replace(/\s+/g, " ")).filter(Boolean).join("\n");
    """#

    static func passages(_ text: String) throws -> [Passage] {
        let primary = try primaryLanguage(text)
        var result: [Passage] = []
        text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { sentence, _, _, stop in
            if Task.isCancelled { stop = true; return }
            guard let sentence else { return }
            // A Chinese sentence with Latin names or acronyms often scores as English.
            let language: String
            if sentence.contains(/\p{script=Hangul}/) { language = "ko" }
            else if sentence.contains(/\p{script=Han}/) { language = "zh" }
            else if ["zh", "ko"].contains(primary), sentence.contains(/\p{script=Latin}/) { language = "en" }
            else { language = primary }
            append(sentence, language: language, to: &result)
        }
        try Task.checkCancellation()
        guard !result.isEmpty else { throw CoreError(message: "This document has no readable text.") }
        return result
    }

    private static func primaryLanguage(_ text: String) throws -> String {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(text.prefix(2_048)))
        guard let (language, confidence) = recognizer.languageHypotheses(withMaximum: 1).first else { return "en" }
        if language == .simplifiedChinese || language == .traditionalChinese { return "zh" }
        // Single words and short headings can be ambiguous.
        if confidence < 0.5 { return "en" }
        guard ["en", "fr", "de", "es", "pt", "it", "ko"].contains(language.rawValue) else {
            throw CoreError(message: "This document’s language is not supported by Read Aloud.")
        }
        return language.rawValue
    }

    // NeuTTS caps each call at 30 seconds. Split long sentences at a clause or word when possible.
    private static func append(_ sentence: String, language: String, to result: inout [Passage]) {
        let limit = language == "zh" || language == "ko" ? 65 : 200
        var rest = sentence[...]
        while !rest.isEmpty {
            let prefix = rest.prefix(limit)
            var end = prefix.endIndex
            if end < rest.endIndex,
               let split = prefix.suffix(limit / 2).lastIndex(where: { $0.isWhitespace || ",;:，、；：".contains($0) }) {
                end = rest.index(after: split)
            }
            let text = rest[..<end].trimmingCharacters(in: .whitespacesAndNewlines)
            if text.contains(/[\p{L}\p{N}]/) {
                result.append(Passage(text: text, language: language))
            }
            rest = rest[end...]
        }
    }
}
