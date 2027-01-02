import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

enum Pane: String, CaseIterable {
    case left, right

    var other: Pane { self == .left ? .right : .left }
    var label: String { rawValue.capitalized }
}

enum ReaderMode: Hashable {
    case reading, source, split
}

struct FileLocation: Codable, Hashable, Sendable {
    let root: URL
    let path: String

    var name: String { String(path.split(separator: "/").last ?? "") }
    var url: URL? { Core.file(path, in: root) }
    var displayPath: String { "\(root.lastPathComponent) / \(path)" }

    func renamed(_ name: String) -> FileLocation {
        FileLocation(root: root, path: String(path.dropLast(self.name.count)) + name)
    }
}

struct RecentReading: Codable, Hashable, Sendable {
    let location: FileLocation
    var cloud: CloudIdentity?
    var account: String?
    var name: String { location.name }
}

@MainActor
final class ReaderTab: ObservableObject, Identifiable {
    nonisolated let id = UUID()
    @Published private(set) var location: FileLocation
    let readOnly: Bool
    let archiveDepth: Int
    @Published private(set) var document: Document?
    @Published private(set) var loading = false
    @Published private(set) var mode: ReaderMode = .reading
    @Published private(set) var defaultSourceMode = false
    @Published var draft = "" {
        didSet { if mode == .split { renderDraft() } }
    }
    @Published private var draftPreview: Result<ReaderPage, Error>?
    @Published var loadError: String?
    @Published var error: String?
    @Published var finding = false
    @Published var bookChapter: ReaderTab?
    var bookPath: String?
    var bookPositions: [String: Double] = [:]
    @Published var query = ""

    weak var web: ReaderWeb.Coordinator?
    let speech = ReadAloud()
    private var pendingEditorFocus: (() -> Bool)?
    @Published var isRelocating = false {
        didSet { sourceView?.isEditable = !isRelocating }
    }
    weak var sourceView: SourceTextView? {
        didSet {
            guard let sourceView else { return }
            sourceView.isEditable = !isRelocating
            sourceView.shouldFocusOnAttach = pendingEditorFocus
            pendingEditorFocus = nil
        }
    }
    var pendingFragment: String?
    var scrollOffset = 0.0
    @Published var cloudItem: CloudItem?
    @Published var readingPosition = CloudPosition()
    var resumePosition: CloudPosition?
    var cloudReadOnly = false
    weak var cloud: CloudLibrary?
    var cloudAccess: CloudAccess?
    var didOpen: (() -> Void)?
    #if FOLIO_TESTFLIGHT
    var fileAccess: WorkspaceAccess?
    private var saveFolder: WorkspaceAccess?
    #endif
    private var readTask: Task<Void, Never>?
    private var draftTask: Task<Void, Never>?
    private var previewNeedsReload = false
    private var lastPreferDefaultMode = true
    private var documentObserver: CloudFileObservation?
    private var pdfGeneration: (any NSObjectProtocol)?

    init(location: FileLocation, readOnly: Bool = false, archiveDepth: Int = 0) {
        self.location = location
        self.readOnly = readOnly
        self.archiveDepth = archiveDepth
    }

    var editing: Bool { mode != .reading }
    var dirty: Bool { editing && document?.source != draft }
    var blocksUpdateRestart: Bool { loading || dirty || (editing && !defaultSourceMode) }
    var title: String { location.name }
    var findTarget: ReaderTab { bookChapter ?? self }
    var canFind: Bool {
        bookChapter?.canFind ?? (mode == .source ? document?.source != nil : (preview != nil && previewError == nil))
    }
    var canEdit: Bool { !isRelocating && !readOnly && !cloudReadOnly && document?.revision != nil && document?.source != nil }
    var preview: ReaderPage? {
        if case .success(let preview) = draftPreview { return preview }
        return document?.readerPage
    }
    var previewError: String? {
        if case .failure(let error) = draftPreview { return error.localizedDescription }
        return nil
    }

    static func defaultsToSource(path: String, kind: FileKind) -> Bool {
        guard kind == .text else { return false }
        let url = URL(fileURLWithPath: path)
        let ext = url.pathExtension.lowercased()
        if ext.isEmpty {
            return !["readme", "license", "changelog"].contains(url.lastPathComponent.lowercased())
        }
        return !["txt", "text", "log"].contains(ext)
    }

    func load() {
        load(preferDefaultMode: lastPreferDefaultMode)
    }

    func didRename(to name: String) {
        location = location.renamed(name)
        readingPosition.path = location.path
        resumePosition = readingPosition
        load(preferDefaultMode: defaultSourceMode, restoring: mode)
    }

