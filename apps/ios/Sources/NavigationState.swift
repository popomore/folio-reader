import Foundation

struct FileSelection: Hashable, Identifiable, Sendable {
    let id = UUID()
    let folder: SavedFolder
    let path: String
    let fragment: String?
    let cloudItem: CloudItem?
    let position: CloudPosition?
    let readOnly: Bool
    let openWebImport: Bool
    private let reader: SelectionSession

    @MainActor
    init(folder: SavedFolder, path: String, fragment: String? = nil, cloudItem: CloudItem? = nil, position: CloudPosition? = nil,
         readOnly: Bool? = nil, openWebImport: Bool = false) {
        self.folder = folder
        self.path = path
        self.fragment = fragment
        self.cloudItem = cloudItem
        self.position = position
        self.readOnly = readOnly ?? (cloudItem?.storage == .copy)
        self.openWebImport = openWebImport
        reader = SelectionSession(item: cloudItem)
    }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    @MainActor
    func session(storage: URL) -> DocumentSession {
        if let session = reader.value { return session }
        let session = DocumentSession(folder: folder, path: path, storage: storage, readOnly: readOnly)
        session.readingPosition = position ?? CloudPosition()
        session.sharedItem = reader.sharedItem
        reader.value = session
        return session
    }

    func matches(_ url: URL) -> Bool {
        guard let root = try? FolderAccess.bookmarkLocation(folder) else { return false }
        return root.appendingPathComponent(path).standardizedFileURL.path == url.standardizedFileURL.path
    }

    @MainActor var sharedItem: CloudItem? { reader.value?.sharedItem ?? (reader.value == nil ? reader.sharedItem : nil) }
    @MainActor var historyItem: CloudItem? { readOnly || cloudItem?.storage == .linked ? sharedItem : nil }
    @MainActor var hasProtectedDraft: Bool {
        reader.value.map { $0.hasChanges || $0.recovered || $0.saving } ?? false
    }
    @MainActor func detachSharing() { reader.sharedItem = nil; reader.value?.sharedItem = nil }
    @MainActor func keepRetiredDraft() {
        reader.value?.error = "This reading copy was deleted on another device. Your recovery draft is kept; share or discard it before closing."
    }
}

@MainActor
private final class SelectionSession {
    var value: DocumentSession?
    var sharedItem: CloudItem?
    init(item: CloudItem?) { sharedItem = item }
}

struct CloudFolderRequest {
    let item: CloudItem
    let position: CloudPosition?

    @MainActor
    func complete(using cloud: CloudLibrary, folder: URL, allowChanged: Bool = false) async throws -> CloudOpened {
        try await cloud.bind(item, to: folder, allowChanged: allowChanged)
        let opened = try await cloud.open(item)
        return CloudOpened(item: opened.item, access: opened.access, position: position ?? opened.position)
    }
}

struct FolderLocation: Hashable, Sendable {
    let folder: SavedFolder
    let path: String
    var cloudItem: CloudItem? = nil
    var readOnly: Bool = false
}

enum LibraryRoute: Hashable, Sendable {
    case inbox
    case recent
    case folder(FolderLocation)
    case file(FileSelection)
}

struct LibraryNavigation {
    var selected: FileSelection?
    var routes: [LibraryRoute] = []

    @MainActor mutating func retireCloudItems(_ ids: Set<UUID>, all: Bool = false, protecting: Set<UUID> = []) {
        func keep(_ file: FileSelection) -> Bool {
            guard let item = file.sharedItem, all || ids.contains(item.id) else { return true }
            if !file.readOnly { file.detachSharing(); return true }
            if file.hasProtectedDraft || protecting.contains(item.id) { file.keepRetiredDraft(); file.detachSharing(); return true }
            return false
        }
        if let selected, !keep(selected) { self.selected = nil }
        routes.removeAll {
            switch $0 {
            case .file(let file): !keep(file)
            case .folder(let folder): folder.readOnly && folder.cloudItem.map { all || ids.contains($0.id) } == true
            case .inbox, .recent: false
            }
        }
    }

    mutating func open(_ file: FileSelection, compact: Bool) {
        selected = file
        if compact { routes.append(.file(file)) }
    }

    mutating func synchronizeCompactSelection() {
        if let last = routes.last, case .file(let file) = last { selected = file }
        else { selected = nil }
    }

    mutating func adapt(toCompact compact: Bool) {
        if !compact { synchronizeCompactSelection() }
        routes.removeAll { if case .file = $0 { true } else { false } }
        if compact, let selected { routes.append(.file(selected)) }
    }

    func containsOpenFile(_ url: URL) -> Bool {
        func inside(_ file: FileSelection) -> Bool {
            guard let root = try? FolderAccess.bookmarkLocation(file.folder) else { return false }
            return root.appendingPathComponent(file.path).standardizedFileURL.pathComponents.starts(with: url.standardizedFileURL.pathComponents)
        }
        if let selected, inside(selected) { return true }
        return routes.contains { route in
            if case .file(let file) = route { return inside(file) }
            return false
        }
    }

    @MainActor func inUse(_ url: URL, draftsOnly: Bool) -> Bool {
        func matches(_ file: FileSelection) -> Bool {
            file.matches(url) && (!draftsOnly || file.hasProtectedDraft)
        }
        if let selected, matches(selected) { return true }
        return routes.contains { route in
            if case .file(let file) = route { return matches(file) }
            return false
        }
    }

    @MainActor func hasProtectedDraft(folderID: UUID, path: String) -> Bool {
        if let current = selected, current.folder.id == folderID, current.path == path, current.hasProtectedDraft {
            return true
        }
        return routes.contains { route in
            if case .file(let file) = route, file.folder.id == folderID, file.path == path, file.hasProtectedDraft {
                return true
            }
            return false
        }
    }

    @MainActor mutating func replacePath(folderID: UUID, oldPath: String, newPath: String) {
        if let current = selected, current.folder.id == folderID, current.path == oldPath, !current.hasProtectedDraft {
            selected = FileSelection(folder: current.folder, path: newPath, fragment: current.fragment,
                                     cloudItem: current.cloudItem, position: current.position, readOnly: current.readOnly)
        }
        for index in routes.indices {
            if case .file(let file) = routes[index], file.folder.id == folderID, file.path == oldPath, !file.hasProtectedDraft {
                routes[index] = .file(FileSelection(folder: file.folder, path: newPath, fragment: file.fragment,
                                                    cloudItem: file.cloudItem, position: file.position, readOnly: file.readOnly))
            }
        }
    }
}
