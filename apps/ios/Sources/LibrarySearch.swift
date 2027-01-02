import Foundation

/// A snapshot of the visible library. Only explicitly listed folders are traversed.
/// Imports and Inbox items belong to private storage and are searched individually.
struct LibrarySearch: Equatable, Sendable {
    enum Root: Hashable, Sendable {
        case saved(SavedFolder)
        case cloud(URL)

        var name: String {
            switch self {
            case .saved(let folder): folder.name
            case .cloud(let url): url.lastPathComponent
            }
        }

        func access() throws -> FolderAccess {
            switch self {
            case .saved(let folder): try FolderAccess(folder: folder)
            case .cloud(let url): try FolderAccess(url: url)
            }
        }
    }

    struct File: Equatable, Sendable {
        let id: String
        let root: Root
        let path: String
        let title: String
        let link: URL?
        let source: LibrarySource
    }

    struct Match: Identifiable, Sendable {
        let root: Root
        let entry: Entry
        let id: URL
        let inText: Bool

        var subtitle: String {
            let parent = (entry.path as NSString).deletingLastPathComponent
            let location = parent.isEmpty ? root.name : root.name + " / " + parent
            return inText ? "In text · " + location : location
        }
    }

    struct Results: Sendable {
        let request: LibrarySearch
        var matches: [Match] = []
        var files: Set<String> = []
        var incomplete = false
    }

    var filter: LibraryFilter
    var roots: [Root] = []
    var path = ""
    var files: [File] = []
    var account: String?
    var revision = 0

    func run() async throws -> Results {
        try await Task.sleep(for: .milliseconds(220))
        let worker = Task.detached(priority: .userInitiated) { try self.scan() }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    func scan(downloaded: (URL) -> Bool = LibraryLocation.downloaded) throws -> Results {
        var result = Results(request: self)
        let search = filter.searchText
        guard !search.isEmpty else { return result }
        var remaining = 16 * 1024 * 1024
        var seen = Set<URL>()

        func includes(_ source: LibrarySource) -> Bool {
            filter.source == .all || filter.source == source
        }

        func containsText(_ path: String, kind: FileKind?, in access: FolderAccess) -> Bool {
            guard let kind, [.markdown, .text, .html, .table, .mermaid, .vega].contains(kind) else { return false }
            // Keep scanning names even after the text budget is exhausted.
            let limit = min(remaining, 256 * 1024)
            guard limit > 0, let data = try? WorkspaceIO.searchText(path, in: access, limit: limit + 1, downloaded: downloaded) else {
                result.incomplete = true
                return false
            }
            remaining -= min(data.count, limit)
            if data.count > limit { result.incomplete = true }
            return String(decoding: data.prefix(limit), as: UTF8.self).localizedStandardContains(search)
        }

        var groups = Dictionary(grouping: files.filter { includes($0.source) }, by: \.root)
        for file in files {
            try Task.checkCancellation()
            guard let items = groups.removeValue(forKey: file.root) else { continue }
            let access = try? file.root.access()
            if access == nil { result.incomplete = true }
            for item in items {
                try Task.checkCancellation()
                let url = access.flatMap { Core.file(item.path, in: $0.root) }
                if filter.downloadedOnly && url.map(downloaded) != true { continue }
                let name = (item.path as NSString).lastPathComponent
                let fields = [name, item.title, item.link?.absoluteString ?? ""]
                if fields.contains(where: { $0.localizedStandardContains(search) }) ||
                    (access.map { containsText(item.path, kind: try? Core.kind(of: name), in: $0) } == true) {
                    result.files.insert(item.id)
                    if let url { seen.insert(url) }
                }
            }
        }

        for root in roots {
            try Task.checkCancellation()
            guard let access = try? root.access() else { result.incomplete = true; continue }
            let source: LibrarySource = switch root {
            case .cloud: .iCloud
            case .saved: LibraryLocation.source(access.root)
            }
            guard includes(source), seen.insert(access.root).inserted else { continue }
            var pending = [path]
            while let directory = pending.popLast() {
                try Task.checkCancellation()
                guard let entries = try? WorkspaceIO.list(directory, in: access) else {
                    result.incomplete = true
                    continue
                }
                for entry in entries {
                    try Task.checkCancellation()
                    let url = access.root.appendingPathComponent(entry.path)
                    if entry.directory { pending.append(entry.path) }
                    if filter.downloadedOnly && !downloaded(url) { continue }
                    let byName = entry.name.localizedStandardContains(search)
                    guard byName || containsText(entry.path, kind: entry.kind, in: access),
                          seen.insert(url).inserted else { continue }
                    result.matches.append(Match(root: root, entry: entry, id: url, inText: !byName))
                }
            }
        }
        result.matches.sort { !$0.inText && $1.inText }
        return result
    }
}
