import Darwin
import Foundation
#if FOLIO_TESTFLIGHT
import AppKit
#endif

let folioCommandDirectory = FileManager.default.homeDirectoryForCurrentUser
    .appending(path: ".local/bin", directoryHint: .isDirectory)

func installFolioCommand(in app: URL, directory: URL = folioCommandDirectory) throws -> URL {
    let launcher = app.appending(path: "Contents/Resources/folio")
    let tool = FileManager.default.isExecutableFile(atPath: launcher.path)
        ? launcher : app.appending(path: "Contents/Helpers/folio")
    guard FileManager.default.isExecutableFile(atPath: tool.path) else {
        throw CocoaError(.fileNoSuchFile, userInfo: [
            NSLocalizedDescriptionKey: "This copy of Folio is missing the command line tool. Reinstall Folio."
        ])
    }
    return try installFolioCommand(tool, in: directory)
}

#if FOLIO_TESTFLIGHT
@MainActor
func chooseCommandDirectory() -> URL? {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.canCreateDirectories = true
    panel.showsHiddenFiles = true
    panel.prompt = "Install"
    panel.message = "Choose a folder on your PATH, such as ~/.local/bin, to install the folio command."
    if let home = NSHomeDirectoryForUser(NSUserName()) {
        panel.directoryURL = URL(fileURLWithPath: home).appending(path: ".local/bin", directoryHint: .isDirectory)
    }
    return panel.runModal() == .OK ? panel.url : nil
}
#endif

func installFolioCommand(_ executable: URL, in directory: URL) throws -> URL {
    let files = FileManager.default
    let tool = executable.resolvingSymlinksInPath()
    let link = directory.appending(path: "folio")
    try files.createDirectory(at: directory, withIntermediateDirectories: true)

    let directoryFD = Darwin.open(directory.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
    guard directoryFD >= 0 else { throw systemError() }
    defer { _ = Darwin.close(directoryFD) }
    guard flock(directoryFD, LOCK_EX) == 0 else { throw systemError() }

    do {
        try files.createSymbolicLink(at: link, withDestinationURL: tool)
        return link
    } catch {
        guard let destination = try? files.destinationOfSymbolicLink(atPath: link.path) else {
            if files.fileExists(atPath: link.path) { throw existingCommand(at: link) }
            throw error
        }

        let target = URL(fileURLWithPath: destination, relativeTo: directory).standardizedFileURL
        if target.resolvingSymlinksInPath().path == tool.path { return link }
        guard isMissingFolioCommand(at: target) else { throw existingCommand(at: link) }

        // Prepare the new link on the same volume before replacing the broken one.
        let staging = directory.appending(path: ".folio-install-\(UUID().uuidString)", directoryHint: .isDirectory)
        try files.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: staging) }
        let replacement = staging.appending(path: "folio")
        try files.createSymbolicLink(at: replacement, withDestinationURL: tool)
        guard (try? files.destinationOfSymbolicLink(atPath: link.path)) == destination else {
            throw existingCommand(at: link)
        }
        guard Darwin.rename(replacement.path, link.path) == 0 else { throw systemError() }
        return link
    }
}

private func isMissingFolioCommand(at target: URL) -> Bool {
    let app = target.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    guard app.pathExtension.lowercased() == "app",
          ["Contents/Helpers/folio", "Contents/Resources/folio"].contains(where: {
              app.appending(path: $0).path == target.path
          }) else { return false }
    return Darwin.access(target.path, F_OK) == -1 && errno == ENOENT
}

private func existingCommand(at link: URL) -> CocoaError {
    CocoaError(.fileWriteFileExists, userInfo: [
        NSLocalizedDescriptionKey: "\(link.path) already points to another command or contains a file. Move it before installing Folio."
    ])
}

private func systemError() -> POSIXError {
    POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
}
