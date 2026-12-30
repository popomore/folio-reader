import SwiftUI

struct LibrarySources: View {
    @ObservedObject var model: ReaderModel
    @State private var creating = false
    @State private var name = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                FolioWordmark()
                    .padding(.horizontal, 9)
                    .padding(.top, 10)
                    .padding(.bottom, 30)
                sectionTitle("Library")
                    .padding(.horizontal, 9)
                    .padding(.bottom, 9)
                shortcut(.recent)
                shortcut(.inbox)
                shortcut(.shared)
                shortcut(.files)
                HStack {
                    sectionTitle("Folders")
                    Spacer()
                    Menu {
                        Button("Add Folders") { model.choose(foldersOnly: true) }
                        Button("New iCloud Folder…") { creating = true }.disabled(!model.cloud.available)
                        Button("Add Files") { model.choose(keep: true) }
                    } label: { Label("Add", systemImage: "plus") }
                    .labelStyle(.iconOnly).menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                }
                .padding(.horizontal, 9).padding(.top, 26).padding(.bottom, 8)
                ForEach(model.folders) { folder in
                    let selected = model.browsingRoot == folder.url
                    Button { model.browse(.files, root: folder.url) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: selected ? "folder.fill" : "folder")
                                .font(.system(size: 16))
                                .foregroundStyle(FolioPalette.accent)
                                .frame(width: 20)
                                .accessibilityHidden(true)
                            Text(folder.name)
                                .fontWeight(selected ? .medium : .regular)
                                .foregroundStyle(selected ? FolioPalette.accent : FolioPalette.ink)
                                .lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 0)
                            StorageIcon(source: folder.shared ? .iCloud : LibraryLocation.source(folder.url))
                        }.padding(.horizontal, 10).frame(height: 35).contentShape(Rectangle())
                    }
                    .buttonStyle(WorkspaceButton(selected: selected))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("source-\(folder.name)")
                    .help(folder.url.path)
                    .contextMenu {
                        CopyPathButton(url: folder.url, folder: true)
                        Button("Reload Folder") { model.refreshFolder(folder.url) }
                        Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder.url]) }
                        if !folder.shared {
                            Divider()
                            Button("Remove Library Entry") { model.removeFolder(folder.url) }
                        }
                    }
                }
                if model.folders.isEmpty {
                    Button("Add Folder…") { model.choose(foldersOnly: true) }
                        .buttonStyle(.link).font(.callout).padding(.top, 6)
                }
            }.font(.system(size: 15)).padding(9)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            SettingsLink {
                Label("Settings", systemImage: "gearshape")
                    .font(.system(size: 15))
                    .foregroundStyle(FolioPalette.ink)
                    .padding(.horizontal, 9)
                    .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(WorkspaceButton())
            .padding(12)
            .background(WorkspaceStyle.surface)
        }
        .background(WorkspaceStyle.surface)
        .alert("New iCloud Folder", isPresented: $creating) {
            TextField("Folder name", text: $name)
            Button("Create") {
                let title = name
                name = ""
                Task {
                    do {
                        try await model.cloud.refreshFolders(creating: title)
                        if let folder = model.cloud.sharedFolders.first(where: { $0.lastPathComponent == title }) {
                            model.updateSharedFolders(model.cloud.sharedFolders)
                            model.browse(.files, root: folder)
                        }
                    } catch { model.error = error.localizedDescription }
                }
            }
            Button("Cancel", role: .cancel) { name = "" }
        } message: { Text("This folder will appear in Files on your other devices.") }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.system(size: 10.5, weight: .semibold))
            .tracking(1.3)
            .foregroundStyle(WorkspaceStyle.secondaryText)
            .accessibilityAddTraits(.isHeader)
    }

    private func shortcut(_ destination: LibraryDestination) -> some View {
        let selected = model.libraryDestination == destination && model.browsingRoot == nil
        let title = destination == .files ? "Saved Files" : destination.title
        return Button { model.browse(destination) } label: {
            HStack(spacing: 12) {
                Image(systemName: destination == .files ? "bookmark" : destination == .shared ? "person.2" : destination.icon)
                    .font(.system(size: 17, weight: selected ? .medium : .regular))
                    .frame(width: 20)
                Text(title)
                    .fontWeight(selected ? .semibold : .regular)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if destination == .shared, model.cloud.unreadShares > 0 {
                    FolioBadge(text: "\(model.cloud.unreadShares)", prominent: true)
                }
            }
            .foregroundStyle(selected ? FolioPalette.accent : FolioPalette.ink)
            .padding(.horizontal, 10).frame(height: 37).contentShape(Rectangle())
        }
        .buttonStyle(WorkspaceButton(selected: selected))
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("library-\(destination.rawValue)")
    }
}

struct LibrarySidebar: View {
    @ObservedObject var model: ReaderModel
    let width: CGFloat
    let compact: Bool
    @State private var managing = false
    @State private var recentQuery = ""

