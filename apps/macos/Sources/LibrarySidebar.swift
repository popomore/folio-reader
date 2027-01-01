import SwiftUI

struct LibrarySidebar: View {
    @ObservedObject var model: ReaderModel
    let width: CGFloat
    @Environment(\.scenePhase) private var scenePhase
    @State private var creating = false
    @State private var folderName = ""
    @State private var showingRecent = false
    @State private var recentQuery = ""
    @State private var inboxCount = 0

    var body: some View {
        VStack(spacing: 0) {
            if model.libraryDestination == .inbox {
                inboxHeader
                InboxSidebar(model: model, width: width).id(model.inboxPasteRevision)
            } else {
                libraryHome
            }
        }
        .background(WorkspaceStyle.surface)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                WorkspaceRule()
                SettingsLink {
                    Label("Settings", systemImage: "gearshape")
                        .font(.system(size: 13.5))
                        .foregroundStyle(FolioPalette.ink)
                        .padding(.horizontal, 10)
                        .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(WorkspaceButton())
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            }
            .background(WorkspaceStyle.surface)
        }
        .alert("New iCloud Folder", isPresented: $creating) {
            TextField("Folder name", text: $folderName)
            Button("Create") {
                let title = folderName
                folderName = ""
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
            Button("Cancel", role: .cancel) { folderName = "" }
        } message: { Text("This folder will appear in Files on your other devices.") }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                model.detectInboxClipboard()
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
        }
        .task(id: model.inboxRevision.uuidString + (model.cloud.account ?? "")) {
            while !Task.isCancelled {
                do {
                    var count = try await InboxIO.list(model.inboxDirectory).count
                    if let connection = model.cloud.inboxConnection {
                        count += try await InboxIO.list(connection.inbox, connection: connection).count
                    }
                    if !Task.isCancelled { inboxCount = count }
                } catch {
                    // Inbox count badge is advisory; InboxSidebar surfaces list errors directly.
                }
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }

    private var inboxHeader: some View {
        HStack(spacing: 8) {
            Button {
                model.browse(.files)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold))
                    Text("Folio").font(.system(size: 13.5, weight: .medium))
                }
                .foregroundStyle(FolioPalette.accent)
                .padding(.horizontal, 6)
                .frame(height: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(WorkspaceButton())
            .accessibilityLabel("Back to Library")

            Text("Inbox")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(FolioPalette.ink)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)

            Spacer(minLength: 0)

            Menu {
                Button("New File…", systemImage: "square.and.pencil") { model.showingNewInboxFile = true }
                    .disabled(model.creatingInboxFile)
                Button("Add Files…", systemImage: "doc.badge.plus") {
                    let panel = NSOpenPanel()
                    panel.allowsMultipleSelection = true
                    guard panel.runModal() == .OK else { return }
                    Task {
                        do { try await model.addToInbox(panel.urls) }
                        catch { model.error = error.localizedDescription }
                    }
                }
                Button("Paste to Inbox", systemImage: "doc.on.clipboard") { model.pasteToInbox() }
                    .disabled(model.pastingToInbox)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Add to Inbox")
            .help("New File, Add Files, or Paste to Inbox")
        }
        .padding(.horizontal, 10)
        .frame(height: 38)
        .overlay(alignment: .bottom) { WorkspaceRule() }
    }

