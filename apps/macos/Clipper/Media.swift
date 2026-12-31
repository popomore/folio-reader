import AVFoundation
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct BrowserMedia: Decodable {
    enum Kind: String, Decodable { case image, video }

    let kind: Kind
    let url: URL

    private final class Limit: NSObject, URLSessionDownloadDelegate {
        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                        didFinishDownloadingTo location: URL) {}

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
            if max(totalBytesWritten, totalBytesExpectedToWrite) > ShareInbox.maximumFileBytes {
                downloadTask.cancel()
            }
        }
    }

    func download(in directory: URL, source: URL?) async throws -> URL {
        guard Self.isWebURL(url) else { throw CocoaError(.fileReadUnsupportedScheme) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCache = nil
        configuration.timeoutIntervalForResource = 300
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        if let source, let referer = WebArticleImporter.refererHeader(for: source) {
            request.setValue(referer, forHTTPHeaderField: "Referer")
        }
        let (temporary, response) = try await session.download(for: request, delegate: Limit())
        defer { try? FileManager.default.removeItem(at: temporary) }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let final = http.url, Self.isWebURL(final),
              let size = try temporary.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size > 0, size <= ShareInbox.maximumFileBytes else { throw CocoaError(.fileReadCorruptFile) }

        let ext = try fileExtension(for: temporary)
        let file = directory.appendingPathComponent("media." + ext)
        try FileManager.default.moveItem(at: temporary, to: file)
        if kind == .video {
            // AVFoundation uses the file extension when choosing a movie reader.
            let asset = AVURLAsset(url: file)
            guard let tracks = try? await asset.loadTracks(withMediaType: .video), !tracks.isEmpty else {
                throw CocoaError(.fileReadCorruptFile)
            }
        }
        return file
    }

    static func isWebURL(_ url: URL) -> Bool {
        ["http", "https"].contains(url.scheme?.lowercased() ?? "") &&
            url.host != nil && url.user == nil && url.password == nil
    }

    private func fileExtension(for file: URL) throws -> String {
        switch kind {
        case .image:
            guard let image = CGImageSourceCreateWithURL(file as CFURL, nil),
                  let type = CGImageSourceGetType(image),
                  let ext = UTType(type as String)?.preferredFilenameExtension,
                  ["jpg", "jpeg", "png", "gif", "webp", "heic", "tiff", "bmp", "avif"].contains(ext),
                  CGImageSourceGetCount(image) > 0 else { throw CocoaError(.fileReadCorruptFile) }
            return ext
        case .video:
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            guard let header = try handle.read(upToCount: 12), header.count == 12 else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let atom = header[4..<8]
            if atom == Data("ftyp".utf8) {
                if header[8..<12] == Data("qt  ".utf8) { return "mov" }
                return header[8..<12] == Data("M4V ".utf8) ? "m4v" : "mp4"
            }
            if atom == Data("moov".utf8) || atom == Data("mdat".utf8) || atom == Data("wide".utf8) || atom == Data("free".utf8) {
                return "mov"
            }
            throw CocoaError(.fileReadCorruptFile)
        }
    }
}