    func load(preferDefaultMode: Bool, restoring modeToRestore: ReaderMode = .reading) {
        pendingEditorFocus = nil
        documentObserver?.stop()
        documentObserver = nil
        readTask?.cancel()
        bookChapter = nil
        let location = location
        if FileManager.default.isUbiquitousItem(at: location.root.appendingPathComponent(location.path)) {
            documentObserver = CloudFileObservation(url: location.root.appendingPathComponent(location.path)) { [weak self] moved in
                self?.observedFileChanged(moved)
            }
        }
        mode = .reading
        defaultSourceMode = false
        lastPreferDefaultMode = preferDefaultMode
        clearDraftPreview()
        draft = ""
        document = nil
        pdfGeneration = nil
        previewNeedsReload = false
        loadError = nil
        loading = true
        readTask = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                Result<Document?, Error> {
                    try CloudReaderAccess.perform(root: location.root, path: location.path, writing: false) { path in
                        try Core.request("read", root: location.root, path: path)
                    }
                }
            }.value
            guard !Task.isCancelled, let self else { return }
            loading = false
            switch result {
            case .success(let document):
                self.document = document
                if let document {
                    if document.kind == .pdf { pdfGeneration = currentFileGeneration }
                    if preferDefaultMode, resumePosition == nil, pendingFragment == nil,
                       canEdit, let source = document.source,
                       Self.defaultsToSource(path: location.path, kind: document.kind) {
                        draft = source
                        defaultSourceMode = true
                        mode = .source
                    } else if modeToRestore != .reading {
                        setMode(modeToRestore)
                        defaultSourceMode = preferDefaultMode
                    }
                    didOpen?()
                }
                if document != nil, let item = cloudItem {
                    var position = readingPosition
                    position.path = location.path
                    cloud?.recordPosition(item.identity, position: position)
                }
                if document == nil { loadError = "The reader did not return a document." }
            case .failure(let error):
                loadError = error.localizedDescription
            }
        }
    }

    private var currentFileGeneration: (any NSObjectProtocol)? {
        guard var file = location.url else { return nil }
        file.removeAllCachedResourceValues()
        return try? file.resourceValues(forKeys: [.generationIdentifierKey]).generationIdentifier
    }

    func observedFileChanged(_ moved: URL?) {
        guard !isRelocating else { return }
        if moved != nil { self.error = "This document moved. Open it again from its folder." }
        else if !editing {
            // iCloud can report metadata changes while PDFKit reads the same file.
            if let pdfGeneration, pdfGeneration.isEqual(currentFileGeneration) { return }
            let preserveDefault = loading && lastPreferDefaultMode
            if !preserveDefault { resumePosition = readingPosition; scrollOffset = 0 }
            load(preferDefaultMode: preserveDefault)
        }
        else if defaultSourceMode && !dirty { load(preferDefaultMode: true) }
        else {
            previewNeedsReload = true
            if dirty { self.error = "This document changed elsewhere. Save checks for conflicts before replacing it." }
        }
    }

    func setMode(_ mode: ReaderMode, focusIf: (() -> Bool)? = nil) {
        guard mode != self.mode else { return }
        if mode == .reading {
            _ = leaveDraft()
            return
        }
        guard canEdit, let source = document?.source else { return }
        if !editing { draft = source }
        defaultSourceMode = false
        pendingEditorFocus = focusIf
        self.mode = mode
        if mode == .split {
            renderDraft()
        } else {
            finding = false
            clearDraftPreview()
        }
    }

    func startFind() {
        if mode == .source, let editor = sourceView {
            editor.window?.makeFirstResponder(editor)
            let item = NSMenuItem()
            item.tag = NSTextFinder.Action.showFindInterface.rawValue
            editor.performFindPanelAction(item)
        } else {
            findTarget.finding = true
        }
    }

    func updateReadingPosition(_ value: CloudPosition) {
        var value = value
        value.path = location.path
        value.revision = document?.revision
        readingPosition = value
        if let cloudItem { cloud?.recordPosition(cloudItem.identity, position: value) }
    }

    func showBookDocument(_ document: Document) {
        readTask?.cancel()
        self.document = document
        loading = false
        loadError = nil
    }

    private func renderDraft() {
        draftTask?.cancel()
        let source = draft
        let name = title
        draftTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(160)) } catch { return }
            if self?.document?.kind == .html {
                self?.draftPreview = .success(.html(source))
                return
            }
            let result = await Task.detached(priority: .userInitiated) {
                Result {
                    guard let preview = try Core.textPreview(for: name, source: source) else {
                        throw CoreError(message: "This draft could not be rendered.")
                    }
                    return ReaderPage.fragment(preview)
                }
            }.value
            guard !Task.isCancelled else { return }
            self?.draftPreview = result
        }
    }

    private func clearDraftPreview() {
        draftTask?.cancel()
        draftTask = nil
        draftPreview = nil
    }

    func stopObservation() {
        documentObserver?.stop()
        documentObserver = nil
    }

    deinit { documentObserver?.stop() }

    @discardableResult
    func save() -> Bool {
        guard canEdit, editing, let document, let revision = document.revision else { return false }
        guard dirty else { return true }
        do {
            #if FOLIO_TESTFLIGHT
            guard let directory = location.url?.deletingLastPathComponent() else { return false }
            if saveFolder == nil, !FileManager.default.isWritableFile(atPath: directory.path) {
                guard let grant = try WorkspaceAccess.requestFolder(directory) else { return false }
                saveFolder = grant
            }
            #endif
            let savedRevision: String? = try CloudReaderAccess.perform(root: location.root, path: location.path,
                writing: true, presenter: documentObserver) { path in
                    try Core.request("save", root: location.root, path: path, values: ["revision": revision, "source": draft])
                }
            guard let savedRevision else { throw CoreError(message: "The file could not be saved.") }
            let fileSize = try? location.url?.resourceValues(forKeys: [.fileSizeKey]).fileSize
            previewNeedsReload = true
            self.document = Document(kind: document.kind, bytes: fileSize.map(Int64.init) ?? document.bytes,
                                     source: draft, revision: savedRevision, preview: document.preview)
            #if FOLIO_TESTFLIGHT
            didOpen?() // Refresh the file bookmark after atomic replacement.
            #endif
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    func leaveDraft(reload: Bool = false) -> Bool {
        if dirty {
            let alert = NSAlert()
            alert.messageText = "Save changes to \(title)?"
            alert.informativeText = "Discarding changes restores the version currently on disk."
            alert.addButton(withTitle: "Save")
            alert.addButton(withTitle: "Cancel")
            let discard = alert.addButton(withTitle: "Discard Changes")
            discard.hasDestructiveAction = true
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                guard save() else { return false }
            case .alertThirdButtonReturn:
                draft = ""
            default:
                return false
            }
        }
        if reload || previewNeedsReload {
            load(preferDefaultMode: false)
        } else {
            defaultSourceMode = false
            mode = .reading
            clearDraftPreview()
        }
        return true
    }
}

