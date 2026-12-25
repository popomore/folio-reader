import Foundation

struct ShareInbox: Sendable {
    static let group = "group.org.popomore.folio.ios.dev"
    static let accountKey = "FolioInboxAccount"
    static var destination: String? { UserDefaults(suiteName: group)?.string(forKey: accountKey) }
    static let maximumFiles = 20
    static let maximumFileBytes = 128 * 1_024 * 1_024
    static let maximumTotalBytes = 512 * 1_024 * 1_024
    let root: URL
    var files: URL { root.appendingPathComponent("Shared Files") }
    private var queue: URL { root.appendingPathComponent("Share Receipts") }

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    struct Receipt: Codable, Sendable {
        let id: UUID
        let directory: String
        let names: [String]
        let created: Date
        var account: String?
        var verificationRequired: Bool?
    }

    init(root: URL? = nil) throws {
        guard let root = root ?? FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Self.group) else {
            throw Failure(message: "Folio's shared storage is unavailable. Open Folio and try sharing again.")
        }
        self.root = root.resolvingSymlinksInPath().standardizedFileURL
    }

    func stage() throws -> Stage {
        let id = UUID()
        let directory = root.appendingPathComponent("Share Staging/\(id.uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        return Stage(id: id, directory: directory)
    }

    func commit(_ stage: Stage, account: String? = nil, verificationRequired: Bool = false) throws {
        guard stage.directory.standardizedFileURL.path == root.appendingPathComponent("Share Staging/\(stage.id.uuidString)").standardizedFileURL.path else {
            throw Failure(message: "This share belongs to a different inbox.")
        }
        let names = try FileManager.default.contentsOfDirectory(atPath: stage.directory.path).sorted()
        guard !names.isEmpty, names.count <= Self.maximumFiles,
              names.allSatisfy({ Self.name($0) == $0 }) else { throw Failure(message: "Choose up to 20 files to save to Folio.") }
        var total = 0
        for name in names {
            let value = try stage.directory.appendingPathComponent(name).resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard value.isRegularFile == true, value.isSymbolicLink != true, let size = value.fileSize,
                  size <= Self.maximumFileBytes, size <= Self.maximumTotalBytes - total else { throw Failure(message: "Shared files exceed the 128 MiB per file or 512 MiB total limit.") }
            total += size
        }
        try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: queue, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let base = "Shared \(formatter.string(from: Date()))"
        var name = base
        var suffix = 2
        while FileManager.default.fileExists(atPath: files.appendingPathComponent(name).path) {
            name = "\(base) (\(suffix))"
            suffix += 1
        }
        let destination = files.appendingPathComponent(name)
        try FileManager.default.moveItem(at: stage.directory, to: destination)
        do {
            let receipt = Receipt(id: stage.id, directory: name, names: names, created: Date(),
                                  account: account, verificationRequired: verificationRequired ? true : nil)
            try JSONEncoder().encode(receipt).write(to: queue.appendingPathComponent("\(stage.id.uuidString).json"),
                                                    options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }

    func pending() throws -> [Receipt] {
        guard FileManager.default.fileExists(atPath: queue.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: queue, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" && UUID(uuidString: $0.deletingPathExtension().lastPathComponent) != nil }
            .prefix(1_000).map { url in
                let values = try url.resourceValues(forKeys: [.fileSizeKey, .isSymbolicLinkKey, .isRegularFileKey])
                guard values.isRegularFile == true, values.isSymbolicLink != true, (values.fileSize ?? Int.max) < 64 * 1_024 else {
                    throw Failure(message: "A shared file receipt could not be read.")
                }
                let receipt = try JSONDecoder().decode(Receipt.self, from: Data(contentsOf: url))
                guard receipt.id.uuidString == url.deletingPathExtension().lastPathComponent,
                      Self.name(receipt.directory) == receipt.directory,
                      receipt.directory.hasPrefix("Shared "),
                      !receipt.names.isEmpty, receipt.names.count <= Self.maximumFiles,
                      Set(receipt.names).count == receipt.names.count,
                      receipt.names.allSatisfy({ Self.name($0) == $0 }) else {
                    throw Failure(message: "A shared file receipt is invalid.")
                }
                return receipt
            }.sorted { $0.created < $1.created }
    }

    func acknowledge(_ receipt: Receipt) throws {
        try FileManager.default.removeItem(at: queue.appendingPathComponent("\(receipt.id.uuidString).json"))
    }

    static func name(_ proposed: String, maxBytes: Int = 200) -> String {
        var result = ""
        for scalar in proposed.unicodeScalars {
            let part = "/\\:".unicodeScalars.contains(scalar) || CharacterSet.controlCharacters.contains(scalar) ? "_" : String(scalar)
            guard result.utf8.count + part.utf8.count <= maxBytes else { break }
            result += part
        }
        if result.isEmpty || result == "." || result == ".." || result.lowercased() == ".git" { return "Shared File" }
        return result
    }

    struct Stage: Sendable {
        let id: UUID
        let directory: URL

        func discard() { try? FileManager.default.removeItem(at: directory) }

        // Copy while NSItemProvider's temporary URL is still valid in its completion handler.
        func copy(_ source: URL, suggestedName: String? = nil) throws {
            let scoped = source.startAccessingSecurityScopedResource()
            defer { if scoped { source.stopAccessingSecurityScopedResource() } }
            let values = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true else {
                throw Failure(message: "Share individual files. Add folders from Files inside Folio.")
            }
            guard (values.fileSize ?? Int.max) <= ShareInbox.maximumFileBytes else { throw Failure(message: "This file exceeds the 128 MiB sharing limit.") }
            let remaining = try remainingBytes()
            guard (values.fileSize ?? Int.max) <= remaining else { throw Failure(message: "Shared files exceed the 512 MiB total limit.") }
            let proposed = suggestedName.flatMap { $0.isEmpty ? nil : $0 } ?? source.lastPathComponent
            let destination = try target(proposed)
            guard FileManager.default.createFile(atPath: destination.path, contents: nil) else { throw Failure(message: "This shared file could not be saved.") }
            var complete = false
            defer { if !complete { try? FileManager.default.removeItem(at: destination) } }
            let input = try FileHandle(forReadingFrom: source)
            defer { try? input.close() }
            let output = try FileHandle(forWritingTo: destination)
            defer { try? output.close() }
            var count = 0
            while let chunk = try input.read(upToCount: 65_536), !chunk.isEmpty {
                guard chunk.count <= min(ShareInbox.maximumFileBytes, remaining) - count else { throw Failure(message: "Shared files exceed the sharing limit.") }
                try output.write(contentsOf: chunk)
                count += chunk.count
            }
            complete = true
        }

        func text(_ text: String, name: String) throws {
            let data = Data(text.utf8)
            guard data.count <= 4 * 1_024 * 1_024 else { throw Failure(message: "Shared text exceeds the 4 MiB limit.") }
            guard data.count <= (try remainingBytes()) else { throw Failure(message: "Shared files exceed the 512 MiB total limit.") }
            try data.write(to: target(name), options: .atomic)
        }

        private func target(_ proposed: String) throws -> URL {
            let existing = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            guard existing.count < ShareInbox.maximumFiles else { throw Failure(message: "Choose up to 20 files to save to Folio.") }
            let used = Set(existing.map { $0.precomposedStringWithCanonicalMapping.lowercased() })
            let name = ShareInbox.name(proposed)
            var candidate = name
            var suffix = 2
            while used.contains(candidate.precomposedStringWithCanonicalMapping.lowercased()) {
                let url = URL(fileURLWithPath: name)
                candidate = "\(url.deletingPathExtension().lastPathComponent) \(suffix)\(url.pathExtension.isEmpty ? "" : ".\(url.pathExtension)")"
                suffix += 1
            }
            return directory.appendingPathComponent(candidate)
        }

        private func remainingBytes() throws -> Int {
            var remaining = ShareInbox.maximumTotalBytes
            for file in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey]) {
                let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max
                guard size <= remaining else { throw Failure(message: "Shared files exceed the 512 MiB total limit.") }
                remaining -= size
            }
            return remaining
        }
    }
}
