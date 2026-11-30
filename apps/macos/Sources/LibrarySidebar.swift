import SwiftUI

struct LibrarySidebar: View {
    @ObservedObject var model: ReaderModel
    let width: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 2) {
                ForEach(LibraryDestination.allCases) { destination in
                    Button { model.libraryDestination = destination } label: {
                        Label(destination.title, systemImage: destination.icon)
                            .font(.system(size: WorkspaceStyle.navigationTextSize))
                            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                            .padding(.horizontal, 8)
                    }
                    .buttonStyle(WorkspaceButton(selected: model.libraryDestination == destination))
                    .accessibilityAddTraits(model.libraryDestination == destination ? .isSelected : [])
                    .accessibilityIdentifier("library-\(destination.rawValue)")
                }
            }.padding(6)
            WorkspaceRule()
            switch model.libraryDestination {
            case .folders: FolderSidebar(model: model, width: width)
            case .recent: recent
            case .iCloud: CloudSidebar(cloud: model.cloud) { item in Task { await model.openCloud(item) } }
            }
        }
        .background(WorkspaceStyle.surface)
    }

    private var recent: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Recently Read").font(.callout.weight(.semibold)).padding(.horizontal, 12).workspaceHeader()
            if model.recent.isEmpty {
                Text("Files you open will appear here.").font(.callout).foregroundStyle(.secondary).padding(12)
            }
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(model.recent, id: \.self) { location in
                        Button { model.open(location) } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Label(location.name, systemImage: "doc.text").lineLimit(1).truncationMode(.middle)
                                Text(location.root.lastPathComponent).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .font(.system(size: WorkspaceStyle.navigationTextSize))
                            .frame(maxWidth: .infinity, alignment: .leading).padding(8)
                        }
                        .buttonStyle(WorkspaceButton(selected: model.active?.location == location))
                        .help(location.displayPath)
                    }
                }.padding(.horizontal, 6)
            }
        }
    }
}

private struct CloudSidebar: View {
    @Bindable var cloud: CloudLibrary
    let open: (CloudItem) -> Void
    @State private var managing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("iCloud").font(.callout.weight(.semibold))
                Spacer()
                Button("Refresh iCloud", systemImage: "arrow.clockwise") { Task { await cloud.refresh() } }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).disabled(cloud.refreshing)
            }.padding(.horizontal, 12).workspaceHeader()
            if !cloud.available {
                Text(cloud.error ?? "Sign in to iCloud and enable iCloud Drive to read across devices.")
                    .font(.callout).foregroundStyle(.secondary).padding(12)
            } else if cloud.continuing.isEmpty {
                Text("Send a document to iCloud from its reading actions to add it here.")
                    .font(.callout).foregroundStyle(.secondary).padding(12)
            }
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(cloud.continuing) { item in
                        Button { open(item) } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Label(item.name, systemImage: item.folderCopy ? "folder" : "doc.text").lineLimit(2)
                                Text(cloud.uploading(item) ? "Uploading to iCloud…" : "From \(item.sourceDevice)")
                                    .font(.caption).foregroundStyle(.secondary)
                                if let error = cloud.itemErrors[item.id] { Text(error).font(.caption).foregroundStyle(.secondary) }
                            }.font(.system(size: WorkspaceStyle.navigationTextSize))
                                .frame(maxWidth: .infinity, alignment: .leading).padding(8)
                        }
                        .buttonStyle(WorkspaceButton())
                        .disabled(cloud.uploading(item))
                        .accessibilityIdentifier("icloud-\(item.name)")
                    }
                }.padding(.horizontal, 6)
            }
            WorkspaceRule()
            Button("Manage Reading Copies", systemImage: "externaldrive.badge.icloud") { managing = true }
                .font(.callout).buttonStyle(.borderless).padding(12)
        }
        .sheet(isPresented: $managing) {
            NavigationStack {
                CloudCopyManager(cloud: cloud)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { managing = false } } }
            }.frame(minWidth: 560, minHeight: 480)
        }
    }
}
