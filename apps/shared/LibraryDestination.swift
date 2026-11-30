enum LibraryDestination: String, CaseIterable, Identifiable, Sendable {
    case recent, files
    var id: String { rawValue }
    var title: String {
        switch self {
        case .recent: "Recent"
        case .files: "Files"
        }
    }
    var icon: String {
        switch self {
        case .recent: "clock"
        case .files: "folder"
        }
    }
}
