enum LibraryDestination: String, CaseIterable, Identifiable, Sendable {
    case recent, inbox, shared, files
    var id: String { rawValue }
    var title: String {
        switch self {
        case .recent: "Recent"
        case .inbox: "Inbox"
        case .shared: "Shared"
        case .files: "Files"
        }
    }
    var icon: String {
        switch self {
        case .recent: "clock"
        case .inbox: "tray"
        case .shared: "icloud"
        case .files: "folder"
        }
    }
}
