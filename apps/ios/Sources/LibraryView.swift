import SwiftUI
import UniformTypeIdentifiers

private enum PickerMode {
    case folder, files
}

private enum InboxFilter: String, CaseIterable, Identifiable {
    case all, clips, devices
    var id: String { rawValue }
}

struct LibraryView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(CloudLibrary.self) private var cloud
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.folioColorPalette) private var colorPalette
    @AppStorage("folioReadInboxIDs") private var readInboxIDsRaw = ""
    @State private var navigation = LibraryNavigation()
    @State private var columns = NavigationSplitViewVisibility.all
    @State private var received: LibraryStore.ReceivedFiles?
    @State private var creating = false
    @State private var name = ""
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var inboxQuery = ""
    @State private var inboxFilter: InboxFilter = .all
    @State private var inboxPasteRevision = UUID()
    @State private var showingInboxActions = false
    @State private var showingNewInboxFile = false
    @State private var inboxClipboard = InboxClipboard()
    @State private var pasting = false
    @State private var cloudInbox: [InboxEntry] = []
    @State private var deleting: InboxDeletion?
    @State private var syncing = false
    @State private var syncError: String?
    @State private var filter = LibraryFilter()
    @State private var searchRevision = 0
    @State private var movingFolder: FolderMove?
    @State private var pickerMode: PickerMode = .folder
    @State private var showingPicker = false
    @State private var settings = false

    private var compactLayout: Bool { sizeClass == .compact || UIDevice.current.userInterfaceIdiom == .phone }
    private var readInboxIDs: Set<String> { Set(readInboxIDsRaw.split(separator: "\n").map(String.init)) }

    private func markInboxRead(_ id: String) {
        var ids = readInboxIDs
        guard ids.insert(id).inserted else { return }
        readInboxIDsRaw = ids.sorted().suffix(200).joined(separator: "\n")
    }

    private func detectInboxClipboard() {
        guard scenePhase == .active, navigation.routes.isEmpty || navigation.routes.last == .inbox else { return }
        let board = UIPasteboard.general
        inboxClipboard.detect(board.changeCount, types: board.types)
    }

    var body: some View {
        lifecycleContent
            .onChange(of: cloud.retired) { previous, retired in
                navigation.retireCloudItems(retired.subtracting(previous), protecting: cloud.protectedCopies)
            }
            .onChange(of: cloud.account) { old, new in
                cloudInbox.removeAll { $0.account != new }
                if old != nil, old != new {
                    navigation.retireCloudItems([], all: true, protecting: cloud.protectedCopies)
                }
            }
            .onChange(of: compactLayout) { _, next in
                navigation.adapt(toCompact: next)
            }
            .onChange(of: navigation.routes) { _, _ in
                detectInboxClipboard()
                if compactLayout { navigation.synchronizeCompactSelection() }
                if navigation.selected == nil { Task { await refreshInbox() } }
            }
    }

    private var lifecycleContent: some View {
        presentedContent
            .onAppear {
                let selection = $navigation
                library.isProtected = { folderID, path in
                    selection.wrappedValue.hasProtectedDraft(folderID: folderID, path: path)
                }
                cloud.inboxFileProtected = { [weak store = library] url in
                    guard let store else { return true }
                    if try await store.protectsInboxDownload(url) { return true }
                    return selection.wrappedValue.inUse(url, draftsOnly: false)
                }
            }
            .onChange(of: library.pendingRenames) { _, _ in applyPendingRenames() }
            .onOpenURL(perform: handleOpenURL)
            .task(id: scenePhase) {
                if scenePhase == .active {
                    detectInboxClipboard()
                    async let initial: Void = cloud.refresh()
                    await receiveShares()
                    await initial
                    await refreshInbox()
                    while !Task.isCancelled {
                        do { try await Task.sleep(for: .seconds(30)) } catch { break }
                        await cloud.refresh()
                        await refreshInbox()
                    }
                } else { await cloud.flushPositions() }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                Task { await receiveShares() }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIPasteboard.changedNotification)) { _ in
                detectInboxClipboard()
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSUbiquityIdentityDidChange)) { _ in
                cloud.accountChanged()
                Task { await cloud.refresh(); await refreshInbox() }
            }
    }

    private var contentLayout: some View {
        Group {
            if compactLayout {
                NavigationStack(path: $navigation.routes) {
                    libraryHome
                }
            } else {
                NavigationSplitView(columnVisibility: $columns) {
                    NavigationStack(path: $navigation.routes) {
                        libraryHome
                    }
                    .navigationSplitViewColumnWidth(min: 280, ideal: 320, max: 390)
                } detail: {
                    NavigationStack {
                        if let selected = navigation.selected {
                            document(selected)
                        } else {
                            FolioEmptyState("Choose a File", systemImage: "doc.text",
                                            description: "Open Inbox or a folder on the left, then select a document to read.")
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(FolioPalette.paper)
                        }
                    }
                }
                .navigationSplitViewStyle(.balanced)
            }
        }
        .safeAreaInset(edge: .top) {
            if let received {
                HStack(spacing: 10) {
                    Image(systemName: "tray.and.arrow.down.fill")
                        .foregroundStyle(FolioPalette.accent)
                        .accessibilityHidden(true)
                    Text("\(received.count) shared \(received.count == 1 ? "file" : "files") saved")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(FolioPalette.ink)
                    Spacer()
                    Button("View") { showReceived(received) }
                        .buttonStyle(.borderedProminent).controlSize(.small)
                    Button("Dismiss", systemImage: "xmark") { self.received = nil }
                        .labelStyle(.iconOnly)
                        .foregroundStyle(FolioPalette.secondaryInk)
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(FolioPalette.surface)
                .overlay(alignment: .bottom) { Rectangle().fill(FolioPalette.line).frame(height: 1) }
            }
        }
    }

    private var presentedContent: some View {
        contentLayout
            .fileImporter(isPresented: $showingPicker,
                          allowedContentTypes: pickerMode == .folder ? [.folder] : [.item],
                          allowsMultipleSelection: pickerMode == .files) { result in
                switch result {
                case .success(let urls):
                    perform {
                        if pickerMode == .folder, let url = urls.first {
                            let folder = try await library.add(url)
                            show(folder)
                        } else if !urls.isEmpty {
                            let folder = try await library.importFiles(urls)
                            showImported(folder, count: urls.count)
                        }
                    }
                case .failure(let error):
                    if (error as? CocoaError)?.code != .userCancelled {
                        library.error = error.localizedDescription
                    }
                }
            }
            .alert("New iCloud Folder", isPresented: $creating) {
                TextField("Folder name", text: $name)
                Button("Create") {
                    let title = name
                    name = ""
                    perform {
                        try await cloud.refreshFolders(creating: title)
                        navigation.routes = []
                    }
                }
                Button("Cancel", role: .cancel) { name = "" }
            } message: { Text("This folder will appear in Files on your other devices.") }
            .sheet(isPresented: $settings) { ReadingSettings() }
            .sheet(item: $movingFolder) { source in
                FolderMoveSheet(source: source, inUse: { navigation.containsOpenFile($0) }) {
                    searchRevision += 1
                }
            }
            .alert("Delete \(deleting?.entry.name ?? "file")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { deletion in
                Button("Delete", role: .destructive) { relocate(deletion.file, entry: deletion.entry, to: nil) }
                Button("Cancel", role: .cancel) {}
            } message: { deletion in
                Text(deletion.entry.account == nil ? "This permanently deletes the Inbox file on this device." : "This permanently deletes the iCloud file on all your devices.")
            }
            .alert("Unable to Complete Action", isPresented: Binding(
                get: { library.error != nil }, set: { if !$0 { library.error = nil } }
            )) { Button("OK") { library.error = nil } } message: { Text(library.error ?? "") }
    }

    private func handleOpenURL(_ url: URL) {
        if url.scheme?.lowercased() == "folio-reader" {
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            let verify = components?.queryItems?.contains { $0.name == "verify" && $0.value == "1" } == true
            Task { await receiveShares(openImmediately: true, openWebImport: verify) }
            return
        }
        guard url.isFileURL else { return }
        perform {
            let folder = try await library.importFiles([url])
            showImported(folder, count: 1)
        }
    }

    private func applyPendingRenames() {
        let renames = library.consumePendingRenames()
        guard !renames.isEmpty else { return }
        for rename in renames {
            navigation.replacePath(folderID: rename.folderID, oldPath: rename.oldPath, newPath: rename.newPath)
        }
        Task { await refreshInbox() }
    }

    private var libraryHome: some View {
        let _ = colorPalette
        return List {
            if !filter.active {
                if let latest = visibleRecent.first {
                    continueReadingCard(latest)
                        .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 6, trailing: 16))
                        .listRowBackground(FolioPalette.surface)
                        .listRowSeparator(.hidden)
                }

                inboxEntryCard
                    .listRowInsets(EdgeInsets(top: visibleRecent.isEmpty ? 10 : 4, leading: 16, bottom: 10, trailing: 16))
                    .listRowBackground(FolioPalette.surface)
                    .listRowSeparator(.hidden)
            }

            Section {
                homeFilterChips
                    .listRowInsets(EdgeInsets(top: 2, leading: 16, bottom: 8, trailing: 16))
                    .listRowBackground(FolioPalette.surface)
                    .listRowSeparator(.hidden)

                ForEach(sharedFolders, id: \.self) { url in
                    Button {
                        perform {
                            guard cloud.sharedFolders.contains(url) else { throw CloudFailure.accountChanged }
                            show(try await library.add(url, listed: false))
                        }
                    } label: {
                        HStack(spacing: 12) {
                            FolioFileIcon(name: url.lastPathComponent, kind: nil, isDirectory: true, style: .badge)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(url.lastPathComponent)
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(FolioPalette.ink)
                                    .lineLimit(2)
                                Text("iCloud Drive · Shared Folder")
                                    .font(.caption).foregroundStyle(FolioPalette.secondaryInk)
                            }
                            Spacer(minLength: 0)
                            if !LibraryLocation.downloaded(url) {
                                Image(systemName: "icloud.and.arrow.down")
                                    .font(.subheadline)
                                    .foregroundStyle(FolioPalette.accent)
                                    .accessibilityLabel("In iCloud")
                            }
                            FolioBadge(text: "iCloud", prominent: true)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .frame(minHeight: 58)
                        .background(FolioPalette.paper, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .strokeBorder(FolioPalette.line, lineWidth: 1)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                    .listRowBackground(FolioPalette.surface)
                    .listRowSeparator(.hidden)
                    .accessibilityIdentifier("folder-\(url.lastPathComponent)")
                    .contextMenu {
                        Button("Move…", systemImage: "folder") {
                            perform {
                                guard let connection = cloud.inboxConnection, cloud.sharedFolders.contains(url) else {
                                    throw CloudFailure.accountChanged
                                }
                                let root = try await library.add(connection.folders, listed: false)
                                try connection.validate()
                                let entry = Entry(name: url.lastPathComponent, path: url.lastPathComponent, directory: true, kind: nil)
                                movingFolder = FolderMove(folder: root, entry: entry, account: connection.account)
                            }
                        }
                    }
                }

                ForEach(visibleFolders) { folder in
                    Button {
                        navigation.routes.append(.folder(FolderLocation(folder: folder, path: "")))
                    } label: {
                        HStack(spacing: 12) {
                            FolioFileIcon(name: folder.name, kind: nil, isDirectory: true, style: .badge)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(folder.name)
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(FolioPalette.ink)
                                    .lineLimit(2)
                                Text(folderDescription(folder))
                                    .font(.caption).foregroundStyle(FolioPalette.secondaryInk)
                            }
                            Spacer(minLength: 0)
                            if let root = try? FolderAccess.bookmarkLocation(folder),
                               LibraryLocation.source(root) == .iCloud,
                               !LibraryLocation.downloaded(root) {
                                Image(systemName: "icloud.and.arrow.down")
                                    .font(.subheadline)
                                    .foregroundStyle(FolioPalette.accent)
                                    .accessibilityLabel("In iCloud")
                            }
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(FolioPalette.secondaryInk)
                                .accessibilityHidden(true)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .frame(minHeight: 58)
                        .background(FolioPalette.paper, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .strokeBorder(FolioPalette.line, lineWidth: 1)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                    .listRowBackground(FolioPalette.surface)
                    .listRowSeparator(.hidden)
                    .accessibilityIdentifier("folder-\(folder.name)")
                    .contextMenu { Button("Remove Library Entry", systemImage: "minus.circle") { remove(folder) } }
                }

                if !filter.searchText.isEmpty {
                    homeSearch
                } else if !visibleFiles.isEmpty {
                    looseRows(visibleFiles)
                } else if sharedFolders.isEmpty && visibleFolders.isEmpty {
                    if filter.active {
                        FolioEmptyState("No Matching Files", systemImage: "line.3.horizontal.decrease.circle",
                                        description: "Choose another source or clear the filters.") {
                            Button("Clear Filters") { filter = LibraryFilter() }
                                .buttonStyle(.borderedProminent).controlSize(.small)
                        }
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    } else {
                        FolioEmptyState("Your Files, Ready to Read", systemImage: "folder",
                                        description: "Add a local or iCloud folder, or import files to read offline.") {
                            if compactLayout {
                                HStack(spacing: 10) {
                                    Button { pick(.folder) } label: {
                                        HStack(spacing: 6) {
                                            Image(systemName: "folder.badge.plus")
                                            Text("Add Folder").lineLimit(1)
                                        }.fixedSize()
                                    }
                                    .buttonStyle(.borderedProminent).controlSize(.small)
                                    Button { pick(.files) } label: {
                                        HStack(spacing: 6) {
                                            Image(systemName: "square.and.arrow.down")
                                            Text("Import Files").lineLimit(1)
                                        }.fixedSize()
                                    }
                                    .buttonStyle(.bordered).controlSize(.small)
                                }
                            } else {
                                VStack(spacing: 8) {
                                    Button { pick(.folder) } label: {
                                        HStack(spacing: 6) {
                                            Image(systemName: "folder.badge.plus")
                                            Text("Add Folder").lineLimit(1)
                                        }
                                        .frame(maxWidth: .infinity)
                                    }
                                    .buttonStyle(.borderedProminent).controlSize(.small)
                                    Button { pick(.files) } label: {
                                        HStack(spacing: 6) {
                                            Image(systemName: "square.and.arrow.down")
                                            Text("Import Files").lineLimit(1)
                                        }
                                        .frame(maxWidth: .infinity)
                                    }
                                    .buttonStyle(.bordered).controlSize(.small)
                                }
                                .frame(width: 184)
                            }
                        }
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    }
                }
            } header: {
                HStack {
                    Text("Folders & Files")
                        .font(.caption.weight(.bold))
                        .tracking(1.1)
                        .foregroundStyle(FolioPalette.secondaryInk)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    LibraryFilterMenu(filter: $filter)
                        .font(.caption.weight(.semibold))
                        .textCase(nil)
                }
            }

            if let error = cloud.error {
                Section {
                    Text(error).font(.footnote).foregroundStyle(FolioPalette.secondaryInk)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(FolioPalette.surface)
        .searchable(text: $filter.query, prompt: "Search Files")
        .refreshable { await cloud.refresh(); await refreshInbox(); searchRevision += 1 }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(FolioPalette.surface, for: .navigationBar)
        .navigationDestination(for: LibraryRoute.self) { route in
            switch route {
            case .inbox:
                inboxList
            case .recent:
                RecentList(entries: visibleRecent, selected: compactLayout ? nil : navigation.selected,
                           opening: false, open: openRecent, browse: { navigation.routes = [] })
                    .navigationTitle("Recent")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbarBackground(FolioPalette.paper, for: .navigationBar)
            case .folder(let location):
                FolderBrowser(folder: location.folder, path: location.path, open: { folder, path in
                    open(folder, path, cloudItem: location.cloudItem.flatMap { $0.tracks(path) ? $0 : nil }, readOnly: location.readOnly)
                }, cloudItem: location.cloudItem, readOnly: location.readOnly, inUse: { navigation.containsOpenFile($0) })
            case .file(let selection):
                document(selection)
            }
        }
        .toolbar {
            if #available(iOS 26, *) {
                ToolbarItem(placement: .topBarLeading) { FolioWordmark() }
                    .sharedBackgroundVisibility(.hidden)
                ToolbarItemGroup(placement: .primaryAction) { libraryActions }
                    .sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .topBarLeading) { FolioWordmark() }
                ToolbarItemGroup(placement: .primaryAction) { libraryActions }
            }
        }
    }

    private func continueReadingCard(_ entry: RecentFile) -> some View {
        let loose = library.looseFiles.first { $0.folderID == entry.folderID && $0.path == entry.path }
        let folder = library.folders.first { $0.id == entry.folderID }
        let title = loose?.name ?? entry.name
        let source = folder?.name ?? "On This Device"
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("CONTINUE READING")
                    .font(.caption2.weight(.bold))
                    .tracking(1.1)
                    .foregroundStyle(FolioPalette.secondaryInk)
                Spacer()
                Button {
                    navigation.routes.append(.recent)
                } label: {
                    HStack(spacing: 3) {
                        Text("Recent")
                        Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(FolioPalette.accent)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("open-recent")
            }

            Button {
                openRecent(entry)
            } label: {
                HStack(spacing: 12) {
                    FolioFileIcon(name: entry.name, kind: nil, isWebClip: loose?.webURL != nil, style: typeSize.isAccessibilitySize ? .compact : .badge)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(FolioPalette.ink)
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                            .truncationMode(.middle)
                        Text(source)
                            .font(.caption)
                            .foregroundStyle(FolioPalette.secondaryInk)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(FolioPalette.secondaryInk)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("continue-reading")
        }
        .padding(13)
        .background(FolioPalette.paper, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(FolioPalette.line, lineWidth: 1)
        }
    }

    private func searchFiles(_ inbox: [InboxItem], includeImports: Bool) -> [LibrarySearch.File] {
        let roots = Dictionary(uniqueKeysWithValues: library.folders.map { ($0.id, $0) })
        func local(_ file: LibraryLooseFile, id: String) -> LibrarySearch.File? {
            guard let folder = roots[file.folderID] else { return nil }
            return LibrarySearch.File(id: id, root: .saved(folder), path: file.path, title: file.name,
                                      link: file.webURL, source: file.webURL == nil ? .local : .webClip)
        }
        var files = inbox.compactMap { item -> LibrarySearch.File? in
            switch item {
            case .local(let file): return local(file, id: item.id)
            case .cloud(let entry):
                return LibrarySearch.File(id: item.id, root: .cloud(entry.url.deletingLastPathComponent()),
                                          path: entry.name, title: entry.name, link: nil, source: .iCloud)
            }
        }
        if includeImports {
            files += library.looseFiles.compactMap { $0.received == nil ? local($0, id: $0.id) : nil }
        }
        return files
    }

    private var homeSearch: some View {
        let inbox = allInboxItems
        let roots = cloud.sharedFolders.map(LibrarySearch.Root.cloud) + library.listedFolders.map(LibrarySearch.Root.saved)
        let request = LibrarySearch(filter: filter, roots: roots, files: searchFiles(inbox, includeImports: true),
                                    account: cloud.account, revision: searchRevision)
        return SearchRows(request: request) { results in
            ForEach(results.matches) { match in
                Button { openMatch(match) } label: {
                    SearchRow(entry: match.entry, subtitle: match.subtitle)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("search:\(match.entry.path)")
            }
            looseRows(library.looseFiles.filter { results.files.contains($0.id) })
            let inboxMatches = inbox.filter { results.files.contains($0.id) }
            if !inboxMatches.isEmpty {
                Text("Inbox").font(.caption.bold()).foregroundStyle(FolioPalette.secondaryInk)
                ForEach(inboxMatches) { item in inboxRow(item).buttonStyle(.plain) }
            }
            if results.matches.isEmpty && results.files.isEmpty && sharedFolders.isEmpty && visibleFolders.isEmpty {
                FolioEmptyState("No Matching Files", systemImage: "magnifyingglass",
                                description: "Try another name or phrase, or clear the filters.") {
                    Button("Clear Filters") { filter = LibraryFilter() }.buttonStyle(.borderedProminent)
                }
            }
        }
    }

    private func openMatch(_ match: LibrarySearch.Match) {
        func select(_ folder: SavedFolder) {
            if match.entry.directory {
                navigation.routes.append(.folder(FolderLocation(folder: folder, path: match.entry.path)))
            } else {
                open(folder, match.entry.path)
            }
        }
        switch match.root {
        case .saved(let folder): select(folder)
        case .cloud(let url):
            let account = cloud.account
            perform {
                guard cloud.sharedFolders.contains(url) else { throw CloudFailure.accountChanged }
                let folder = try await library.add(url, listed: false)
                guard cloud.account == account, cloud.sharedFolders.contains(url) else { throw CloudFailure.accountChanged }
                select(folder)
            }
        }
    }

    private var homeFilterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                filterChip("All", active: filter.source == .all && !filter.downloadedOnly, id: "chip-filter-all") {
                    filter.source = .all
                    filter.downloadedOnly = false
                }
                filterChip("Local", active: filter.source == .local, id: "chip-filter-local") {
                    filter.source = filter.source == .local ? .all : .local
                }
                filterChip("iCloud", active: filter.source == .iCloud, id: "chip-filter-icloud") {
                    filter.source = filter.source == .iCloud ? .all : .iCloud
                }
                filterChip("Downloaded", active: filter.downloadedOnly, id: "chip-filter-downloaded") {
                    filter.downloadedOnly.toggle()
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func filterChip(_ title: String, active: Bool, id: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.caption.weight(.semibold))
            .foregroundStyle(active ? FolioPalette.accent : FolioPalette.secondaryInk)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(active ? FolioPalette.accent.opacity(0.12) : FolioPalette.paper, in: Capsule())
            .overlay {
                Capsule().strokeBorder(active ? FolioPalette.accent : FolioPalette.line, lineWidth: 1)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(id)
    }

    private var inboxEntryCard: some View {
        let count = allInboxItems.count
        let unreadCount = allInboxItems.filter { !readInboxIDs.contains($0.id) }.count
        let summary: String
        if count == 0 {
            summary = "Shares, clips, pasted & sent files"
        } else if unreadCount == count {
            summary = "\(count) new"
        } else if unreadCount > 0 {
            summary = "\(unreadCount) new · \(count) waiting"
        } else {
            summary = "\(count) \(count == 1 ? "item" : "items") waiting"
        }
        return Button {
            navigation.routes.append(.inbox)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "tray")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(FolioPalette.accent)
                    .frame(width: 40, height: 40)
                    .background(FolioPalette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    Text("Inbox")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(FolioPalette.ink)
                    Text(inboxClipboard.suggestion ?? summary)
                        .font(.caption)
                        .foregroundStyle(FolioPalette.secondaryInk)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)

                if count > 0 {
                    FolioBadge(text: "\(count)", prominent: true)
                }
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(FolioPalette.secondaryInk)
                    .accessibilityHidden(true)
            }
            .padding(13)
            .background(FolioPalette.paper, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(FolioPalette.line, lineWidth: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(count > 0 ? "Inbox, \(count) items" : "Inbox")
        .accessibilityIdentifier("open-inbox")
        .accessibilityValue(inboxClipboard.suggestion ?? "")
    }

    @ViewBuilder
    private var libraryActions: some View {
        Button("Settings", systemImage: "gearshape") { settings = true }.labelStyle(.iconOnly)
        Menu {
            Button("Add Folder", systemImage: "folder.badge.plus") { pick(.folder) }
            Button("New iCloud Folder", systemImage: "icloud") { creating = true }.disabled(!cloud.available)
            Button("Import Files", systemImage: "square.and.arrow.down") { pick(.files) }
        } label: { Label("Add", systemImage: "plus") }
    }

    private func pick(_ mode: PickerMode) {
        pickerMode = mode
        showingPicker = true
    }

    private func inboxTriage(for selection: FileSelection) -> InboxTriageActions? {
        if let local = library.inboxFiles.first(where: { $0.folderID == selection.folder.id && $0.path == selection.path }) {
            let origin = local.webURL != nil ? "Web Clip" : "Inbox"
            return InboxTriageActions(
                originLabel: origin,
                folders: moveDestinations(file: local, entry: nil),
                onDelete: { confirmDeletion(.local(local)) }
            )
        }
        if let entry = cloudInbox.first(where: { $0.account == cloud.account && selection.matches($0.url) }) {
            return InboxTriageActions(
                originLabel: "iCloud",
                folders: moveDestinations(file: nil, entry: entry),
                onDelete: { confirmDeletion(.cloud(entry)) }
            )
        }
        return nil
    }

    private func moveDestinations(file: LibraryLooseFile?, entry: InboxEntry?) -> [InboxMoveDestination] {
        var targets: [InboxMoveDestination] = []
        for url in cloud.sharedFolders {
            targets.append(InboxMoveDestination(id: "cloud:" + url.absoluteString, title: url.lastPathComponent, isCloud: true) {
                relocate(file, entry: entry, to: nil, shared: url)
            })
        }
        for folder in library.listedFolders {
            let isCloud = (try? FolderAccess.bookmarkLocation(folder)).map { LibraryLocation.source($0) == .iCloud } ?? false
            targets.append(InboxMoveDestination(id: "folder:" + folder.id.uuidString, title: folder.name, isCloud: isCloud) {
                relocate(file, entry: entry, to: folder)
            })
        }
        return targets
    }

    private func document(_ selection: FileSelection) -> some View {
        DocumentReader(selection: selection, inboxTriage: inboxTriage(for: selection), didOpen: {
            let root = try? FolderAccess.bookmarkLocation(selection.folder)
            library.record(selection.folder, path: selection.path, cloud: selection.historyItem, account: cloud.account,
                           managed: root.map { cloud.inboxConnection?.manages($0) == true } ?? false)
        }, follow: { path, fragment in
            let shared = selection.sharedItem
            let tracked = shared.flatMap { $0.tracks(path) ? $0 : nil }
            open(selection.folder, path, fragment: fragment, cloudItem: tracked, readOnly: selection.readOnly)
        }).id(selection.id)
    }

    private func show(_ folder: SavedFolder) {
        navigation.routes = [.folder(FolderLocation(folder: folder, path: ""))]
    }

    private func showImported(_ folder: SavedFolder, count: Int) {
        navigation.routes = []
        if count == 1, let file = library.looseFiles.last(where: { $0.folderID == folder.id }) { open(folder, file.path) }
    }

    private enum InboxItem: Identifiable {
        case local(LibraryLooseFile)
        case cloud(InboxEntry)

        var id: String {
            switch self {
            case .local(let file): "local:" + file.id
            case .cloud(let entry): "cloud:" + entry.url.absoluteString
            }
        }

        var received: Date {
            switch self {
            case .local(let file): file.received ?? .distantPast
            case .cloud(let entry): entry.received
            }
        }

        var name: String {
            switch self {
            case .local(let file): file.name
            case .cloud(let entry): entry.name
            }
        }
    }

    private struct InboxDeletion {
        let entry: InboxEntry
        let file: LibraryLooseFile?
    }

    private var allInboxItems: [InboxItem] {
        let local = library.inboxFiles.map(InboxItem.local)
        let shared = cloudInbox.filter { $0.account == cloud.account }.map(InboxItem.cloud)
        return (local + shared).sorted { $0.received > $1.received }
    }

    private var inboxItems: [InboxItem] {
        allInboxItems.filter { item in
            switch inboxFilter {
            case .all: return true
            case .clips:
                if case .local(let file) = item { return file.webURL != nil }
                return false
            case .devices:
                switch item {
                case .cloud: return true
                case .local(let file): return file.webURL == nil
                }
            }
        }
    }

    @ViewBuilder
    private func inboxRow(_ item: InboxItem) -> some View {
        switch item {
        case .local(let file):
            if let folder = library.folders.first(where: { $0.id == file.folderID }) {
                Button {
                    markInboxRead(item.id)
                    open(folder, file.path)
                } label: {
                    inboxLabel(item, local: file)
                }
                .accessibilityIdentifier("library-file:\(file.path)")
            }
        case .cloud(let entry):
            Button {
                markInboxRead(item.id)
                perform {
                    guard entry.account == cloud.account else { throw CloudFailure.accountChanged }
                    let folder = try await library.add(entry.url.deletingLastPathComponent(), listed: false)
                    open(folder, entry.name)
                }
            } label: {
                inboxLabel(item, local: nil)
            }
        }
    }

    private func inboxLabel(_ item: InboxItem, local: LibraryLooseFile?) -> some View {
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
        let unread = !readInboxIDs.contains(item.id)
        return HStack(spacing: 11) {
            FolioFileIcon(name: item.name, kind: nil, isWebClip: local?.webURL != nil, style: typeSize.isAccessibilitySize ? .compact : .badge)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name)
                    .font(.body.weight(.medium))
                    .foregroundStyle(FolioPalette.ink)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2).truncationMode(.middle)
                HStack(spacing: 6) {
                    if local?.clipState == "verification" {
                        Text("Verification needed")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(FolioPalette.warningInk)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(FolioPalette.warningBackground, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    } else if local?.clipState == "fetching" {
                        Text("Saving…")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(FolioPalette.accent)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(FolioPalette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    } else {
                        Text(local == nil ? "iCloud" : (local?.webURL != nil ? "Web Clip" : "Shared"))
                            .font(.caption)
                            .foregroundStyle(FolioPalette.secondaryInk)
                    }
                    if item.received != .distantPast && !typeSize.isAccessibilitySize {
                        Text("·")
                            .font(.caption)
                            .foregroundStyle(FolioPalette.secondaryInk)
                        Text(item.received, format: .dateTime.month().day())
                            .font(.caption).monospacedDigit().fixedSize()
                            .foregroundStyle(FolioPalette.secondaryInk)
                    }
                }
                if let local, local.clipState != "verification", local.clipState != "fetching" { fileStatus(local) }
            }
            Spacer(minLength: 0)
            if unread {
                Circle()
                    .fill(FolioPalette.accent)
                    .frame(width: 8, height: 8)
                    .accessibilityLabel("Unread")
            }
            Image(systemName: local == nil ? "icloud" : device)
                .font(.subheadline)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .frame(width: typeSize.isAccessibilitySize ? 28 : 20)
                .accessibilityLabel(local == nil ? "iCloud Drive" : "On This Device")
        }
        .foregroundStyle(FolioPalette.secondaryInk)
        .padding(.vertical, 10)
        .padding(.leading, 12)
        .frame(minHeight: 62)
        .contentShape(Rectangle())
    }

    private func inboxDestination() throws -> (ShareInbox, String?) {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["FOLIO_UI_TEST_LIBRARY"] != nil {
            return (try ShareInbox(root: library.storage.appendingPathComponent("FixtureInbox")), nil)
        }
        #endif
        return (try ShareInbox(), ShareInbox.destination)
    }

    private func createInboxFile(_ name: String) {
        showingInboxActions = false
        perform {
            let (inbox, account) = try inboxDestination()
            let selection = try await library.createInboxFile(named: name, in: inbox, account: account)
            inboxQuery = ""
            inboxFilter = .all
            if let file = library.inboxFiles.first(where: { $0.folderID == selection.folder.id && $0.path == selection.path }) {
                markInboxRead(InboxItem.local(file).id)
            }
            inboxPasteRevision = UUID()
            navigation.open(selection, compact: compactLayout)
        }
    }

    private func pasteToInbox(_ providers: [NSItemProvider]) {
        let revision = UIPasteboard.general.changeCount
        showingInboxActions = false
        perform {
            pasting = true
            defer { pasting = false }
            let (inbox, account) = try inboxDestination()
            let skipped = try await library.paste(providers, into: inbox, account: account, connection: cloud.inboxConnection)
            inboxClipboard.didPaste(revision, skipped: skipped)
            inboxQuery = ""
            inboxFilter = .all
            inboxPasteRevision = UUID()
            await refreshInbox()
        }
    }

    private var addToInboxButton: some View {
        Button("Add to Inbox", systemImage: "plus") { showingInboxActions = true }
            .labelStyle(.iconOnly)
            .accessibilityIdentifier("add-to-inbox")
            .disabled(library.busy)
            .popover(isPresented: $showingInboxActions) {
                // Keep the native paste control in a real view so the system can authorize a tap.
                VStack(alignment: .leading, spacing: 10) {
                    Button {
                        showingNewInboxFile = true
                    } label: {
                        Label("New File", systemImage: "square.and.pencil")
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .labelStyle(.titleAndIcon)
                    .accessibilityIdentifier("new-inbox-file")
                    Divider()
                    PasteButton(supportedContentTypes: ClipboardDocument.types, payloadAction: pasteToInbox)
                        .labelStyle(.titleAndIcon)
                        .buttonBorderShape(.capsule)
                        .accessibilityLabel("Paste to Inbox")
                        .accessibilityIdentifier("paste-to-inbox")
                }
                .padding(16)
                .frame(minWidth: 200, idealWidth: 240)
                .modifier(NewInboxFilePrompt(presented: $showingNewInboxFile, create: createInboxFile))
                .presentationCompactAdaptation(.popover)
            }
    }

    private var inboxList: some View {
        let items = inboxItems
        let total = allInboxItems.count
        let searching = !inboxQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return List {
            VStack(alignment: .leading, spacing: 10) {
                Picker("Inbox Filter", selection: $inboxFilter) {
                    Text(total > 0 ? "All (\(total))" : "All").tag(InboxFilter.all)
                    Text("Web Clips").tag(InboxFilter.clips)
                    Text("Devices").tag(InboxFilter.devices)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("inbox-filter-picker")

                if pasting {
                    ProgressView("Pasting to Inbox")
                } else if let detail = inboxClipboard.suggestion ?? inboxClipboard.notice {
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(FolioPalette.secondaryInk)
                        .accessibilityIdentifier(inboxClipboard.suggestion == nil ? "inbox-clipboard-notice" : "inbox-clipboard-suggestion")
                }
            }
            .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 8, trailing: 16))
            .listRowBackground(FolioPalette.surface)
            .listRowSeparator(.hidden)

            if let syncError {
                Text(syncError).font(.footnote).foregroundStyle(FolioPalette.secondaryInk)
                    .listRowBackground(FolioPalette.surface)
            }
            if !searching {
                inboxRows(items, unfiltered: inboxFilter == .all)
            } else {
                SearchRows(request: LibrarySearch(filter: LibraryFilter(query: inboxQuery),
                                                  files: searchFiles(items, includeImports: false),
                                                  account: cloud.account, revision: searchRevision)) { results in
                    inboxRows(items.filter { results.files.contains($0.id) }, unfiltered: false)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(FolioPalette.surface)
        .id(inboxPasteRevision)
        .navigationTitle("Inbox")
        .toolbar { ToolbarItem(placement: .topBarTrailing) { addToInboxButton } }
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(FolioPalette.surface, for: .navigationBar)
        .searchable(text: $inboxQuery, prompt: "Search Inbox")
        .refreshable { await cloud.refresh(); await refreshInbox(); searchRevision += 1 }
    }

    @ViewBuilder
    private func inboxRows(_ items: [InboxItem], unfiltered: Bool) -> some View {
        if items.isEmpty {
            FolioEmptyState(
                unfiltered ? "Inbox Is Empty" : "No Matching Files",
                systemImage: unfiltered ? "tray" : "magnifyingglass",
                description: unfiltered ? "Tap + to create a file or paste from the clipboard, or choose Folio in the share sheet." : "Try a different file name or filter."
            )
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        }
        ForEach(items) { item in
            HStack(spacing: 0) {
                inboxRow(item)
                    .buttonStyle(.plain)
                    .contextMenu { inboxActions(item) }
                Menu { inboxActions(item) } label: {
                    Image(systemName: "ellipsis.circle")
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("File Actions")
                .accessibilityValue(item.name)
            }
            .background(FolioPalette.paper, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(FolioPalette.line, lineWidth: 1)
            }
            .inboxSwipeToDelete { confirmDeletion(item) }
            .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
            .listRowBackground(FolioPalette.surface)
            .listRowSeparator(.hidden)
        }
    }

    private func confirmDeletion(_ item: InboxItem) {
        do {
            switch item {
            case .local(let file): deleting = InboxDeletion(entry: try library.entry(file), file: file)
            case .cloud(let entry): deleting = InboxDeletion(entry: entry, file: nil)
            }
        } catch { library.error = error.localizedDescription }
    }

    @ViewBuilder
    private func inboxActions(_ item: InboxItem) -> some View {
        let file: LibraryLooseFile? = if case .local(let file) = item { file } else { nil }
        let entry: InboxEntry? = if case .cloud(let entry) = item { entry } else { nil }
        if let file { retryWebImport(file) }
        if !library.listedFolders.isEmpty || !cloud.sharedFolders.isEmpty {
            Menu("Move to Folder") {
                ForEach(cloud.sharedFolders, id: \.self) { url in
                    Button(url.lastPathComponent + " · iCloud") { relocate(file, entry: entry, to: nil, shared: url) }
                }
                ForEach(library.listedFolders) { folder in
                    Button(folder.name) { relocate(file, entry: entry, to: folder) }
                }
            }
        }
        Button("Delete…", role: .destructive) { confirmDeletion(item) }
    }

    private func relocate(_ file: LibraryLooseFile?, entry: InboxEntry?, to folder: SavedFolder?, shared: URL? = nil) {
        perform {
            let source: InboxEntry
            if let entry { source = entry }
            else if let file { source = try library.entry(file) }
            else { return }
            if let shared, !cloud.sharedFolders.contains(shared) { throw CloudFailure.accountChanged }
            let access = try folder.map { try FolderAccess(folder: $0) }
            defer { withExtendedLifetime(access) {} }
            _ = try await library.relocate(source, file: file, to: shared ?? access?.root, connection: cloud.inboxConnection) {
                navigation.inUse(source.url, draftsOnly: true)
            }
            inboxClipboard.notice = nil
            if let selected = navigation.selected, selected.matches(source.url) { navigation.selected = nil }
            navigation.routes.removeAll { if case .file(let selection) = $0 { selection.matches(source.url) } else { false } }
            await refreshInbox()
        }
    }

    private func refreshInbox() async {
        guard !syncing, let connection = cloud.inboxConnection else { return }
        syncing = true
        syncError = nil
        defer { syncing = false }
        do {
            syncError = try await library.syncInbox(connection) { navigation.inUse($0.url, draftsOnly: false) }
            let entries = try await InboxIO.list(connection.inbox, connection: connection)
            if connection.account == cloud.account { cloudInbox = entries }
        } catch { syncError = error.localizedDescription }
    }

    private var visibleFolders: [SavedFolder] {
        library.listedFolders.filter { folder in
            guard let root = try? FolderAccess.bookmarkLocation(folder) else {
                return filter.includes(.all, downloaded: false, name: folder.name)
            }
            return filter.includes(LibraryLocation.source(root), downloaded: LibraryLocation.downloaded(root), name: folder.name)
        }
    }

    private var visibleFiles: [LibraryLooseFile] {
        library.looseFiles.filter { file in
            file.received == nil && filter.includes(file.webURL == nil ? .local : .webClip, downloaded: true, name: file.name)
        }
    }

    @ViewBuilder
    private func retryWebImport(_ file: LibraryLooseFile) -> some View {
        if file.webURL != nil && ["failed", "verification"].contains(file.clipState ?? "") {
            Button("Retry Web Import") { library.retryClip(file) }
        }
    }

    @ViewBuilder
    private func fileStatus(_ file: LibraryLooseFile) -> some View {
        if let account = file.destination {
            Text(account == cloud.account ? "Waiting for iCloud" : "Waiting for the original iCloud account")
                .font(.caption).foregroundStyle(FolioPalette.secondaryInk)
        }
        if file.clipState == "fetching" { Text("Saving Web Content…").font(.caption).foregroundStyle(FolioPalette.accent) }
        if let error = file.clipError { Text(error).font(.caption).foregroundStyle(FolioPalette.secondaryInk) }
    }

    @ViewBuilder
    private func looseRows(_ files: [LibraryLooseFile]) -> some View {
        ForEach(files) { file in
            if let folder = library.folders.first(where: { $0.id == file.folderID }) {
                Button { open(folder, file.path) } label: {
                    HStack(spacing: 12) {
                        FolioFileIcon(name: file.name, kind: nil, isWebClip: file.webURL != nil, style: .badge)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(file.name)
                                .font(.body.weight(.medium))
                                .foregroundStyle(FolioPalette.ink)
                                .lineLimit(2)
                            Text(file.webURL == nil ? "Imported Copy · On This Device" : "Web Clip · \(file.webURL?.host ?? "Saved Link")")
                                .font(.caption).foregroundStyle(FolioPalette.secondaryInk)
                            fileStatus(file)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .frame(minHeight: 58)
                    .background(FolioPalette.paper, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .strokeBorder(FolioPalette.line, lineWidth: 1)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                .listRowBackground(FolioPalette.surface)
                .listRowSeparator(.hidden)
                .accessibilityIdentifier("library-file:\(file.path)")
                .contextMenu {
                    retryWebImport(file)
                    Button("Remove Library Entry") { library.remove(file) }
                }
            }
        }
    }

    private var sharedFolders: [URL] {
        cloud.sharedFolders.filter { filter.includes(.iCloud, downloaded: LibraryLocation.downloaded($0), name: $0.lastPathComponent) }
    }

    private func folderDescription(_ folder: SavedFolder) -> String {
        guard let root = try? FolderAccess.bookmarkLocation(folder) else { return "Folder Access Required" }
        return LibraryLocation.source(root) == .iCloud ? "iCloud Drive · Original Folder" : "On This Device · Original Folder"
    }

    private func remove(_ folder: SavedFolder) {
        let protected = navigation.selected.map { $0.folder.id == folder.id && $0.hasProtectedDraft } == true || navigation.routes.contains {
            if case .file(let file) = $0 { return file.folder.id == folder.id && file.hasProtectedDraft }
            return false
        }
        if protected {
            library.error = "Save or discard this folder's recovery drafts before removing its library entry."
            return
        }
        if navigation.selected?.folder.id == folder.id { navigation.selected = nil }
        navigation.routes.removeAll { route in
            switch route {
            case .folder(let location): location.folder.id == folder.id
            case .file(let file): file.folder.id == folder.id
            case .inbox, .recent: false
            }
        }
        library.remove(folder)
    }

    private var visibleRecent: [RecentFile] {
        library.recent.filter { entry in
            entry.cloud == nil
                && (entry.account == nil || entry.account == cloud.account)
                && library.folders.contains { $0.id == entry.folderID }
        }
    }

    private func openRecent(_ entry: RecentFile) {
        if let folder = library.folders.first(where: { $0.id == entry.folderID }) {
            open(folder, entry.path)
        }
    }

    private func receiveShares(openImmediately: Bool = false, openWebImport: Bool = false) async {
        let environment = ProcessInfo.processInfo.environment
        guard environment["FOLIO_UI_TEST_LIBRARY"] == nil || environment["FOLIO_UI_TEST_SHARED_INBOX"] == "1" else { return }
        do {
            let batch = try await library.receiveShares(in: ShareInbox())
            if let files = batch {
                let queued = library.inboxFiles.contains { $0.destination != nil && $0.path.hasPrefix(files.path + "/") }
                if openImmediately || openWebImport {
                    showReceived(files, openWebImport: openWebImport)
                } else if navigation.selected != nil { received = files }
                else if queued {
                    navigation.routes = [.inbox]
                } else { showReceived(files) }
            } else if openWebImport,
                      let latest = library.inboxFiles.first(where: { $0.clipState == "verification" && $0.webURL != nil }),
                      let folder = library.folders.first(where: { $0.id == latest.folderID }) {
                received = nil
                navigation.routes = [.inbox]
                open(folder, latest.path, openWebImport: true)
            } else if openImmediately {
                received = nil
                navigation.selected = nil
                navigation.routes = [.inbox]
            }
            await library.processWebClips()
            await refreshInbox()
        } catch { library.error = error.localizedDescription }
    }

    private func showReceived(_ files: LibraryStore.ReceivedFiles, openWebImport: Bool = false) {
        received = nil
        navigation.routes = [.inbox]
        if files.count == 1, let file = library.looseFiles.last(where: { $0.folderID == files.folder.id && $0.path.hasPrefix(files.path + "/") }) {
            open(files.folder, file.path, openWebImport: openWebImport && file.webURL != nil)
        }
    }

    private func open(_ folder: SavedFolder, _ path: String, fragment: String? = nil, cloudItem: CloudItem? = nil,
                      readOnly: Bool = false, openWebImport: Bool = false) {
        navigation.open(FileSelection(folder: folder, path: path, fragment: fragment, cloudItem: cloudItem,
                                      readOnly: readOnly, openWebImport: openWebImport), compact: compactLayout)
    }

    private func perform(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !library.busy else { return }
        library.busy = true
        Task {
            defer { library.busy = false }
            do { try await operation() }
            catch { library.error = error.localizedDescription }
        }
    }
}

struct FolderBrowser: View {
    @Environment(LibraryStore.self) private var library
    @Environment(CloudLibrary.self) private var cloud
    @State private var creating = false
    @State private var name = ""
    @State private var moving: FolderMove?
    let folder: SavedFolder
    let path: String
    let open: (SavedFolder, String) -> Void
    var cloudItem: CloudItem? = nil
    var readOnly = false
    let inUse: @MainActor (URL) -> Bool
    @State private var listing = FolderListing()
    @State private var query = ""
    @State private var revision = 0
    private var searching: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        List {
            if searching {
                SearchRows(request: LibrarySearch(filter: LibraryFilter(query: query), roots: [.saved(folder)],
                                                  path: path, revision: revision)) { results in
                    ForEach(results.matches) { match in
                        entryRow(match.entry, subtitle: match.subtitle)
                    }
                    if results.matches.isEmpty { ContentUnavailableView.search(text: query) }
                }
            } else {
                ForEach(listing.entries) { entry in
                    entryRow(entry, subtitle: entry.directory ? "Folder" : (entry.kind ?? .other).label)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(FolioPalette.paper)
        .overlay {
            if !searching && listing.loading {
                ProgressView("Opening Folder…")
            } else if !searching, let failure = listing.failure {
                FolioEmptyState("Folder Unavailable", systemImage: "folder.badge.questionmark", description: failure) {
                    Button("Try Again") { Task { await reload() } }
                        .buttonStyle(.borderedProminent).controlSize(.small)
                }
            } else if !searching && listing.entries.isEmpty {
                FolioEmptyState("This Folder Is Empty", systemImage: "folder",
                                description: "Files added to this folder will appear after a refresh.")
            }
        }
        .navigationTitle(path.isEmpty ? folder.name : URL(fileURLWithPath: path).lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Search This Folder")
        .refreshable { await reload() }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if !readOnly {
                    Button("New Folder", systemImage: "folder.badge.plus") { creating = true }
                        .disabled(listing.loading || library.busy)
                }
                Button("Refresh Folder", systemImage: "arrow.clockwise") { Task { await reload() } }
                    .disabled(listing.loading)
            }
        }
        .task { await reload() }
        .alert("New Folder", isPresented: $creating) {
            TextField("Folder name", text: $name)
            Button("Create") {
                let title = name
                name = ""
                Task {
                    do {
                        try await library.createFolder(named: title, in: folder, path: path, connection: cloud.inboxConnection)
                        query = ""
                        await reload()
                    } catch { library.error = error.localizedDescription }
                }
            }
            .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Cancel", role: .cancel) { name = "" }
        }
        .sheet(item: $moving) { source in
            FolderMoveSheet(source: source, inUse: inUse) { Task { await reload() } }
        }
    }

    @ViewBuilder private func moveButton(_ entry: Entry) -> some View {
        if !readOnly {
            Button("Move…", systemImage: "folder") {
                moving = FolderMove(folder: folder, entry: entry, account: cloud.account)
            }
        }
    }

    private func entryRow(_ entry: Entry, subtitle: String) -> some View {
        Group {
            if entry.directory {
                NavigationLink(value: LibraryRoute.folder(FolderLocation(folder: folder, path: entry.path, cloudItem: cloudItem, readOnly: readOnly))) {
                    SearchRow(entry: entry, subtitle: subtitle)
                }
            } else {
                Button { open(folder, entry.path) } label: { SearchRow(entry: entry, subtitle: subtitle) }
            }
        }
        .listRowBackground(FolioPalette.paper)
        .accessibilityIdentifier("file:\(entry.path)")
        .contextMenu { moveButton(entry) }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) { moveButton(entry).tint(FolioPalette.accent) }
    }

    private func reload() async {
        await listing.reload(folder, path: path)
        revision += 1
    }
}

private struct SearchRow: View {
    let entry: Entry
    let subtitle: String

    var body: some View {
        HStack(spacing: 12) {
            FolioFileIcon(name: entry.name, kind: entry.kind, isDirectory: entry.directory, style: .badge)
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.name)
                    .font(.body.weight(.medium))
                    .foregroundStyle(FolioPalette.ink)
                    .lineLimit(2)
                Text(subtitle)
                    .font(.caption).foregroundStyle(FolioPalette.secondaryInk)
            }
            Spacer(minLength: 0)
            if !entry.directory { Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary) }
        }.frame(minHeight: 44)
    }
}

private struct SearchRows<Content: View>: View {
    let request: LibrarySearch
    @ViewBuilder let content: (LibrarySearch.Results) -> Content
    @State private var results: LibrarySearch.Results?

    var body: some View {
        if let results, results.request == request {
            content(results)
            Text(results.incomplete
                 ? "Some folders or text could not be searched. Try searching in a smaller folder."
                 : "Search includes file names and downloaded text.")
                .font(.caption)
                .foregroundStyle(FolioPalette.secondaryInk)
        } else {
            ProgressView("Searching…")
                .task(id: request) {
                    guard let next = try? await request.run(), !Task.isCancelled else { return }
                    results = next
                }
        }
    }
}
