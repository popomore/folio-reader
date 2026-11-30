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
                        show(folder)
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
                show(folder)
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
            case .folders: libraryList
            case .recent: recentList
            case .iCloud:
                CloudLibraryPane(cloud: cloud) { item in
                    if cloud.needsFolder(item) { pick(.folder, connecting: item) }
                    else { perform { try await openCloud(item) } }
                }
            }
        }
            .navigationTitle(destination == .recent ? "Recently Read" : destination.title)
            .navigationDestination(for: LibraryRoute.self) { route in
                switch route {
                case .folder(let location):
                    FolderBrowser(folder: location.folder, path: location.path, open: { open($0, $1) })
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
        DocumentReader(selection: selection, follow: { path, fragment in
            let shared = selection.sharedItem
            let tracked = shared.flatMap { $0.tracks(path) ? $0 : nil }
            open(selection.folder, path, fragment: fragment, cloudItem: tracked, readOnly: selection.readOnly)
        }).id(selection.id)
    }

    private func show(_ folder: SavedFolder) {
        tabs.destination = .folders
        navigation.routes = [.folder(FolderLocation(folder: folder, path: ""))]
    }

    private var libraryList: some View {
        List {
            if library.folders.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: 16) {
                        Image("FolioIcon").resizable().frame(width: 72, height: 72).accessibilityHidden(true)
                        Text("Your files, ready to read.").font(.title2.weight(.semibold))
                        Text("Keep project notes, documents, and reference files together.")
                            .foregroundStyle(.secondary)
                        Button { pick(.folder) } label: {
                            Label("Add Folder", systemImage: "folder.badge.plus").frame(maxWidth: .infinity, minHeight: 36)
                        }.buttonStyle(.borderedProminent)
                        Button { pick(.files) } label: {
                            Label("Import Files", systemImage: "square.and.arrow.down").frame(maxWidth: .infinity, minHeight: 36)
                        }.buttonStyle(.bordered)
                    }.padding(.vertical, 16)
                }
            } else {
                Section("Folders") {
                    ForEach(library.folders) { folder in
                        NavigationLink(value: LibraryRoute.folder(FolderLocation(folder: folder, path: ""))) {
                            Label { Text(folder.name).lineLimit(2) } icon: { Image(systemName: "folder").foregroundStyle(.tint) }
                                .frame(minHeight: 32)
                        }
                        .contextMenu {
                            Button("Remove from Library", systemImage: "minus.circle", role: .destructive) {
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
                        }
                    }
                }
            }
            Section {
                Button("Explore Sample Folder", systemImage: "sparkle.magnifyingglass") {
                    perform {
                        let folder = try await library.sample()
                        show(folder)
                    }
                }
                .disabled(library.busy)
            } footer: {
                Text("Add a folder from Files to read and edit in place. Import individual files to keep a copy in Folio.")
            }
        }
        .disabled(library.busy)
        .overlay { if library.busy { ProgressView("Opening…").padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12)) } }
    }

    private var recentList: some View {
        List {
            if !cloud.continuing.isEmpty {
                Section("Continue Reading") {
                    ForEach(cloud.continuing.prefix(20)) { item in
                        Button {
                            if cloud.needsFolder(item) { pick(.folder, connecting: item) }
                            else { perform { try await openCloud(item) } }
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(cloud.latestReading(item)?.position.path.map { URL(fileURLWithPath: $0).lastPathComponent } ?? item.name)
                                    .foregroundStyle(.primary).lineLimit(2)
                                Text("From \(cloud.latestReading(item)?.deviceName ?? item.sourceDevice)")
                                    .font(.caption).foregroundStyle(.secondary)
                                if cloud.uploading(item) { Text("Waiting for iCloud").font(.caption).foregroundStyle(.secondary) }
                            }.frame(minHeight: 44)
                        }
                        .disabled(cloud.uploading(item))
                        .accessibilityIdentifier("continue-\(item.name)")
                        .contextMenu {
                            if item.storage == .linked {
                                Button("Choose iCloud Folder") { pick(.folder, connecting: item) }
                            }
                        }
                    }
                }
            }
            if !library.recent.isEmpty {
                Section("Recently Read") {
                    ForEach(library.recent) { recent in
                        if let folder = library.folders.first(where: { $0.id == recent.folderID }) {
                            Button { open(folder, recent.path) } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(recent.name).foregroundStyle(.primary).lineLimit(2)
                                    Text(folder.name).font(.caption).foregroundStyle(.secondary)
                                }.frame(minHeight: 36)
                            }
                        }
                    }
                }
            }
            if cloud.continuing.isEmpty && library.recent.isEmpty {
                ContentUnavailableView("Nothing Read Yet", systemImage: "clock",
                    description: Text("Open a file from Folders or iCloud. It will be here when you return."))
                Button("Browse Folders", systemImage: "folder") { tabs.destination = .folders }
                Button("Explore Sample Folder", systemImage: "sparkle.magnifyingglass") {
                    perform { show(try await library.sample()) }
                }
            }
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
        } catch { library.error = error.localizedDescription }
    }

    private func showReceived(_ files: LibraryStore.ReceivedFiles) {
        received = nil
        tabs.destination = .folders
        navigation.routes = [.folder(FolderLocation(folder: files.folder, path: files.path))]
    }

    private func open(_ folder: SavedFolder, _ path: String, fragment: String? = nil, cloudItem: CloudItem? = nil, readOnly: Bool = false) {
        navigation.open(FileSelection(folder: folder, path: path, fragment: fragment, cloudItem: cloudItem, readOnly: readOnly), compact: compactLayout)
        if !readOnly { library.record(folder, path: path) }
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
        } else { folder = try await library.add(opened.access.root) }
        let position = position ?? opened.position
        let path = try CloudPaths.relative(position?.sanitized.path ?? item.path)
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
    @State private var listing = FolderListing()
    @State private var query = ""
    private var filtered: [Entry] {
        query.isEmpty ? listing.entries : listing.entries.filter { $0.name.localizedStandardContains(query) }
    }

    var body: some View {
        List(filtered) { entry in
            if entry.directory {
                NavigationLink(value: LibraryRoute.folder(FolderLocation(folder: folder, path: entry.path))) { row(entry) }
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
