import SwiftUI

extension ReaderModel {
    func pasteToInbox(from pasteboard: NSPasteboard = .general) {
        guard !pastingToInbox else { return }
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
                try await copyToInbox(entries, account: account, includeAssets: false)
                sidebar = true
                browse(.inbox)
                // Reveal new items even if the previous Inbox search or scroll position hid them.
                inboxPasteRevision = UUID()
            } catch { self.error = error.localizedDescription }
        }
    }

    func addToInbox(_ urls: [URL]) async throws {
        try await copyToInbox(urls.map { try InboxEntry($0) }, account: inboxAccount, includeAssets: true)
    }

    private func copyToInbox(_ entries: [InboxEntry], account: String, includeAssets: Bool) async throws {
        if !account.isEmpty && !cloud.available { await cloud.refresh() }
        let connection = account.isEmpty ? nil : cloud.inboxConnection
        guard account.isEmpty || connection?.account == account else { throw CloudFailure.accountChanged }
        let directory = connection?.inbox ?? inboxDirectory
        try InboxIO.prepare(directory, connection: connection)
        for (index, entry) in entries.enumerated() {
            do {
                guard account == inboxAccount else { throw CloudFailure.accountChanged }
                try await InboxIO.transfer(entry, to: directory, copy: true, connection: connection, includeAssets: includeAssets)
                inboxRevision = UUID()
            } catch where index > 0 {
                throw CloudFailure.message("Saved \(index) of \(entries.count) items to Inbox. Could not copy \(entry.name). \(error.localizedDescription)")
            }
        }
    }
}

struct InboxSidebar: View {
    @ObservedObject var model: ReaderModel
    let width: CGFloat
    @State private var files: [InboxEntry] = []
    @State private var deleting: InboxEntry?
    @State private var query = ""

    private var visibleFiles: [InboxEntry] {
        files.filter { ($0.account == nil || $0.account == model.cloud.account) &&
            (query.isEmpty || $0.name.localizedStandardContains(query)) }
    }

    var body: some View {
        let entries = visibleFiles
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                FolioSearchField(prompt: width < 190 ? "Search" : "Search Inbox", query: $query)
                Button {
                    let panel = NSOpenPanel()
                    panel.allowsMultipleSelection = true
                    guard panel.runModal() == .OK else { return }
                    add(panel.urls)
                } label: {
                    Image(systemName: "plus").font(.system(size: 14, weight: .medium))
                        .frame(width: 26, height: 26).contentShape(Rectangle())
                }
                .buttonStyle(WorkspaceButton()).accessibilityLabel("Add Files").help("Add Files")
            }
            .padding(.horizontal, 10).padding(.top, 10).padding(.bottom, 8)
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(entries) { entry in
                        let selected = model.active?.location.url == entry.url
                        Button { model.openURLs([entry.url]) } label: {
                            LibraryFileLabel(name: entry.name, storage: entry.account == nil ? .local : .iCloud,
                                             selected: selected, compact: width < WorkspaceStyle.fileBadgeMinimumWidth) {
                                if width >= 260 && entry.received != .distantPast {
                                    Text(entry.received, format: .dateTime.month(.abbreviated).day())
                                }
                            }
                        }
                        .buttonStyle(WorkspaceButton(selected: selected))
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .help(entry.url.path)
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
                            Button("Delete…", role: .destructive) { deleting = entry }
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
                        description: query.isEmpty ? "Paste from the clipboard, drop files here, or save from Quick Preview." : "Try a different file name."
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

    private func add(_ urls: [URL]) {
        Task {
            do { try await model.addToInbox(urls) }
            catch { model.error = error.localizedDescription }
        }
    }

    private func move(_ entry: InboxEntry, to target: URL?) {
        Task {
            do {
                guard !model.groups.values.contains(where: { group in
                    group.tabs.contains { $0.location.url == entry.url && ($0.editing || $0.dirty) }
                }) else { throw CloudFailure.protectedDraft }
                try await InboxIO.transfer(entry, to: target, connection: model.cloud.inboxConnection)
                model.forgetInboxEntry(entry.url)
                if let target { model.refreshFolder(target) }
                model.inboxRevision = UUID()
            } catch { model.error = error.localizedDescription }
        }
    }
}
