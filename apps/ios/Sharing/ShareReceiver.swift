import Foundation
import UniformTypeIdentifiers

@MainActor
enum ShareReceiver {
    static func saveLink(_ url: URL, into stage: ShareInbox.Stage) throws {
        guard ["https", "http"].contains(url.scheme?.lowercased() ?? "") else {
            throw ShareInbox.Failure(message: "Share a file or a web link with Folio.")
        }
        try stage.text("# Shared Link\n\n<\(url.absoluteString)>\n", name: "Shared Link.md")
    }

    static func saveExtractedArticle(_ article: WebArticleImporter.ExtractedArticle, into stage: ShareInbox.Stage) throws {
        var stem = article.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if stem.lowercased().hasSuffix(".md") {
            stem = String(stem.dropLast(3)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if stem.isEmpty { stem = "Saved Article" }
        // Reserve 3 UTF-8 bytes for ".md" so Stage.target's 200-byte cap never trims the suffix.
        let sanitized = ShareInbox.name(stem, maxBytes: 197)
        try stage.text(article.markdown, name: "\(sanitized).md")
    }

    static func receive(_ provider: NSItemProvider, into stage: ShareInbox.Stage) async throws {
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            do {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                    provider.loadObject(ofClass: NSURL.self) { value, error in
                        do {
                            if let error { throw error }
                            guard let url = value as? URL, url.isFileURL else { throw ShareInbox.Failure(message: "This file could not be received.") }
                            try stage.copy(url)
                            continuation.resume()
                        } catch { continuation.resume(throwing: error) }
                    }
                }
            } catch {
                guard let type = provider.registeredTypeIdentifiers.first(where: {
                    guard let type = UTType($0) else { return false }
                    return type.conforms(to: .data) && !type.conforms(to: .url)
                }) else { throw error }
                try await receiveFile(provider, type: type, into: stage)
            }
            return
        }
        if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                provider.loadObject(ofClass: NSURL.self) { value, error in
                    do {
                        if let error { throw error }
                        guard let url = value as? URL, ["https", "http"].contains(url.scheme?.lowercased() ?? "") else {
                            throw ShareInbox.Failure(message: "Share a file or a web link with Folio.")
                        }
                        try stage.text("# Shared Link\n\n<\(url.absoluteString)>\n", name: "Shared Link.md")
                        continuation.resume()
                    } catch { continuation.resume(throwing: error) }
                }
            }
            return
        }
        let fileType = provider.registeredTypeIdentifiers.first {
            guard let type = UTType($0) else { return false }
            return type.conforms(to: .data) && !type.conforms(to: .text) && !type.conforms(to: .url)
        }
        if let type = fileType {
            try await receiveFile(provider, type: type, into: stage)
        } else if let type = provider.registeredTypeIdentifiers.first(where: { UTType($0)?.conforms(to: .text) == true }) {
            try await receiveFile(provider, type: type, into: stage)
        } else { throw ShareInbox.Failure(message: "This item cannot be saved as a file, link, or text.") }
    }

    private static func receiveFile(_ provider: NSItemProvider, type: String, into stage: ShareInbox.Stage) async throws {
        let suggested = provider.suggestedName
        let ext = UTType(type)?.preferredFilenameExtension
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            provider.loadFileRepresentation(forTypeIdentifier: type) { url, error in
                do {
                    if let error { throw error }
                    guard let url else { throw ShareInbox.Failure(message: "This shared file is unavailable.") }
                    var name = suggested ?? url.lastPathComponent
                    if URL(fileURLWithPath: name).pathExtension.isEmpty, let ext { name += ".\(ext)" }
                    try stage.copy(url, suggestedName: name)
                    continuation.resume()
                } catch { continuation.resume(throwing: error) }
            }
        }
    }
}
