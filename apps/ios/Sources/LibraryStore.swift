import CryptoKit
import Foundation
import Observation

struct RecentFile: Codable, Hashable, Identifiable {
    let folderID: UUID
    let path: String
    let opened: Date
    var cloud: CloudIdentity?
    var account: String?
    var id: String { "\(account ?? "local")/\(cloud?.id ?? folderID)/\(path)" }
    var name: String { URL(fileURLWithPath: path).lastPathComponent }
}

struct LibraryLooseFile: Codable, Hashable, Identifiable {
    let folderID: UUID
    let path: String
    var webURL: URL?
    var clipState: String?
    var clipError: String?
    var title: String?
    var id: String { "\(folderID)/\(path)" }
    var name: String { title ?? URL(fileURLWithPath: path).lastPathComponent }
}

@MainActor @Observable
final class LibraryStore {
    private struct State: Codable {
        var folders: [SavedFolder] = []
        var recent: [RecentFile] = []
        var loose: [LibraryLooseFile]?
        var hidden: Set<UUID>?
    }

    private var state = State()
    private var receivingShares = false
    private var clipping = false
    let documents: URL
    let storage: URL
    var error: String?
    var busy = false
    var folders: [SavedFolder] { state.folders }
    var listedFolders: [SavedFolder] { folders.filter { !(state.hidden ?? []).contains($0.id) } }
    var looseFiles: [LibraryLooseFile] { state.loose ?? [] }
    var recent: [RecentFile] { state.recent }

