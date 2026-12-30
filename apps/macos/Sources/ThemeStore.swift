import CryptoKit
import Foundation
import Observation

@MainActor
@Observable
final class ThemeStore {
    static let shared = ThemeStore(bundle: .main)

    /// SHA-256 digests of unmodified historical bundled defaults seeded by "Open Theme Folder", keyed by mode.
    /// Ignoring these unmodified copies lets bundled palette upgrades take effect while preserving any user edits
    /// (including deliberate cross-mode customizations such as copying an older dark palette into folio-light.json).
    static let legacyBundledDigests: [ThemeMode: Set<String>] = [
        .light: [
            "286f5166451420f21c16cb179517d2d7b681fe420180ccfadeda46c3d147e63c",
            "4521676c2bdec3ec1b9b66658d7125877e656c53b32bda222564b3fcbb2e9323",
            "4cdbca3ee6f41560a1bad19c85dedfb6be076415cf8f001459d2b9ccfeeb162d",
            "7b2a7b0812f40671e5c1fe7044dfc6b0758a4c275abae62a6cf2720161bfcf8a",
        ],
        .dark: [
            "f7317dd2d9bd2388a1e3414c17a2bd606c7dba62d4665738ab0817506fc52df0",
            "e1c4a18d31ef9c33724e043131b9f8e0752b4afb621e3739e4e8685f8ae175f8",
            "c47b9367bd3d03108e374729c13295c422372f1e7a51127f205c84ef1a36b3fb",
            "947ec92e3517c6764764954b0fe7db0359738b06ed1708997029372365f5cd7e",
        ],
    ]

    let directory: URL
    private let bundle: Bundle
    private var palettes: [ThemeMode: FolioTheme] = [:]
    private(set) var problems: [String] = []

    init(bundle: Bundle, directory: URL? = nil) {
        self.bundle = bundle
        self.directory = directory ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support", isDirectory: true)
            .appendingPathComponent(bundle.bundleIdentifier ?? "org.popomore.folio", isDirectory: true)
            .appendingPathComponent("Themes", isDirectory: true)
        reload()
    }

    subscript(_ mode: ThemeMode) -> FolioTheme { palettes[mode] ?? .system }

    func reload() {
        var updated = palettes
        var failures: [String] = []
        for mode in ThemeMode.allCases {
            var filename = mode.filename
            do {
                let defaults = try FolioTheme.read(FolioTheme.bundledURL(for: mode, in: bundle))
                updated[mode] = updated[mode] ?? defaults
                if let custom = try readOverride(filename, mode: mode, over: defaults) {
                    updated[mode] = custom
                } else {
                    filename = mode.legacyFilename
                    updated[mode] = try readOverride(filename, mode: mode, over: defaults) ?? defaults
                }
            } catch {
                failures.append("\(filename) — \(error.localizedDescription)")
            }
        }
        palettes = updated
        problems = failures
    }

    func prepareDirectory() throws {
        let files = FileManager.default
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        for mode in ThemeMode.allCases {
            let destination = directory.appendingPathComponent(mode.filename)
            let legacy = directory.appendingPathComponent(mode.legacyFilename)
            let bundled = try FolioTheme.bundledURL(for: mode, in: bundle)
            if Self.isLegacyBundledFile(destination, mode: mode) {
                try? files.removeItem(at: destination)
            }
            if Self.isLegacyBundledFile(legacy, mode: mode) {
                try? files.removeItem(at: legacy)
            }
            do {
                do {
                    try files.moveItem(at: legacy, to: destination)
                } catch let error as NSError where Self.isMissingFile(error) {
                    try files.copyItem(at: bundled, to: destination)
                }
            } catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileWriteFileExistsError {
                // User edits and files created by another instance take precedence.
            }
        }
    }

    func resetToDefaults() throws {
        defer { reload() }
        let files = FileManager.default
        for mode in ThemeMode.allCases {
            for name in [mode.filename, mode.legacyFilename] {
                let url = directory.appendingPathComponent(name)
                do {
                    try files.removeItem(at: url)
                } catch let error as NSError where Self.isMissingFile(error) {
                    // Already using bundled defaults.
                }
            }
        }
    }

    private func readOverride(_ filename: String, mode: ThemeMode, over defaults: FolioTheme) throws -> FolioTheme? {
        let url = directory.appendingPathComponent(filename)
        if Self.isLegacyBundledFile(url, mode: mode) { return nil }
        do {
            return try FolioTheme.read(url, over: defaults)
        } catch let error as NSError where Self.isMissingFile(error) {
            return nil
        }
    }

    private static func isLegacyBundledFile(_ url: URL, mode: ThemeMode) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true, (values.fileSize ?? 0) <= 64 * 1024,
              let data = try? Data(contentsOf: url) else { return false }
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return legacyBundledDigests[mode]?.contains(digest) == true
    }

    private static func isMissingFile(_ error: NSError) -> Bool {
        error.domain == NSCocoaErrorDomain && (error.code == NSFileNoSuchFileError || error.code == NSFileReadNoSuchFileError)
    }
}
