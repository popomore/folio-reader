import SwiftUI

extension ReaderModel {
    func addToInbox(_ urls: [URL]) async throws {
        if !inboxAccount.isEmpty && !cloud.available { await cloud.refresh() }
        let connection = inboxAccount.isEmpty ? nil : cloud.inboxConnection
        guard inboxAccount.isEmpty || connection?.account == inboxAccount else { throw CloudFailure.accountChanged }
        let directory = connection?.inbox ?? inboxDirectory
        try InboxIO.prepare(directory, connection: connection)
        for url in urls {
            let entry = try InboxEntry(url)
            try await InboxIO.transfer(entry, to: directory, copy: true, connection: connection)
            inboxRevision = UUID()
        }
    }
}

struct InboxSidebar: View {
    @ObservedObject var model: ReaderModel
    let width: CGFloat
    let heightLimit: CGFloat
    @State private var listHeight: CGFloat = 120
    @FocusState private var searching: Bool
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
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(width < 190 ? "Search" : "Search Inbox", text: $query)
                        .textFieldStyle(.plain).focused($searching).accessibilityLabel("Search Inbox")
                    if !query.isEmpty {
                        Button("Clear Search", systemImage: "xmark.circle.fill") { searching = false; query = "" }
                            .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
                    }
                }
                .font(.callout)
                .padding(.horizontal, 7).frame(height: 26)
                .background(WorkspaceStyle.hover, in: RoundedRectangle(cornerRadius: 6))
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
            .padding(.horizontal, 10).padding(.top, 2).padding(.bottom, 8)
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(entries) { entry in
                        let selected = model.active?.location.url == entry.url
                        Button { model.openURLs([entry.url]) } label: {
                            LibraryFileLabel(name: entry.name) {
                                HStack(spacing: 4) {
                                    Text(entry.account == nil ? "On This Mac" : "iCloud Drive")
                                    Spacer(minLength: 0)
                                    if width >= 210 && entry.received != .distantPast {
                                        Text(entry.received, format: .dateTime.month(.abbreviated).day())
                                    }
                                }.lineLimit(1)
                            }
                        }
                        .buttonStyle(WorkspaceButton(selected: selected))
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .help(entry.name)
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
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { listHeight = $0 }
            }
            .frame(height: min(max(60, heightLimit - 44), entries.isEmpty ? 112 : listHeight))
            .overlay {
                if entries.isEmpty {
                    VStack(spacing: 7) {
                        Image(systemName: query.isEmpty ? "tray" : "magnifyingglass").font(.title2)
                        Text(query.isEmpty ? "Inbox Is Empty" : "No Matching Files").font(.headline)
                        Text(query.isEmpty ? "Drop files here or save them from Quick Preview." : "Try a different file name.")
                            .font(.callout).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    }.foregroundStyle(.secondary).padding(16).allowsHitTesting(false)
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
