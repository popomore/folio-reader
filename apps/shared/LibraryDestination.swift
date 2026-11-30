enum LibraryDestination: String, CaseIterable, Identifiable, Sendable {
    case recent, folders, iCloud
    var id: String { rawValue }
    var title: String {
        switch self {
        case .recent: "Recent"
        case .folders: "Folders"
        case .iCloud: "iCloud"
        }
    }
    var icon: String {
        switch self {
        case .recent: "clock"
        case .folders: "folder"
        case .iCloud: "icloud"
        }
    }
}
