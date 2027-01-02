import Foundation
import SwiftUI

enum LibrarySource: String, CaseIterable, Identifiable, Sendable {
    case all, local, iCloud, webClip
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: "All Sources"
        case .local: "On This Device"
        case .iCloud: "iCloud Drive"
        case .webClip: "Web Clips"
        }
    }
}

struct LibraryFilter: Equatable, Sendable {
    var source: LibrarySource = .all
    var downloadedOnly = false
    var query = ""
    var searchText: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    var active: Bool { source != .all || downloadedOnly || !searchText.isEmpty }
    var title: String { source == .all ? (downloadedOnly ? "Downloaded" : "Filter") : source.title }

    func includes(_ source: LibrarySource, downloaded: Bool, name: String) -> Bool {
        (self.source == .all || self.source == source) && (!downloadedOnly || downloaded) &&
            (searchText.isEmpty || name.localizedStandardContains(searchText))
    }
}

struct LibraryFilterMenu: View {
    @Binding var filter: LibraryFilter
    var body: some View {
        Menu {
            Picker("Source", selection: $filter.source) {
                #if os(macOS)
                ForEach([LibrarySource.all, .local, .iCloud]) { source in Text(source.title).tag(source) }
                #else
                ForEach(LibrarySource.allCases) { source in Text(source.title).tag(source) }
                #endif
            }
            Toggle("Downloaded Only", isOn: $filter.downloadedOnly)
            if filter.active { Button("Clear Filters") { filter = LibraryFilter() } }
        } label: {
            Label(filter.title, systemImage: filter.active ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
        }
        .accessibilityIdentifier("filter-files")
        .accessibilityValue(filter.source.title + (filter.downloadedOnly ? ", downloaded only" : ""))
    }
}

enum LibraryLocation {
    static func source(_ url: URL) -> LibrarySource {
        FileManager.default.isUbiquitousItem(at: url) ? .iCloud : .local
    }
    static func downloaded(_ url: URL) -> Bool {
        var url = url
        url.removeAllCachedResourceValues()
        guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]) else { return false }
        if values.isUbiquitousItem != true { return FileManager.default.fileExists(atPath: url.path) }
        // A directory's own provider state does not establish that all its children are offline.
        return values.isDirectory != true && values.ubiquitousItemDownloadingStatus == .current
    }
}
