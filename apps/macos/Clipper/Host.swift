import AppKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct BrowserBinaryFile: Decodable {
    let format: String
    let data: String
}

struct BrowserPDFClip: Decodable {
    let html: String
    let layout: String?
}

struct BrowserClipRequest: Decodable {
    let action: String?
    let title: String?
    let markdown: String?
    let media: BrowserMedia?
    let file: BrowserBinaryFile?
    let pdf: BrowserPDFClip?
    let source: URL?
    let destination: String?
    let offlineAssets: Bool?
    let filename: String?
    let uploadId: String?
    let data: String?
    let format: String?
}

struct ClipperDestination: Encodable {
    let id: String
    let label: String
    let kind: String
}

struct ClipperReply: Encodable {
    var ok: Bool?
    var filename: String?
    var destination: String?
    var bundle: String?
    var destinations: [ClipperDestination]?
    var error: String?
}

enum ClipperValidation {
    static let allowedBinaryFormats: Set<String> = ["pdf", "png", "webp"]

    static func cleanTitle(_ title: String) throws -> String {
        let invalid = CharacterSet.controlCharacters.union(.init(charactersIn: "/:\\"))
        let cleaned = title.components(separatedBy: invalid).joined(separator: " ")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !cleaned.isEmpty, !cleaned.hasPrefix(".") else { throw CocoaError(.fileWriteInvalidFileName) }
        return cleaned
    }

    static func validateBinary(_ data: Data, expectedFormat: String) throws -> String {
        let format = expectedFormat.lowercased()
        guard allowedBinaryFormats.contains(format),
              !data.isEmpty, data.count <= ShareInbox.maximumFileBytes else {
            throw CocoaError(.fileReadCorruptFile)
        }
        if format == "pdf" {
            guard data.starts(with: Data("%PDF-".utf8)) else { throw CocoaError(.fileReadCorruptFile) }
            return "pdf"
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source),
              let ext = UTType(type as String)?.preferredFilenameExtension?.lowercased(),
              ["png", "webp"].contains(ext),
              CGImageSourceGetCount(source) > 0 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return ext
    }

    static func validUploadID(_ raw: String?) throws -> UUID {
        guard let raw, let id = UUID(uuidString: raw) else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        return id
    }
}

@MainActor
enum ClipperStorage {
    static func iCloudInboxDirectory(for bundle: Bundle) -> URL? {
        guard let environment = bundle.object(forInfoDictionaryKey: "FolioCloudEnvironment") as? String,
              ["Development", "Production"].contains(environment) else {
            return nil
        }
        let container = (bundle.object(forInfoDictionaryKey: "FolioCloudContainer") as? String)
            .flatMap { $0.isEmpty ? nil : $0 } ?? "iCloud.org.popomore.folio"
        let folderName = container.replacingOccurrences(of: ".", with: "~")
        let base = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents", isDirectory: true)
        var current = base
        for component in [folderName, "Documents", "Inbox", environment] {
            current.appendPathComponent(component, isDirectory: true)
            guard let values = try? current.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                  values.isDirectory == true, values.isSymbolicLink != true else {
                return nil
            }
        }
        return current
    }

    static func availableDestinations(for bundle: Bundle) -> [ClipperDestination] {
        var list = [ClipperDestination(id: "local", label: "Inbox · On This Mac", kind: "inbox")]
        if iCloudInboxDirectory(for: bundle) != nil {
            list.append(ClipperDestination(id: "icloud", label: "iCloud Inbox", kind: "icloud"))
        }
        return list
    }

    static func targetDirectory(for destination: String?, bundle: Bundle, identifier: String) throws -> (id: String, url: URL) {
        if destination == "icloud" {
            guard let cloud = iCloudInboxDirectory(for: bundle) else {
                throw CocoaError(.fileNoSuchFile)
            }
            return ("icloud", cloud)
        }
        let local = localInboxDirectory(for: identifier)
        try FileManager.default.createDirectory(at: local, withIntermediateDirectories: true)
        return ("local", local)
    }

