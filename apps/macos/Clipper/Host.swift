import Foundation

struct BrowserClip: Decodable {
    let title: String
    let markdown: String?
    let media: BrowserMedia?
    let source: URL?

    @MainActor
    func save(in directory: URL) async throws -> String {
        let files = FileManager.default
        let invalid = CharacterSet.controlCharacters.union(.init(charactersIn: "/:\\"))
        let cleaned = title.components(separatedBy: invalid).joined(separator: " ")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !cleaned.isEmpty, !cleaned.hasPrefix(".") else { throw CocoaError(.fileWriteInvalidFileName) }
        let id = UUID()
        let staging = directory.appendingPathComponent(".clip-\(id.uuidString)", isDirectory: true)
        try files.createDirectory(at: staging, withIntermediateDirectories: true)
        let stage = ShareInbox.Stage(id: id, directory: staging)
        defer { stage.discard() }

        let ext: String
        let stem: String
        var article = ""
        var images: [WebArticleImporter.DownloadedImage] = []
        let downloaded: URL?
        if let media, markdown == nil {
            let file = try await media.download(in: staging, source: source)
            downloaded = file
            ext = file.pathExtension
            let base = cleaned.lowercased().hasSuffix("." + ext) ? String(cleaned.dropLast(ext.count + 1)) : cleaned
            stem = ShareInbox.name(base, maxBytes: 180)
        } else if let markdown, media == nil, !markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            downloaded = nil
            ext = "md"
            stem = WebArticleImporter.articleStem(for: cleaned)
            article = markdown
            if let source {
                guard BrowserMedia.isWebURL(source) else { throw CocoaError(.fileReadUnsupportedScheme) }
                (article, images) = await WebArticleImporter.localizeImages(in: markdown, referer: source)
            }
        } else {
            throw CocoaError(.fileWriteUnknown)
        }

        // Publish the Markdown last so Inbox never shows an article with incomplete assets.
        for index in 1...10_000 {
            let suffix = index == 1 ? "" : " (\(index))"
            let candidate = ShareInbox.name(stem, maxBytes: 185 - suffix.utf8.count) + suffix
            let name = candidate + "." + ext
            let target = directory.appendingPathComponent(name)
            let assets = directory.appendingPathComponent(candidate + ".assets")
            if files.fileExists(atPath: target.path) || (ext == "md" && files.fileExists(atPath: assets.path)) {
                continue
            }
            var publishedAssets = false
            do {
                if media == nil {
                    try stage.markdownWithAssets(article, stem: candidate, images: images)
                    if !images.isEmpty {
                        try files.moveItem(at: staging.appendingPathComponent(assets.lastPathComponent), to: assets)
                        publishedAssets = true
                    }
                }
                try files.linkItem(at: downloaded ?? staging.appendingPathComponent(name), to: target)
                return name
            } catch {
                if publishedAssets { try files.removeItem(at: assets) }
                guard (error as? CocoaError)?.code == .fileWriteFileExists else { throw error }
            }
        }
        throw CocoaError(.fileWriteFileExists)
    }
}

@main
enum ClipperHost {
    static func read(_ count: Int) throws -> Data {
        var bytes = Data()
        while bytes.count < count {
            guard let chunk = try FileHandle.standardInput.read(upToCount: count - bytes.count), !chunk.isEmpty else {
                throw CocoaError(.fileReadCorruptFile)
            }
            bytes.append(chunk)
        }
        return bytes
    }

    @MainActor
    static func receive() async throws -> String {
        let size = try read(4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
        guard size > 0, size <= 4 * 1_024 * 1_024 else { throw CocoaError(.fileReadTooLarge) }
        let clip = try JSONDecoder().decode(BrowserClip.self, from: read(Int(size)))
        let app = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard let identifier = Bundle(url: app)?.bundleIdentifier,
              ["org.popomore.folio", "org.popomore.folio.preview", "org.popomore.folio.update-qa"].contains(identifier) else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try await clip.save(in: localInboxDirectory(for: identifier))
    }

    static func main() async throws {
        let reply: [String: String]
        do {
            reply = ["filename": try await receive()]
        } catch CocoaError.fileWriteInvalidFileName {
            reply = ["error": "Choose a visible title with letters or numbers."]
        } catch CocoaError.fileReadCorruptFile {
            reply = ["error": "The file is unavailable or in an unsupported format. Use a direct image, MP4, M4V or MOV URL."]
        } catch is URLError {
            reply = ["error": "The download failed. Check the URL and the 128 MiB file limit."]
        } catch {
            reply = ["error": "Folio could not save this clip to the local Inbox."]
        }
        let data = try JSONEncoder().encode(reply)
        var size = UInt32(data.count)
        try FileHandle.standardOutput.write(contentsOf: withUnsafeBytes(of: &size) { Data($0) })
        try FileHandle.standardOutput.write(contentsOf: data)
    }
}
