import SwiftUI

enum RecentPeriod: String, CaseIterable {
    case today = "Today"
    case yesterday = "Yesterday"
    case earlier = "Earlier"

    init(opened: Date, now: Date, calendar: Calendar) {
        let day = calendar.startOfDay(for: opened)
        let today = calendar.startOfDay(for: now)
        switch calendar.dateComponents([.day], from: day, to: today).day {
        case 0: self = .today
        case 1: self = .yesterday
        default: self = .earlier
        }
    }
}

struct RecentList: View {
    @Environment(LibraryStore.self) private var library
    @Environment(CloudLibrary.self) private var cloud
    @Environment(\.calendar) private var calendar
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .largeTitle) private var headingSize: CGFloat = 36
    @State private var query = ""
    @FocusState private var searching: Bool
    @State private var now = Date()

    let entries: [RecentFile]
    let selected: FileSelection?
    let opening: Bool
    let open: (RecentFile) -> Void
    let browse: () -> Void

    private struct Row: Identifiable {
        let entry: RecentFile
        let name: String
        let source: String
        let folder: SavedFolder?
        let item: CloudItem?
        let webClip: Bool

        var id: String { entry.id }
    }

    private var groups: [RecentPeriod: [Row]] {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = entries.compactMap { entry -> Row? in
            let loose = library.looseFiles.first { $0.folderID == entry.folderID && $0.path == entry.path }
            let folder = library.folders.first { $0.id == entry.folderID }
            let item = entry.cloud.flatMap { cloud.item($0.id) }
            let name = loose?.name ?? entry.name
            let source = item.map { cloud.description($0) } ?? folder?.name ?? "On This Device"
            guard search.isEmpty || [name, entry.name, source].contains(where: { $0.localizedStandardContains(search) })
            else { return nil }
            return Row(entry: entry, name: name, source: source, folder: folder,
                       item: item, webClip: loose?.webURL != nil)
        }
        return Dictionary(grouping: matches) { RecentPeriod(opened: $0.entry.opened, now: now, calendar: calendar) }
    }

    var body: some View {
        let groups = groups
        List {
            VStack(alignment: .leading, spacing: 16) {
                Text("Recently Read")
                    .font(.system(size: headingSize, weight: .bold, design: .serif))
                    .foregroundStyle(FolioPalette.ink)
                    .accessibilityAddTraits(.isHeader)
                if !entries.isEmpty || !query.isEmpty {
                    FolioSearchField(prompt: "Search recent", query: $query, focus: $searching)
                }
            }
            .listRowInsets(EdgeInsets(top: 2, leading: 20, bottom: 0, trailing: 20))
            .listRowBackground(FolioPalette.paper)
            .listRowSeparator(.hidden)

            if groups.isEmpty {
                emptyState
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            ForEach(RecentPeriod.allCases, id: \.self) { period in
                if let rows = groups[period] {
                    Section {
                        ForEach(rows) { row in
                            recentButton(row, period: period)
                        }
                    } header: {
                        Text(period.rawValue.uppercased())
                            .font(.caption.weight(.bold))
                            .tracking(1.5)
                            .foregroundStyle(FolioPalette.secondaryInk)
                            .accessibilityAddTraits(.isHeader)
                    }
                    .listSectionSeparator(.hidden)
                }
            }
        }
        .listStyle(.plain)
        .listSectionSpacing(.compact)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.immediately)
        .background(FolioPalette.paper)
        .onAppear { now = Date() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            now = Date()
        }
    }

    private func recentButton(_ row: Row, period: RecentPeriod) -> some View {
        let entry = row.entry
        let active = selected?.folder.id == entry.folderID && selected?.path == entry.path &&
            selected?.historyItem?.identity == entry.cloud
        let date = period == .earlier
            ? entry.opened.formatted(date: .abbreviated, time: .omitted)
            : entry.opened.formatted(date: .omitted, time: .shortened)
        return Button {
            searching = false
            open(entry)
        } label: {
            HStack(spacing: 15) {
                FolioFileIcon(name: entry.name, kind: nil, isWebClip: row.webClip, style: .badge)
                VStack(alignment: .leading, spacing: 4) {
                    Text(row.name)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(active ? FolioPalette.accent : FolioPalette.ink)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                        .truncationMode(.middle)
                    Text("\(row.source) · \(date)")
                        .font(.subheadline)
                        .foregroundStyle(FolioPalette.secondaryInk)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    if let item = row.item, let status = cloud.status(item) {
                        Text(status).font(.caption).foregroundStyle(FolioPalette.secondaryInk)
                    }
                }
                Spacer(minLength: 0)
                RecentStorageIcon(folder: row.folder, item: row.item, managed: entry.account != nil)
            }
            .frame(minHeight: 70)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets(top: 2, leading: 20, bottom: 2, trailing: 20))
        .listRowBackground(active ? FolioPalette.selection : FolioPalette.paper)
        .listRowSeparatorTint(FolioPalette.line)
        .accessibilityIdentifier("recent-\(entry.name)")
        .accessibilityAddTraits(active ? .isSelected : [])
        .disabled(opening)
    }

    @ViewBuilder
    private var emptyState: some View {
        if entries.isEmpty {
            FolioEmptyState("Nothing Read Yet", systemImage: "clock",
                            description: "Files opened on this device appear here, whatever their source.") {
                Button("Browse Files", systemImage: "folder", action: browse)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
            }
        } else {
            FolioEmptyState("No Matching Files", systemImage: "magnifyingglass",
                            description: "Try another name or source.")
        }
    }
}

private struct RecentStorageIcon: View {
    let folder: SavedFolder?
    let item: CloudItem?
    let managed: Bool
    @State private var source: LibrarySource?

    var body: some View {
        ZStack {
            if item?.storage == .copy {
                Image(systemName: "person.2").accessibilityLabel("Shared reading copy")
            } else if item != nil || managed || source == .iCloud {
                Image(systemName: "icloud").accessibilityLabel("iCloud Drive")
            } else if source == .local {
                Image(systemName: UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone")
                    .accessibilityLabel("On This Device")
            } else {
                Image(systemName: "folder").accessibilityLabel("Folder")
            }
        }
        .font(.body)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .foregroundStyle(FolioPalette.secondaryInk)
        .frame(width: 24)
        .task(id: folder) {
            guard item == nil, !managed, let folder else { return }
            // Resolving a Files bookmark may contact the file provider.
            let resolved = await Task.detached(priority: .utility) { () -> LibrarySource? in
                guard let url = try? FolderAccess.bookmarkLocation(folder) else { return nil }
                return LibraryLocation.source(url)
            }.value
            if !Task.isCancelled { source = resolved }
        }
    }
}
