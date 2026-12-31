enum LibraryDestination: String, CaseIterable, Identifiable, Sendable {
    case inbox, files
    var id: String { rawValue }
    var title: String {
        switch self {
        case .inbox: "Inbox"
        case .files: "Files"
        }
    }
    var icon: String {
        switch self {
        case .inbox: "tray"
        case .files: "folder"
        }
    }
}
