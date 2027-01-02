import Foundation

struct InboxCacheSummary: Equatable, Sendable {
    let count: Int
    let bytes: Int64
    let skipped: Int
}

// Only iCloud Drive manages the downloaded bytes. Never move or delete an Inbox original.
struct InboxDownloadProvider: Sendable {
    enum State: Sendable {
        case remote, downloading, current, protected
    }

    var state: @Sendable (URL) throws -> State
    var request: @Sendable (URL) throws -> Void
    var evict: @Sendable (URL) throws -> Void

    static let iCloud = Self(state: { url in
        var file = url
        file.removeAllCachedResourceValues()
        let info = try file.resourceValues(forKeys: [
            .isRegularFileKey, .isSymbolicLinkKey, .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey,
            .ubiquitousItemIsDownloadingKey, .ubiquitousItemIsUploadingKey, .ubiquitousItemIsUploadedKey,
            .ubiquitousItemHasUnresolvedConflictsKey, .ubiquitousItemUploadingErrorKey
        ])
        guard info.isRegularFile == true, info.isSymbolicLink == false, info.isUbiquitousItem == true,
              info.ubiquitousItemHasUnresolvedConflicts != true, info.ubiquitousItemIsUploading != true,
              info.ubiquitousItemUploadingError == nil else { return .protected }
        if info.ubiquitousItemIsDownloading == true { return .downloading }
        switch info.ubiquitousItemDownloadingStatus {
        case .notDownloaded: return .remote
        case .downloaded: return info.ubiquitousItemIsUploaded == true ? .remote : .protected
        case .current: return info.ubiquitousItemIsUploaded == true ? .current : .protected
        default: return .protected
        }
    }, request: { try FileManager.default.startDownloadingUbiquitousItem(at: $0) },
       evict: { try FileManager.default.evictUbiquitousItem(at: $0) })
}

