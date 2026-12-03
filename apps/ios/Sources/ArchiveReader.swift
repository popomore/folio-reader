import SwiftUI

struct ArchiveReader: View {
    let file: URL
    let depth: Int
    @State private var contents: ZIPContents?
    @State private var folder: SavedFolder?
    @State private var path = ""
    @State private var query = ""
    @State private var selection: ZIPSelection?
    @State private var loading = true
    @State private var failure: String?

    private var entries: [ZIPItem] {
        guard let contents else { return [] }
        if !query.isEmpty {
            return contents.items.filter { !$0.directory && $0.path.localizedStandardContains(query) }
                .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        }
        var children: [String: ZIPItem] = [:]
        let prefix = path.isEmpty ? "" : "\(path)/"
        for item in contents.items where item.path.hasPrefix(prefix) {
            let rest = String(item.path.dropFirst(prefix.count))
            guard let name = rest.split(separator: "/").first else { continue }
            let child = "\(prefix)\(name)"
            if child == item.path { children[child] = item }
            else if children[child] == nil { children[child] = ZIPItem(path: child, directory: true, bytes: 0, unavailable: nil) }
        }
        return children.values.sorted {
            $0.directory != $1.directory ? $0.directory : $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    var body: some View {
        Group {
            if loading { ProgressView("Opening ZIP…") }
            else if let failure {
                ContentUnavailableView("Archive Unavailable", systemImage: "archivebox", description: Text(failure))
            } else if let contents {
                VStack(spacing: 0) {
                    HStack {
                        if !path.isEmpty {
                            Button("Back", systemImage: "chevron.left") {
                                path = path.split(separator: "/").dropLast().joined(separator: "/")
                            }
                        }
                        Text(path.isEmpty ? "\(contents.items.filter { !$0.directory }.count) files" : path)
                            .lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text("Read Only").foregroundStyle(.secondary)
                    }.font(.subheadline).padding().background(.bar)
                    TextField("Search ZIP", text: $query)
                        .textFieldStyle(.roundedBorder).padding(.horizontal).padding(.top, 8)
                        .accessibilityIdentifier("search-zip")
                    List(entries) { item in
                        Button {
                            if item.directory { path = item.path; query = "" }
                            else { select(item.path) }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: item.directory ? "folder" : item.unavailable == nil ? "doc" : "link")
                                    .foregroundStyle(item.directory ? Color.accentColor : .secondary)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(query.isEmpty ? item.name : item.path).foregroundStyle(.primary)
                                    if let reason = item.unavailable { Text(reason).font(.caption).foregroundStyle(.secondary) }
                                }
                                Spacer()
                                if item.directory { Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary) }
                                else { Text(ByteCountFormatter.string(fromByteCount: item.bytes, countStyle: .file)).font(.caption).foregroundStyle(.secondary) }
                            }.frame(minHeight: 44)
                        }
                        .disabled(item.unavailable != nil)
                        .accessibilityIdentifier("zip:\(item.path)")
                    }
                    .overlay {
                        if entries.isEmpty {
                            ContentUnavailableView(query.isEmpty ? "This ZIP Is Empty" : "No Matching Files", systemImage: "archivebox")
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: file) { await load() }
        .sheet(item: $selection) { selected in
            ArchiveEntryReader(initial: selected.file, depth: depth + 1, contents: selected.contents)
        }
    }

    private func select(_ path: String) {
        guard let folder, let contents else { return }
        selection = ZIPSelection(file: FileSelection(folder: folder, path: path, readOnly: true), contents: contents)
    }

    private func load() async {
        loading = true
        failure = nil
        path = ""
        query = ""
        guard depth < 3 else {
            failure = "Nested archives can be previewed up to three levels deep."
            loading = false
            return
        }
        let worker = Task.detached(priority: .userInitiated) { try ZIPContents.open(file) }
        do {
            let opened = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
            try Task.checkCancellation()
            folder = try await WorkspaceIO.remember(opened.root)
            contents = opened
        } catch is CancellationError { return }
        catch { failure = error.localizedDescription }
        loading = false
    }
}

struct ZIPSelection: Identifiable {
    let file: FileSelection
    let contents: ZIPContents
    var id: UUID { file.id }
}

private struct ArchiveEntryReader: View {
    @Environment(\.dismiss) private var dismiss
    @State private var selection: FileSelection
    @State private var error: String?
    let depth: Int
    let contents: ZIPContents
    private var allowed: Set<String> { Set(contents.items.filter { !$0.directory && $0.unavailable == nil }.map(\.path)) }

    init(initial: FileSelection, depth: Int, contents: ZIPContents) {
        _selection = State(initialValue: initial)
        self.depth = depth
        self.contents = contents
    }

    var body: some View {
        NavigationStack {
            DocumentReader(selection: selection, archiveDepth: depth) { path, fragment in
                guard allowed.contains(path) else { error = "This link does not point to a readable file in the ZIP."; return }
                selection = FileSelection(folder: selection.folder, path: path, fragment: fragment, readOnly: true)
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
            .safeAreaInset(edge: .bottom) {
                Text("Read-only ZIP preview").font(.footnote).foregroundStyle(.secondary).padding(8).frame(maxWidth: .infinity).background(.bar)
            }
        }
        .alert("Link Unavailable", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
    }
}
