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
    var compact = false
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
        VStack(spacing: 8) {
            #if os(macOS)
            ViewThatFits(in: .horizontal) {
                picker.pickerStyle(.segmented).controlSize(.small).fixedSize()
                picker.pickerStyle(.menu)
            }.padding(.horizontal, 10)
            #else
            ViewThatFits(in: .horizontal) {
                picker.pickerStyle(.segmented)
                picker.pickerStyle(.menu)
            }.padding(.horizontal, 16).padding(.top, 4)
            #endif
            #if os(macOS)
            FolioSearchField(prompt: "Search Shared", query: $query)
                .padding(.horizontal, 10)
            ScrollView {
                LazyVStack(spacing: 2) { rows(visible) }.padding(.horizontal, 6)
            }
            #else
            List { rows(visible) }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .background(FolioPalette.paper)
                .searchable(text: $query, prompt: "Search Shared")
                .refreshable { await cloud.refresh() }
            #endif
            Button("Manage Reading Copies", systemImage: "externaldrive.badge.icloud", action: manage)
                .accessibilityIdentifier("manage-shared-copies")
                .buttonStyle(.borderless)
                .font(.callout.weight(.medium))
                .foregroundStyle(FolioPalette.accent)
                .padding(.bottom, 10)
        }
        #if !os(macOS)
        .background(FolioPalette.paper)
        #endif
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
            FolioEmptyState(
                query.isEmpty ? (scope == .received ? "Nothing Received Yet" : "Nothing Shared Yet") : "No Matching Files",
                systemImage: "icloud",
                description: cloud.error ?? (!query.isEmpty ? "Try another name or device." : scope == .received ?
                     "Choose Read on Other Devices on another device." : "Choose Read on Other Devices to share a file through iCloud.")
            ) {
                Button("Refresh") { Task { await cloud.refresh() } }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(cloud.refreshing)
            }
            #if !os(macOS)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            #endif
        }
        ForEach(items) { item in
            HStack(alignment: .center, spacing: 6) {
                Button { open(item) } label: {
                    #if os(macOS)
                    HStack(spacing: compact ? 5 : 9) {
                        FolioFileIcon(name: item.libraryName, kind: nil, isDirectory: item.folderCopy,
                                      style: compact ? .compact : .badge)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.libraryName)
                                .font(.system(size: WorkspaceStyle.navigationTextSize, weight: selected == item.id ? .semibold : .medium))
                                .foregroundStyle(selected == item.id ? FolioPalette.accent : FolioPalette.ink)
                                .lineLimit(1).truncationMode(.middle)
                            if !compact {
                                Text(item.sourceDevice)
                                    .font(.system(size: WorkspaceStyle.detailTextSize))
                                    .foregroundStyle(FolioPalette.secondaryInk)
                                    .lineLimit(1).truncationMode(.middle)
                            }
                            if let status = cloud.status(item, includeAvailability: false) {
                                Text(status).font(.caption).foregroundStyle(FolioPalette.secondaryInk)
                            }
                        }
                        Spacer(minLength: 0)
                        if let badge = cloud.sharedBadge(item) {
                            FolioBadge(text: badge, prominent: true)
                        }
                    }
                    .padding(.horizontal, compact ? 5 : 9).padding(.vertical, 4)
                    .frame(minHeight: compact ? 30 : 53).contentShape(Rectangle())
                    #else
                    HStack(alignment: .center, spacing: 12) {
                        FolioFileIcon(name: item.libraryName, kind: nil, isDirectory: item.folderCopy, style: .badge)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.libraryName)
                                .font(.body.weight(.medium))
                                .foregroundStyle(FolioPalette.ink)
                                .lineLimit(2).truncationMode(.middle)
                            HStack(spacing: 6) {
                                Text(item.sourceDevice)
                                    .font(.caption)
                                    .foregroundStyle(FolioPalette.secondaryInk)
                                    .lineLimit(1)
                                Text("·")
                                    .font(.caption)
                                    .foregroundStyle(FolioPalette.secondaryInk.opacity(0.6))
                                Text(item.created, format: .relative(presentation: .numeric, unitsStyle: .abbreviated))
                                    .font(.caption)
                                    .monospacedDigit()
                                    .foregroundStyle(FolioPalette.secondaryInk)
                            }
                            if let badge = cloud.sharedBadge(item) {
                                FolioBadge(text: badge, prominent: true)
                                    .padding(.top, 1)
                            }
                            if let status = cloud.status(item, includeAvailability: false) {
                                Text(status).font(.caption).foregroundStyle(FolioPalette.secondaryInk)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.vertical, 4).contentShape(Rectangle())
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
                    Button("Cancel Download", systemImage: "xmark.circle", action: cancel)
                        .labelStyle(.iconOnly)
                        .foregroundStyle(FolioPalette.secondaryInk)
                } else {
                    Menu { actions(item) } label: {
                        Label("Actions for \(item.libraryName)", systemImage: "ellipsis")
                            .labelStyle(.iconOnly)
                            .foregroundStyle(FolioPalette.secondaryInk)
                            .frame(minWidth: 24, minHeight: 28)
                    }
                    #if os(macOS)
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().frame(height: 27)
                    #else
                    .frame(minWidth: 36, minHeight: 44)
                    #endif
                    .accessibilityLabel("Actions for \(item.libraryName)")
                }
            }
            #if !os(macOS)
            .listRowBackground(FolioPalette.paper)
            #endif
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
            HStack(spacing: 10) {
                Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                    .foregroundStyle(FolioPalette.accent)
                    .accessibilityHidden(true)
                Text("New version from \(item.sourceDevice)")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(FolioPalette.ink)
                Spacer()
                Button("Update and Continue", action: open)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                Button("Later") { dismissed = item.id }
                    .buttonStyle(.borderless)
                    .foregroundStyle(FolioPalette.secondaryInk)
                    .controlSize(.small)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(FolioPalette.surface)
            .overlay(alignment: .bottom) {
                Rectangle().fill(FolioPalette.line).frame(height: 1)
            }
        }
    }
}
