import SwiftUI

struct LibrarySidebar: View {
    @ObservedObject var model: ReaderModel
    let width: CGFloat
    @State private var managing = false

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 2) {
                ForEach(LibraryDestination.allCases) { destination in
                    Button { model.libraryDestination = destination } label: {
                        Label(destination.title, systemImage: destination.icon)
                            .font(.system(size: WorkspaceStyle.navigationTextSize))
                            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading).padding(.horizontal, 8)
                    }
                    .buttonStyle(WorkspaceButton(selected: model.libraryDestination == destination))
                    .accessibilityAddTraits(model.libraryDestination == destination ? .isSelected : [])
                    .accessibilityIdentifier("library-\(destination.rawValue)")
                }
            }.padding(6)
            WorkspaceRule()
            switch model.libraryDestination {
            case .files: FolderSidebar(model: model, width: width)
            case .recent: recent
            }
            WorkspaceRule()
            Button("Manage Reading Copies", systemImage: "externaldrive.badge.icloud") { managing = true }
                .font(.callout).buttonStyle(.borderless).padding(12)
        }
        .background(WorkspaceStyle.surface)
        .sheet(isPresented: $managing) {
            NavigationStack {
                CloudCopyManager(cloud: model.cloud)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { managing = false } } }
            }.frame(minWidth: 560, minHeight: 480)
        }
    }

    private var recent: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Recently Read").font(.callout.weight(.semibold)).padding(.horizontal, 12).workspaceHeader()
            if model.visibleRecent.isEmpty {
                Text("Files opened on this Mac appear here, whatever their source.").font(.callout).foregroundStyle(.secondary).padding(12)
            }
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(model.visibleRecent, id: \.self) { entry in
                        Button { model.openRecent(entry) } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Label(entry.name, systemImage: "doc.text").lineLimit(1).truncationMode(.middle)
                                if let identity = entry.cloud, let item = model.cloud.item(identity.id) {
                                    Text(model.cloud.description(item)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                    if let status = model.cloud.status(item) { Text(status).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                                } else {
                                    Text(entry.location.root.lastPathComponent).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }.font(.system(size: WorkspaceStyle.navigationTextSize))
                                .frame(maxWidth: .infinity, alignment: .leading).padding(8)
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