    private var libraryHome: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                FolioWordmark(compact: true)
                Spacer(minLength: 0)
                Button {
                    showingRecent.toggle()
                } label: {
                    Image(systemName: "clock")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(showingRecent ? FolioPalette.accent : FolioPalette.secondaryInk)
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(WorkspaceButton(selected: showingRecent))
                .accessibilityLabel("Recent Files")
                .accessibilityIdentifier("library-recent")
                .help("Recent Files")
                .popover(isPresented: $showingRecent, arrowEdge: .bottom) {
                    recentPopover
                }

                Menu {
                    Button("Add Folders…", systemImage: "folder.badge.plus") { model.choose(foldersOnly: true) }
                    Button("New iCloud Folder…", systemImage: "icloud") { creating = true }
                        .disabled(!model.cloud.available)
                    Button("Add Files…", systemImage: "doc.badge.plus") { model.choose(keep: true) }
                    Divider()
                    Button("New File in Inbox…", systemImage: "square.and.pencil") { model.showingNewInboxFile = true }
                        .disabled(model.creatingInboxFile)
                    Button("Paste to Inbox", systemImage: "doc.on.clipboard") { model.pasteToInbox() }
                        .disabled(model.pastingToInbox)
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(FolioPalette.ink)
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("Add")
                .help("Add Folder, File, or Paste to Inbox")
            }
            .padding(.horizontal, 12)
            .frame(height: 38)
            .overlay(alignment: .bottom) { WorkspaceRule() }

            ScrollViewReader { scrollProxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                    inboxCard

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            sectionTitle("Folders")
                            Spacer()
                            if let selected = model.selectedRoot {
                                Button {
                                    model.refreshFolder(selected)
                                } label: {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(WorkspaceStyle.secondaryText)
                                        .frame(width: 22, height: 22)
                                }
                                .buttonStyle(WorkspaceButton())
                                .help("Reload Selected Folder")
                            }
                        }
                        .padding(.horizontal, 8)

                        if model.folders.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Add a local or iCloud folder to browse project files.")
                                    .font(.caption)
                                    .foregroundStyle(WorkspaceStyle.secondaryText)
                                HStack(spacing: 8) {
                                    Button("Add Folder…") { model.choose(foldersOnly: true) }
                                        .buttonStyle(.borderedProminent)
                                        .controlSize(.small)
                                    if model.cloud.available {
                                        Button("New iCloud Folder…") { creating = true }
                                            .buttonStyle(.bordered)
                                            .controlSize(.small)
                                    }
                                }
                                .workspaceControls(on: "surface")
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                        } else {
                            FolderSidebar(model: model, width: width, scrollProxy: scrollProxy)
                        }
                    }

                    if !model.savedFiles.isEmpty {
                        savedFilesSection
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 12)
                .padding(.bottom, 12)
                }
            }
        }
    }

    private var inboxCard: some View {
        Button {
            model.browse(.inbox)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "tray")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(FolioPalette.accent)
                    .frame(width: 32, height: 32)
                    .background(FolioPalette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Inbox")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(FolioPalette.ink)
                    Text(model.inboxClipboard.suggestion ?? (inboxCount == 0 ? "Paste, drop, or send files" : "\(inboxCount) \(inboxCount == 1 ? "item" : "items") waiting"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(WorkspaceStyle.secondaryText)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                if inboxCount > 0 {
                    FolioBadge(text: "\(inboxCount)", prominent: true)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(WorkspaceStyle.secondaryText)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(FolioPalette.paper, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(WorkspaceStyle.line, lineWidth: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(inboxCount > 0 ? "Inbox, \(inboxCount) items" : "Inbox")
        .accessibilityIdentifier("library-inbox")
        .accessibilityValue(model.inboxClipboard.suggestion ?? "")
        .dropDestination(for: URL.self) { urls, _ in
            guard !urls.isEmpty, urls.allSatisfy(\.isFileURL) else { return false }
            Task {
                do { try await model.addToInbox(urls) }
                catch { model.error = error.localizedDescription }
            }
            return true
        }
    }

    private var savedFilesSection: some View {
        let files = model.savedFiles.filter {
            model.fileFilter.includes(LibraryLocation.source($0.root),
                                      downloaded: $0.url.map(LibraryLocation.downloaded) ?? false,
                                      name: $0.name)
        }
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                sectionTitle("Saved Files")
                Spacer()
                LibraryFilterMenu(filter: $model.fileFilter)
                    .labelStyle(.iconOnly)
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
            }
            .padding(.horizontal, 8)

            LazyVStack(spacing: 1) {
                ForEach(files, id: \.self) { location in
                    let selected = model.active?.location == location
                    Button { model.open(location) } label: {
                        HStack(spacing: 8) {
                            FileIcon(name: location.name, kind: nil)
                            Text(location.name)
                                .font(.system(size: WorkspaceStyle.navigationTextSize, weight: selected ? .medium : .regular))
                                .foregroundStyle(selected ? FolioPalette.accent : FolioPalette.ink)
                                .lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 0)
                            StorageIcon(source: LibraryLocation.source(location.root))
                        }
                        .padding(.horizontal, 8)
                        .frame(minHeight: 28)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(WorkspaceButton(selected: selected))
                    .help(location.url?.path ?? location.displayPath)
                    .contextMenu {
                        FileActions(location: location, model: model)
                        Button("Remove Library Entry") { model.removeFile(location) }
                    }
                }
            }
        }
    }

    private var recentEntries: [RecentReading] {
        let query = recentQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return model.visibleRecent.filter { entry in
            query.isEmpty
                || entry.name.localizedStandardContains(query)
                || model.libraryFolderName(entry.location.root).localizedStandardContains(query)
        }
    }

    private var recentPopover: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Recent")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(FolioPalette.ink)
                Spacer()
                Text("\(recentEntries.count)")
                    .font(.system(size: 11.5))
                    .monospacedDigit()
                    .foregroundStyle(WorkspaceStyle.secondaryText)
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)
            .padding(.bottom, 8)

            FolioSearchField(prompt: "Search recent", query: $recentQuery)
                .padding(.horizontal, 10)
                .padding(.bottom, 8)

            WorkspaceRule()

            ScrollView {
                LazyVStack(spacing: 2) {
                    if recentEntries.isEmpty {
                        FolioEmptyState(
                            recentQuery.isEmpty ? "Nothing Read Yet" : "No Matching Files",
                            systemImage: recentQuery.isEmpty ? "clock" : "magnifyingglass",
                            description: recentQuery.isEmpty ? "Files opened on this Mac appear here." : "Try another name or source."
                        )
                    }
                    ForEach(recentEntries.prefix(20), id: \.self) { entry in
                        let selected = model.active?.location == entry.location
                        let storage: LibrarySource = entry.location.root.pathComponents == model.cloud.inboxConnection?.inbox.pathComponents
                            ? .iCloud : LibraryLocation.source(entry.location.root)
                        Button {
                            showingRecent = false
                            model.openRecent(entry)
                        } label: {
                            LibraryFileLabel(name: entry.name, storage: storage,
                                             subtitle: model.libraryFolderName(entry.location.root),
                                             selected: selected, compact: false) { EmptyView() }
                        }
                        .buttonStyle(WorkspaceButton(selected: selected, cornerRadius: 8))
                        .help(entry.location.url?.path ?? entry.location.displayPath)
                    }
                }
                .padding(6)
            }
        }
        .frame(width: 310, height: 380)
        .background(FolioPalette.paper)
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.system(size: 10.5, weight: .semibold))
            .tracking(1.2)
            .foregroundStyle(WorkspaceStyle.secondaryText)
            .accessibilityAddTraits(.isHeader)
    }
}