actor InboxDownloads {
    typealias Protection = @MainActor @Sendable (URL) async throws -> Bool

    private struct File {
        let entry: InboxEntry
        let owners: [URL]
        var url: URL { entry.url }
        var bytes: Int64 { Int64(entry.size ?? 0) }
        let version: String

        init(entry: InboxEntry, owners: [URL], in directory: URL) {
            self.entry = entry
            self.owners = owners
            let path = entry.url.pathComponents.dropFirst(directory.pathComponents.count).joined(separator: "/")
            version = CloudPaths.digest(Data("\(path)\0\(entry.modified?.timeIntervalSince1970 ?? 0)\0\(entry.size ?? 0)".utf8))
        }
    }

    private let connection: CloudConnection
    private let provider: InboxDownloadProvider
    private let history: URL
    private var completed: Set<String>?
    private var requests: [String: ContinuousClock.Instant] = [:]
    private var clearing = false

    init(connection: CloudConnection, local: URL, provider: InboxDownloadProvider = .iCloud) {
        self.connection = connection
        self.provider = provider
        history = local.appendingPathComponent("inbox-downloads.json")
    }

    // Enumerate metadata only. Reading the article to discover attachments can itself trigger a download.
    private func inventory() throws -> [File] {
        try connection.validate()
        let manager = FileManager.default
        let directory = connection.inbox
        try CloudPaths.rejectLinks(directory, under: connection.root)
        guard manager.fileExists(atPath: directory.path) else { return [] }
        let urls = try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
        let entries = urls.compactMap { try? InboxEntry($0) }.sorted { $0.received > $1.received }
        var result = [File]()
        var owners = [URL: [URL]]()
        for entry in entries {
            if let assets = InboxIO.assetsDirectory(for: entry.url) { owners[assets, default: []].append(entry.url) }
        }
        var visited = Set<URL>()
        for entry in entries {
            try Task.checkCancellation()
            result.append(File(entry: entry, owners: [entry.url], in: directory))
            guard let assets = InboxIO.assetsDirectory(for: entry.url), visited.insert(assets).inserted,
                  let values = try? assets.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                  values.isDirectory == true, values.isSymbolicLink == false,
                  let contents = manager.enumerator(at: assets, includingPropertiesForKeys: [.isSymbolicLinkKey],
                                                    options: .skipsHiddenFiles) else { continue }
            for case let url as URL in contents {
                try Task.checkCancellation()
                guard (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == false else {
                    contents.skipDescendants()
                    continue
                }
                if let asset = try? InboxEntry(url) {
                    result.append(File(entry: asset, owners: owners[assets] ?? [entry.url], in: directory))
                }
            }
        }
        return result
    }

    private func validate(_ file: File) throws {
        try Task.checkCancellation()
        try connection.validate()
        try CloudPaths.rejectLinks(file.url, under: connection.root)
        let current = try InboxEntry(file.url)
        guard current.fileNumber == file.entry.fileNumber, current.modified == file.entry.modified,
              current.size == file.entry.size else { throw CloudFailure.stale }
    }

    private func loadHistory() throws -> Set<String>? {
        if let completed { return completed }
        guard FileManager.default.fileExists(atPath: history.path) else { return nil }
        let versions = try JSONDecoder().decode(Set<String>.self, from: Data(contentsOf: history))
        completed = versions
        return versions
    }

    private func persist(_ versions: Set<String>) throws {
        guard versions != completed else { return }
        try connection.validate()
        try FileManager.default.createDirectory(at: history.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(versions).write(to: history, options: [.atomic, .completeFileProtectionUnlessOpen])
        completed = versions
    }

    func prefetch() throws {
        guard !clearing else { return }
        let files = try inventory()
        let versions = Set(files.map(\.version))
        // Establish a baseline on first connection without pulling down the user's entire backlog.
        guard let previous = try loadHistory() else { try persist(versions); return }
        var done = previous.intersection(versions)
        let now = ContinuousClock.now
        requests = requests.filter { versions.contains($0.key) && $0.value > now }
        for file in files where !done.contains(file.version) {
            do {
                try Task.checkCancellation()
                switch try provider.state(file.url) {
                case .current:
                    done.insert(file.version)
                    requests[file.version] = nil
                case .remote:
                    guard requests[file.version] == nil, requests.count < 8 else { continue }
                    try validate(file)
                    try provider.request(file.url)
                    requests[file.version] = now.advanced(by: .seconds(30))
                case .downloading, .protected: continue
                }
            } catch is CancellationError { throw CancellationError() }
            catch { try connection.validate() } // Retry individual failures on the next sync.
        }
        try persist(done)
    }

    func cache(removing: Bool, protected: Protection) async throws -> InboxCacheSummary {
        guard !clearing else { throw CloudFailure.message("Inbox downloads are being removed.") }
        if removing { clearing = true }
        defer { if removing { clearing = false } }
        let files = try inventory()
        var count = 0, skipped = 0
        var bytes: Int64 = 0
        var eligible = [File]()
        var guarded = [URL: Bool]()
        for file in files {
            try Task.checkCancellation()
            guard let state = try? provider.state(file.url) else { skipped += 1; continue }
            if state == .remote { continue }
            guard state == .current else { skipped += 1; continue }
            for owner in file.owners where guarded[owner] == nil {
                let status = owner == file.url ? state : try? provider.state(owner)
                if status == .current || status == .remote {
                    guarded[owner] = try await protected(owner)
                } else {
                    guarded[owner] = true
                }
            }
            guard file.owners.allSatisfy({ guarded[$0] == false }) else { skipped += 1; continue }
            eligible.append(file)
        }
        if removing {
            // Persist first so that refresh notifications from eviction cannot undo the user's choice.
            var done = try loadHistory() ?? Set(files.map(\.version))
            done.formUnion(eligible.map(\.version))
            try persist(done)
        }
        for file in eligible {
            if removing {
                do {
                    for owner in file.owners {
                        if try await protected(owner) { throw CloudFailure.protectedDraft }
                        if owner != file.url {
                            let status = try provider.state(owner)
                            guard status == .current || status == .remote else { throw CloudFailure.stale }
                        }
                    }
                    try validate(file)
                    guard try provider.state(file.url) == .current else { throw CloudFailure.stale }
                    try provider.evict(file.url)
                    requests[file.version] = nil
                } catch is CancellationError { throw CancellationError() }
                catch { try connection.validate(); skipped += 1; continue }
            }
            count += 1
            bytes += file.bytes
        }
        try connection.validate()
        return InboxCacheSummary(count: count, bytes: bytes, skipped: skipped)
    }
}
