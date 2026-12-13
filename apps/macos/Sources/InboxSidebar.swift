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
    @State private var files: [InboxEntry] = []
    @State private var deleting: InboxEntry?
    @State private var query = ""

    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                TextField("Search Inbox", text: $query).textFieldStyle(.roundedBorder)
                Button("Add Files", systemImage: "plus") {
                    let panel = NSOpenPanel()
                    panel.allowsMultipleSelection = true
                    guard panel.runModal() == .OK else { return }
                    add(panel.urls)
                }.labelStyle(.iconOnly)
            }.padding(.horizontal, 8)
            List {
                ForEach(files.filter { ($0.account == nil || $0.account == model.cloud.account) && (query.isEmpty || $0.name.localizedStandardContains(query)) }) { entry in
                    Button { model.openURLs([entry.url]) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Label(entry.name, systemImage: "doc").lineLimit(2)
                            Text(entry.account == nil ? "On This Mac" : "iCloud Drive")
                                .font(.caption).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(WorkspaceButton(selected: model.active?.location.url == entry.url))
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
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([entry.url]) }
                        Button("Delete…", role: .destructive) { deleting = entry }
                    }
                }
            }
            .overlay {
                if files.isEmpty { Text("Drop files here or save them from Quick Preview.").foregroundStyle(.secondary).padding().allowsHitTesting(false) }
            }
            Toggle("Save new files to iCloud", isOn: Binding(get: { !model.inboxAccount.isEmpty }, set: {
                model.inboxAccount = $0 ? model.cloud.account ?? "" : ""
            })).disabled(!model.cloud.available && model.inboxAccount.isEmpty).padding(8)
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