@MainActor
final class ReaderModel: ObservableObject {
    struct Group {
        var tabs: [ReaderTab] = []
        var selected: UUID?
        var active: ReaderTab? { tabs.first { $0.id == selected } }

        mutating func insert(_ tab: ReaderTab, before anchor: UUID?) {
            let index = tabs.firstIndex { $0.id == anchor } ?? tabs.endIndex
            tabs.insert(tab, at: index)
        }

        mutating func remove(_ tab: ReaderTab) {
            guard let index = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
            tabs.remove(at: index)
            if selected == tab.id { selected = tabs.isEmpty ? nil : tabs[min(index, tabs.count - 1)].id }
        }
    }

    struct Folder: Identifiable {
        let url: URL
        #if FOLIO_TESTFLIGHT
        var access: WorkspaceAccess?
        #endif
        var shared = false
        var entries: [String: [Entry]] = [:]
        var expanded: Set<String> = []
        var failures: [String: String] = [:]
        var id: URL { url }
        var name: String { url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent }
    }

    private static let foldersKey = "savedWorkspaceFolders"
    @Published private(set) var folders: [Folder] = []
    @Published private(set) var groups: [Pane: Group] = [.left: Group()]
    @Published private(set) var focusedPane: Pane = .left
    @Published private(set) var selectedRoot: URL?
    @Published var error: String?
    @Published var sidebar = true
    @Published var browsingRoot: URL?
    @Published var libraryDestination: LibraryDestination = .files
    @Published private(set) var recent: [RecentReading] = []
    @Published private(set) var savedFiles: [FileLocation] = []
    @Published var fileFilter = LibraryFilter()
    @Published private(set) var openingCloudID: UUID?
    @Published private(set) var sendingToCloudInbox = false
    private var cloudOpenTask: Task<Void, Never>?
    @Published var inspector = false
    @Published var showingGit = false
    @Published var appearance = Appearance() {
        didSet { if !InstanceMode.isSeparate { appearance.persist() } }
    }
    @Published private(set) var gitRefresh = UUID()
    @Published private(set) var folderTreeFocus: UUID?

    private var observation: AnyCancellable?
    private var activeMedia: Set<UUID> = []
    private var openPanels = 0

    var hasUpdateActivity: Bool {
        pastingToInbox || creatingInboxFile || !relocatingInboxURLs.isEmpty || !activeMedia.isEmpty || openPanels > 0 ||
            groups.values.contains { $0.tabs.contains { $0.blocksUpdateRestart } }
    }

    func setMediaActivity(_ id: UUID, active: Bool) {
        if active { activeMedia.insert(id) } else { activeMedia.remove(id) }
    }
    var inboxDirectory: URL {
        if ProcessInfo.processInfo.environment["FOLIO_CLOUD_QA_DIRECTORY"] != nil || cloud.testOnly { return cloud.localInbox }
        return localInboxDirectory(for: Bundle.main.bundleIdentifier ?? "org.popomore.folio.tests")
    }

    @Published var inboxRevision = UUID()
    weak var previewTab: ReaderTab?
    var relocatingInboxURLs = Set<URL>()
    @Published var showingNewInboxFile = false
    @Published var creatingInboxFile = false
    @Published var inboxClipboard = InboxClipboard()
    @Published var pastingToInbox = false
    @Published var inboxPasteRevision = UUID()
    @Published var inboxAccount: String {
        didSet { if !InstanceMode.isSeparate { defaults.set(inboxAccount, forKey: "inboxAccount") } }
    }

    func forgetInboxEntry(_ url: URL) {
        for (pane, group) in groups {
            for tab in group.tabs where tab.location.url == url && !tab.dirty { close(tab, in: pane) }
        }
        recent.removeAll { $0.location.url == url }
        if !InstanceMode.isSeparate, let data = try? JSONEncoder().encode(recent) { defaults.set(data, forKey: "recentReadingFiles") }
    }

