import Foundation
import UniformTypeIdentifiers

@MainActor
enum InboxPaste {
    static func receive(_ provider: NSItemProvider, into stage: ShareInbox.Stage) async throws {
        guard let type = ClipboardDocument.preferredType(in: provider.registeredTypeIdentifiers) else {
            throw ShareInbox.Failure(message: "Copy a file, image, link, or text and try again.")
        }
        if type.conforms(to: .fileURL) {
            try await ShareReceiver.receive(provider, into: stage)
            return
        }
        // Paste controls can vend Foundation objects without a raw UTF-8 representation.
        if type.conforms(to: .url) || type.conforms(to: .plainText),
           let source = await loadText(provider, type: type) {
            try await Task.detached(priority: .userInitiated) {
                let document = try ClipboardDocument.text(source)
                try stage.write(document.data, name: document.name)
            }.value
            return
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, error in
                do {
                    guard error == nil, let data else {
                        throw ShareInbox.Failure(message: "Folio could not read this item. Copy it again and allow pasting if prompted.")
                    }
                    let document = try ClipboardDocument.decode(data, type: type)
                    try stage.write(document.data, name: document.name)
                    continuation.resume()
                } catch { continuation.resume(throwing: error) }
            }
        }
    }

    private static func loadText(_ provider: NSItemProvider, type: UTType) async -> String? {
        await withCheckedContinuation { continuation in
            if type.conforms(to: .url) {
                provider.loadObject(ofClass: NSURL.self) { value, _ in
                    continuation.resume(returning: (value as? URL)?.absoluteString)
                }
            } else {
                provider.loadObject(ofClass: NSString.self) { value, _ in
                    continuation.resume(returning: value as? String)
                }
            }
        }
    }
}
