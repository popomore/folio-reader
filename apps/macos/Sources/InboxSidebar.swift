import SwiftUI

extension ReaderModel {
    func detectInboxClipboard(_ board: NSPasteboard = .general) {
        let change = board.changeCount
        guard inboxClipboard.revision != change else { return }
        inboxClipboard.detect(change, types: board.types?.map(\.rawValue) ?? [])
    }

    func createInboxFile(_ name: String) {
        guard !creatingInboxFile else { return }
        creatingInboxFile = true
        let account = inboxAccount
        Task {
            let staging = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer {
                try? FileManager.default.removeItem(at: staging)
                creatingInboxFile = false
            }
            do {
                let file = staging.appendingPathComponent(try InboxIO.newFileName(name))
                try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false)
                try Data().write(to: file, options: .withoutOverwriting)
                let saved = try await copyToInbox([InboxEntry(file)], account: account, includeAssets: false)
                guard let url = saved.first else { throw CocoaError(.fileWriteUnknown) }
                revealInbox()
                let path = url.resolvingSymlinksInPath().standardizedFileURL
                open(FileLocation(root: path.deletingLastPathComponent(), path: path.lastPathComponent), editOnOpen: true)
            } catch { self.error = error.localizedDescription }
        }
    }

    private func revealInbox() {
        sidebar = true
        browse(.inbox)
        // Reset the previous search and scroll position so the new file is visible.
        inboxPasteRevision = UUID()
    }

    func pasteToInbox(from pasteboard: NSPasteboard = .general) {
        guard !pastingToInbox else { return }
        detectInboxClipboard(pasteboard)
        let revision = pasteboard.changeCount
        let account = inboxAccount
        let items: [InboxPaste]
        do { items = try InboxPaste.read(pasteboard) }
        catch { self.error = error.localizedDescription; return }

        pastingToInbox = true
        Task {
            let staging = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer {
                try? FileManager.default.removeItem(at: staging)
                pastingToInbox = false
            }
            do {
                let entries = try await Task.detached(priority: .userInitiated) {
                    try items.map { try $0.stage(in: staging) }
                }.value
                let saved = try await copyToInbox(entries, account: account, includeAssets: false, skipDuplicatePaste: true)
                inboxClipboard.didPaste(revision, skipped: entries.count - saved.count)
                revealInbox()
            } catch { self.error = error.localizedDescription }
        }
    }

    func addToInbox(_ urls: [URL]) async throws {
        try await copyToInbox(urls.map { try InboxEntry($0) }, account: inboxAccount, includeAssets: true)
    }

    @discardableResult
    private func copyToInbox(_ entries: [InboxEntry], account: String, includeAssets: Bool,
                             skipDuplicatePaste: Bool = false) async throws -> [URL] {
        if !account.isEmpty && !cloud.available { await cloud.refresh() }
        let connection = account.isEmpty ? nil : cloud.inboxConnection
        guard account.isEmpty || connection?.account == account else { throw CloudFailure.accountChanged }
        let directory = connection?.inbox ?? inboxDirectory
        try InboxIO.prepare(directory, connection: connection)
        var saved: [URL] = []
        for (index, entry) in entries.enumerated() {
            do {
                guard account == inboxAccount else { throw CloudFailure.accountChanged }
                if let url = try await InboxIO.transfer(entry, to: directory, copy: true, connection: connection,
                                                        includeAssets: includeAssets, skipDuplicatePaste: skipDuplicatePaste) {
                    saved.append(url)
                    inboxRevision = UUID()
                }
            } catch where index > 0 {
                throw CloudFailure.message("Saved \(saved.count) of \(entries.count) items to Inbox. Could not copy \(entry.name). \(error.localizedDescription)")
            }
        }
        return saved
    }

    func relocateInboxEntry(_ entry: InboxEntry, to target: URL?) async throws {
        let url = entry.url.resolvingSymlinksInPath().standardizedFileURL
        guard !groups.values.contains(where: { group in
            group.tabs.contains { $0.location.url == url && $0.dirty }
        }) else { throw CloudFailure.protectedDraft }
        defer { inboxRevision = UUID() }
        try await InboxIO.transfer(entry, to: target, connection: cloud.inboxConnection)
        inboxClipboard.notice = nil
        forgetInboxEntry(url)
        if let target { refreshFolder(target) }
    }
}

struct InboxSidebar: View {
    @ObservedObject var model: ReaderModel
    let width: CGFloat
    @State private var files: [InboxEntry] = []
    @State private var deleting: InboxEntry?
    @State private var hovered: URL?
    @State private var query = ""

    private var visibleFiles: [InboxEntry] {
        files.filter { ($0.account == nil || $0.account == model.cloud.account) &&
            (query.isEmpty || $0.name.localizedStandardContains(query)) }
    }

