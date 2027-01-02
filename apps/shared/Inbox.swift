import Foundation

extension CloudConnection {
    func manages(_ url: URL) -> Bool {
        url.pathComponents.starts(with: inbox.pathComponents) || url.pathComponents.starts(with: folders.pathComponents)
    }

    var inbox: URL { root.appendingPathComponent("Documents/Inbox/\(environment.rawValue)", isDirectory: true) }
    var folders: URL { root.appendingPathComponent("Documents/Folders/\(environment.rawValue)", isDirectory: true) }
}

struct InboxEntry: Identifiable, Sendable {
    let url: URL
    let received: Date
    let account: String?
    let modified: Date?
    let size: Int?
    let fileNumber: UInt64?
    let inferredName: Bool
    var id: URL { url }
    var name: String { url.lastPathComponent }

    init(_ url: URL, account: String? = nil, received: Date? = nil, inferredName: Bool = false) throws {
        // URL resource values can still describe the file shown before confirmation.
        let info = try FileManager.default.attributesOfItem(atPath: url.path)
        guard info[.type] as? FileAttributeType == .typeRegular else { throw CloudFailure.unsafe }
        fileNumber = (info[.systemFileNumber] as? NSNumber)?.uint64Value
        self.url = url
        self.account = account
        self.inferredName = inferredName
        self.received = received ?? (info[.creationDate] as? Date) ?? .distantPast
        modified = info[.modificationDate] as? Date
        size = (info[.size] as? NSNumber)?.intValue
    }
}

enum InboxIO {
    static func newFileName(_ input: String) throws -> String {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = trimmed.isEmpty ? "Untitled" : trimmed
        guard !name.hasPrefix("."), !name.hasSuffix("."),
              name.rangeOfCharacter(from: CharacterSet(charactersIn: "/\\:").union(.controlCharacters)) == nil else {
            throw CloudFailure.message("Choose a visible file name without path separators.")
        }
        let ext = (name as NSString).pathExtension.lowercased()
        guard ["", "md", "markdown", "txt"].contains(ext) else {
            throw CloudFailure.message("Use .md for Markdown or .txt for plain text.")
        }
        let result = ext.isEmpty ? name + ".md" : name
        guard result.utf8.count <= 200 else { throw CloudFailure.message("Choose a shorter file name.") }
        return result
    }

    static func prepare(_ directory: URL, connection: CloudConnection?) throws {
        if let connection {
            try connection.validate()
            try CloudPaths.rejectLinks(directory, under: connection.root)
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    static func folders(in connection: CloudConnection, creating name: String? = nil) async throws -> [URL] {
        try await Task.detached {
            let root = connection.folders
            let manager = FileManager.default
            try connection.validate()
            try CloudPaths.rejectLinks(root, under: connection.root)
            if let name {
                let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty, !name.hasPrefix("."), !name.contains("/"), !name.contains(":"),
                      !name.contains("\\"), !name.contains("\0") else {
                    throw CloudFailure.message("Choose a visible folder name without path separators.")
                }
                try prepare(root, connection: connection)
                try manager.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: false)
            }
            guard manager.fileExists(atPath: root.path) else { return [] }
            return try manager.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                                                    options: .skipsHiddenFiles).filter {
                let info = try $0.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                return info.isDirectory == true && info.isSymbolicLink != true
            }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        }.value
    }

