import SwiftUI

struct LibrarySidebar: View {
    @ObservedObject var model: ReaderModel
    let width: CGFloat
    @State private var creating = false
    @State private var name = ""
    @State private var managing = false
    @State private var recentHeight: CGFloat = 0

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                VStack(spacing: 2) {
                    shortcut(.recent)
                    shortcut(.inbox)
                    shortcut(.shared)
                }.padding(7)
                let limit = min(geometry.size.height * 0.45, 380)
                switch model.libraryDestination {
                case .recent:
                    recent.frame(height: min(limit, max(76, recentHeight)))
                case .inbox:
                    InboxSidebar(model: model, width: width, heightLimit: limit)
                case .shared:
                    SharedLibrary(cloud: model.cloud, opening: model.openingCloudID,
                                  open: { model.beginCloudOpen($0) }, cancel: model.cancelCloudOpen,
                                  copy: copyToLocal, manage: { managing = true })
                        .frame(height: min(geometry.size.height * 0.55, 480))
                case .files:
                    EmptyView()
                }
                WorkspaceRule()
                FolderSidebar(model: model, width: width, creating: $creating)
                    .frame(maxHeight: .infinity)
            }
        }
        .background(WorkspaceStyle.surface)
        .onChange(of: model.cloud.sharedFolders, initial: true) { _, urls in model.updateSharedFolders(urls) }
        .alert("New iCloud Folder", isPresented: $creating) {
            TextField("Folder name", text: $name)
            Button("Create") {
                let title = name
                name = ""
                Task {
                    do { try await model.cloud.refreshFolders(creating: title) }
                    catch { model.error = error.localizedDescription }
                }
            }
            Button("Cancel", role: .cancel) { name = "" }
        } message: { Text("This folder will appear in Files on your other devices.") }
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

    private func shortcut(_ destination: LibraryDestination) -> some View {
        let expanded = model.libraryDestination == destination
        return Button {
            model.libraryDestination = expanded ? .files : destination
        } label: {
            HStack(spacing: 9) {
                Image(systemName: destination.icon).foregroundStyle(Color.accentColor).frame(width: 17)
                Text(destination.title).fontWeight(expanded ? .semibold : .regular)
                Spacer(minLength: 0)
                if destination == .shared, model.cloud.unreadShares > 0 {
                    Text(model.cloud.unreadShares, format: .number).font(.caption.weight(.medium))
                        .monospacedDigit().foregroundStyle(Color.accentColor)
                }
                Image(systemName: expanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
            }
            .font(.system(size: WorkspaceStyle.navigationTextSize))
            .padding(.horizontal, 9)
            .frame(height: 30).contentShape(Rectangle())
        }
        .buttonStyle(WorkspaceButton(selected: expanded))
        .accessibilityLabel(destination.title)
        .accessibilityValue(expanded ? "Expanded" : "Collapsed")
        .accessibilityIdentifier("library-\(destination.rawValue)")
    }

    private var recent: some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.visibleRecent.isEmpty {
                Text("Files opened on this Mac appear here, whatever their source.").font(.callout).foregroundStyle(.secondary).padding(12)
            }
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(model.visibleRecent, id: \.self) { entry in
                        Button { model.openRecent(entry) } label: {
                            LibraryFileLabel(name: entry.name) {
                                if let identity = entry.cloud, let item = model.cloud.item(identity.id) {
                                    Text(model.cloud.description(item)).lineLimit(2)
                                    if let status = model.cloud.status(item) { Text(status).lineLimit(2) }
                                } else {
                                    Text(model.libraryFolderName(entry.location.root)).lineLimit(1)
                                }
                            }
                        }
                        .buttonStyle(WorkspaceButton(selected: model.active?.location == entry.location))
                        .help(entry.location.displayPath)
                        .contextMenu {
                            FileActions(location: entry.location, model: model, readOnly: entry.cloud.flatMap { model.cloud.item($0.id) }?.storage == .copy)
                            if entry.cloud == nil { Button("Keep in Files") { model.keepFile(entry.location) } }
                        }
                    }
                }
                .padding(.horizontal, 6).padding(.bottom, 8)
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { recentHeight = $0 }
            }
        }
    }
}

extension ReaderModel {
    func libraryFolderName(_ url: URL) -> String {
        if url.pathComponents == cloud.inboxConnection?.inbox.pathComponents { return "Inbox · iCloud Drive" }
        if url.pathComponents == inboxDirectory.pathComponents { return "Inbox · On This Mac" }
        return url.lastPathComponent
    }
}

struct LibraryHeading: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 6)
            .accessibilityAddTraits(.isHeader)
    }
}

struct LibraryFileLabel<Detail: View>: View {
    let name: String
    var folder = false
    @ViewBuilder var detail: () -> Detail

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Group {
                if folder { Image(systemName: "folder").foregroundStyle(.secondary).accessibilityHidden(true) }
                else { FileIcon(name: name, kind: nil) }
            }.font(.system(size: 14)).frame(width: 16).padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                Text(name)
                    .font(.system(size: WorkspaceStyle.navigationTextSize, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(2).truncationMode(.middle)
                detail().font(.system(size: 11)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(8)
        .contentShape(Rectangle())
    }
}