    init(base: URL? = nil) {
        let manager = FileManager.default
        documents = base?.appendingPathComponent("Documents") ?? manager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        storage = base?.appendingPathComponent("Library") ?? manager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        do {
            try manager.createDirectory(at: storage, withIntermediateDirectories: true)
            try manager.createDirectory(at: documents, withIntermediateDirectories: true)
            let url = storage.appendingPathComponent("library.json")
            let hadLibrary = manager.fileExists(atPath: url.path)
            if hadLibrary { state = try JSONDecoder().decode(State.self, from: Data(contentsOf: url)) }
            // Retire only the app-created example bookmark. Preserve its files and any user edits.
            let sample = documents.appendingPathComponent("Sample Project").standardizedFileURL
            let retired = Set(folders.filter { (try? FolderAccess.bookmarkLocation($0)) == sample }.map(\.id))
            state.folders.removeAll { retired.contains($0.id) }
            state.recent.removeAll { retired.contains($0.folderID) }
            let needsMigration = state.loose == nil
            if state.loose == nil { state.loose = [] }
            let imports = documents.appendingPathComponent("Imported Files").standardizedFileURL
            let shared = try? ShareInbox().files.standardizedFileURL
            for folder in folders {
                guard let root = try? FolderAccess.bookmarkLocation(folder), root == imports || root == shared else { continue }
                state.hidden = (state.hidden ?? []).union([folder.id])
                if needsMigration, let files = manager.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles]) {
                    for case let file as URL in files {
                        let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                        if values.isSymbolicLink == true { files.skipDescendants(); continue }
                        if values.isRegularFile == true {
                            let path = file.pathComponents.dropFirst(root.pathComponents.count).joined(separator: "/")
                            addLoose(folder, path: path)
                        }
                    }
                }
            }
            if hadLibrary && (needsMigration || !retired.isEmpty) { persist() }
        } catch { self.error = "The library could not be loaded: \(error.localizedDescription)" }
    }

    @discardableResult
    func add(_ url: URL, listed: Bool = true) async throws -> SavedFolder {
        let folder = try await WorkspaceIO.remember(url)
        let access = try FolderAccess(folder: folder)
        defer { withExtendedLifetime(access) {} }
        if let index = folders.firstIndex(where: { (try? FolderAccess.bookmarkLocation($0)) == access.root }) {
            let refreshed = SavedFolder(id: folders[index].id, name: folder.name, bookmark: folder.bookmark)
            state.folders[index] = refreshed
            if listed { state.hidden?.remove(refreshed.id) }
            persist()
            return refreshed
        }
        state.folders.append(folder)
        if !listed { state.hidden = (state.hidden ?? []).union([folder.id]) }
        persist()
        return folder
    }

    func remove(_ folder: SavedFolder) {
        state.folders.removeAll { $0.id == folder.id }
        state.recent.removeAll { $0.folderID == folder.id && $0.cloud == nil }
        state.loose?.removeAll { $0.folderID == folder.id }
        state.hidden?.remove(folder.id)
        persist()
    }

    func remove(_ file: LibraryLooseFile) {
        state.loose?.removeAll { $0.id == file.id }
        state.recent.removeAll { $0.folderID == file.folderID && $0.path == file.path && $0.cloud == nil }
        persist()
    }

    func record(_ folder: SavedFolder, path: String, cloud: CloudItem? = nil, account: String? = nil) {
        let value = RecentFile(folderID: folder.id, path: path, opened: Date(), cloud: cloud?.identity, account: cloud == nil ? nil : account)
        state.recent.removeAll { $0.id == value.id }
        state.recent.insert(value, at: 0)
        state.recent = Array(state.recent.prefix(50))
        persist()
    }

    private func addLoose(_ folder: SavedFolder, path: String, webURL: URL? = nil) {
        if state.loose == nil { state.loose = [] }
        guard !looseFiles.contains(where: { $0.folderID == folder.id && $0.path == path }) else { return }
        state.loose?.append(LibraryLooseFile(folderID: folder.id, path: path, webURL: webURL, clipState: webURL == nil ? nil : "pending"))
    }

    func importFiles(_ urls: [URL]) async throws -> SavedFolder {
        let imports = documents.appendingPathComponent("Imported Files")
        let names = try await WorkspaceIO.importFiles(urls, into: imports)
        let folder = try await add(imports, listed: false)
        for name in names { addLoose(folder, path: name) }
        persist()
        return folder
    }

    struct ReceivedFiles {
        let folder: SavedFolder
        let path: String
        let count: Int
    }

    func receiveShares(in inbox: ShareInbox) async throws -> ReceivedFiles? {
        guard !receivingShares else { return nil }
        receivingShares = true
        defer { receivingShares = false }
        let receipts = try inbox.pending()
        guard let latest = receipts.last else { return nil }
        let before = state
        let folder = try await add(inbox.files, listed: false)
        for receipt in receipts {
            for name in receipt.names {
                let path = "\(receipt.directory)/\(name)"
                let url = WebArticleImporter.sharedURL(at: inbox.files.appendingPathComponent(path))
                addLoose(folder, path: path, webURL: url)
            }
        }
        do { try saveState() }
        catch { state = before; throw error }
        // Payloads stay in the app group after their library entries are durable.
        for receipt in receipts { try inbox.acknowledge(receipt) }
        return ReceivedFiles(folder: folder, path: latest.directory, count: receipts.reduce(0) { $0 + $1.names.count })
    }

    func retryClip(_ file: LibraryLooseFile) {
        guard let index = state.loose?.firstIndex(where: { $0.id == file.id }) else { return }
        state.loose?[index].clipState = "pending"
        state.loose?[index].clipError = nil
        persist()
        Task { await processWebClips() }
    }

    func processWebClips(fetch: (URL) async throws -> String = WebArticleImporter.fetch) async {
        guard !clipping else { return }
        clipping = true
        defer { clipping = false }
        for file in looseFiles where file.webURL != nil && ["pending", "fetching"].contains(file.clipState ?? "") {
            guard let index = state.loose?.firstIndex(where: { $0.id == file.id }),
                  let folder = folders.first(where: { $0.id == file.folderID }), let url = file.webURL else { continue }
            state.loose?[index].clipState = "fetching"
            do {
                let access = try FolderAccess(folder: folder)
                defer { withExtendedLifetime(access) {} }
                let target = try CloudPaths.contained(access.root.appendingPathComponent(file.path), in: access.root)
                let before = try Data(contentsOf: target)
                guard before == Data("# Shared Link\n\n<\(url.absoluteString)>\n".utf8) else {
                    throw CoreError(message: "This saved file was edited. Import the link again to keep both versions.")
                }
                let content = try await fetch(url)
                guard let current = state.loose?.firstIndex(where: { $0.id == file.id }) else { continue }
                guard try Data(contentsOf: target) == before else { throw CoreError(message: "This saved link was edited. The edited file was kept.") }
                try Data(content.utf8).write(to: target, options: [.atomic, .completeFileProtectionUnlessOpen])
                state.loose?[current].title = content.components(separatedBy: "\n").first.map { String($0.drop(while: { $0 == "#" || $0 == " " })) }
                state.loose?[current].clipState = "saved"
                state.loose?[current].clipError = nil
            } catch {
                if let current = state.loose?.firstIndex(where: { $0.id == file.id }) {
                    state.loose?[current].clipState = (error as? WebArticleImporter.Failure) == .verificationRequired ? "verification" : "failed"
                    state.loose?[current].clipError = "The link is saved. \(error.localizedDescription)"
                }
            }
            persist()
        }
    }

    func webImportOriginal(_ file: LibraryLooseFile) throws -> Data {
        guard let current = looseFiles.first(where: { $0.id == file.id }), let url = current.webURL,
              let folder = folders.first(where: { $0.id == current.folderID }) else { throw CloudFailure.stale }
        let access = try FolderAccess(folder: folder)
        defer { withExtendedLifetime(access) {} }
        let target = try CloudPaths.contained(access.root.appendingPathComponent(current.path), in: access.root)
        let original = try Data(contentsOf: target)
        guard original == Data("# Shared Link\n\n<\(url.absoluteString)>\n".utf8) else {
            throw CoreError(message: "This saved file was edited. Import the link again to keep both versions.")
        }
        return original
    }

    func saveWebArticle(_ content: String, for file: LibraryLooseFile, original: Data) throws {
        guard content.utf8.count <= WebArticleImporter.maximumBytes,
              let index = state.loose?.firstIndex(where: { $0.id == file.id }),
              let folder = folders.first(where: { $0.id == file.folderID }) else { throw CloudFailure.stale }
        guard try webImportOriginal(file) == original else {
            throw CoreError(message: "This saved link was edited. The edited file was kept.")
        }
        let access = try FolderAccess(folder: folder)
        defer { withExtendedLifetime(access) {} }
        let target = try CloudPaths.contained(access.root.appendingPathComponent(file.path), in: access.root)
        let before = state
        let data = Data(content.utf8)
        try WorkspaceIO.coordinated(at: target, writing: true) { coordinated in
            let actual = try CloudPaths.contained(coordinated, in: access.root)
            guard try Data(contentsOf: actual) == original else {
                throw CoreError(message: "This saved link was edited. The edited file was kept.")
            }
            try data.write(to: actual, options: [.atomic, .completeFileProtectionUnlessOpen])
        }
        state.loose?[index].title = content.components(separatedBy: "\n").first.map { String($0.drop(while: { $0 == "#" || $0 == " " })) }
        state.loose?[index].clipState = "saved"
        state.loose?[index].clipError = nil
        do { try saveState() }
        catch {
            state = before
            try? WorkspaceIO.coordinated(at: target, writing: true) { coordinated in
                let actual = try CloudPaths.contained(coordinated, in: access.root)
                if (try? Data(contentsOf: actual)) == data { try original.write(to: actual, options: .atomic) }
            }
            throw error
        }
    }

    private func persist() {
        do { try saveState() }
        catch { self.error = "The library could not be saved: \(error.localizedDescription)" }
    }

    private func saveState() throws {
        try JSONEncoder().encode(state).write(to: storage.appendingPathComponent("library.json"), options: .atomic)
    }
}

