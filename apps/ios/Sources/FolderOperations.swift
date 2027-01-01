import Foundation

enum FolderOperations {
    private static let collision = CloudFailure.message("An item with this name already exists. Choose another name or folder.")

    private static func location(_ path: String, in access: FolderAccess, allowRoot: Bool = false) throws -> URL {
        _ = try CloudPaths.relative(path, allowEmpty: allowRoot)
        let url = path.isEmpty ? access.root : access.root.appendingPathComponent(path)
        try CloudPaths.rejectLinks(url, under: access.root)
        guard !path.split(separator: "/").contains(where: { $0.hasPrefix(".") }),
              try WorkspaceIO.file(path, in: access, allowRoot: allowRoot).path == url.path else {
            throw CloudFailure.unsafe
        }
        return url
    }

    private static func check(_ actual: URL, expected: URL, under root: URL) throws {
        guard actual.standardizedFileURL.path == expected.path else { throw CloudFailure.stale }
        try CloudPaths.rejectLinks(actual, under: root)
        _ = try CloudPaths.contained(actual, in: root)
    }

    static func create(_ input: String, in access: FolderAccess, path: String, connection: CloudConnection?) async throws {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.hasPrefix("."), !name.hasSuffix("."),
              name.rangeOfCharacter(from: CharacterSet(charactersIn: "/\\:").union(.controlCharacters)) == nil else {
            throw CloudFailure.message("Choose a visible folder name without path separators.")
        }
        try await Task.detached(priority: .userInitiated) {
            let directory = try location(path, in: access, allowRoot: true)
            let target = directory.appendingPathComponent(name, isDirectory: true)
            try WorkspaceIO.coordinated(at: target, writing: true) { url in
                try connection?.validate()
                try check(url, expected: target, under: access.root)
                guard !FileManager.default.fileExists(atPath: url.path) else { throw collision }
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
            }
        }.value
    }

    struct Move: Sendable {
        let source: URL
        let directory: URL
        let file: InboxEntry?
        let assets: URL?
        let files: [URL]
        var target: URL { directory.appendingPathComponent(source.lastPathComponent, isDirectory: file == nil) }

        init(_ entry: Entry, from: FolderAccess, to: FolderAccess, path: String) throws {
            let source = try location(entry.path, in: from)
            let directory = try location(path, in: to, allowRoot: true)
            guard entry.name == source.lastPathComponent,
                  try directory.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true,
                  try source.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == entry.directory else {
                throw CloudFailure.stale
            }
            self.source = source
            self.directory = directory
            file = entry.directory ? nil : try InboxEntry(source)
            let companion = entry.directory ? nil : InboxIO.assetsDirectory(for: source)
            if let companion { try CloudPaths.rejectLinks(companion, under: from.root) }
            if let companion, FileManager.default.fileExists(atPath: companion.path),
               try companion.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true {
                assets = companion
            } else {
                assets = nil
            }
            let roots = [source, assets].compactMap { $0 }
            guard !roots.contains(where: { directory.pathComponents.starts(with: $0.pathComponents) }) else {
                throw CloudFailure.message("A folder can’t be moved inside itself.")
            }
            for root in roots {
                let destination = directory.appendingPathComponent(root.lastPathComponent)
                try CloudPaths.rejectLinks(destination, under: to.root)
                guard !FileManager.default.fileExists(atPath: destination.path) else { throw collision }
            }
            files = try Self.contents(roots)
        }

        // Draft keys are hashed, so check every descendant, including Markdown resources.
        private static func contents(_ roots: [URL]) throws -> [URL] {
            var pending = roots
            var files: [URL] = []
            let keys: Set<URLResourceKey> = [.isSymbolicLinkKey, .isRegularFileKey, .isDirectoryKey,
                                              .ubiquitousItemHasUnresolvedConflictsKey]
            while let url = pending.popLast() {
                let info = try url.resourceValues(forKeys: keys)
                guard info.isSymbolicLink != true else { throw CloudFailure.unsafe }
                guard info.ubiquitousItemHasUnresolvedConflicts != true else {
                    throw CloudFailure.message("Resolve iCloud conflicts before moving this item.")
                }
                if info.isDirectory == true {
                    let children = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: Array(keys))
                    pending.append(contentsOf: children)
                } else if info.isRegularFile == true {
                    // Enumeration can return /private/var while bookmarks use /var.
                    files.append(url.standardizedFileURL)
                } else { throw CloudFailure.unsafe }
            }
            return files
        }

        func destination(for url: URL, includeAssets: Bool = true) -> URL? {
            for root in [source, includeAssets ? assets : nil].compactMap({ $0 }) {
                let base = root.pathComponents
                if url.pathComponents.starts(with: base) {
                    let path = url.pathComponents.dropFirst(base.count - 1).joined(separator: "/")
                    return directory.appendingPathComponent(path)
                }
            }
            return nil
        }

        func perform(from: FolderAccess, to: FolderAccess, connection: CloudConnection?) async throws {
            if let file {
                try await InboxIO.transfer(file, to: directory, connection: connection, rejectCollision: true)
                return
            }
            try await Task.detached(priority: .userInitiated) {
                let coordinator = NSFileCoordinator()
                var failure: NSError?
                var result: Result<Void, Error>?
                coordinator.coordinate(writingItemAt: source, options: .forMoving, writingItemAt: directory,
                                       options: [], error: &failure) { item, parent in
                    result = Result {
                        try connection?.validate()
                        try check(item, expected: source, under: from.root)
                        try check(parent, expected: directory, under: to.root)
                        guard try item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true,
                              Set(try Self.contents([item])) == Set(files) else { throw CloudFailure.stale }
                        let destination = parent.appendingPathComponent(item.lastPathComponent, isDirectory: true)
                        try connection?.validate()
                        try FileManager.default.moveItem(at: item, to: destination)
                        coordinator.item(at: item, didMoveTo: destination)
                    }
                }
                if let failure { throw failure }
                guard let result else { throw CocoaError(.fileWriteUnknown) }
                try result.get()
            }.value
        }
    }
}