    static func list(_ directory: URL, connection: CloudConnection? = nil) async throws -> [InboxEntry] {
        try await Task.detached {
            try prepare(directory, connection: connection)
            let urls = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isRegularFileKey],
                                                                   options: .skipsHiddenFiles)
            return urls.compactMap { try? InboxEntry($0, account: connection?.account) }
                .sorted { $0.received > $1.received }
        }.value
    }

    // Check the actual saved bytes so editing or removing a paste makes the original eligible again.
    static func containsPaste(_ source: InboxEntry, originalName: String? = nil, among candidates: [URL]) -> Bool {
        let filename = originalName ?? source.name
        let stem = (filename as NSString).deletingPathExtension
        let ext = (filename as NSString).pathExtension
        let manager = FileManager.default
        return candidates.contains { url in
            if source.inferredName {
                // A previous paste can still be named Clipboard.txt or have been renamed by the reader.
                guard url.pathExtension == ext else { return false }
            } else if url.lastPathComponent != filename {
                // iOS staging adds " 2", while Inbox transfers add " (2)".
                let name = url.deletingPathExtension().lastPathComponent
                let prefix = stem + " "
                guard url.pathExtension == ext, name.hasPrefix(prefix) else { return false }
                var suffix = name.dropFirst(prefix.count)
                if suffix.first == "(", suffix.last == ")" {
                    suffix = suffix.dropFirst().dropLast()
                }
                guard let number = Int(suffix), number >= 2, String(number) == suffix else { return false }
            }
            guard let saved = try? InboxEntry(url), saved.size == source.size else { return false }
            if manager.isUbiquitousItem(at: url),
               (try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]))?.ubiquitousItemDownloadingStatus != .current {
                return false
            }
            return manager.contentsEqual(atPath: source.url.path, andPath: url.path)
        }
    }

    @discardableResult
    static func sendToCloudInbox(_ url: URL, connection: CloudConnection) async throws -> URL {
        try prepare(connection.inbox, connection: connection)
        let entry = try InboxEntry(url)
        guard let saved = try await transfer(entry, to: connection.inbox, copy: true, connection: connection, includeAssets: true) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return saved
    }

    private static let markdownExtensions: Set<String> = ["md", "markdown", "mdown", "mkd"]

    static func assetsDirectory(for file: URL) -> URL? {
        guard markdownExtensions.contains(file.pathExtension.lowercased()) else { return nil }
        let stem = file.deletingPathExtension().lastPathComponent
        guard !stem.isEmpty else { return nil }
        return file.deletingLastPathComponent().appendingPathComponent("\(stem).assets", isDirectory: true)
    }

    private static func hasSameStemMarkdownSibling(for file: URL) throws -> Bool {
        let directory = file.deletingLastPathComponent()
        let stem = file.deletingPathExtension().lastPathComponent
        let fileName = file.lastPathComponent
        guard !stem.isEmpty else { return false }
        let entries = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        return entries.contains { name in
            guard name != fileName else { return false }
            let candidate = URL(fileURLWithPath: name)
            return markdownExtensions.contains(candidate.pathExtension.lowercased())
                && candidate.deletingPathExtension().lastPathComponent.compare(stem, options: [.caseInsensitive]) == .orderedSame
        }
    }

    private static func referencesAssetsDirectory(_ file: URL, assetsName: String) -> Bool {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return false }
        let encoded = encodePathComponent(assetsName)
        return text.contains("\(assetsName)/") || (encoded != assetsName && text.contains("\(encoded)/"))
    }

    private static func existingAssetsDirectory(for file: URL, in root: URL?) throws -> URL? {
        guard let candidate = assetsDirectory(for: file) else { return nil }
        var info = stat()
        if lstat(candidate.path, &info) != 0 {
            let code = errno
            if code == ENOENT || code == ENOTDIR { return nil }
            if code == EACCES || code == EPERM {
                // In sandboxed single-file opens, probing a sibling .assets directory returns EPERM even when absent.
                // Fail loudly whenever the Markdown document references its companion assets so we never silently drop images.
                if referencesAssetsDirectory(file, assetsName: candidate.lastPathComponent) {
                    throw CloudFailure.message("Grant access to the containing folder to include \(candidate.lastPathComponent) with this document.")
                }
                return nil
            }
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EACCES)
        }
        let values = try candidate.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else { return nil }
        if let root { try CloudPaths.rejectLinks(candidate, under: root) }
        return candidate
    }

    private static func encodePathComponent(_ component: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return component.addingPercentEncoding(withAllowedCharacters: allowed) ?? component
    }

    static func renamedFileName(_ input: String, for file: URL) throws -> String {
        let stem = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !stem.isEmpty, !stem.hasPrefix("."), !stem.hasSuffix("."),
              stem.rangeOfCharacter(from: CharacterSet(charactersIn: "/\\:").union(.controlCharacters)) == nil else {
            throw CloudFailure.message("Choose a visible file name without path separators.")
        }
        let suffix = file.pathExtension.isEmpty ? "" : "." + file.pathExtension
        let name = !suffix.isEmpty && stem.hasSuffix(suffix) ? stem : stem + suffix
        guard name.utf8.count <= 240 else { throw CloudFailure.message("Choose a shorter file name.") }
        return name
    }

    // A nil destination is an explicit, confirmed deletion. A skipped duplicate also returns nil.
    @discardableResult
    static func transfer(_ entry: InboxEntry, to directory: URL?, copy: Bool = false,
                         connection: CloudConnection? = nil, includeAssets: Bool = true,
                         skipDuplicatePaste: Bool = false, renameTo: String? = nil,
                         rejectCollision: Bool = false) async throws -> URL? {
        if renameTo != nil, directory == nil || copy { throw CloudFailure.unsafe }
        return try await Task.detached(priority: .userInitiated) {
            let manager = FileManager.default
            let coordinator = NSFileCoordinator()
            var failure: NSError?
            var result: Result<URL?, Error>?
            func change(_ source: URL, _ target: URL?) {
                result = Result {
                    try connection?.validate()
                    if let account = entry.account {
                        guard let connection, account == connection.account else { throw CloudFailure.accountChanged }
                        try CloudPaths.rejectLinks(source, under: connection.inbox)
                    }
                    var source = source
                    source.removeAllCachedResourceValues()
                    let current = try InboxEntry(source)
                    guard source.standardizedFileURL.path == entry.url.standardizedFileURL.path,
                          current.fileNumber == entry.fileNumber, current.modified == entry.modified, current.size == entry.size,
                          !((try source.resourceValues(forKeys: [.ubiquitousItemHasUnresolvedConflictsKey]))
                            .ubiquitousItemHasUnresolvedConflicts ?? false) else {
                        throw CloudFailure.message("The file changed. Refresh Inbox and try again.")
                    }
                    let sourceRoot = entry.account != nil ? connection?.inbox : nil
                    // A paste authorizes copying only the files supplied by the pasteboard.
                    // If another same-stem Markdown sibling shares the .assets directory, keep the source assets intact
                    // on delete (and copy rather than move them on relocation) so the sibling does not lose its images.
                    let sharedAssetsWithSibling = try !copy && hasSameStemMarkdownSibling(for: source)
                    let sourceAssets = try includeAssets ? existingAssetsDirectory(for: source, in: sourceRoot) : nil
                    guard let target else {
                        guard !copy else { throw CloudFailure.unsafe }
                        if let sourceAssets, !sharedAssetsWithSibling {
                            let stagedAssets = sourceAssets.deletingLastPathComponent()
                                .appendingPathComponent(".\(sourceAssets.lastPathComponent).deleting-\(UUID().uuidString)", isDirectory: true)
                            try manager.moveItem(at: sourceAssets, to: stagedAssets)
                            do {
                                try manager.removeItem(at: source)
                            } catch {
                                try? manager.moveItem(at: stagedAssets, to: sourceAssets)
                                throw error
                            }
                            try manager.removeItem(at: stagedAssets)
                        } else {
                            try manager.removeItem(at: source)
                        }
                        return nil
                    }
                    if let connection, target.pathComponents.starts(with: connection.root.pathComponents) {
                        try CloudPaths.rejectLinks(target, under: connection.root)
                        if target.pathComponents.starts(with: connection.root.appendingPathComponent("Documents/Reading Copies").pathComponents) {
                            throw CloudFailure.message("Choose a folder outside Reading Copies.")
                        }
                    }
                    guard target.standardizedFileURL.path == directory?.standardizedFileURL.path else { throw CloudFailure.stale }
                    if rejectCollision {
                        guard source.resolvingSymlinksInPath().path == source.standardizedFileURL.path,
                              target.resolvingSymlinksInPath().path == target.standardizedFileURL.path else {
                            throw CloudFailure.unsafe
                        }
                    }
                    if copy && skipDuplicatePaste {
                        let files = try manager.contentsOfDirectory(at: target, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
                        if containsPaste(entry, among: files) { return nil }
                    }
                    var filename = entry.name
                    if let renameTo {
                        guard !copy, target.standardizedFileURL.path == source.deletingLastPathComponent().standardizedFileURL.path
                        else { throw CloudFailure.unsafe }
                        filename = try renamedFileName(renameTo, for: source)
                        if filename == entry.name { return source }
                    }
                    let original = target.appendingPathComponent(filename)
                    var url = original
                    var suffix = 2
                    while manager.fileExists(atPath: url.path)
                            || ((sourceAssets != nil || renameTo != nil || rejectCollision) && assetsDirectory(for: url).map { manager.fileExists(atPath: $0.path) } == true) {
                        if rejectCollision {
                            throw CloudFailure.message("A file or its assets already use this name. Choose another folder.")
                        }
                        if renameTo != nil {
                            // A case-only change may resolve to the original on a case-insensitive volume.
                            if filename.caseInsensitiveCompare(entry.name) == .orderedSame,
                               let number = entry.fileNumber, (try? InboxEntry(url))?.fileNumber == number { break }
                            throw CloudFailure.message("A file or its assets already use this name. Choose a different name.")
                        }
                        let ext = original.pathExtension
                        let name = original.deletingPathExtension().lastPathComponent + " (\(suffix))"
                        url = target.appendingPathComponent(ext.isEmpty ? name : name + "." + ext)
                        suffix += 1
                    }
                    let destAssets = sourceAssets != nil ? assetsDirectory(for: url) : nil
                    let rewrittenData: Data?
                    if let sourceAssets, let destAssets,
                       sourceAssets.lastPathComponent != destAssets.lastPathComponent {
                        let text = try String(contentsOf: source, encoding: .utf8)
                        let oldRaw = sourceAssets.lastPathComponent
                        let newRaw = destAssets.lastPathComponent
                        let oldEncoded = encodePathComponent(oldRaw)
                        let newEncoded = encodePathComponent(newRaw)
                        var updated = text.replacingOccurrences(of: "(\(oldEncoded)/", with: "(\(newEncoded)/")
                        updated = updated.replacingOccurrences(of: "(./\(oldEncoded)/", with: "(./\(newEncoded)/")
                        updated = updated.replacingOccurrences(of: "(<\(oldRaw)/", with: "(<\(newRaw)/")
                        updated = updated.replacingOccurrences(of: "(<./\(oldRaw)/", with: "(<./\(newRaw)/")
                        updated = updated.replacingOccurrences(of: "]: \(oldEncoded)/", with: "]: \(newEncoded)/")
                        updated = updated.replacingOccurrences(of: "]: ./\(oldEncoded)/", with: "]: ./\(newEncoded)/")
                        updated = updated.replacingOccurrences(of: "]: <\(oldRaw)/", with: "]: <\(newRaw)/")
                        updated = updated.replacingOccurrences(of: "]: <./\(oldRaw)/", with: "]: <./\(newRaw)/")
                        if oldEncoded != oldRaw {
                            updated = updated.replacingOccurrences(of: "(<\(oldEncoded)/", with: "(<\(newEncoded)/")
                            updated = updated.replacingOccurrences(of: "(<./\(oldEncoded)/", with: "(<./\(newEncoded)/")
                            updated = updated.replacingOccurrences(of: "]: <\(oldEncoded)/", with: "]: <\(newEncoded)/")
                            updated = updated.replacingOccurrences(of: "]: <./\(oldEncoded)/", with: "]: <./\(newEncoded)/")
                        }
                        rewrittenData = updated == text ? nil : Data(updated.utf8)
                    } else {
                        rewrittenData = nil
                    }
                    if copy {
                        var copiedAssets = false
                        var copiedFile = false
                        do {
                            if let sourceAssets, let destAssets {
                                try manager.copyItem(at: sourceAssets, to: destAssets)
                                copiedAssets = true
                            }
                            try manager.copyItem(at: source, to: url)
                            copiedFile = true
                            if let rewrittenData {
                                try rewrittenData.write(to: url, options: .atomic)
                            }
                            try? manager.setAttributes([.creationDate: Date()], ofItemAtPath: url.path)
                        } catch {
                            if copiedFile { try? manager.removeItem(at: url) }
                            if copiedAssets, let destAssets { try? manager.removeItem(at: destAssets) }
                            throw error
                        }
                    } else {
                        if let sourceAssets, let destAssets {
                            if sharedAssetsWithSibling {
                                try manager.copyItem(at: sourceAssets, to: destAssets)
                            } else {
                                try manager.moveItem(at: sourceAssets, to: destAssets)
                                coordinator.item(at: sourceAssets, didMoveTo: destAssets)
                            }
                        }
                        do {
                            try manager.moveItem(at: source, to: url)
                            coordinator.item(at: source, didMoveTo: url)
                            if let rewrittenData {
                                try rewrittenData.write(to: url, options: .atomic)
                            }
                        } catch {
                            if manager.fileExists(atPath: url.path), !manager.fileExists(atPath: source.path) {
                                try? manager.moveItem(at: url, to: source)
                                coordinator.item(at: url, didMoveTo: source)
                            }
                            if let sourceAssets, let destAssets {
                                if sharedAssetsWithSibling {
                                    try? manager.removeItem(at: destAssets)
                                } else if manager.fileExists(atPath: destAssets.path), !manager.fileExists(atPath: sourceAssets.path) {
                                    try? manager.moveItem(at: destAssets, to: sourceAssets)
                                    coordinator.item(at: destAssets, didMoveTo: sourceAssets)
                                }
                            }
                            throw error
                        }
                    }
                    return url
                }
            }
            if let directory {
                if copy {
                    coordinator.coordinate(readingItemAt: entry.url, options: [], writingItemAt: directory,
                                           options: [], error: &failure) { change($0, $1) }
                } else {
                    coordinator.coordinate(writingItemAt: entry.url, options: .forMoving, writingItemAt: directory,
                                           options: [], error: &failure) { change($0, $1) }
                }
            } else {
                coordinator.coordinate(writingItemAt: entry.url, options: .forDeleting, error: &failure) { change($0, nil) }
            }
            if let failure { throw failure }
            guard let result else { throw CocoaError(.fileWriteUnknown) }
            return try result.get()
        }.value
    }
}
