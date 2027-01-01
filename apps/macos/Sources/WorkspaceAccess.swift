#if FOLIO_TESTFLIGHT
import AppKit

/// A grant lasts as long as its workspace folder or document tab.
final class WorkspaceAccess {
    private static let key = "workspaceBookmarks"
    private let url: URL

    private init(_ url: URL) { self.url = url }
    deinit { url.stopAccessingSecurityScopedResource() }

    static func persist(_ url: URL?, keeping paths: Set<String>, in defaults: UserDefaults) {
        var bookmarks = (defaults.dictionary(forKey: key) as? [String: Data] ?? [:])
            .filter { paths.contains($0.key) }
        if let url, paths.contains(url.path), let bookmark = try? url.bookmarkData(options: .withSecurityScope) {
            bookmarks[url.path] = bookmark
        }
        defaults.set(bookmarks, forKey: key)
    }

    static func restore(_ url: URL, from defaults: UserDefaults) -> WorkspaceAccess? {
        guard let data = defaults.dictionary(forKey: key)?[url.path] as? Data else { return nil }
        var stale = false
        guard let resolved = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI, .withoutMounting],
                                      relativeTo: nil, bookmarkDataIsStale: &stale),
              resolved.path == url.path, resolved.startAccessingSecurityScopedResource() else { return nil }
        let grant = WorkspaceAccess(resolved)
        if stale, var entries = defaults.dictionary(forKey: key),
           let renewed = try? resolved.bookmarkData(options: .withSecurityScope) {
            entries[url.path] = renewed
            defaults.set(entries, forKey: key)
        }
        return grant
    }

    // A rename and the temporary sibling created during save both need directory access.
    @MainActor
    static func requestFolder(_ directory: URL, forRename: Bool = false) throws -> WorkspaceAccess? {
        let panel = NSOpenPanel()
        panel.directoryURL = directory
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.prompt = forRename ? "Allow Rename" : "Allow Save"
        panel.message = forRename
            ? "Select “\(directory.lastPathComponent)” so Folio can rename the file in that folder."
            : "Select “\(directory.lastPathComponent)” so Folio can save a temporary file beside the original."
        guard panel.runModal() == .OK, let selection = panel.url else { return nil }
        let grant = WorkspaceAccess(selection)
        guard selection.resolvingSymlinksInPath().path == directory.resolvingSymlinksInPath().path else {
            throw CoreError(message: "Select the folder containing this document.")
        }
        return grant
    }
}
#endif
