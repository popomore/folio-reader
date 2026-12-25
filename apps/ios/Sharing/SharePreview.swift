import Foundation
import UniformTypeIdentifiers

struct SharePreview: Sendable {
    let title: String
    let detail: String
    let icon: String
    let url: URL?

    var isWebLink: Bool { url != nil }

    @MainActor
    static func placeholder(_ provider: NSItemProvider, title: String? = nil) -> Self {
        let name = provider.suggestedName?.trimmingCharacters(in: .whitespacesAndNewlines)
        if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
           !provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            return Self(title: clean(title) ?? clean(name) ?? "Web Link", detail: "Loading link…", icon: "link", url: nil)
        }
        let text = provider.registeredTypeIdentifiers.contains { UTType($0)?.conforms(to: .text) == true }
        let type = provider.registeredTypeIdentifiers.compactMap { UTType($0) }.first { $0.conforms(to: .data) }
        return Self(title: clean(name) ?? (text ? "Text Note" : "File"),
                    detail: text ? "Text" : type?.localizedDescription ?? "Shared File", icon: text ? "doc.text" : "doc", url: nil)
    }

    @MainActor
    static func load(_ provider: NSItemProvider, title: String? = nil) async -> Self {
        let initial = placeholder(provider, title: title)
        guard provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
              !provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) else { return initial }
        let url: URL? = await withCheckedContinuation { continuation in
            provider.loadObject(ofClass: NSURL.self) { value, _ in
                continuation.resume(returning: value as? URL)
            }
        }
        guard let url, ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
              var display = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return Self(title: initial.title, detail: "Web Link", icon: "link", url: nil)
        }
        display.user = nil
        display.password = nil
        return Self(title: clean(title) ?? clean(provider.suggestedName) ?? "Web Link",
                    detail: display.string ?? url.host ?? "Web Link", icon: "link", url: url)
    }

    private static func clean(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return String(value.prefix(512))
    }
}
