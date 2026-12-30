import Foundation

func installClipper(_ app: URL) throws {
    let files = FileManager.default
    let host = app.appending(path: "Contents/Helpers/folio-clipper")
    let extensionDirectory = app.appending(path: "Contents/Resources/Chrome")
    guard files.isExecutableFile(atPath: host.path),
          files.fileExists(atPath: extensionDirectory.appending(path: "manifest.json").path) else {
        throw CocoaError(.fileNoSuchFile)
    }
    let name = "org.popomore.folio.clipper"
    let manifest: [String: Any] = [
        "name": name,
        "description": "Save web clips to the local Folio Inbox",
        "path": host.path,
        "type": "stdio",
        "allowed_origins": ["chrome-extension://pfcanjgpafikopfehjocidfedmnhfgmh/"]
    ]
    let directory = files.homeDirectoryForCurrentUser
        .appending(path: "Library/Application Support/Google/Chrome/NativeMessagingHosts")
    try files.createDirectory(at: directory, withIntermediateDirectories: true)
    let destination = directory.appending(path: name + ".json")
    try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted]).write(to: destination, options: .atomic)
    print("In chrome://extensions, enable Developer mode and choose Load unpacked.")
    print("Select \(extensionDirectory.path)")
}