    func renameFile(_ entry: InboxEntry, to input: String) async throws {
        let url = entry.url.resolvingSymlinksInPath().standardizedFileURL
        let directory = entry.url.deletingLastPathComponent()
        let name = try InboxIO.renamedFileName(input, for: url)
        guard name != entry.name else { return }
        let connection = cloud.inboxConnection
        if let account = entry.account, connection?.account != account { throw CloudFailure.accountChanged }
        let tabs = (groups.values.flatMap(\.tabs) + [previewTab].compactMap { $0 }).filter { $0.location.url == url }
        guard !tabs.contains(where: { $0.dirty || $0.loading }) else {
            throw CloudFailure.message("Finish loading or save your changes before renaming this file.")
        }
        guard !tabs.contains(where: { $0.readOnly || $0.cloudReadOnly || $0.cloudItem != nil }),
              connection.map({ !url.pathComponents.starts(with: $0.copies.pathComponents) }) ?? true else {
            throw CloudFailure.message("This shared document can’t be renamed in Folio.")
        }
        guard relocatingInboxURLs.insert(url).inserted else { throw CloudFailure.stale }
        for tab in tabs { tab.isRelocating = true }
        defer {
            relocatingInboxURLs.remove(url)
            for tab in tabs { tab.isRelocating = false }
            inboxRevision = UUID()
        }
        #if FOLIO_TESTFLIGHT
        var grant: WorkspaceAccess?
        if !FileManager.default.isWritableFile(atPath: directory.path) {
            guard let selected = try WorkspaceAccess.requestFolder(directory, forRename: true) else { return }
            grant = selected
        }
        defer { withExtendedLifetime(grant) {} }
        #endif
        let managed = entry.account != nil || connection?.manages(url) == true
        guard let destination = try await InboxIO.transfer(entry, to: directory, connection: managed ? connection : nil,
                                                            renameTo: input) else { throw CloudFailure.stale }
        savedFiles = savedFiles.map { $0.url == url ? $0.renamed(name) : $0 }
        recent = recent.map { item in
            guard item.location.url == url else { return item }
            return RecentReading(location: item.location.renamed(name), cloud: item.cloud, account: item.account)
        }
        persistFiles()
        if !InstanceMode.isSeparate, let data = try? JSONEncoder().encode(recent) {
            defaults.set(data, forKey: "recentReadingFiles")
        }
        #if FOLIO_TESTFLIGHT
        persistAccess(to: managed ? nil : destination)
        #endif
        for tab in tabs {
            #if FOLIO_TESTFLIGHT
            if let grant { tab.fileAccess = grant }
            #endif
            tab.didRename(to: destination.lastPathComponent)
        }
        for folder in folders where url.pathComponents.starts(with: folder.url.pathComponents) {
            refreshFolder(folder.url)
        }
        gitRefresh = UUID()
    }

    private let defaults: UserDefaults
    let cloud: CloudLibrary