    private var sourcesAction: String { compact || model.hideSources ? "Show Sources" : "Hide Sources" }
    private var folder: ReaderModel.Folder? { model.folders.first { $0.url == model.browsingRoot } }
    private var title: String {
        folder?.name ?? (model.libraryDestination == .files ? "Saved Files" : model.libraryDestination.title)
    }

    var body: some View {
        Group {
            if compact && model.showingSources {
                LibrarySources(model: model)
            } else {
                VStack(spacing: 0) {
                    HStack(spacing: width < 200 ? 7 : 13) {
                        Button {
                            if compact { model.showingSources = true }
                            else { model.hideSources.toggle() }
                        } label: {
                            Label(sourcesAction, systemImage: compact ? "chevron.left" : "sidebar.left")
                                .labelStyle(.iconOnly).font(.system(size: 16)).frame(width: 24, height: 26)
                        }.buttonStyle(WorkspaceButton()).foregroundStyle(FolioPalette.ink)
                            .help(sourcesAction)
                        Text(title).font(.system(size: width < 200 ? 14 : 19, weight: .bold))
                            .foregroundStyle(FolioPalette.ink)
                            .lineLimit(1).truncationMode(.middle).accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 0)
                        if let folder {
                            Button("Reload Folder", systemImage: "arrow.clockwise") { model.refreshFolder(folder.url) }
                                .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
                        } else if model.libraryDestination == .recent {
                            let count = recentEntries.count
                            Text(count, format: .number)
                                .monospacedDigit().foregroundStyle(WorkspaceStyle.secondaryText)
                                .accessibilityLabel(count == 1 ? "1 recent file" : "\(count) recent files")
                        } else if model.libraryDestination == .inbox {
                            Button("Paste to Inbox", systemImage: "doc.on.clipboard") { model.pasteToInbox() }
                                .labelStyle(.iconOnly).buttonStyle(WorkspaceButton())
                                .help("Paste to Inbox (⌥⌘V)").disabled(model.pastingToInbox)
                        } else if model.libraryDestination == .files {
                            LibraryFilterMenu(filter: $model.fileFilter).labelStyle(.iconOnly)
                                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                            Button("Add Files", systemImage: "plus") { model.choose(keep: true) }
                                .labelStyle(.iconOnly).buttonStyle(.plain)
                        }
                    }.padding(.horizontal, 12).frame(height: 52)
                    Group {
                        switch model.libraryDestination {
                        case .recent: recent
                        case .inbox: InboxSidebar(model: model, width: width).id(model.inboxPasteRevision)
                        case .shared:
                            SharedLibrary(cloud: model.cloud, opening: model.openingCloudID,
                                          selected: model.active?.cloudItem?.id, compact: width < WorkspaceStyle.fileBadgeMinimumWidth,
                                          open: { model.beginCloudOpen($0) }, cancel: model.cancelCloudOpen,
                                          copy: copyToLocal, manage: { managing = true })
                        case .files:
                            if let folder {
                                FolderSidebar(model: model, width: width, root: folder.url).id(folder.url)
                            } else { saved }
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
        }
        .background(WorkspaceStyle.paper)
        .onChange(of: compact) { _, _ in model.showingSources = false }
        .sheet(isPresented: $managing) {
            NavigationStack {
                CloudCopyManager(cloud: model.cloud)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { managing = false } } }
            }.frame(minWidth: 560, minHeight: 480)
        }
    }

    private func copyToLocal(_ item: CloudItem) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Copy Here"
        guard panel.runModal() == .OK, let directory = panel.url else { return }
        Task {
            do {
                let result = try await model.cloud.copyToLocal(item, directory: directory)
                model.openURLs([result], keep: true)
            } catch { model.error = error.localizedDescription }
        }
    }

    private var saved: some View {
        let files = model.savedFiles.filter {
            model.fileFilter.includes(LibraryLocation.source($0.root),
                                      downloaded: $0.url.map(LibraryLocation.downloaded) ?? false, name: $0.name)
        }
        return VStack(spacing: 10) {
            FolioSearchField(prompt: "Search files", query: $model.fileFilter.query)
                .padding(.horizontal, 10)
            savedRows(files)
        }
    }

    private func savedRows(_ files: [FileLocation]) -> some View {
        ScrollView {
            LazyVStack(spacing: 1) {
                if files.isEmpty {
                    FolioEmptyState(
                        model.fileFilter.active ? "No Matching Files" : "No Saved Files",
                        systemImage: model.fileFilter.active ? "line.3.horizontal.decrease.circle" : "doc.on.doc",
                        description: model.fileFilter.active ? "Choose another source or clear the filters." : "Use + to add individual files to your library."
                    ) {
                        if model.fileFilter.active {
                            Button("Clear Filters") { model.fileFilter = LibraryFilter() }
                                .buttonStyle(.bordered).controlSize(.small)
                        }
                    }
                }
                ForEach(files, id: \.self) { location in
                    Button { model.open(location) } label: {
                        LibraryFileLabel(name: location.name, storage: LibraryLocation.source(location.root),
                                         subtitle: model.libraryFolderName(location.root), selected: model.active?.location == location,
                                         compact: width < WorkspaceStyle.fileBadgeMinimumWidth) { EmptyView() }
                    }.buttonStyle(WorkspaceButton(selected: model.active?.location == location))
                        .help(location.url?.path ?? location.displayPath)
                        .contextMenu {
                            FileActions(location: location, model: model)
                            Button("Remove Library Entry") { model.removeFile(location) }
                        }
                }
            }.padding(.horizontal, 6)
        }
    }

