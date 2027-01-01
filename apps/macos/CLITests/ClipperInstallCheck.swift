import Foundation

@main
struct ClipperInstallCheck {
    static func main() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: "folio-clipper-install-check-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? files.removeItem(at: root) }

        let home = root.appending(path: "home", directoryHint: .isDirectory)
        try files.createDirectory(at: home, withIntermediateDirectories: true)

        let incompleteApp = root.appending(path: "Incomplete/Folio.app", directoryHint: .isDirectory)
        try files.createDirectory(at: incompleteApp, withIntermediateDirectories: true)
        precondition(inspectClipperStatus(for: incompleteApp, home: home).state == .unavailable)
        precondition((try? registerClipperHost(for: incompleteApp, home: home)) == nil)

        let primaryApp = try makeMockApp(at: root.appending(path: "Primary/Folio.app", directoryHint: .isDirectory))
        let secondaryApp = try makeMockApp(at: root.appending(path: "Secondary/Folio Preview.app", directoryHint: .isDirectory))

        let initial = inspectClipperStatus(for: primaryApp, home: home)
        precondition(initial.state == .notInstalled)

        let installed = try registerClipperHost(for: primaryApp, home: home)
        precondition(installed.state == .connected)
        precondition(files.fileExists(atPath: installed.manifestURL.path))

        let rawManifest = try JSONSerialization.jsonObject(with: Data(contentsOf: installed.manifestURL)) as? [String: Any]
        precondition(rawManifest?["name"] as? String == clipperHostName)
        precondition(rawManifest?["type"] as? String == "stdio")
        precondition(rawManifest?["path"] as? String == primaryApp.appending(path: "Contents/Helpers/folio-clipper").path)
        precondition((rawManifest?["allowed_origins"] as? [String])?.contains(clipperExtensionOrigin) == true)

        // Second app detects manifest points to primaryApp, then switches cleanly.
        let otherStatus = inspectClipperStatus(for: secondaryApp, home: home)
        precondition(otherStatus.state == .pointsToOtherApp(primaryApp.appending(path: "Contents/Helpers/folio-clipper").path))
        let switched = try registerClipperHost(for: secondaryApp, home: home)
        precondition(switched.state == .connected)
        precondition(inspectClipperStatus(for: primaryApp, home: home).state
            == .pointsToOtherApp(secondaryApp.appending(path: "Contents/Helpers/folio-clipper").path))

        // Corrupted or incomplete manifests report invalidManifest and can be repaired.
        try Data("not json".utf8).write(to: installed.manifestURL)
        precondition(inspectClipperStatus(for: primaryApp, home: home).state == .invalidManifest)
        try Data("{\"name\":\"org.popomore.folio.clipper\",\"type\":\"stdio\",\"path\":\"/tmp/x\",\"allowed_origins\":[]}".utf8)
            .write(to: installed.manifestURL)
        precondition(inspectClipperStatus(for: primaryApp, home: home).state == .invalidManifest)
        let repaired = try registerClipperHost(for: primaryApp, home: home)
        precondition(repaired.state == .connected)

        // Uninstall removes the manifest file and is idempotent.
        let removed = try uninstallClipperHost(for: primaryApp, home: home)
        precondition(removed.state == .notInstalled)
        precondition(!files.fileExists(atPath: removed.manifestURL.path))
        let removedAgain = try uninstallClipperHost(for: primaryApp, home: home)
        precondition(removedAgain.state == .notInstalled)

        print("Verified Clipper manifest inspection, install, switch, repair, and uninstall.")
    }

    private static func makeMockApp(at app: URL) throws -> URL {
        let files = FileManager.default
        let host = app.appending(path: "Contents/Helpers/folio-clipper")
        let extensionManifest = app.appending(path: "Contents/Resources/Chrome/manifest.json")
        try files.createDirectory(at: host.deletingLastPathComponent(), withIntermediateDirectories: true)
        try files.createDirectory(at: extensionManifest.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: host)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: host.path)
        try Data("{}".utf8).write(to: extensionManifest)
        return app
    }
}