struct StorageIcon: View {
    let source: LibrarySource
    var body: some View {
        let title = source == .iCloud ? "iCloud Drive" : "On This Mac"
        Image(systemName: source == .iCloud ? "icloud" : "internaldrive")
            .font(.system(size: 12.5)).foregroundStyle(WorkspaceStyle.secondaryText).frame(width: 16)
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
        HStack(spacing: compact ? 5 : 10) {
            FolioFileIcon(name: name, kind: nil, style: compact ? .compact : .badge)
            VStack(alignment: .leading, spacing: 2.5) {
                Text(name).fontWeight(selected ? .semibold : .medium)
                    .foregroundStyle(selected ? FolioPalette.accent : FolioPalette.ink)
                if let subtitle, !compact {
                    Text(subtitle)
                        .font(.system(size: WorkspaceStyle.detailTextSize))
                        .foregroundStyle(FolioPalette.secondaryInk)
                }
            }.lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            detail().font(.system(size: 11)).foregroundStyle(WorkspaceStyle.secondaryText).fixedSize()
            StorageIcon(source: storage)
        }
        .font(.system(size: compact ? WorkspaceStyle.navigationTextSize : 14))
        .padding(.horizontal, compact ? 5 : 8).frame(height: compact ? 30 : 54).contentShape(Rectangle())
    }
}

extension ReaderModel {
    func libraryFolderName(_ url: URL) -> String {
        if url.pathComponents == cloud.inboxConnection?.inbox.pathComponents { return "Inbox · iCloud Drive" }
        if url.pathComponents == inboxDirectory.pathComponents { return "Inbox · On This Mac" }
        return url.lastPathComponent
    }
}
