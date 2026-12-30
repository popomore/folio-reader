import AppKit

// Launch Services grants the first process access. The second process receives only paths.
@main @MainActor
final class WorkspaceAccessCheck: NSObject, NSApplicationDelegate {
    static func main() throws {
        let arguments = CommandLine.arguments
        if arguments.count == 4, arguments[1] == "--restore" {
            try check(file: URL(fileURLWithPath: arguments[2]), folder: URL(fileURLWithPath: arguments[3]))
            return
        }
        let delegate = WorkspaceAccessCheck()
        NSApplication.shared.delegate = delegate
        withExtendedLifetime(delegate) { NSApplication.shared.run() }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        let resources = urls.map { $0.resolvingSymlinksInPath().standardizedFileURL }
        let paths = Set(resources.map(\.path))
        for url in resources { WorkspaceAccess.persist(url, keeping: paths, in: .standard) }
        UserDefaults.standard.synchronize()
        exit(0)
    }

    func applicationDidFinishLaunching(_ notification: Notification) { exit(1) }

    static func check(file: URL, folder: URL) throws {
        defer { WorkspaceAccess.persist(nil, keeping: [], in: .standard) }
        let files = FileManager.default
        let parent = file.deletingLastPathComponent()
        guard !files.isReadableFile(atPath: file.path), !files.isWritableFile(atPath: folder.path),
              let reopened = Core.file(file.lastPathComponent, in: parent), reopened.path == file.path,
              let fileGrant = WorkspaceAccess.restore(reopened, from: .standard),
              let folderGrant = WorkspaceAccess.restore(folder, from: .standard) else {
            throw CoreError(message: "Expected access to the fixtures only through their security-scoped bookmarks.")
        }
        defer { withExtendedLifetime((fileGrant, folderGrant)) {} }
        let read: Document? = try Core.request("read", root: parent, path: file.lastPathComponent)
        let edit: Document? = try Core.request("read", root: folder, path: "Save.md")
        guard read?.source == "# Read\n", !files.isWritableFile(atPath: parent.path),
              files.isWritableFile(atPath: folder.path), edit?.source == "# Original\n", let revision = edit?.revision else {
            throw CoreError(message: "Expected single-file access and a separate writable folder.")
        }
        let change = ["revision": revision, "source": "# Saved\n"]
        let saved: String? = try Core.request("save", root: folder, path: "Save.md", values: change)
        guard let saved, saved != revision else { throw CoreError(message: "Expected a new revision.") }
        do {
            let _: String? = try Core.request("save", root: folder, path: "Save.md", values: change)
        } catch let failure as CoreError where failure.message.contains("changed") {
            print("Verified sandboxed file and folder restoration, reading, saving and conflict detection.")
            return
        }
        throw CoreError(message: "The original revision should conflict.")
    }
}
