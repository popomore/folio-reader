import SwiftUI

enum SharedScope: String, CaseIterable, Identifiable {
    case all = "All", sent = "Sent", received = "Received"
    var id: String { rawValue }
}

struct SharedLibrary: View {
    @Bindable var cloud: CloudLibrary
    let opening: UUID?
    #if os(macOS)
    var selected: UUID? = nil
    #endif
    let open: (CloudItem) -> Void
    let cancel: () -> Void
    let copy: (CloudItem) -> Void
    let manage: () -> Void
    @State private var scope: SharedScope = .all
    @State private var deleting: [CloudItem] = []
    @State private var query = ""

    private var items: [CloudItem] {
        cloud.sharedItems.filter { item in
            (scope == .all || cloud.sentHere(item) == (scope == .sent)) &&
            (query.isEmpty || [item.libraryName, item.name, item.sourceDevice].contains { $0.localizedStandardContains(query) })
        }
    }

    var body: some View {
        let visible = items
        VStack(spacing: 6) {
            #if os(macOS)
            ViewThatFits(in: .horizontal) {
                picker.pickerStyle(.segmented).controlSize(.small).fixedSize()
                picker.pickerStyle(.menu)
            }.padding(.horizontal, 8)
            #else
            ViewThatFits(in: .horizontal) {
                picker.pickerStyle(.segmented).fixedSize(horizontal: true, vertical: false)
                picker.pickerStyle(.menu)
            }.padding(.horizontal, 8)
            #endif
            #if os(macOS)
            ScrollView {
                LazyVStack(spacing: 2) { rows(visible) }.padding(.horizontal, 6)
            }
            #else
            List { rows(visible) }
                .listStyle(.plain)
                .searchable(text: $query, prompt: "Search Shared")
                .refreshable { await cloud.refresh() }
            #endif
            Button("Manage Reading Copies", systemImage: "externaldrive.badge.icloud", action: manage)
                .accessibilityIdentifier("manage-shared-copies")
                .buttonStyle(.borderless).font(.callout).padding(.bottom, 8)
        }
        .alert("Stop sharing \(deleting.first?.libraryName ?? "this copy")?",
               isPresented: Binding(get: { !deleting.isEmpty }, set: { if !$0 { deleting = [] } }),
               presenting: deleting) { copies in
            Button("Stop Sharing", role: .destructive) { Task { await cloud.delete(copies) } }
            Button("Cancel", role: .cancel) {}
        } message: { copies in
            Text("All shared versions (\(copies.count)) and their included assets will be removed from all devices. Originals and files copied to local folders stay in place.")
        }
    }

    private var picker: some View {
        Picker("Shared", selection: $scope) {
            ForEach(SharedScope.allCases) { scope in Text(scope.rawValue).tag(scope) }
        }.labelsHidden().accessibilityLabel("Filter Shared")
    }

    @ViewBuilder
    private func rows(_ items: [CloudItem]) -> some View {
        if items.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "icloud").font(.title2)
                Text(query.isEmpty ? (scope == .received ? "Nothing Received Yet" : "Nothing Shared Yet") : "No Matching Files").font(.headline)
                Text(cloud.error ?? (!query.isEmpty ? "Try another name or device." : scope == .received ?
                     "Choose Read on Other Devices on another device." : "Choose Read on Other Devices to share a file through iCloud."))
                    .font(.callout).foregroundStyle(.secondary)
                Button("Refresh") { Task { await cloud.refresh() } }.disabled(cloud.refreshing)
            }.multilineTextAlignment(.center).padding(12)
        }
        ForEach(items) { item in
            HStack(alignment: .top, spacing: 4) {
                Button { open(item) } label: {
                    #if os(macOS)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 7) {
                            Image(systemName: item.folderCopy ? "folder" : "doc.text")
                                .foregroundStyle(.secondary).frame(width: 16)
                            Text(item.libraryName).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 0)
                            if let badge = cloud.sharedBadge(item) {
                                Text(badge).font(.caption.weight(.medium)).foregroundStyle(Color.accentColor).fixedSize()
                            }
                        }.frame(height: 27)
                        if let status = cloud.status(item, includeAvailability: false) {
                            Text(status).font(.caption).foregroundStyle(.secondary).padding(.leading, 23)
                        }
                    }
                    .padding(.horizontal, 8).contentShape(Rectangle())
                    #else
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: item.folderCopy ? "folder" : "doc.text").foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.libraryName).fontWeight(.medium).lineLimit(2).truncationMode(.middle)
                            Text(item.sourceDevice).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            HStack(spacing: 4) {
                                if let badge = cloud.sharedBadge(item) {
                                    Text(badge).fontWeight(.semibold).foregroundStyle(Color.accentColor)
                                }
                                Text(item.created, format: .relative(presentation: .numeric, unitsStyle: .abbreviated)).foregroundStyle(.secondary)
                            }.font(.caption)
                            if let status = cloud.status(item, includeAvailability: false) {
                                Text(status).font(.caption).foregroundStyle(.secondary)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.vertical, 7).padding(.leading, 6).contentShape(Rectangle())
                    #endif
                }
                #if os(macOS)
                .buttonStyle(WorkspaceButton(selected: selected == item.id))
                .help("\(item.sourceDevice) · \(item.created.formatted())")
                .accessibilityValue(item.sourceDevice)
                #else
                .buttonStyle(.plain)
                #endif
                .accessibilityIdentifier("icloud-\(item.name)")
                .disabled(cloud.uploading(item) || opening != nil)
                .contextMenu { actions(item) }
                if opening == item.id {
                    Button("Cancel Download", systemImage: "xmark.circle", action: cancel).labelStyle(.iconOnly)
                } else {
                    Menu { actions(item) } label: {
                        Label("Actions for \(item.libraryName)", systemImage: "ellipsis")
                            .labelStyle(.iconOnly).frame(minWidth: 24, minHeight: 28)
                    }
                    #if os(macOS)
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().frame(height: 27)
                    #else
                    .frame(minWidth: 44, minHeight: 44)
                    #endif
                    .accessibilityLabel("Actions for \(item.libraryName)")
                }
            }
        }
    }

    @ViewBuilder
    private func actions(_ item: CloudItem) -> some View {
        Button("Open", systemImage: "book") { open(item) }.disabled(cloud.uploading(item) || opening != nil)
        Button("Copy to Local Folder", systemImage: "doc.on.doc") { copy(item) }
            .disabled(cloud.needsFolder(item) || cloud.uploading(item) || opening != nil)
        if item.storage == .copy {
            if cloud.downloaded(item) { Button("Remove Download") { Task { await cloud.removeDownload(item) } } }
            if cloud.sentHere(item) {
                Button("Stop Sharing…", role: .destructive) { deleting = [item] + cloud.sentCopies(item).filter { $0.id != item.id } }
                    .disabled(!cloud.canDelete(item) || !cloud.sentCopies(item).allSatisfy { cloud.canDelete($0) })
            }
        }
    }
}

struct SharedUpdateNotice: View {
    let item: CloudItem
    let open: () -> Void
    @State private var dismissed: UUID?

    var body: some View {
        if dismissed != item.id {
            HStack {
                Text("New version from \(item.sourceDevice)").font(.callout)
                Spacer()
                Button("Update and Continue", action: open)
                Button("Later") { dismissed = item.id }
            }.padding(8).background(.bar)
        }
    }
}