    private var recentEntries: [RecentReading] {
        let query = recentQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return model.visibleRecent.filter { entry in
            query.isEmpty || entry.name.localizedStandardContains(query) || recentSource(entry).localizedStandardContains(query)
        }
    }

    private func recentSource(_ entry: RecentReading) -> String {
        if let identity = entry.cloud, let item = model.cloud.item(identity.id) {
            return model.cloud.description(item)
        }
        return model.libraryFolderName(entry.location.root)
    }

    private var recent: some View {
        VStack(spacing: 16) {
            FolioSearchField(prompt: "Search recent", query: $recentQuery)
                .padding(.horizontal, 10)
            recentRows(recentEntries)
        }
    }

    private func recentRows(_ entries: [RecentReading]) -> some View {
        ScrollView {
            LazyVStack(spacing: 1) {
                if entries.isEmpty && !recentQuery.isEmpty {
                    FolioEmptyState("No Matching Files", systemImage: "magnifyingglass",
                                    description: "Try another name or source.")
                } else if entries.isEmpty {
                    FolioEmptyState("Nothing Read Yet", systemImage: "clock",
                                    description: "Files opened on this Mac appear here.")
                }
                ForEach(entries, id: \.self) { entry in
                    let item = entry.cloud.flatMap { model.cloud.item($0.id) }
                    let selected = model.active?.location == entry.location
                    let storage: LibrarySource = item?.storage == .copy ? .readingCopy :
                        (item != nil || entry.location.root.pathComponents == model.cloud.inboxConnection?.inbox.pathComponents ?
                         .iCloud : LibraryLocation.source(entry.location.root))
                    Button { model.openRecent(entry) } label: {
                        LibraryFileLabel(name: entry.name, storage: storage, subtitle: recentSource(entry),
                                         selected: selected, compact: width < WorkspaceStyle.fileBadgeMinimumWidth) { EmptyView() }
                    }
                    .buttonStyle(WorkspaceButton(selected: selected, cornerRadius: 9))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .help(item.map { model.cloud.description($0) } ?? entry.location.url?.path ?? entry.location.displayPath)
                    .contextMenu {
                        FileActions(location: entry.location, model: model, readOnly: item?.storage == .copy)
                        if entry.cloud == nil { Button("Keep in Saved Files") { model.keepFile(entry.location) } }
                    }
                }
            }.padding(.horizontal, 6)
        }
    }
}

struct StorageIcon: View {
    let source: LibrarySource
    var body: some View {
        let title = source == .readingCopy ? "Shared reading copy" : source == .iCloud ? "iCloud Drive" : "On This Mac"
        Image(systemName: source == .readingCopy ? "person.2" : source == .iCloud ? "icloud" : "internaldrive")
            .font(.system(size: 13)).foregroundStyle(WorkspaceStyle.secondaryText).frame(width: 16)
            .accessibilityLabel(title).help(title)
    }
}

struct LibraryFileLabel<Detail: View>: View {
    let name: String
    let storage: LibrarySource
    var subtitle: String? = nil
    var selected = false
    var compact = false
    @ViewBuilder var detail: () -> Detail

    var body: some View {
        HStack(spacing: compact ? 5 : 11) {
            FolioFileIcon(name: name, kind: nil, style: compact ? .compact : .badge)
            VStack(alignment: .leading, spacing: 3) {
                Text(name).fontWeight(selected ? .semibold : .medium)
                    .foregroundStyle(selected ? FolioPalette.accent : FolioPalette.ink)
                if let subtitle, !compact {
                    Text(subtitle)
                        .font(.system(size: WorkspaceStyle.detailTextSize))
                        .foregroundStyle(FolioPalette.secondaryInk)
                }
            }.lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            detail().font(.system(size: 11)).foregroundStyle(.secondary).fixedSize()
            StorageIcon(source: storage)
        }
        .font(.system(size: compact ? WorkspaceStyle.navigationTextSize : 15))
        .padding(.horizontal, compact ? 5 : 10).frame(height: compact ? 30 : 59).contentShape(Rectangle())
    }
}

extension ReaderModel {
    func libraryFolderName(_ url: URL) -> String {
        if url.pathComponents == cloud.inboxConnection?.inbox.pathComponents { return "Inbox · iCloud Drive" }
        if url.pathComponents == inboxDirectory.pathComponents { return "Inbox · On This Mac" }
        return url.lastPathComponent
    }
}
