import CryptoKit
import Foundation

struct SpeechModels: Sendable {
    // This public redistribution has the same LFS hashes as neuphonic/neutts-mini-1.
    private static let source = URL(string: "https://huggingface.co/brevitech/neutts-mini-1-web/resolve/f543c7d1ea564f1ca48c5e79edaaa49ab7652832/")!
    private static let files = [
        ("neutts-backbone-q8_0.gguf", 54_083_840, "03385d49ed39ff33cb560cb996b4d687c2bd504d9f9cc4bc1e829ee6deb7c119"),
        ("neutts-decoder-q8_0.gguf", 24_452_704, "3d08dd4dc9ba827b15aa14dc6e3f84bf5fee78d72f4e70ceb204090025bdc72d")
    ]

    let directory: URL

    init(directory: URL = URL.applicationSupportDirectory
        .appendingPathComponent(Bundle.main.bundleIdentifier ?? "org.popomore.folio.tests")
        .appendingPathComponent("NeuTTS-Mini-1")) {
        self.directory = directory
    }

    var installed: Bool {
        Self.files.allSatisfy { name, size, _ in
            let values = try? directory.appendingPathComponent(name).resourceValues(forKeys: [.fileSizeKey])
            return values?.fileSize == size
        }
    }

    func prepare(allowDownload: Bool) async throws {
        let manager = FileManager.default
        var folder = directory
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        var metadata = URLResourceValues()
        metadata.isExcludedFromBackup = true
        try folder.setResourceValues(metadata)
        for (name, size, sha256) in Self.files {
            try Task.checkCancellation()
            let file = directory.appendingPathComponent(name)
            func valid(_ url: URL) throws -> Bool {
                guard try url.resourceValues(forKeys: [.fileSizeKey]).fileSize == size else { return false }
                let data = try Data(contentsOf: url, options: .mappedIfSafe)
                return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() == sha256
            }
            if manager.fileExists(atPath: file.path) {
                if try valid(file) { continue }
                try manager.removeItem(at: file)
            }
            guard allowDownload else {
                throw CoreError(message: "The speech model is missing or damaged. Start Read Aloud again to download it.")
            }
            let (temporary, response) = try await URLSession.shared.download(from: Self.source.appendingPathComponent(name))
            defer { try? manager.removeItem(at: temporary) }
            try Task.checkCancellation()
            guard (response as? HTTPURLResponse)?.statusCode == 200, try valid(temporary) else {
                throw CoreError(message: "The NeuTTS Mini 1 download could not be verified. Try again later.")
            }
            try manager.moveItem(at: temporary, to: file)
        }
    }
}
