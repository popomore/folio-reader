import SwiftUI
import UniformTypeIdentifiers

private enum PickerMode {
    case folder, files
}

struct LibraryView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(CloudLibrary.self) private var cloud
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var tabs = LibraryTabs()
    @State private var columns = NavigationSplitViewVisibility.automatic
    @State private var wide = false
    @State private var received: LibraryStore.ReceivedFiles?
    @State private var filter = LibraryFilter()
    @State private var cloudTask: Task<Void, Never>?
    @State private var openingCloudID: UUID?

    private var compactLayout: Bool { sizeClass == .compact || UIDevice.current.userInterfaceIdiom == .phone }

    private var navigation: LibraryNavigation {
        get { tabs.active }
        nonmutating set { tabs.active = newValue }
    }

    private func routes(for destination: LibraryDestination) -> Binding<[LibraryRoute]> {
        Binding(get: { tabs[destination].routes }, set: { tabs[destination].routes = $0 })
    }
    @State private var pickerMode: PickerMode = .folder
    @State private var showingPicker = false
    @State private var settings = false
    @State private var managingCopies = false
    @State private var connecting: CloudFolderRequest?
    @State private var bindingReview: BindingReview?

    private struct BindingReview {
        let request: CloudFolderRequest
        let access: CloudAccess
    }

    var body: some View {
        @Bindable var library = library
        Group {
            if compactLayout {
                TabView(selection: $tabs.destination) {
                    ForEach(LibraryDestination.allCases) { destination in
                        NavigationStack(path: routes(for: destination)) { libraryRoot(destination) }
                            .tabItem { Label(destination.title, systemImage: destination.icon) }
                            .tag(destination)
                    }
                }
            } else {
                NavigationSplitView(columnVisibility: $columns) {
                    List(selection: Binding<LibraryDestination?>(get: { tabs.destination }, set: { value in
                        if let value {
                            tabs.destination = value
                            if !wide { columns = .doubleColumn }
                        }
                    })) {
                        ForEach(LibraryDestination.allCases) { destination in
                            NavigationLink(value: destination) {
                                Label(destination.title, systemImage: destination.icon)
                            }
                        }
                    }
                    .listStyle(.sidebar)
                    .navigationTitle("Folio")
                    .navigationSplitViewColumnWidth(min: 150, ideal: 180, max: 240)
                } content: {
                    NavigationStack(path: routes(for: tabs.destination)) { libraryRoot(tabs.destination) }
                } detail: {
                    NavigationStack {
                        if let selected = navigation.selected {
                            document(selected)
                        } else {
                            ContentUnavailableView("Choose a File", systemImage: "doc.text",
                                                   description: Text("Open a folder, then select a document to read."))
                        }
                    }
                }
                .navigationSplitViewStyle(.balanced)
            }
        }
        .onGeometryChange(for: Bool.self, of: { $0.size.width >= 1_100 }) { wide in
            self.wide = wide
            columns = wide ? .all : .doubleColumn
        }
        .safeAreaInset(edge: .top) {
            if let received {
                HStack {
                    Text("\(received.count) shared \(received.count == 1 ? "file" : "files") saved")
                    Spacer()
                    Button("View") { showReceived(received) }
                    Button("Dismiss", systemImage: "xmark") { self.received = nil }.labelStyle(.iconOnly)
                }.font(.subheadline).padding().background(.bar)
            }
        }
        .fileImporter(isPresented: $showingPicker,
                      allowedContentTypes: pickerMode == .folder ? [.folder] : [.item],
                      allowsMultipleSelection: pickerMode == .files) { result in
            switch result {
            case .success(let urls):
                perform {
                    if pickerMode == .folder, let url = urls.first {
                        if let request = connecting {
                            let opened: CloudOpened
                            do { opened = try await request.complete(using: cloud, folder: url) }
                            catch CloudFailure.bindingChanged {
                                bindingReview = BindingReview(request: request, access: CloudAccess(url))
                                return
                            }
                            connecting = nil
                            try await showCloud(opened)
                            return
                        }
                        let folder = try await library.add(url)
                        show(folder)
                    } else if !urls.isEmpty {
                        let folder = try await library.importFiles(urls)
                        showImported(folder, count: urls.count)
                    }
                }
            case .failure(let error):
                connecting = nil
                if (error as? CocoaError)?.code != .userCancelled {
                    library.error = error.localizedDescription
                }
            }
        }
        .sheet(isPresented: $settings) { ReadingSettings() }
        .sheet(isPresented: $managingCopies) {
            NavigationStack {
                CloudCopyManager(cloud: cloud)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { managingCopies = false } } }
            }
        }
        .alert("Use this document?", isPresented: Binding(get: { bindingReview != nil }, set: { if !$0 { bindingReview = nil } })) {
            Button("Use Selected Document") {
                guard let review = bindingReview else { return }
                bindingReview = nil
                perform {
                    defer { withExtendedLifetime(review.access) {} }
                    let opened = try await review.request.complete(using: cloud, folder: review.access.root, allowChanged: true)
                    connecting = nil
                    try await showCloud(opened)
                }
            }
            Button("Cancel", role: .cancel) { bindingReview = nil; connecting = nil }
        } message: {
            Text("The selected file differs from the shared version. It may have changed since sharing, or this may be a different folder. Use it only if it is the document you want to continue.")
        }
        .alert("Unable to Complete Action", isPresented: Binding(
            get: { library.error != nil }, set: { if !$0 { library.error = nil } }
        )) { Button("OK") { library.error = nil } } message: { Text(library.error ?? "") }
        .onOpenURL { url in
            guard url.isFileURL else { return }
            perform {
                let folder = try await library.importFiles([url])
                showImported(folder, count: 1)
            }
        }
        .onContinueUserActivity(CloudEnvironment.activityType) { activity in
            guard let continuation = CloudContinuation.read(activity) else { return }
            perform {
                await cloud.refresh()
                guard let item = cloud.item(continuation.identity.id), item.identity == continuation.identity else { throw CloudFailure.stale }
                if item.storage == .linked, let folder = continuation.folder {
                    try? await cloud.bind(item, to: folder)
                }
                if cloud.needsFolder(item) { pick(.folder, connecting: item, position: continuation.position) }
                else { try await openCloud(item, position: continuation.position) }
            }
        }
        .task(id: scenePhase) {
            if scenePhase == .active {
                await receiveShares()
                while !Task.isCancelled {
                    await cloud.refresh()
                    do { try await Task.sleep(for: .seconds(30)) } catch { break }
                }
            } else { await cloud.flushPositions() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            Task { await receiveShares() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSUbiquityIdentityDidChange)) { _ in
            cloud.accountChanged()
            Task { await cloud.refresh() }
        }
        .onChange(of: cloud.retired) { previous, retired in
            tabs.updateEach { $0.retireCloudItems(retired.subtracting(previous), protecting: cloud.protectedCopies) }
        }
        .onChange(of: cloud.account) { old, new in
            if old != nil, old != new {
                tabs.updateEach { $0.retireCloudItems([], all: true, protecting: cloud.protectedCopies) }
            }
        }
        .onChange(of: cloud.eviction) { _, event in
            guard let event else { return }
            tabs.updateEach { stack in
                if let selected = stack.selected, selected.readOnly, selected.sharedItem?.id == event.item, !selected.hasProtectedDraft {
                    stack.selected = nil
                }
                stack.routes.removeAll { if case .file(let file) = $0 { file.readOnly && file.sharedItem?.id == event.item && !file.hasProtectedDraft } else { false } }
            }
        }
        .onChange(of: cloud.review) { _, request in
            guard let request, let item = cloud.item(request.item) else { return }
            settings = false
            perform { try await openCloud(item, localReview: true) }
        }
        .onChange(of: compactLayout) { _, next in
            tabs.updateEach { $0.adapt(toCompact: next) }
        }
        .onChange(of: navigation.routes) { _, _ in
            if compactLayout { navigation.synchronizeCompactSelection() }
        }
    }

    private func libraryRoot(_ destination: LibraryDestination) -> some View {
        Group {
            switch destination {
            case .files: libraryList
            case .recent: recentList

            }
        }
            .navigationTitle(destination == .recent ? "Recently Read" : destination.title)
            .navigationDestination(for: LibraryRoute.self) { route in
                switch route {
                case .folder(let location):
                    FolderBrowser(folder: location.folder, path: location.path, open: { folder, path in
                        open(folder, path, cloudItem: location.cloudItem.flatMap { $0.tracks(path) ? $0 : nil }, readOnly: location.readOnly)
                    }, cloudItem: location.cloudItem, readOnly: location.readOnly)
                case .file(let selection): document(selection)
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Settings", systemImage: "gearshape") { settings = true }.labelStyle(.iconOnly)
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("Add Folder", systemImage: "folder.badge.plus") { pick(.folder) }
                        Button("Import Files", systemImage: "square.and.arrow.down") { pick(.files) }
                    } label: { Label("Add", systemImage: "plus") }
                }
            }
    }

    private func pick(_ mode: PickerMode, connecting item: CloudItem? = nil, position: CloudPosition? = nil) {
        connecting = item.map { CloudFolderRequest(item: $0, position: position) }
        pickerMode = mode
        showingPicker = true
    }

    private func document(_ selection: FileSelection) -> some View {
        DocumentReader(selection: selection, didOpen: {
            library.record(selection.folder, path: selection.path, cloud: selection.historyItem, account: cloud.account)
        }, follow: { path, fragment in
            let shared = selection.sharedItem
            let tracked = shared.flatMap { $0.tracks(path) ? $0 : nil }
            open(selection.folder, path, fragment: fragment, cloudItem: tracked, readOnly: selection.readOnly)
        }).id(selection.id)
    }

    private func show(_ folder: SavedFolder) {
        tabs.destination = .files
        navigation.routes = [.folder(FolderLocation(folder: folder, path: ""))]
    }

    private func showImported(_ folder: SavedFolder, count: Int) {
        tabs.destination = .files
        navigation.routes = []
        if count == 1, let file = library.looseFiles.last(where: { $0.folderID == folder.id }) { open(folder, file.path) }
    }

    private var visibleFolders: [SavedFolder] {
        library.listedFolders.filter { folder in
            guard let root = try? FolderAccess.bookmarkLocation(folder) else { return filter.source == .all && !filter.downloadedOnly }
            return filter.includes(LibraryLocation.source(root), downloaded: LibraryLocation.downloaded(root), name: folder.name)
        }
    }

    private var visibleFiles: [LibraryLooseFile] {
        library.looseFiles.filter { file in
            filter.includes(file.webURL == nil ? .local : .webClip, downloaded: true, name: file.name)
        }
    }

    private var visibleCloud: [CloudItem] {
        cloud.continuing.filter { filter.includes($0.storage == .copy ? .readingCopy : .iCloud, downloaded: cloud.downloaded($0), name: $0.libraryName + " " + $0.name) }
    }

    private var libraryList: some View {
        List {
            ForEach(visibleFolders) { folder in
                NavigationLink(value: LibraryRoute.folder(FolderLocation(folder: folder, path: ""))) {
                    Label {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(folder.name).foregroundStyle(.primary).lineLimit(2)
                            Text(folderDescription(folder)).font(.caption).foregroundStyle(.secondary)
                        }
                    } icon: { Image(systemName: "folder").foregroundStyle(.tint) }
                    .frame(minHeight: 44)
                }
                .contextMenu { Button("Remove Library Entry", systemImage: "minus.circle") { remove(folder) } }
            }
            ForEach(visibleFiles) { file in
                if let folder = library.folders.first(where: { $0.id == file.folderID }) {
                    Button { open(folder, file.path) } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(file.name).foregroundStyle(.primary).lineLimit(2)
                                Text(file.webURL == nil ? "Imported Copy · On This Device" : "Web Clip · \(file.webURL?.host ?? "Saved Link")")
                                    .font(.caption).foregroundStyle(.secondary)
                                if file.clipState == "fetching" { Text("Saving Web Content…").font(.caption).foregroundStyle(.secondary) }
                                if let error = file.clipError { Text(error).font(.caption).foregroundStyle(.secondary) }
                            }
                        } icon: { Image(systemName: file.webURL == nil ? "doc" : "globe").foregroundStyle(.tint) }
                        .frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("library-file:\(file.path)")
                    .contextMenu {
                        if file.webURL != nil && ["failed", "verification"].contains(file.clipState ?? "") { Button("Retry Web Import") { library.retryClip(file) } }
                        Button("Remove Library Entry") { library.remove(file) }
                    }
                }
            }
            ForEach(visibleCloud) { item in
                VStack(alignment: .leading, spacing: 6) {
                    Button { beginCloudOpen(item) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: item.folderCopy ? "folder" : "doc.text").foregroundStyle(.tint)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.libraryName).foregroundStyle(.primary).lineLimit(2)
                                Text(cloud.description(item)).font(.caption).foregroundStyle(.secondary)
                                if let status = cloud.status(item) { Text(status).font(.caption).foregroundStyle(.secondary) }
                            }
                            Spacer(minLength: 0)
                            if cloud.openingItems.contains(item.id) { ProgressView() }
                        }.frame(minHeight: 44)
                    }
                    .disabled(cloud.uploading(item) || openingCloudID != nil)
                    .accessibilityIdentifier("icloud-\(item.name)")
                    if openingCloudID == item.id {
                        Button("Cancel Download") { cloudTask?.cancel() }.font(.caption)
                    }
                }
                .contextMenu {
                    if item.storage == .linked { Button("Choose iCloud Folder") { pick(.folder, connecting: item) } }
                    if item.storage == .copy {
                        Button("Manage Reading Copies") { managingCopies = true }
                    }
                }
            }
            if visibleFolders.isEmpty && visibleFiles.isEmpty && visibleCloud.isEmpty {
                if filter.active {
                    ContentUnavailableView("No Matching Files", systemImage: "line.3.horizontal.decrease.circle",
                        description: Text("Choose another source or clear the filters."))
                    Button("Clear Filters") { filter = LibraryFilter() }
                } else {
                    ContentUnavailableView("Your Files, Ready to Read", systemImage: "folder",
                        description: Text("Add a project folder or import files. Reading copies from your other devices also appear here."))
                    Button("Add Folder", systemImage: "folder.badge.plus") { pick(.folder) }
                    Button("Import Files", systemImage: "square.and.arrow.down") { pick(.files) }
                }
            }
            if let error = cloud.error {
                Section { Text(error).font(.footnote).foregroundStyle(.secondary) }
            }
            Section {
                NavigationLink { CloudCopyManager(cloud: cloud) } label: {
                    Label("Manage Reading Copies", systemImage: "externaldrive.badge.icloud")
                }.accessibilityIdentifier("manage-reading-copies")
            } footer: { Text("Removing a library entry keeps its files. Download and cloud-copy cleanup are separate actions.") }
        }
        .searchable(text: $filter.query, prompt: "Search Files")
        .toolbar { ToolbarItem(placement: .primaryAction) { LibraryFilterMenu(filter: $filter) } }
        .refreshable { await cloud.refresh() }
    }

    private func folderDescription(_ folder: SavedFolder) -> String {
        guard let root = try? FolderAccess.bookmarkLocation(folder) else { return "Folder Access Required" }
        return LibraryLocation.source(root) == .iCloud ? "iCloud Drive · Original Folder" : "On This Device · Original Folder"
    }

    private func remove(_ folder: SavedFolder) {
        for destination in LibraryDestination.allCases {
            let stack = tabs[destination]
            let protected = stack.selected.map { $0.folder.id == folder.id && $0.hasProtectedDraft } == true || stack.routes.contains {
                if case .file(let file) = $0 { return file.folder.id == folder.id && file.hasProtectedDraft }
                return false
            }
            if protected {
                library.error = "Save or discard this folder's recovery drafts before removing its library entry."
                return
            }
        }
        tabs.updateEach { stack in
            if stack.selected?.folder.id == folder.id { stack.selected = nil }
            stack.routes.removeAll { route in
                switch route {
                case .folder(let location): location.folder.id == folder.id
                case .file(let file): file.folder.id == folder.id
                }
            }
        }
        library.remove(folder)
    }

    private var visibleRecent: [RecentFile] {
        library.recent.filter { entry in
            if let identity = entry.cloud {
                return entry.account == cloud.account && cloud.item(identity.id)?.identity == identity && cloud.item(identity.id)?.state == .active
            }
            return library.folders.contains { $0.id == entry.folderID }
        }
    }

    private var recentList: some View {
        List {
            ForEach(visibleRecent) { entry in
                Button {
                    if let identity = entry.cloud, let item = cloud.item(identity.id) {
                        beginCloudOpen(item, position: cloud.position(item, path: entry.path))
                    } else if let folder = library.folders.first(where: { $0.id == entry.folderID }) { open(folder, entry.path) }
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(library.looseFiles.first { $0.folderID == entry.folderID && $0.path == entry.path }?.name ?? entry.name).foregroundStyle(.primary).lineLimit(2)
                        if let identity = entry.cloud, let item = cloud.item(identity.id) {
                            Text(cloud.description(item)).font(.caption).foregroundStyle(.secondary)
                            if let status = cloud.status(item) { Text(status).font(.caption).foregroundStyle(.secondary) }
                        } else {
                            Text(library.folders.first { $0.id == entry.folderID }?.name ?? "On This Device").font(.caption).foregroundStyle(.secondary)
                        }
                        Text(entry.opened, style: .relative).font(.caption2).foregroundStyle(.secondary)
                    }.frame(minHeight: 44)
                }
                .accessibilityIdentifier("recent-\(entry.name)")
                .disabled(openingCloudID != nil)
            }
            if visibleRecent.isEmpty {
                ContentUnavailableView("Nothing Read Yet", systemImage: "clock",
                    description: Text("Files opened on this device appear here, whatever their source."))
                Button("Browse Files", systemImage: "folder") { tabs.destination = .files }
            }
        }
    }

    private func beginCloudOpen(_ item: CloudItem, position: CloudPosition? = nil) {
        guard openingCloudID == nil else { return }
        if cloud.needsFolder(item) { pick(.folder, connecting: item, position: position); return }
        openingCloudID = item.id
        cloudTask = Task {
            defer { openingCloudID = nil; cloudTask = nil }
            do { try await openCloud(item, position: position) }
            catch is CancellationError { }
            catch { library.error = error.localizedDescription }
        }
    }

    private func receiveShares() async {
        let environment = ProcessInfo.processInfo.environment
        guard environment["FOLIO_UI_TEST_LIBRARY"] == nil || environment["FOLIO_UI_TEST_SHARED_INBOX"] == "1" else { return }
        do {
            if let files = try await library.receiveShares(in: ShareInbox()) {
                if navigation.selected == nil { showReceived(files) }
                else { received = files }
            }
            await library.processWebClips()
        } catch { library.error = error.localizedDescription }
    }

    private func showReceived(_ files: LibraryStore.ReceivedFiles) {
        received = nil
        tabs.destination = .files
        if files.count == 1, let file = library.looseFiles.last(where: { $0.folderID == files.folder.id && $0.path.hasPrefix(files.path + "/") }) {
            open(files.folder, file.path)
        } else { navigation.routes = [] }
    }

    private func open(_ folder: SavedFolder, _ path: String, fragment: String? = nil, cloudItem: CloudItem? = nil, readOnly: Bool = false) {
        navigation.open(FileSelection(folder: folder, path: path, fragment: fragment, cloudItem: cloudItem, readOnly: readOnly), compact: compactLayout)
    }

    private func openCloud(_ item: CloudItem, position: CloudPosition? = nil, localReview: Bool = false) async throws {
        let opened: CloudOpened
        if localReview { opened = try await cloud.openLocalReview(item) }
        else { opened = try await cloud.open(item) }
        try await showCloud(opened, position: position)
    }

    private func showCloud(_ opened: CloudOpened, position: CloudPosition? = nil) async throws {
        defer { withExtendedLifetime(opened.access) {} }
        let item = opened.item
        let folder: SavedFolder
        if item.storage == .copy {
            let remembered = try await WorkspaceIO.remember(opened.access.root)
            folder = SavedFolder(id: item.id, name: item.folderName, bookmark: remembered.bookmark)
        } else { folder = try await library.add(opened.access.root, listed: false) }
        let position = position ?? opened.position
        let path = try CloudPaths.relative(position?.sanitized.path ?? item.path)
        if item.folderCopy {
            navigation.routes = [.folder(FolderLocation(folder: folder, path: "", cloudItem: item, readOnly: true))]
        }
        navigation.open(FileSelection(folder: folder, path: path, cloudItem: item, position: position), compact: compactLayout)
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
    let folder: SavedFolder
    let path: String
    let open: (SavedFolder, String) -> Void
    var cloudItem: CloudItem? = nil
    var readOnly = false
    @State private var listing = FolderListing()
    @State private var query = ""
    private var filtered: [Entry] {
        query.isEmpty ? listing.entries : listing.entries.filter { $0.name.localizedStandardContains(query) }
    }

    var body: some View {
        List(filtered) { entry in
            if entry.directory {
                NavigationLink(value: LibraryRoute.folder(FolderLocation(folder: folder, path: entry.path, cloudItem: cloudItem, readOnly: readOnly))) { row(entry) }
                .accessibilityIdentifier("file:\(entry.path)")
            } else {
                Button { open(folder, entry.path) } label: { row(entry) }
                    .accessibilityIdentifier("file:\(entry.path)")
            }
        }
        .overlay {
            if listing.loading {
                ProgressView("Opening Folder…")
            } else if let failure = listing.failure {
                ContentUnavailableView {
                    Label("Folder Unavailable", systemImage: "folder.badge.questionmark")
                } description: { Text(failure) } actions: { Button("Try Again") { Task { await reload() } } }
            } else if filtered.isEmpty {
                if query.isEmpty {
                    ContentUnavailableView("This Folder Is Empty", systemImage: "folder",
                                           description: Text("Files added to this folder will appear after a refresh."))
                } else { ContentUnavailableView.search(text: query) }
            }
        }
        .navigationTitle(path.isEmpty ? folder.name : URL(fileURLWithPath: path).lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Search This Folder")
        .refreshable { await reload() }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Refresh Folder", systemImage: "arrow.clockwise") { Task { await reload() } }
                    .disabled(listing.loading)
            }
        }
        .task { await reload() }
    }

    private func row(_ entry: Entry) -> some View {
        HStack(spacing: 12) {
            Image(systemName: entry.directory ? "folder" : (entry.kind ?? .other).icon)
                .foregroundStyle(entry.directory ? Color.accentColor : .secondary)
                .font(.title3).frame(width: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.name).foregroundStyle(.primary).lineLimit(2)
                Text(entry.directory ? "Folder" : (entry.kind ?? .other).label)
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if !entry.directory { Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary) }
        }.frame(minHeight: 44)
    }

    private func reload() async {
        await listing.reload(folder, path: path)
    }
}
