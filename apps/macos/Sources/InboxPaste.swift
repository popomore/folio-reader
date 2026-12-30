import AppKit
import UniformTypeIdentifiers

/// Snapshot one representation per item while the user's paste action is active.
enum InboxPaste: Sendable {
    case file(InboxEntry)
    case data(Data, UTType)

    @MainActor
    static func read(_ pasteboard: NSPasteboard) throws -> [Self] {
        let unsupported = CloudFailure.message("Copy text, a link, an image, a PDF, or a file and try again.")
        guard let items = pasteboard.pasteboardItems, !items.isEmpty else { throw unsupported }
        guard items.count <= 20 else { throw CloudFailure.message("Paste up to 20 items at a time.") }
        var remaining = 512 * 1_024 * 1_024
        return try items.map { item in
            guard let type = ClipboardDocument.preferredType(in: item.types.map(\.rawValue)) else { throw unsupported }
            let value: Self
            let size: Int
            if type == .fileURL {
                guard let path = item.string(forType: .fileURL), let url = URL(string: path),
                      url.isFileURL, !url.lastPathComponent.hasPrefix("."),
                      let entry = try? InboxEntry(url), let bytes = entry.size else {
                    throw CloudFailure.message("Copy individual, visible files and try again.")
                }
                value = .file(entry)
                size = bytes
            } else {
                guard let data = item.data(forType: .init(type.identifier)) else { throw unsupported }
                value = .data(data, type)
                size = data.count
            }
            guard size <= min(128 * 1_024 * 1_024, remaining) else {
                throw CloudFailure.message("Pasted items exceed the 128 MiB per file or 512 MiB total limit.")
            }
            remaining -= size
            return value
        }
    }

    func stage(in directory: URL) throws -> InboxEntry {
        switch self {
        case .file(let entry): return entry
        case .data(let data, let type):
            let document = try ClipboardDocument.decode(data, type: type)
            let folder = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent(document.name)
            try document.data.write(to: url)
            return try InboxEntry(url)
        }
    }
}
