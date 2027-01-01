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
    var path: String
    var webURL: URL?
    var clipState: String?
    var clipError: String?
    var title: String?
    var received: Date?
    var destination: String?
    var id: String { "\(folderID)/\(path)" }
    var name: String { title ?? URL(fileURLWithPath: path).lastPathComponent }
}

@MainActor @Observable
final class LibraryStore {
    struct PathRename: Equatable {
        let id = UUID()
        let folderID: UUID
        let oldPath: String
        let newPath: String
    }

    private struct State: Codable {
        var folders: [SavedFolder] = []
        var recent: [RecentFile] = []
        var loose: [LibraryLooseFile]?
        var hidden: Set<UUID>?
    }

    private var state = State()
    @ObservationIgnored private var receiveTask: Task<ReceivedFiles?, Error>?
    @ObservationIgnored var isProtected: (@MainActor (UUID, String) -> Bool)?
    private var clipping = false
    let documents: URL
    let storage: URL
    var error: String?
    var busy = false
    private(set) var pendingRenames: [PathRename] = []

    func consumePendingRenames() -> [PathRename] {
        let items = pendingRenames
        pendingRenames.removeAll()
        return items
    }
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
                if root == shared {
                    for index in looseFiles.indices where looseFiles[index].folderID == folder.id && looseFiles[index].received == nil {
                        state.loose?[index].received = .distantPast
                    }
                }
                if needsMigration, let files = manager.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles]) {
                    for case let file as URL in files {
                        let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                        if values.isSymbolicLink == true { files.skipDescendants(); continue }
                        if values.isRegularFile == true {
                            let path = file.pathComponents.dropFirst(root.pathComponents.count).joined(separator: "/")
                            addLoose(folder, path: path, received: root == shared ? .distantPast : nil)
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

    func record(_ folder: SavedFolder, path: String, cloud: CloudItem? = nil, account: String? = nil, managed: Bool = false) {
        let value = RecentFile(folderID: folder.id, path: path, opened: Date(), cloud: cloud?.identity, account: cloud == nil && !managed ? nil : account)
        state.recent.removeAll { $0.id == value.id }
        state.recent.insert(value, at: 0)
        state.recent = Array(state.recent.prefix(50))
        persist()
    }

    private func addLoose(_ folder: SavedFolder, path: String, webURL: URL? = nil, received: Date? = nil,
                          destination: String? = nil, verificationRequired: Bool = false) {
        if state.loose == nil { state.loose = [] }
        guard !looseFiles.contains(where: { $0.folderID == folder.id && $0.path == path }) else { return }
        let clipState = webURL == nil ? nil : (verificationRequired ? "verification" : "pending")
        let clipError = (webURL != nil && verificationRequired)
            ? "The link is saved. \(WebArticleImporter.Failure.verificationRequired.localizedDescription)"
            : nil
        state.loose?.append(LibraryLooseFile(folderID: folder.id, path: path, webURL: webURL, clipState: clipState,
                                             clipError: clipError, received: received, destination: destination))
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

    @discardableResult
    func paste(_ providers: [NSItemProvider], into inbox: ShareInbox, account: String?,
               connection: CloudConnection? = nil) async throws -> Int {
        guard (1...ShareInbox.maximumFiles).contains(providers.count) else {
            throw ShareInbox.Failure(message: "Copy up to 20 items and try again.")
        }
        let stage = try inbox.stage()
        defer { stage.discard() }
        for provider in providers {
            try await InboxPaste.receive(provider, into: stage)
        }
        let receipt = try await submit(stage, in: inbox, account: account, fromClipboard: true, connection: connection)
        return providers.count - (receipt?.names.count ?? 0)
    }

    func createInboxFile(named input: String, in inbox: ShareInbox, account: String?) async throws -> FileSelection {
        let name = try InboxIO.newFileName(input)
        let stage = try inbox.stage()
        defer { stage.discard() }
        try stage.write(Data(), name: name)
        guard let receipt = try await submit(stage, in: inbox, account: account, fromClipboard: false) else {
            throw CloudFailure.stale
        }
        let path = "\(receipt.directory)/\(name)"
        guard let file = inboxFiles.first(where: { $0.path == path }),
              let folder = folders.first(where: { $0.id == file.folderID }) else { throw CloudFailure.stale }
        let selection = FileSelection(folder: folder, path: file.path)
        selection.session(storage: storage).editOnOpen = true
        return selection
    }

    // Serialize each local submission with incoming shares, without consuming their navigation.
    private func submit(_ stage: ShareInbox.Stage, in inbox: ShareInbox, account: String?,
                        fromClipboard: Bool, connection: CloudConnection? = nil) async throws -> ShareInbox.Receipt? {
        while let active = receiveTask { _ = await active.result }
        var submitted: ShareInbox.Receipt?
        let task = Task<ReceivedFiles?, Error> { @MainActor in
            defer { receiveTask = nil }
            if fromClipboard {
                let paths = inboxFiles.filter { $0.destination == account }.map(\.path)
                let cloud = connection?.account == account ? connection : nil
                guard try await InboxPaste.removeDuplicates(from: stage, in: inbox, paths: paths, cloud: cloud) else { return nil }
            }
            let receipt = try inbox.commit(stage, account: account, fromClipboard: fromClipboard)
            submitted = receipt
            do { _ = try await register([receipt], in: inbox) }
            catch {
                throw ShareInbox.Failure(message: "Your file is saved on this device. Reopen Folio to finish adding it to Inbox. \(error.localizedDescription)")
            }
            return nil
        }
        receiveTask = task
        _ = try await task.value
        return submitted
    }

    func receiveShares(in inbox: ShareInbox) async throws -> ReceivedFiles? {
        while let active = receiveTask {
            if case .success(let files?) = await active.result { return files }
        }
        let task = Task<ReceivedFiles?, Error> { @MainActor in
            defer { receiveTask = nil }
            return try await register(inbox.pending(), in: inbox)
        }
        receiveTask = task
        return try await task.value
    }

    private func register(_ receipts: [ShareInbox.Receipt], in inbox: ShareInbox) async throws -> ReceivedFiles? {
        guard !receipts.isEmpty else { return nil }
        let before = state
        let folder = try await add(inbox.files, listed: false)
        for receipt in receipts {
            for name in receipt.names {
                let path = "\(receipt.directory)/\(name)"
                let url = receipt.fromClipboard == true ? nil : WebArticleImporter.sharedURL(at: inbox.files.appendingPathComponent(path))
                addLoose(folder, path: path, webURL: url, received: receipt.created, destination: receipt.account,
                         verificationRequired: receipt.verificationRequired == true)
            }
        }
        do { try saveState() }
        catch { state = before; throw error }
        // Payloads stay in the app group after their library entries are durable.
        for receipt in receipts { try inbox.acknowledge(receipt) }
        let shares = receipts.filter { $0.fromClipboard != true }
        guard let latest = shares.last else { return nil }
        return ReceivedFiles(folder: folder, path: latest.directory, count: shares.reduce(0) { $0 + $1.names.count })
    }

    var inboxFiles: [LibraryLooseFile] {
        looseFiles.filter { $0.received != nil }.reversed()
    }

    func entry(_ file: LibraryLooseFile) throws -> InboxEntry {
        guard file.received != nil, let folder = folders.first(where: { $0.id == file.folderID }) else { throw CloudFailure.stale }
        let root = try FolderAccess.bookmarkLocation(folder)
        let url = root.appendingPathComponent(try CloudPaths.relative(file.path))
        try CloudPaths.rejectLinks(url, under: root)
        return try InboxEntry(url, received: file.received)
    }

    func protectsInboxDownload(_ url: URL) async throws -> Bool {
        if moving.contains(url) { return true }
        let drafts = DraftStore.shared(directory: storage.appendingPathComponent("Drafts"))
        for folder in folders {
            guard let root = try? FolderAccess.bookmarkLocation(folder),
                  let path = try? CloudPaths.relative(url, in: root) else { continue }
            if try await drafts.read("\(folder.id)/\(path)") != nil { return true }
            if isProtected?(folder.id, path) == true { return true }
        }
        return moving.contains(url)
    }

    func syncInbox(_ connection: CloudConnection, inUse: @MainActor (InboxEntry) -> Bool) async throws -> String? {
        try InboxIO.prepare(connection.inbox, connection: connection)
        var failure: String?
        for file in inboxFiles where file.destination == connection.account &&
            (file.clipState == nil || file.clipState == "saved") {
            try Task.checkCancellation()
            do {
                let source = try entry(file)
                if inUse(source) { continue }
                _ = try await relocate(source, file: file, to: connection.inbox, connection: connection) { inUse(source) }
            } catch { failure = error.localizedDescription }
        }
        return failure
    }

    private var moving = Set<URL>()

    private func editable(_ folder: SavedFolder, connection: CloudConnection?) throws -> FolderAccess {
        try connection?.validate()
        let access = try FolderAccess(folder: folder)
        if let connection, access.root.pathComponents.starts(with: connection.root.pathComponents) {
            guard access.root.pathComponents.starts(with: connection.folders.pathComponents) else {
                throw CloudFailure.accountChanged
            }
            try CloudPaths.rejectLinks(access.root, under: connection.root)
        } else if !listedFolders.contains(folder) {
            throw CloudFailure.accountChanged
        }
        return access
    }

    func createFolder(named name: String, in folder: SavedFolder, path: String, connection: CloudConnection?) async throws {
        let access = try editable(folder, connection: connection)
        try await FolderOperations.create(name, in: access, path: path, connection: connection)
    }

    func move(_ entry: Entry, from: SavedFolder, to: SavedFolder, path: String,
              connection: CloudConnection?, inUse: @MainActor (URL) -> Bool) async throws {
        let source = try editable(from, connection: connection)
        let destination = try editable(to, connection: connection)
        defer { withExtendedLifetime((source, destination)) {} }
        let move = try await Task.detached(priority: .userInitiated) {
            try FolderOperations.Move(entry, from: source, to: destination, path: path)
        }.value
        if !entry.directory, move.directory.path == connection?.folders.path {
            throw CloudFailure.message("Choose an iCloud subfolder for this file.")
        }
        let affected = [move.source, move.target, move.assets, move.assets.flatMap { move.destination(for: $0) }].compactMap { $0 }
        guard !moving.contains(where: { pending in
            affected.contains { $0.pathComponents.starts(with: pending.pathComponents) || pending.pathComponents.starts(with: $0.pathComponents) }
        }) else { throw CloudFailure.message("This item is already being moved.") }
        moving.formUnion(affected)
        defer { moving.subtract(affected) }

        // A nested folder can also have its own bookmark and independent drafts.
        var roots = [from.id: source.root]
        roots[to.id] = destination.root
        for folder in folders where roots[folder.id] == nil {
            roots[folder.id] = try? FolderAccess.bookmarkLocation(folder)
        }
        let drafts = DraftStore.shared(directory: storage.appendingPathComponent("Drafts"))
        try await drafts.checkMove(move, roots: roots)
        try Task.checkCancellation()
        try connection?.validate()
        guard !affected.contains(where: inUse) else {
            throw CloudFailure.message("Close the open document before moving it or its folder.")
        }
        try await move.perform(from: source, to: destination, connection: connection)
        try recordMove(move, to: to, roots: roots, connection: connection)
    }

    private func recordMove(_ move: FolderOperations.Move, to folder: SavedFolder, roots: [UUID: URL],
                            connection: CloudConnection?) throws {
        let includeAssets = move.assets.map { !FileManager.default.fileExists(atPath: $0.path) } ?? false
        var updated = Set<UUID>()
        for index in state.folders.indices {
            let saved = state.folders[index]
            guard let root = roots[saved.id], let target = move.destination(for: root, includeAssets: includeAssets) else { continue }
            let bookmark = try target.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
            state.folders[index] = SavedFolder(id: saved.id, name: saved.name, bookmark: bookmark)
            updated.insert(saved.id)
        }
        let account = connection?.manages(move.directory) == true ? connection?.account : nil
        var seen = Set<String>()
        state.recent = state.recent.map { recent in
            guard recent.cloud == nil, recent.account == nil || recent.account == connection?.account,
                  let root = roots[recent.folderID],
                  let target = move.destination(for: root.appendingPathComponent(recent.path), includeAssets: includeAssets),
                  let base = roots[folder.id] else { return recent }
            let kept = updated.contains(recent.folderID)
            let path = target.pathComponents.dropFirst(base.pathComponents.count).joined(separator: "/")
            return RecentFile(folderID: kept ? recent.folderID : folder.id, path: kept ? recent.path : path,
                              opened: recent.opened, account: account)
        }.filter { seen.insert($0.id).inserted }
        try saveState()
    }

    func relocate(_ entry: InboxEntry, file: LibraryLooseFile?, to destination: URL?,
                  connection: CloudConnection?, protected: @MainActor () -> Bool) async throws -> URL? {
        guard moving.insert(entry.url).inserted else { throw CloudFailure.message("This file is being moved.") }
        defer { moving.remove(entry.url) }
        if let file {
            guard looseFiles.contains(file), try self.entry(file).url == entry.url,
                  file.clipState != "fetching" else { throw CloudFailure.stale }
        }
        let drafts = DraftStore.shared(directory: storage.appendingPathComponent("Drafts"))
        var keys = Set<String>()
        for folder in folders {
            guard let root = try? FolderAccess.bookmarkLocation(folder),
                  let path = try? CloudPaths.relative(entry.url, in: root) else { continue }
            let key = "\(folder.id)/\(path)"
            guard try await drafts.read(key) == nil else { throw CloudFailure.protectedDraft }
            keys.insert(key)
        }
        guard !protected() else { throw CloudFailure.protectedDraft }
        let result = try await InboxIO.transfer(entry, to: destination, connection: connection)
        state.recent.removeAll { keys.contains("\($0.folderID)/\($0.path)") }
        if let file { state.loose?.removeAll { $0.id == file.id } }
        try saveState()
        return result
    }

    func retryClip(_ file: LibraryLooseFile) {
        guard let index = state.loose?.firstIndex(where: { $0.id == file.id }),
              ["failed", "verification"].contains(state.loose?[index].clipState ?? "") else { return }
        state.loose?[index].clipState = "pending"
        state.loose?[index].clipError = nil
        persist()
        Task { await processWebClips() }
    }

    func processWebClips() async {
        await processWebClipsWithImages(fetch: WebArticleImporter.fetchWithImages)
    }

    func processWebClips(fetch: (URL) async throws -> String) async {
        await processWebClipsWithImages { url in
            (try await fetch(url), [])
        }
    }

    func processWebClipsWithImages(fetch: (URL) async throws -> (markdown: String, images: [WebArticleImporter.DownloadedImage])) async {
        guard !clipping else { return }
        clipping = true
        defer { clipping = false }
        let drafts = DraftStore.shared(directory: storage.appendingPathComponent("Drafts"))
        while !Task.isCancelled, let file = looseFiles.first(where: { $0.webURL != nil && ["pending", "fetching"].contains($0.clipState ?? "") }) {
            guard let index = state.loose?.firstIndex(where: { $0.id == file.id }) else { return }
            guard let folder = folders.first(where: { $0.id == file.folderID }), let url = file.webURL else {
                state.loose?[index].clipState = "failed"
                state.loose?[index].clipError = "This saved link is no longer available. Import it again to continue."
                persist()
                continue
            }
            state.loose?[index].clipState = "fetching"
            do {
                let access = try FolderAccess(folder: folder)
                defer { withExtendedLifetime(access) {} }
                let target = try CloudPaths.contained(access.root.appendingPathComponent(file.path), in: access.root)
                let before = try Data(contentsOf: target)
                guard before == Data("# Shared Link\n\n<\(url.absoluteString)>\n".utf8) else {
                    throw CoreError(message: "This saved file was edited. Import the link again to keep both versions.")
                }
                let draftKey = "\(file.folderID)/\(file.path)"
                if isProtected?(file.folderID, file.path) == true {
                    throw CoreError(message: "Save or discard your draft before importing the article.")
                }
                if try await drafts.read(draftKey) != nil {
                    throw CoreError(message: "Save or discard your draft before importing the article.")
                }
                let (content, images) = try await fetch(url)
                try Task.checkCancellation()
                if isProtected?(file.folderID, file.path) == true {
                    throw CoreError(message: "Save or discard your draft before importing the article.")
                }
                if try await drafts.read(draftKey) != nil {
                    throw CoreError(message: "Save or discard your draft before importing the article.")
                }
                try saveWebArticle(content, images: images, for: file, original: before)
            } catch is CancellationError {
                if let current = state.loose?.firstIndex(where: { $0.id == file.id }),
                   state.loose?[current].clipState == "fetching" {
                    state.loose?[current].clipState = "pending"
                }
                persist()
                return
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

    static func isDefaultSharedLinkPlaceholder(_ filename: String) -> Bool {
        if filename == "Shared Link.md" { return true }
        let prefix = "Shared Link "
        let suffix = ".md"
        guard filename.hasPrefix(prefix), filename.hasSuffix(suffix) else { return false }
        let middle = filename.dropFirst(prefix.count).dropLast(suffix.count)
        guard !middle.isEmpty, middle.allSatisfy(\.isASCII), middle.allSatisfy(\.isNumber),
              let number = Int(middle), number >= 2, String(number) == middle else { return false }
        return true
    }

    @discardableResult
    func saveWebArticle(_ content: String, images: [WebArticleImporter.DownloadedImage] = [],
                        for file: LibraryLooseFile, original: Data) throws -> LibraryLooseFile {
        guard content.utf8.count <= WebArticleImporter.maximumBytes,
              let index = state.loose?.firstIndex(where: { $0.id == file.id }),
              let folder = folders.first(where: { $0.id == file.folderID }),
              let url = file.webURL else { throw CloudFailure.stale }
        guard try webImportOriginal(file) == original else {
            throw CoreError(message: "This saved link was edited. The edited file was kept.")
        }
        let access = try FolderAccess(folder: folder)
        defer { withExtendedLifetime(access) {} }
        let target = try CloudPaths.contained(access.root.appendingPathComponent(file.path), in: access.root)
        let parsedTitle = WebArticleImporter.parsePreview(markdown: content, source: url).title
        let parent = target.deletingLastPathComponent()
        let manager = FileManager.default
        let shouldRename = Self.isDefaultSharedLinkPlaceholder(target.lastPathComponent)
        let baseStem = shouldRename ? WebArticleImporter.articleStem(for: parsedTitle) : target.deletingPathExtension().lastPathComponent

        var writtenTarget = target
        var writtenAssetsURL: URL?
        var writtenData = Data()
        let before = state
        try WorkspaceIO.coordinated(at: target, writing: true) { coordinated in
            let actual = try CloudPaths.contained(coordinated, in: access.root)
            guard try Data(contentsOf: actual) == original else {
                throw CoreError(message: "This saved link was edited. The edited file was kept.")
            }
            if shouldRename {
                var suffix = 1
                while true {
                    let candidateStem = suffix == 1 ? baseStem : "\(baseStem) \(suffix)"
                    let candidateFile = try CloudPaths.contained(parent.appendingPathComponent("\(candidateStem).md"), in: access.root)
                    let assetsName = "\(candidateStem).assets"
                    let candidateAssets = images.isEmpty ? nil : try CloudPaths.contained(parent.appendingPathComponent(assetsName, isDirectory: true), in: access.root)
                    let materialized = images.isEmpty ? content : WebArticleImporter.materializeMarkdown(content, assetsDirectoryName: assetsName)
                    let candidateData = Data(materialized.utf8)
                    guard candidateData.count <= WebArticleImporter.maximumBytes else {
                        throw CoreError(message: "This article exceeds the 4 MiB import limit.")
                    }
                    if let candidateAssets {
                        do {
                            try manager.createDirectory(at: candidateAssets, withIntermediateDirectories: false)
                        } catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == CocoaError.fileWriteFileExists.rawValue {
                            suffix += 1
                            continue
                        }
                    }
                    do {
                        try candidateData.write(to: candidateFile, options: [.withoutOverwriting, .completeFileProtectionUnlessOpen])
                    } catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == CocoaError.fileWriteFileExists.rawValue {
                        if let candidateAssets { try? manager.removeItem(at: candidateAssets) }
                        suffix += 1
                        continue
                    } catch {
                        if let candidateAssets { try? manager.removeItem(at: candidateAssets) }
                        throw error
                    }
                    do {
                        if let candidateAssets {
                            for image in images {
                                guard ShareInbox.name(image.filename) == image.filename else {
                                    throw CoreError(message: "A downloaded article image could not be saved.")
                                }
                                try image.data.write(to: candidateAssets.appendingPathComponent(image.filename),
                                                     options: [.atomic, .completeFileProtectionUnlessOpen])
                            }
                        }
                        if candidateFile.standardizedFileURL.path != actual.standardizedFileURL.path {
                            try manager.removeItem(at: actual)
                        }
                    } catch {
                        if candidateFile.standardizedFileURL.path != actual.standardizedFileURL.path {
                            try? manager.removeItem(at: candidateFile)
                        }
                        if let candidateAssets { try? manager.removeItem(at: candidateAssets) }
                        throw error
                    }
                    writtenTarget = candidateFile
                    writtenAssetsURL = candidateAssets
                    writtenData = candidateData
                    break
                }
            } else {
                let assetsName = "\(baseStem).assets"
                let candidateAssets = images.isEmpty ? nil : try CloudPaths.contained(parent.appendingPathComponent(assetsName, isDirectory: true), in: access.root)
                let materialized = images.isEmpty ? content : WebArticleImporter.materializeMarkdown(content, assetsDirectoryName: assetsName)
                let candidateData = Data(materialized.utf8)
                guard candidateData.count <= WebArticleImporter.maximumBytes else {
                    throw CoreError(message: "This article exceeds the 4 MiB import limit.")
                }
                if let candidateAssets {
                    try manager.createDirectory(at: candidateAssets, withIntermediateDirectories: false)
                    do {
                        for image in images {
                            guard ShareInbox.name(image.filename) == image.filename else {
                                throw CoreError(message: "A downloaded article image could not be saved.")
                            }
                            try image.data.write(to: candidateAssets.appendingPathComponent(image.filename),
                                                 options: [.atomic, .completeFileProtectionUnlessOpen])
                        }
                    } catch {
                        try? manager.removeItem(at: candidateAssets)
                        throw error
                    }
                }
                do {
                    try candidateData.write(to: actual, options: [.atomic, .completeFileProtectionUnlessOpen])
                } catch {
                    if let candidateAssets { try? manager.removeItem(at: candidateAssets) }
                    throw error
                }
                writtenTarget = actual
                writtenAssetsURL = candidateAssets
                writtenData = candidateData
            }
        }
        let renamed = writtenTarget.standardizedFileURL.path != target.standardizedFileURL.path
        let newRelativePath = try CloudPaths.relative(writtenTarget, in: access.root)
        state.loose?[index].path = newRelativePath
        state.loose?[index].title = parsedTitle
        state.loose?[index].clipState = "saved"
        state.loose?[index].clipError = nil
        for recentIndex in state.recent.indices
            where state.recent[recentIndex].folderID == file.folderID && state.recent[recentIndex].path == file.path {
            let old = state.recent[recentIndex]
            state.recent[recentIndex] = RecentFile(folderID: old.folderID, path: newRelativePath, opened: old.opened,
                                                   cloud: old.cloud, account: old.account)
        }
        do { try saveState() }
        catch {
            state = before
            try? WorkspaceIO.coordinated(at: target, writing: true) { coordinated in
                let actual = try CloudPaths.contained(coordinated, in: access.root)
                var removedGeneratedArticle = false
                if renamed {
                    var placeholderPresent = manager.fileExists(atPath: actual.path)
                    if !placeholderPresent {
                        do {
                            try original.write(to: actual, options: [.withoutOverwriting])
                            placeholderPresent = true
                        } catch {
                            placeholderPresent = false
                        }
                    }
                    if placeholderPresent, (try? Data(contentsOf: writtenTarget)) == writtenData {
                        do {
                            try manager.removeItem(at: writtenTarget)
                            removedGeneratedArticle = true
                        } catch {
                            removedGeneratedArticle = false
                        }
                    }
                } else if (try? Data(contentsOf: actual)) == writtenData {
                    do {
                        try original.write(to: actual, options: .atomic)
                        removedGeneratedArticle = true
                    } catch {
                        removedGeneratedArticle = false
                    }
                }
                if removedGeneratedArticle, let writtenAssetsURL {
                    try? manager.removeItem(at: writtenAssetsURL)
                }
            }
            throw error
        }
        if renamed {
            pendingRenames.append(PathRename(folderID: file.folderID, oldPath: file.path, newPath: newRelativePath))
        }
        return state.loose?[index] ?? file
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

    func checkMove(_ move: FolderOperations.Move, roots: [UUID: URL]) throws {
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        for file in move.files {
            for url in [file, move.destination(for: file)].compactMap({ $0 }) {
                let components = url.pathComponents
                for (id, root) in roots where components.starts(with: root.pathComponents) {
                    let path = components.dropFirst(root.pathComponents.count).joined(separator: "/")
                    guard try read("\(id)/\(path)") == nil else { throw CloudFailure.protectedDraft }
                }
            }
        }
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
