import Foundation
import ZIPFoundation

struct ZIPItem: Identifiable, Sendable {
    let path: String
    let directory: Bool
    let bytes: Int64
    let unavailable: String?
    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }
}

final class ZIPContents: Sendable {
    struct Limits: Sendable {
        var inputBytes = 128 * 1_024 * 1_024
        var fileBytes = 128 * 1_024 * 1_024
        var totalBytes = 256 * 1_024 * 1_024
        var entries = 10_000
        var seconds: Double = 30
    }

    let root: URL
    let items: [ZIPItem]
    let bytes: Int64
    private init(root: URL, items: [ZIPItem], bytes: Int64) {
        self.root = root
        self.items = items
        self.bytes = bytes
    }
    deinit { try? FileManager.default.removeItem(at: root) }

    static func open(_ file: URL, limits: Limits = Limits()) throws -> ZIPContents {
        guard ["zip", "epub"].contains(file.pathExtension.lowercased()) else {
            throw CoreError(message: "iOS previews ZIP archives. Use Share to open other archive formats in another app.")
        }
        let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, size <= limits.inputBytes else {
            throw CoreError(message: "This archive exceeds the 128 MiB input limit or is not a regular file.")
        }
        let expected = try entryCount(file, size: size, limit: limits.entries)
        let archive = try Archive(url: file, accessMode: .read)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FolioZIP-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        do {
            let deadline = Date().addingTimeInterval(limits.seconds)
            var items: [ZIPItem] = []
            var explicit: Set<String> = []
            var paths: [String: Bool] = [:]
            var total = 0
            var count = 0
            for entry in archive {
                try check(deadline)
                count += 1
                guard count <= expected, entry.uncompressedSize <= UInt64(limits.fileBytes),
                      entry.uncompressedSize <= UInt64(limits.totalBytes - total) else {
                    throw CoreError(message: "This archive exceeds the unpacked preview limits (128 MiB per file, 256 MiB total).")
                }
                let directory = entry.type == .directory
                let path = try safePath(entry.path, directory: directory)
                if path.isEmpty { continue }
                let key = path.precomposedStringWithCanonicalMapping.lowercased()
                guard explicit.insert(key).inserted else { throw conflict() }
                let parts = path.split(separator: "/")
                for end in 1...parts.count {
                    let part = parts.prefix(end).joined(separator: "/").precomposedStringWithCanonicalMapping.lowercased()
                    let isDirectory = end < parts.count || directory
                    if let previous = paths[part], previous != isDirectory { throw conflict() }
                    paths[part] = isDirectory
                    guard paths.count <= limits.entries else { throw CoreError(message: "This archive contains too many entries (maximum 10,000).") }
                }
                let reason = entry.type == .symlink ? "Symbolic links are not previewed."
                    : parts.contains(where: { $0.lowercased() == ".git" }) ? "Git metadata is not previewed." : nil
                let target = root.appendingPathComponent(path)
                if directory, reason == nil {
                    try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
                }
                var handle: FileHandle?
                if entry.type == .file, reason == nil {
                    try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                    guard FileManager.default.createFile(atPath: target.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { throw conflict() }
                    handle = try FileHandle(forWritingTo: target)
                }
                defer { try? handle?.close() }
                var written = 0
                let crc = try archive.extract(entry, bufferSize: 65_536) { chunk in
                    try check(deadline)
                    guard chunk.count <= limits.fileBytes - written, chunk.count <= limits.totalBytes - total else {
                        throw CoreError(message: "This archive exceeds the unpacked preview limits (128 MiB per file, 256 MiB total).")
                    }
                    written += chunk.count
                    total += chunk.count
                    try handle?.write(contentsOf: chunk)
                }
                guard crc == entry.checksum, UInt64(written) == entry.uncompressedSize else {
                    throw CoreError(message: "An archive entry is damaged or has an invalid checksum.")
                }
                items.append(ZIPItem(path: path, directory: directory, bytes: Int64(written), unavailable: reason))
            }
            // ZIPFoundation stops iteration on an unreadable or encrypted directory entry.
            guard count == expected else {
                throw CoreError(message: "This ZIP is damaged, password-protected, or uses an unsupported format.")
            }
            return ZIPContents(root: root, items: items, bytes: Int64(total))
        } catch {
            try? FileManager.default.removeItem(at: root)
            throw error
        }
    }

    private static func entryCount(_ file: URL, size: Int, limit: Int) throws -> Int {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let start = max(0, size - 65_557)
        try handle.seek(toOffset: UInt64(start))
        let data = [UInt8](try handle.read(upToCount: 65_557) ?? Data())
        func value(_ offset: Int, _ bytes: Int) -> UInt64 {
            (0..<bytes).reduce(0) { $0 | UInt64(data[offset + $1]) << ($1 * 8) }
        }
        guard data.count >= 22, let end = (0...(data.count - 22)).reversed().first(where: {
            value($0, 4) == 0x06054b50 && $0 + 22 + Int(value($0 + 20, 2)) == data.count
        }) else { throw CoreError(message: "This file is not a complete ZIP archive.") }
        let count = value(end + 10, 2)
        guard value(end + 4, 2) == 0, value(end + 6, 2) == 0, count == value(end + 8, 2),
              count != 0xffff, value(end + 12, 4) != 0xffffffff, value(end + 16, 4) != 0xffffffff else {
            throw CoreError(message: "Split and ZIP64 archives are not supported on iOS.")
        }
        guard count <= UInt64(limit), value(end + 16, 4) + value(end + 12, 4) <= UInt64(start + end) else {
            throw CoreError(message: "This ZIP has an invalid directory or too many entries (maximum 10,000).")
        }
        return Int(count)
    }

    private static func safePath(_ name: String, directory: Bool) throws -> String {
        let parts = name.split(separator: "/", omittingEmptySubsequences: false)
        guard name.utf8.count <= 4_096, !name.hasPrefix("/"), !name.contains("\\"), !name.contains(":"),
              !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              !parts.contains(".."), parts.count <= 64 else {
            throw CoreError(message: "This archive contains an unsafe file path.")
        }
        let path = parts.filter { !$0.isEmpty && $0 != "." }.joined(separator: "/")
        guard !path.isEmpty || directory else { throw CoreError(message: "An archive entry has an empty filename.") }
        return path
    }

    private static func conflict() -> CoreError { CoreError(message: "This archive contains duplicate or conflicting paths.") }
    private static func check(_ deadline: Date) throws {
        try Task.checkCancellation()
        guard Date() < deadline else { throw CoreError(message: "This archive took too long to open.") }
    }
}