    var body: some View {
        let entries = visibleFiles
        VStack(alignment: .leading, spacing: 0) {
            FolioSearchField(prompt: width < 190 ? "Search" : "Search Inbox", query: $query)
                .padding(.horizontal, 10).padding(.top, 10).padding(.bottom, 8)
            if let detail = model.inboxClipboard.suggestion ?? model.inboxClipboard.notice {
                Label(detail, systemImage: "doc.on.clipboard")
                    .font(.system(size: 12))
                    .foregroundStyle(WorkspaceStyle.secondaryText)
                    .padding(.horizontal, 12).padding(.bottom, 8)
            }
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(entries) { entry in
                        fileButton(entry)
                            .contextMenu {
                                Menu("Move to Folder") {
                                    ForEach(model.folders) { folder in
                                        Button(folder.name) { move(entry, to: folder.url) }
                                    }
                                    Button("Choose Folder…") {
                                        let panel = NSOpenPanel()
                                        panel.canChooseDirectories = true
                                        panel.canChooseFiles = false
                                        if panel.runModal() == .OK, let url = panel.url { move(entry, to: url) }
                                    }
                                }
                                FileActions(location: FileLocation(root: entry.url.deletingLastPathComponent(), path: entry.name), model: model)
                                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([entry.url]) }
                                Button("Delete…", role: .destructive) { confirmDeletion(entry) }
                            }
                    }
                }
                .padding(.horizontal, 6).padding(.bottom, 8)
            }
            .overlay {
                if entries.isEmpty {
                    FolioEmptyState(
                        query.isEmpty ? "Inbox Is Empty" : "No Matching Files",
                        systemImage: query.isEmpty ? "tray" : "magnifyingglass",
                        description: query.isEmpty ? "Create a file, paste from the clipboard, or drop files here." : "Try a different file name."
                    ).allowsHitTesting(false)
                }
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !urls.isEmpty, urls.allSatisfy(\.isFileURL) else { return false }
            add(urls)
            return true
        }
        .alert("Delete \(deleting?.name ?? "file")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { entry in
            Button("Delete", role: .destructive) { move(entry, to: nil) }
            Button("Cancel", role: .cancel) {}
        } message: { entry in
            Text(entry.account == nil ? "This permanently deletes the Inbox file on this Mac." : "This permanently deletes the iCloud file on all your devices.")
        }
        .task(id: model.inboxRevision.uuidString + (model.cloud.account ?? "")) {
            while !Task.isCancelled {
                do {
                    var entries = try await InboxIO.list(model.inboxDirectory)
                    if !Task.isCancelled && files.contains(where: { $0.account != nil && $0.account != model.cloud.account }) { files = entries }
                    if let connection = model.cloud.inboxConnection {
                        entries += try await InboxIO.list(connection.inbox, connection: connection)
                    }
                    if !Task.isCancelled { files = entries.sorted { $0.received > $1.received } }
                } catch { model.error = error.localizedDescription; return }
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    private func confirmDeletion(_ entry: InboxEntry) {
        // A recent save may have atomically replaced the file since the last list refresh.
        do { deleting = try InboxEntry(entry.url, account: entry.account) }
        catch { model.error = error.localizedDescription; model.inboxRevision = UUID() }
    }

    private func fileButton(_ entry: InboxEntry) -> some View {
        let selected = model.active?.location.url == entry.url.resolvingSymlinksInPath().standardizedFileURL
        return Button { model.openURLs([entry.url]) } label: {
            LibraryFileLabel(name: entry.name, storage: entry.account == nil ? .local : .iCloud,
                             selected: selected, compact: width < WorkspaceStyle.fileBadgeMinimumWidth) {
                if width >= 290 && entry.received != .distantPast {
                    Text(entry.received, format: .dateTime.month(.abbreviated).day())
                }
            }
            .padding(.trailing, 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(WorkspaceButton(selected: selected))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityAction(named: Text("Delete…")) { confirmDeletion(entry) }
        .onDeleteCommand { confirmDeletion(entry) }
        .help(entry.url.path)
        .overlay(alignment: .trailing) {
            if hovered == entry.id {
                Button(role: .destructive) { confirmDeletion(entry) } label: {
                    Image(systemName: "trash")
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(WorkspaceButton())
                .foregroundStyle(WorkspaceStyle.secondaryText)
                .accessibilityLabel("Delete \(entry.name)…")
                .help("Delete \(entry.name)…")
                .padding(.trailing, 3)
            }
        }
        .onHover { inside in
            if inside { hovered = entry.id }
            else if hovered == entry.id { hovered = nil }
        }
    }

    private func add(_ urls: [URL]) {
        Task {
            do { try await model.addToInbox(urls) }
            catch { model.error = error.localizedDescription }
        }
    }

    private func move(_ entry: InboxEntry, to target: URL?) {
        Task {
            do { try await model.relocateInboxEntry(entry, to: target) }
            catch { model.error = error.localizedDescription }
        }
    }
}