    init(defaults: UserDefaults = .standard, cloud: CloudLibrary? = nil) {
        self.defaults = defaults
        inboxAccount = ProcessInfo.processInfo.environment["FOLIO_CLOUD_QA_DIRECTORY"] != nil ? "" : defaults.string(forKey: "inboxAccount") ?? ""
        if let cloud { self.cloud = cloud }
        else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            let root = InstanceMode.isSeparate ?
                ProcessInfo.processInfo.environment["FOLIO_CLOUD_QA_DIRECTORY"].map { URL(fileURLWithPath: $0) } ??
                    FileManager.default.temporaryDirectory.appendingPathComponent("FolioCloudQA-\(UUID().uuidString)") :
                support.appendingPathComponent(Bundle.main.bundleIdentifier ?? "org.popomore.folio.tests")
            let storage = root.appendingPathComponent("Cloud")
            if InstanceMode.isSeparate, ProcessInfo.processInfo.environment["FOLIO_CLOUD_FIXTURE"] == "1",
               let fixture = try? CloudFixture.library(storage: storage, device: "QA Mac") { self.cloud = fixture }
            else { self.cloud = CloudLibrary(storage: storage, deviceName: Host.current().localizedName ?? "Mac") }
        }
        if !InstanceMode.isSeparate {
            if let data = defaults.data(forKey: "recentReadingFiles") {
                if let saved = try? JSONDecoder().decode([RecentReading].self, from: data) { recent = Array(saved.prefix(50)) }
                else if let saved = try? JSONDecoder().decode([FileLocation].self, from: data) { recent = saved.prefix(50).map { RecentReading(location: $0) } }
            }
            if let data = defaults.data(forKey: "savedWorkspaceFiles"), let saved = try? JSONDecoder().decode([FileLocation].self, from: data) { savedFiles = saved }
            folders = (defaults.stringArray(forKey: Self.foldersKey) ?? []).map {
                Folder(url: URL(fileURLWithPath: $0, isDirectory: true))
            }
        }
        selectedRoot = folders.first?.url
        self.cloud.inboxFileProtected = { [weak self] url in
            guard let self else { return true }
            return self.relocatingInboxURLs.contains(url) || self.previewTab?.location.url == url ||
                self.groups.values.contains { group in group.tabs.contains { $0.location.url == url } }
        }
        if let selectedRoot { expand(root: selectedRoot, path: "") }
    }

    var active: ReaderTab? { groups[focusedPane]?.active }

    func setMode(_ mode: ReaderMode, for tab: ReaderTab) {
        tab.setMode(mode) { [weak self, weak tab] in
            guard let tab else { return false }
            return self?.active === tab && tab.mode == mode && !tab.defaultSourceMode
        }
    }

    var split: Bool { groups[.right] != nil }
    var gitLocation: FileLocation? {
        active?.location ?? selectedRoot.map { FileLocation(root: $0, path: "") }
    }

    func browse(_ destination: LibraryDestination, root: URL? = nil) {
        libraryDestination = destination
        browsingRoot = root
        if let root {
            selectedRoot = root
            if !folders.contains(where: { $0.url == root && $0.expanded.contains("") }) {
                expand(root: root, path: "")
            }
        }
    }

    func focusFolderTree() {
        sidebar = true
        let root = folders.first { $0.url == active?.location.root }?.url ?? browsingRoot ?? folders.first?.url
        browse(.files, root: root)
        folderTreeFocus = UUID()
    }

    private func updateActive() {
        if let location = active?.location {
            selectedRoot = location.root
            reveal(location)
        }
        observation = active?.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
    }

    private func reveal(_ location: FileLocation) {
        guard let folder = folders.first(where: { $0.url == location.root }) else { return }
        var parent = ""
        for component in location.path.split(separator: "/").dropLast() {
            if !folder.expanded.contains(parent) { expand(root: location.root, path: parent) }
            parent += parent.isEmpty ? String(component) : "/" + component
        }
        if !folder.expanded.contains(parent) { expand(root: location.root, path: parent) }
    }

    func focus(_ pane: Pane) {
        guard focusedPane != pane, groups[pane] != nil else { return }
        focusedPane = pane
        updateActive()
    }

    func activate(_ tab: ReaderTab, in pane: Pane) {
        guard var group = groups[pane], group.tabs.contains(where: { $0.id == tab.id }) else { return }
        if group.selected != tab.id {
            group.selected = tab.id
            groups[pane] = group
        }
        focusedPane = pane
        showingGit = false
        updateActive()
    }

    func cycle(_ offset: Int) {
        guard let group = groups[focusedPane], group.tabs.count > 1,
              let index = group.tabs.firstIndex(where: { $0.id == group.selected }) else { return }
        activate(group.tabs[(index + offset + group.tabs.count) % group.tabs.count], in: focusedPane)
    }

    func open(_ location: FileLocation, in pane: Pane? = nil, fragment: String? = nil, inheritSharing: Bool = true,
              editOnOpen: Bool = false) {
        let target = pane ?? focusedPane
        guard let url = location.url else { error = "This file is outside the selected folder."; return }
        guard !relocatingInboxURLs.contains(url) else { return }
        for source in Pane.allCases {
            guard let tab = groups[source]?.tabs.first(where: { $0.location == location || $0.location.url == url }) else { continue }
            if inheritSharing { inheritCloud(tab) }
            if inheritSharing, tab.document != nil { recordRecent(location, item: tab.cloudAccess == nil ? nil : tab.cloudItem) }
            if pane != nil, source != target {
                move(tab, from: source, to: target)
            } else {
                activate(tab, in: source)
            }
            if let fragment {
                if let web = tab.web { web.heading(fragment) }
                else { tab.pendingFragment = fragment }
            }
            return
        }
        let tab = ReaderTab(location: location)
        #if FOLIO_TESTFLIGHT
        if !InstanceMode.isSeparate, inheritSharing {
            tab.fileAccess = WorkspaceAccess.restore(url, from: defaults)
        }
        #endif
        var needsEditor = editOnOpen
        tab.didOpen = { [weak self, weak tab] in
            guard let self, let tab else { return }
            self.recordRecent(tab.location, item: tab.cloudAccess == nil ? nil : tab.cloudItem)
            if needsEditor {
                needsEditor = false
                self.setMode(.source, for: tab)
            }
        }
        if inheritSharing { inheritCloud(tab) }
        tab.pendingFragment = fragment
        var group = groups[target] ?? Group()
        group.tabs.append(tab)
        groups[target] = group
        activate(tab, in: target)
        tab.load()
    }

    private func recordRecent(_ location: FileLocation, item: CloudItem? = nil) {
        let managed = location.url.map { cloud.inboxConnection?.manages($0) == true } ?? false
        let value = RecentReading(location: location, cloud: item?.identity, account: item == nil && !managed ? nil : cloud.account)
        recent.removeAll { $0 == value }
        recent.insert(value, at: 0)
        recent = Array(recent.prefix(50))
        #if FOLIO_TESTFLIGHT
        persistAccess(to: value.account == nil ? location.url : nil)
        #endif
        if !InstanceMode.isSeparate, let data = try? JSONEncoder().encode(recent) { defaults.set(data, forKey: "recentReadingFiles") }
    }

    var visibleRecent: [RecentReading] {
        recent.filter { entry in
            entry.cloud == nil && (entry.account == nil || entry.account == cloud.account)
        }
    }

    func openRecent(_ entry: RecentReading) {
        if entry.cloud == nil { open(entry.location) }
    }

    func beginCloudOpen(_ item: CloudItem, position: CloudPosition? = nil) {
        guard openingCloudID == nil else { return }
        openingCloudID = item.id
        cloudOpenTask = Task {
            defer { openingCloudID = nil; cloudOpenTask = nil }
            await openCloud(item, position: position)
        }
    }

    func cancelCloudOpen() { cloudOpenTask?.cancel() }

    func keepFile(_ location: FileLocation) {
        guard !savedFiles.contains(location) else { return }
        savedFiles.append(location)
        #if FOLIO_TESTFLIGHT
        persistAccess(to: location.url)
        #endif
        persistFiles()
    }

    func removeFile(_ location: FileLocation) {
        savedFiles.removeAll { $0 == location }
        #if FOLIO_TESTFLIGHT
        persistAccess(to: nil)
        #endif
        persistFiles()
    }

    private func persistFiles() {
        if !InstanceMode.isSeparate, let data = try? JSONEncoder().encode(savedFiles) { defaults.set(data, forKey: "savedWorkspaceFiles") }
    }

    private func inheritCloud(_ tab: ReaderTab) {
        let peers = [active].compactMap { $0 } + groups.values.flatMap(\.tabs)
        guard let peer = peers.first(where: {
            $0.id != tab.id && $0.location.root.pathComponents == tab.location.root.pathComponents &&
                $0.cloudItem?.tracks(tab.location.path) == true
        }), !tab.dirty || !peer.cloudReadOnly else { return }
        tab.cloud = peer.cloud
        tab.cloudItem = peer.cloudItem
        tab.cloudReadOnly = peer.cloudReadOnly
        tab.cloudAccess = peer.cloudAccess
        if let item = tab.cloudItem, let document = tab.document {
            var position = tab.readingPosition
            position.path = tab.location.path
            position.revision = document.revision
            tab.readingPosition = position
            tab.cloud?.recordPosition(item.identity, position: position)
        }
    }

    func downloadFile(_ file: URL, account: String? = nil) {
        guard let window = NSApp.keyWindow else { return }
        openPanels += 1
        Task {
            defer { openPanels -= 1 }
            do {
                let connection = cloud.inboxConnection
                let inInbox = file.deletingLastPathComponent().path == connection?.inbox.path
                let entry = try InboxEntry(file, account: account ?? (inInbox ? connection?.account : nil))
                let panel = NSOpenPanel()
                panel.canChooseFiles = false
                panel.canChooseDirectories = true
                panel.canCreateDirectories = true
                panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
                panel.prompt = "Download"
                panel.message = "Choose a local folder for a copy of “\(entry.name)”."
                guard await panel.beginSheetModal(for: window) == .OK, let directory = panel.url else { return }
                let saved = try await downloadFile(entry, to: directory)
                NSWorkspace.shared.activateFileViewerSelecting([saved])
            } catch {
                let alert = NSAlert()
                alert.messageText = "Couldn’t Download File"
                alert.informativeText = error.localizedDescription
                await alert.beginSheetModal(for: window)
            }
        }
    }

    func downloadFile(_ entry: InboxEntry, to directory: URL) async throws -> URL {
        let access = CloudAccess(directory)
        let tabs = groups.values.flatMap(\.tabs) + [previewTab].compactMap { $0 }
        defer { withExtendedLifetime((access, tabs)) {} }
        guard !tabs.contains(where: { $0.location.url == entry.url && ($0.dirty || $0.loading || $0.isRelocating) }) else {
            throw CloudFailure.message("Finish loading or save your changes before downloading this file.")
        }
        let connection = cloud.inboxConnection
        guard !FileManager.default.isUbiquitousItem(at: directory),
              connection.map({ !directory.resolvingSymlinksInPath().pathComponents.starts(with: $0.root.pathComponents) }) ?? true else {
            throw CloudFailure.message("Choose a local folder outside iCloud Drive.")
        }
        let managed = entry.account != nil || connection?.manages(entry.url) == true
        guard let saved = try await InboxIO.transfer(entry, to: directory, copy: true,
                                                     connection: managed ? connection : nil) else { throw CloudFailure.stale }
        return saved
    }

    func sendActiveToCloudInbox() {
        guard let tab = active else { return }
        sendToCloudInbox(tab.location)
    }

    func sendToCloudInbox(_ location: FileLocation) {
        guard !sendingToCloudInbox, let url = location.url else { return }
        let tabs = groups.values.flatMap(\.tabs).filter { $0.location.url == url }
        guard !tabs.contains(where: { $0.dirty || $0.loading }) else {
            error = "Finish loading or save your changes before sending to iCloud Inbox."
            return
        }
        sendingToCloudInbox = true
        Task {
            defer {
                withExtendedLifetime(tabs) {}
                sendingToCloudInbox = false
            }
            do {
                if !cloud.available { await cloud.refresh() }
                guard let connection = cloud.inboxConnection else { throw CloudFailure.unavailable }
                let saved = try await InboxIO.sendToCloudInbox(url, connection: connection)
                inboxRevision = UUID()
                cloud.notice = "Sent \(saved.lastPathComponent) to iCloud Inbox."
            } catch { self.error = error.localizedDescription }
        }
    }

    func sendActiveToCloud(folder: Bool = false) {
        guard let tab = active else { return }
        sendToCloud(tab.location, folder: folder)
    }

    func sendToCloud(_ location: FileLocation, folder: Bool = false) {
        guard let url = location.url else { return }
        let tabs = groups.values.flatMap(\.tabs).filter { $0.location.url == url }
        guard !tabs.contains(where: { $0.dirty || $0.loading || $0.cloudReadOnly }) else {
            error = "Finish loading or save your changes first. Reading copies cannot be sent again."
            return
        }
        let tab = tabs.first { $0.location == location }
        let linked = FileManager.default.isUbiquitousItem(at: url)
        let alert = NSAlert()
        alert.messageText = linked ? "Read this iCloud original on your other devices?" : (folder ? "Read this folder on your other devices?" : "Create a reading copy?")
        alert.informativeText = linked ? "The original stays in iCloud Drive and remains editable. Choose its iCloud folder on another device to grant access." :
            "A read-only reading copy will be added to iCloud. The original stays in its folder. Later edits to the original do not update this copy."
        alert.addButton(withTitle: linked ? "Link iCloud Original" : (folder ? "Add Folder with Assets" : "Create Reading Copy"))
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Task {
            do {
                let item = try await cloud.send(root: location.root, path: location.path, folder: folder,
                                                position: tab?.readingPosition ?? CloudPosition())
                tab?.cloud = cloud
                tab?.cloudItem = item
            } catch { self.error = error.localizedDescription }
        }
    }

    func openCloud(_ item: CloudItem, position: CloudPosition? = nil, localReview: Bool = false) async {
        do {
            if cloud.needsFolder(item) {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = true
                panel.canChooseFiles = false
                panel.message = "Choose the iCloud folder containing \(item.name)."
                guard panel.runModal() == .OK, let root = panel.url else { return }
                do { try await cloud.bind(item, to: root) }
                catch CloudFailure.bindingChanged {
                    let alert = NSAlert()
                    alert.messageText = "Use this document?"
                    alert.informativeText = "The selected file differs from the shared version. It may have changed since sharing, or this may be a different folder."
                    alert.addButton(withTitle: "Cancel")
                    alert.addButton(withTitle: "Use Selected Document")
                    guard alert.runModal() == .alertSecondButtonReturn else { return }
                    try await cloud.bind(item, to: root, allowChanged: true)
                }
            }
            let opened: CloudOpened
            if localReview { opened = try await cloud.openLocalReview(item) }
            else { opened = try await cloud.open(item) }
            let position = position ?? opened.position
            let path = try CloudPaths.relative(position?.sanitized.path ?? item.path)
            let location = FileLocation(root: opened.access.root, path: path)
            open(location, inheritSharing: false)
            guard let tab = active, tab.location == location else { throw CloudFailure.stale }
            guard !tab.dirty else { throw CloudFailure.message("Save or discard the current draft before continuing from another device.") }
            tab.cloud = cloud
            tab.cloudItem = item
            tab.cloudReadOnly = item.storage == .copy
            tab.cloudAccess = opened.access
            tab.resumePosition = position
            tab.scrollOffset = 0
            tab.readingPosition = position ?? CloudPosition()
            tab.load()
        } catch is CancellationError {
        } catch { self.error = error.localizedDescription }
    }

    func continueCloudActivity(_ activity: NSUserActivity) {
        guard let continuation = CloudContinuation.read(activity) else { return }
        Task {
            await cloud.refresh()
            guard let item = cloud.item(continuation.identity.id), item.identity == continuation.identity, item.state == .active else {
                error = CloudFailure.stale.localizedDescription
                return
            }
            if item.storage == .linked, let folder = continuation.folder { try? await cloud.bind(item, to: folder) }
            await openCloud(item, position: continuation.position)
        }
    }

    func retireCloudTabs(_ ids: Set<UUID>, all: Bool = false, downloadsOnly: Bool = false) {
        for (pane, group) in groups {
            for tab in group.tabs {
                guard let item = tab.cloudItem, all || ids.contains(item.id) else { continue }
                if tab.cloudReadOnly && !tab.dirty { close(tab, in: pane) }
                else if !downloadsOnly { tab.cloudItem = nil; tab.cloud = nil }
            }
        }
    }

    func dropTab(_ id: UUID, in target: Pane, before anchor: UUID?, createRightPane: Bool = false) {
        guard groups[target] != nil || (createRightPane && target == .right) else { return }
        for (source, group) in groups {
            if let tab = group.tabs.first(where: { $0.id == id }) {
                move(tab, from: source, to: target, before: anchor)
                return
            }
        }
    }

    func move(_ tab: ReaderTab, from source: Pane, to target: Pane, before anchor: UUID? = nil) {
        guard anchor != tab.id, var origin = groups[source],
              let index = origin.tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        if source == target {
            origin.tabs.remove(at: index)
            origin.insert(tab, before: anchor)
            groups[source] = origin
            return
        }

        origin.remove(tab)
        var destination = groups[target] ?? Group()
        destination.insert(tab, before: anchor)
        destination.selected = tab.id
        var updated = groups
        updated[source] = origin
        updated[target] = destination
        groups = updated
        activate(tab, in: target)
    }

    func close(_ tab: ReaderTab, in pane: Pane) {
        guard var group = groups[pane], tab.leaveDraft() else { return }
        tab.stopObservation()
        group.remove(tab)
        groups[pane] = group
        updateActive()
    }

    func closeActive() {
        if showingGit { showingGit = false }
        else if let active { close(active, in: focusedPane) }
        else { NSApp.keyWindow?.performClose(nil) }
    }

    func toggleSplit() {
        showingGit = false
        if let right = groups[.right], var left = groups[.left] {
            let selected = active?.id
            left.tabs.append(contentsOf: right.tabs)
            left.selected = selected ?? left.selected ?? right.selected
            groups = [.left: left]
            focusedPane = .left
        } else {
            groups[.right] = Group()
            focusedPane = .right
            sidebar = true
        }
        updateActive()
    }

    func protectAllDrafts() -> Bool {
        for pane in Pane.allCases {
            for tab in groups[pane]?.tabs ?? [] where tab.dirty {
                activate(tab, in: pane)
                guard tab.leaveDraft() else { return false }
            }
        }
        return true
    }

    func reload() {
        if showingGit {
            gitRefresh = UUID()
        } else if let active, active.leaveDraft(reload: true) {
            gitRefresh = UUID()
        } else if active == nil, let selectedRoot {
            refreshFolder(selectedRoot)
        }
    }

    func follow(_ url: URL, from tab: ReaderTab) {
        let relative = String(url.path.dropFirst())
        let location = FileLocation(root: tab.location.root, path: relative)
        guard let file = location.url, FileManager.default.fileExists(atPath: file.path) else { return }
        if let pane = Pane.allCases.first(where: { groups[$0]?.tabs.contains { $0.id == tab.id } == true }) {
            focus(pane)
        }
        let fragment = url.fragment?.removingPercentEncoding
        if location == tab.location, let fragment {
            tab.web?.heading(fragment)
        } else {
            open(location, fragment: fragment)
        }
    }

    func choose(foldersOnly: Bool = false, keep: Bool = false) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = !foldersOnly
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = foldersOnly ? "Add" : "Open"
        openPanels += 1
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window) { [weak self] response in
                guard let self else { return }
                defer { openPanels -= 1 }
                if response == .OK { openURLs(panel.urls, keep: keep) }
            }
        } else {
            defer { openPanels -= 1 }
            if panel.runModal() == .OK { openURLs(panel.urls, keep: keep) }
        }
    }

    func openURLs(_ urls: [URL], keep: Bool = false) {
        for url in urls where url.isFileURL {
            let canonical = url.resolvingSymlinksInPath().standardizedFileURL
            do {
                if try canonical.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true {
                    addFolder(canonical)
                    browse(.files, root: canonical)
                    continue
                }
                let parent = canonical.deletingLastPathComponent()
                let root = folders.map(\.url)
                    .filter { canonical.pathComponents.starts(with: $0.pathComponents) }
                    .max { $0.pathComponents.count < $1.pathComponents.count } ?? parent
                let relative = canonical.pathComponents.dropFirst(root.pathComponents.count).joined(separator: "/")
                let location = FileLocation(root: root, path: relative)
                if keep { keepFile(location); browse(.files) }
                open(location)
            } catch { self.error = error.localizedDescription }
        }
    }

    func toggleFolder(root: URL, path: String) {
        guard let index = folders.firstIndex(where: { $0.url == root }) else { return }
        selectedRoot = root
        if folders[index].expanded.contains(path) {
            folders[index].expanded.remove(path)
        } else {
            expand(root: root, path: path)
        }
    }

    func removeFolder(_ root: URL) {
        let tabs = Pane.allCases.flatMap { pane in
            (groups[pane]?.tabs ?? []).filter { $0.location.root == root }.map { (pane, $0) }
        }
        for (pane, tab) in tabs where tab.dirty {
            activate(tab, in: pane)
            guard tab.leaveDraft() else { return }
        }
        for (pane, tab) in tabs { close(tab, in: pane) }
        folders.removeAll { $0.url == root }
        if selectedRoot == root { selectedRoot = folders.first?.url }
        if browsingRoot == root { browse(.files, root: folders.first?.url) }
        persistFolders()
        #if FOLIO_TESTFLIGHT
        persistAccess(to: nil)
        #endif
    }

    func refreshFolder(_ root: URL) {
        guard let folder = folders.first(where: { $0.url == root }) else { return }
        for path in folder.expanded.union([""]) { expand(root: root, path: path) }
        gitRefresh = UUID()
    }

    func openExternally(_ file: URL, application: URL? = nil) {
        if let application {
            NSWorkspace.shared.open([file], withApplicationAt: application, configuration: .init()) { [weak self] _, error in
                if let error { Task { @MainActor in self?.error = error.localizedDescription } }
            }
        } else if !NSWorkspace.shared.open(file) {
            error = "No application could open \(file.lastPathComponent)."
        }
    }

    func chooseApplication(for file: URL) {
        guard let window = NSApp.keyWindow else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.prompt = "Open"
        panel.message = "Choose an application to open \(file.lastPathComponent)."
        openPanels += 1
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self else { return }
            defer { openPanels -= 1 }
            if response == .OK, let application = panel.url { openExternally(file, application: application) }
        }
    }

    private func addFolder(_ root: URL) {
        if !folders.contains(where: { $0.url == root }) {
            folders.append(Folder(url: root))
            persistFolders()
        }
        #if FOLIO_TESTFLIGHT
        persistAccess(to: root)
        #endif
        selectedRoot = root
        if !folders.contains(where: { $0.url == root && $0.expanded.contains("") }) {
            expand(root: root, path: "")
        }
    }

    func updateSharedFolders(_ urls: [URL]) {
        var next = folders.filter { !$0.shared }
        for url in urls where !next.contains(where: { $0.url == url }) {
            next.append(folders.first { $0.url == url } ?? Folder(url: url, shared: true))
        }
        if next.map(\.url) != folders.map(\.url) { folders = next }
        if let browsingRoot, !next.contains(where: { $0.url == browsingRoot }) { browse(.files) }
    }

    private func persistFolders() {
        guard !InstanceMode.isSeparate else { return }
        defaults.set(folders.filter { !$0.shared }.map(\.url.path), forKey: Self.foldersKey)
    }

    #if FOLIO_TESTFLIGHT
    private func persistAccess(to url: URL?) {
        guard !InstanceMode.isSeparate else { return }
        var paths = Set(folders.filter { !$0.shared }.map(\.url.path))
        for file in savedFiles + recent.filter({ $0.account == nil }).map(\.location) {
            paths.insert(file.root.appendingPathComponent(file.path).path)
        }
        WorkspaceAccess.persist(url, keeping: paths, in: defaults)
    }
    #endif

    private func expand(root: URL, path: String) {
        guard let index = folders.firstIndex(where: { $0.url == root }) else { return }
        #if FOLIO_TESTFLIGHT
        if !InstanceMode.isSeparate, !folders[index].shared, folders[index].access == nil {
            folders[index].access = WorkspaceAccess.restore(root, from: defaults)
        }
        #endif
        folders[index].expanded.insert(path)
        do {
            folders[index].entries[path] = try Core.request("list", root: root, path: path) as [Entry]?
            folders[index].failures.removeValue(forKey: path)
        } catch {
            folders[index].entries.removeValue(forKey: path)
            folders[index].failures[path] = error.localizedDescription
        }
    }
}
