import Foundation

let clipperHostName = "org.popomore.folio.clipper"
let clipperExtensionOrigin = "chrome-extension://pfcanjgpafikopfehjocidfedmnhfgmh/"

struct ClipperStatus: Equatable, Sendable {
    enum State: Equatable, Sendable {
        case unavailable
        case notInstalled
        case connected
        case pointsToOtherApp(String)
        case invalidManifest
    }

    let state: State
    let manifestURL: URL
    let hostURL: URL
    let extensionURL: URL
}

func clipperManifestDirectory(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
    home.appending(path: "Library/Application Support/Google/Chrome/NativeMessagingHosts", directoryHint: .isDirectory)
}

func clipperManifestURL(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
    clipperManifestDirectory(home: home).appending(path: clipperHostName + ".json")
}

func inspectClipperStatus(for app: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> ClipperStatus {
    let files = FileManager.default
    let host = app.appending(path: "Contents/Helpers/folio-clipper")
    let extensionDirectory = app.appending(path: "Contents/Resources/Chrome", directoryHint: .isDirectory)
    let manifestURL = clipperManifestURL(home: home)

    guard files.isExecutableFile(atPath: host.path),
          files.fileExists(atPath: extensionDirectory.appending(path: "manifest.json").path) else {
        return ClipperStatus(state: .unavailable, manifestURL: manifestURL, hostURL: host, extensionURL: extensionDirectory)
    }

    guard files.fileExists(atPath: manifestURL.path) else {
        return ClipperStatus(state: .notInstalled, manifestURL: manifestURL, hostURL: host, extensionURL: extensionDirectory)
    }

    guard let data = try? Data(contentsOf: manifestURL),
          let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let name = object["name"] as? String, name == clipperHostName,
          let type = object["type"] as? String, type == "stdio",
          let origins = object["allowed_origins"] as? [String], origins.contains(clipperExtensionOrigin),
          let registeredPath = object["path"] as? String, !registeredPath.isEmpty else {
        return ClipperStatus(state: .invalidManifest, manifestURL: manifestURL, hostURL: host, extensionURL: extensionDirectory)
    }

    let expectedPath = host.resolvingSymlinksInPath().path
    let actualPath = URL(fileURLWithPath: registeredPath).resolvingSymlinksInPath().path
    let state: ClipperStatus.State = actualPath == expectedPath ? .connected : .pointsToOtherApp(registeredPath)
    return ClipperStatus(state: state, manifestURL: manifestURL, hostURL: host, extensionURL: extensionDirectory)
}

@discardableResult
func registerClipperHost(for app: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> ClipperStatus {
    let files = FileManager.default
    let host = app.appending(path: "Contents/Helpers/folio-clipper")
    let extensionDirectory = app.appending(path: "Contents/Resources/Chrome", directoryHint: .isDirectory)
    guard files.isExecutableFile(atPath: host.path),
          files.fileExists(atPath: extensionDirectory.appending(path: "manifest.json").path) else {
        throw CocoaError(.fileNoSuchFile, userInfo: [
            NSLocalizedDescriptionKey: "This copy of Folio does not include the Chrome Clipper helper. Reinstall Folio."
        ])
    }
    let manifest: [String: Any] = [
        "name": clipperHostName,
        "description": "Save web clips to the local Folio Inbox",
        "path": host.path,
        "type": "stdio",
        "allowed_origins": [clipperExtensionOrigin]
    ]
    let directory = clipperManifestDirectory(home: home)
    try files.createDirectory(at: directory, withIntermediateDirectories: true)
    let destination = clipperManifestURL(home: home)
    try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys]).write(to: destination, options: .atomic)
    return inspectClipperStatus(for: app, home: home)
}

@discardableResult
func uninstallClipperHost(for app: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> ClipperStatus {
    let files = FileManager.default
    let destination = clipperManifestURL(home: home)
    if let values = try? destination.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
       values.isRegularFile == true || values.isSymbolicLink == true {
        try files.removeItem(at: destination)
    } else if files.fileExists(atPath: destination.path) {
        throw CocoaError(.fileWriteUnknown, userInfo: [
            NSLocalizedDescriptionKey: "Expected a manifest file at \(destination.path)."
        ])
    }
    return inspectClipperStatus(for: app, home: home)
}

func installClipper(_ app: URL) throws {
    let status = try registerClipperHost(for: app)
    print("In chrome://extensions, enable Developer mode and choose Load unpacked.")
    print("Select \(status.extensionURL.path)")
}