struct DraftRecord: Codable, Sendable {
    let source: String
    let revision: String
    let owner: UUID?

    init(source: String, revision: String, owner: UUID? = nil) {
        self.source = source
        self.revision = revision
        self.owner = owner
    }
}

actor DraftStore {
    @MainActor private static var stores: [[String]: DraftStore] = [:]
    let directory: URL

    private init(directory: URL) { self.directory = directory }

    @MainActor
    static func shared(directory: URL) -> DraftStore {
        let directory = directory.resolvingSymlinksInPath().standardizedFileURL
        let key = directory.pathComponents.filter { $0 != "/" }
        if let store = stores[key] { return store }
        let store = DraftStore(directory: directory)
        stores[key] = store
        return store
    }

    func read(_ key: String) throws -> DraftRecord? {
        let url = location(key)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder().decode(DraftRecord.self, from: Data(contentsOf: url))
    }

    func write(_ record: DraftRecord, key: String, onlyIfOwnedBy owner: UUID? = nil) throws {
        if let owner {
            guard let current = try read(key), current.owner == owner else { return }
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(record).write(to: location(key), options: [.atomic, .completeFileProtectionUnlessOpen])
    }

    func recover(_ key: String, owner: UUID) throws -> DraftRecord? {
        guard let record = try read(key) else { return nil }
        let recovered = DraftRecord(source: record.source, revision: record.revision, owner: owner)
        try write(recovered, key: key)
        return recovered
    }

    func remove(_ key: String, owner: UUID) throws {
        guard let record = try read(key), record.owner == owner else { return }
        let url = location(key)
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }

    private func location(_ key: String) -> URL {
        directory.appendingPathComponent(SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined() + ".json")
    }
}
