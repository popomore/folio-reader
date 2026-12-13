import SwiftUI

struct LibrarySidebar: View {
    @ObservedObject var model: ReaderModel
    let width: CGFloat
    @State private var creating = false
    @State private var name = ""
    @State private var managing = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                ForEach(LibraryDestination.allCases) { destination in
                    let selected = model.libraryDestination == destination
                    Button { model.libraryDestination = destination } label: {
                        VStack(spacing: 4) {
                            Image(systemName: destination.icon)
                                .font(.system(size: 15, weight: .medium))
                                .frame(height: 17)
                            if width >= 160 {
                                Text(destination.title).font(.system(size: 11, weight: selected ? .semibold : .medium))
                            }
                        }
                        .foregroundStyle(selected ? Color.accentColor : WorkspaceStyle.secondaryText)
                        .frame(maxWidth: .infinity, minHeight: width >= 160 ? 46 : 30)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(WorkspaceButton(selected: selected))
                    .help(destination.title)
                    .accessibilityLabel(destination.title)
                    .accessibilityAddTraits(model.libraryDestination == destination ? .isSelected : [])
                    .accessibilityIdentifier("library-\(destination.rawValue)")
                }
            }.padding(8)
            WorkspaceRule()
            switch model.libraryDestination {
            case .inbox: InboxSidebar(model: model, width: width)
            case .files: FolderSidebar(model: model, width: width, creating: $creating)
            case .recent: recent
            }
            WorkspaceRule()
            Button { managing = true } label: {
                HStack(spacing: 7) {
                    Image(systemName: "externaldrive.badge.icloud").frame(width: 16)
                    Text("Reading Copies").lineLimit(1)
                    Spacer(minLength: 0)
                    if width >= 180 { Image(systemName: "chevron.right").font(.caption2) }
                }
                .font(.system(size: width >= 180 ? 12 : 11)).foregroundStyle(.secondary)
                .padding(8).contentShape(Rectangle())
            }
            .buttonStyle(WorkspaceButton())
            .accessibilityLabel("Manage Reading Copies")
            .help("Manage Reading Copies")
            .padding(6)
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

    private var recent: some View {
        VStack(alignment: .leading, spacing: 0) {
            LibraryHeading("Recently Read")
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
                            if entry.cloud == nil { Button("Keep in Files") { model.keepFile(entry.location) } }
                        }
                    }
                }.padding(.horizontal, 6)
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