    static func publish(stem: String, ext: String, directory: URL,
                        writeToStage: (String, URL) throws -> Bool) throws -> String {
        let files = FileManager.default
        let staging = directory.appendingPathComponent(".clip-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: staging) }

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
                let hasAssets = try writeToStage(candidate, staging)
                if hasAssets {
                    try files.moveItem(at: staging.appendingPathComponent(assets.lastPathComponent), to: assets)
                    publishedAssets = true
                }
                try files.linkItem(at: staging.appendingPathComponent(name), to: target)
                return name
            } catch {
                if publishedAssets { try? files.removeItem(at: assets) }
                guard (error as? CocoaError)?.code == .fileWriteFileExists else { throw error }
            }
        }
        throw CocoaError(.fileWriteFileExists)
    }

    static func saveClip(_ request: BrowserClipRequest, in directory: URL) async throws -> String {
        let cleaned = try ClipperValidation.cleanTitle(request.title ?? "")

        if let media = request.media, request.markdown == nil, request.file == nil, request.pdf == nil {
            let staging = directory.appendingPathComponent(".clip-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: staging) }

            let downloaded = try await media.download(in: staging, source: request.source)
            let ext = downloaded.pathExtension
            let base = cleaned.lowercased().hasSuffix("." + ext) ? String(cleaned.dropLast(ext.count + 1)) : cleaned
            let stem = ShareInbox.name(base, maxBytes: 180)
            return try publish(stem: stem, ext: ext, directory: directory) { candidate, stageDir in
                let staged = stageDir.appendingPathComponent(candidate + "." + ext)
                if !FileManager.default.fileExists(atPath: staged.path) {
                    try FileManager.default.linkItem(at: downloaded, to: staged)
                }
                return false
            }
        }

        if let file = request.file, request.markdown == nil, request.media == nil, request.pdf == nil {
            guard let raw = Data(base64Encoded: file.data) else { throw CocoaError(.fileReadCorruptFile) }
            let ext = try ClipperValidation.validateBinary(raw, expectedFormat: file.format)
            let base = cleaned.lowercased().hasSuffix("." + ext) ? String(cleaned.dropLast(ext.count + 1)) : cleaned
            let stem = ShareInbox.name(base, maxBytes: 180)
            return try publish(stem: stem, ext: ext, directory: directory) { candidate, stageDir in
                try raw.write(to: stageDir.appendingPathComponent(candidate + "." + ext), options: .atomic)
                return false
            }
        }

        if let pdf = request.pdf, request.markdown == nil, request.media == nil, request.file == nil {
            guard !pdf.html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let baseURL = request.source.flatMap { BrowserMedia.isWebURL($0) ? $0 : nil }
            let data = try await PDFRenderer.render(html: pdf.html, baseURL: baseURL, layout: pdf.layout ?? "a4")
            let ext = try ClipperValidation.validateBinary(data, expectedFormat: "pdf")
            let base = cleaned.lowercased().hasSuffix(".pdf") ? String(cleaned.dropLast(4)) : cleaned
            let stem = ShareInbox.name(base, maxBytes: 180)
            return try publish(stem: stem, ext: ext, directory: directory) { candidate, stageDir in
                try data.write(to: stageDir.appendingPathComponent(candidate + "." + ext), options: .atomic)
                return false
            }
        }

        if let markdown = request.markdown, request.media == nil, request.file == nil, request.pdf == nil,
           !markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let stem = WebArticleImporter.articleStem(for: cleaned)
            var article = markdown
            var images: [WebArticleImporter.DownloadedImage] = []
            if let source = request.source, request.offlineAssets != false {
                guard BrowserMedia.isWebURL(source) else { throw CocoaError(.fileReadUnsupportedScheme) }
                (article, images) = await WebArticleImporter.localizeImages(in: markdown, referer: source)
            }
            return try publish(stem: stem, ext: "md", directory: directory) { candidate, stageDir in
                let stage = ShareInbox.Stage(id: UUID(), directory: stageDir)
                try stage.markdownWithAssets(article, stem: candidate, images: images)
                return !images.isEmpty
            }
        }

        throw CocoaError(.fileWriteUnknown)
    }

    static func stageChunk(_ request: BrowserClipRequest, in directory: URL) throws {
        let uploadID = try ClipperValidation.validUploadID(request.uploadId)
        guard let encoded = request.data, let chunk = Data(base64Encoded: encoded), !chunk.isEmpty else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let path = directory.appendingPathComponent(".clip-upload-\(uploadID.uuidString)")
        let existingSize = (try? path.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard existingSize + chunk.count <= ShareInbox.maximumFileBytes else {
            try? FileManager.default.removeItem(at: path)
            throw CocoaError(.fileReadTooLarge)
        }
        if FileManager.default.fileExists(atPath: path.path) {
            let handle = try FileHandle(forWritingTo: path)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: chunk)
        } else {
            try chunk.write(to: path, options: .atomic)
        }
    }

    static func commitUpload(_ request: BrowserClipRequest, in directory: URL) throws -> String {
        let uploadID = try ClipperValidation.validUploadID(request.uploadId)
        let path = directory.appendingPathComponent(".clip-upload-\(uploadID.uuidString)")
        defer { try? FileManager.default.removeItem(at: path) }
        let data = try Data(contentsOf: path)
        let ext = try ClipperValidation.validateBinary(data, expectedFormat: request.format ?? "")
        let cleaned = try ClipperValidation.cleanTitle(request.title ?? "")
        let base = cleaned.lowercased().hasSuffix("." + ext) ? String(cleaned.dropLast(ext.count + 1)) : cleaned
        let stem = ShareInbox.name(base, maxBytes: 180)
        return try publish(stem: stem, ext: ext, directory: directory) { candidate, stageDir in
            try data.write(to: stageDir.appendingPathComponent(candidate + "." + ext), options: .atomic)
            return false
        }
    }

    static func openClip(filename: String, in directory: URL, appURL: URL) throws {
        guard !filename.isEmpty, !filename.hasPrefix("."),
              !filename.contains("/"), !filename.contains("\\"), !filename.contains(":") else {
            throw CocoaError(.fileReadInvalidFileName)
        }
        let target = directory.appendingPathComponent(filename)
        let values = try target.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else {
            throw CocoaError(.fileNoSuchFile)
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = ["-a", appURL.path, target.path]
        try process.run()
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
    static func handle() async throws -> ClipperReply {
        let size = try read(4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
        guard size > 0, size <= 4 * 1_024 * 1_024 else { throw CocoaError(.fileReadTooLarge) }
        let request = try JSONDecoder().decode(BrowserClipRequest.self, from: read(Int(size)))
        let app = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard let bundle = Bundle(url: app),
              let identifier = bundle.bundleIdentifier,
              ["org.popomore.folio", "org.popomore.folio.preview", "org.popomore.folio.update-qa"].contains(identifier) else {
            throw CocoaError(.fileNoSuchFile)
        }

        switch request.action {
        case "ping":
            return ClipperReply(ok: true, bundle: identifier,
                                destinations: ClipperStorage.availableDestinations(for: bundle))
        case "open":
            let target = try ClipperStorage.targetDirectory(for: request.destination, bundle: bundle, identifier: identifier)
            let name = request.filename ?? ""
            try ClipperStorage.openClip(filename: name, in: target.url, appURL: app)
            return ClipperReply(ok: true, filename: name, destination: target.id)
        case "stage":
            let target = try ClipperStorage.targetDirectory(for: request.destination, bundle: bundle, identifier: identifier)
            try ClipperStorage.stageChunk(request, in: target.url)
            return ClipperReply(ok: true)
        case "commit":
            let target = try ClipperStorage.targetDirectory(for: request.destination, bundle: bundle, identifier: identifier)
            let name = try ClipperStorage.commitUpload(request, in: target.url)
            return ClipperReply(filename: name, destination: request.destination != nil ? target.id : nil)
        case nil, "clip":
            let target = try ClipperStorage.targetDirectory(for: request.destination, bundle: bundle, identifier: identifier)
            let name = try await ClipperStorage.saveClip(request, in: target.url)
            return ClipperReply(filename: name, destination: request.destination != nil ? target.id : nil)
        default:
            throw CocoaError(.fileWriteUnknown)
        }
    }

    static func main() async throws {
        let reply: ClipperReply
        do {
            reply = try await handle()
        } catch {
            reply = ClipperReply(error: error.localizedDescription)
        }
        let body = try JSONEncoder().encode(reply)
        var length = UInt32(body.count).littleEndian
        FileHandle.standardOutput.write(Data(bytes: &length, count: 4) + body)
    }
}
