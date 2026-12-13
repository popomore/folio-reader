enum LibraryDestination: String, CaseIterable, Identifiable, Sendable {
    case recent, inbox, files
    var id: String { rawValue }
    var title: String {
        switch self {
        case .recent: "Recent"
        case .inbox: "Inbox"
        case .files: "Files"
        }
    }
    var icon: String {
        switch self {
        case .recent: "clock"
        case .inbox: "tray"
        case .files: "folder"
        }
    }
}
