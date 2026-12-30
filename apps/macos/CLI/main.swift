import AppKit

private let help = """
Usage: folio [--app APP] [--reuse] [open] [--] [PATH ...]
       folio [--app APP] [--reuse] preview [--] [FILE]
       folio supports [--] FILE
       folio [--app APP] install
       folio [--app APP] install-clipper
       folio [--app APP] --version
       folio --help

  open      Open files or folders in the workspace. Defaults to the current directory.
  preview   Open a file in the preview window. Omit FILE to choose one in Folio.
  supports  Print the recognized type for a file, or exit 1 if unsupported.
  install   Install or repair the Folio link in ~/.local/bin.
  install-clipper
            Connect the Chrome extension to this app's local Inbox.
  --app     Use a specific Folio .app bundle. Overrides FOLIO_APP.
  --reuse   Use a running Folio process if available.
  -n, --new-instance
            Start a separate Folio process with an independent workspace (default).

Paths may be relative to the current directory. Use -- before a path starting with -.
"""

private struct Failure: Error {
    let message: String
    let status: Int32

    init(_ message: String, status: Int32 = 1) {
        self.message = message
        self.status = status
    }
}

private enum Command: String {
    case open, preview, supports, install
    case installClipper = "install-clipper"
    case version = "--version"
}

private struct BundleInfo {
    let url: URL
    let scheme: String
    let version: String

    init?(_ url: URL) {
        guard let bundle = Bundle(url: url),
              let scheme = bundle.object(forInfoDictionaryKey: "FolioPreviewScheme") as? String,
              let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              FileManager.default.isExecutableFile(atPath: url.appending(path: "Contents/MacOS/Folio").path),
              FileManager.default.isExecutableFile(atPath: url.appending(path: "Contents/Helpers/folio").path) else { return nil }
        self.url = url
        self.scheme = scheme
        self.version = version
    }
}

private func resolvePath(_ path: String) -> URL {
    let expanded = (path as NSString).expandingTildeInPath
    let directory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
    return URL(fileURLWithPath: expanded, relativeTo: directory).standardizedFileURL
}

@MainActor
private func findApp(_ explicit: String?) throws -> BundleInfo {
    if let location = explicit ?? ProcessInfo.processInfo.environment["FOLIO_APP"] {
        guard let app = BundleInfo(resolvePath(location)) else {
            throw Failure("No compatible Folio app at \(location). Choose a bundle that includes the folio command.")
        }
        return app
    }

    let executable = resolvePath(CommandLine.arguments[0]).resolvingSymlinksInPath()
    let enclosing = executable.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    if let app = BundleInfo(enclosing) { return app }
    for identifier in ["org.popomore.folio", "org.popomore.folio.preview"] {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier),
           let app = BundleInfo(url) { return app }
    }
    throw Failure("Folio wasn’t found. Install it or pass --app /path/to/Folio.app.")
}

@MainActor
private func openInFolio(_ app: BundleInfo, targets: [URL], newInstance: Bool) async throws {
    if targets.allSatisfy(\.isFileURL) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        var arguments = ["-a", app.url.path]
        if newInstance { arguments.append("-n") }
        arguments += ["--"] + targets.map(\.path)
        if newInstance { arguments += ["--args", "--folio-new-instance"] }
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw Failure("macOS could not open the target in Folio.") }
        return
    }

    let configuration = NSWorkspace.OpenConfiguration()
    configuration.createsNewApplicationInstance = newInstance
    configuration.allowsRunningApplicationSubstitution = false
    configuration.promptsUserIfNeeded = false
    if newInstance { configuration.arguments = ["--folio-new-instance"] }
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
        let completion: @Sendable (NSRunningApplication?, (any Error)?) -> Void = { running, error in
            if let error {
                continuation.resume(throwing: error)
            } else if running != nil {
                continuation.resume()
            } else {
                continuation.resume(throwing: Failure("macOS could not open the target in Folio."))
            }
        }
        NSWorkspace.shared.open(targets, withApplicationAt: app.url, configuration: configuration, completionHandler: completion)
    }
}

private func install(_ app: BundleInfo) throws {
    let tool = app.url.appending(path: "Contents/Helpers/folio")
    let directory = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".local/bin", directoryHint: .isDirectory)
    let link = try installFolioCommand(tool, in: directory)
    print(link.path)
}

@MainActor
private func run() async throws {
    var arguments = ArraySlice(CommandLine.arguments.dropFirst())
    var explicitApp: String?
    var command: Command?
    var instanceOverride: Bool?
    options: while let argument = arguments.first, argument != "--" {
        switch argument {
        case "--help":
            print(help)
            return
        case "--app":
            arguments.removeFirst()
            guard let path = arguments.popFirst(), !path.isEmpty, !path.hasPrefix("-") else {
                throw Failure("Pass the .app path after --app.", status: 2)
            }
            explicitApp = path
        case "-n", "--new-instance":
            instanceOverride = true
            arguments.removeFirst()
        case "--reuse":
            instanceOverride = false
            arguments.removeFirst()
        default:
            guard command == nil, let selected = Command(rawValue: argument) else { break options }
            command = selected
            arguments.removeFirst()
        }
    }
    if arguments.first == "--" {
        arguments.removeFirst()
    } else if let flag = arguments.first(where: { $0.hasPrefix("-") }) {
        throw Failure("Unknown option \(flag). Use -- before a path starting with -.", status: 2)
    }
    if let instanceOverride, let command, command != .open, command != .preview {
        let option = instanceOverride ? "--new-instance" : "--reuse"
        throw Failure("\(option) only applies to opening or previewing files.", status: 2)
    }
    let newInstance = instanceOverride ?? true
    switch command ?? .open {
    case .supports:
        guard explicitApp == nil else {
            throw Failure("Run supports with the command bundled in the Folio app you want to check.", status: 2)
        }
        guard arguments.count == 1, let path = arguments.first, !path.isEmpty else {
            throw Failure("Supports requires one file name.", status: 2)
        }
        let file = resolvePath(path).resolvingSymlinksInPath()
        var kind = try Core.kind(of: file.lastPathComponent)
        if kind == .other,
           (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
            kind = try Core.detectKind(at: file)
        }
        guard kind != .other else { throw Failure("Unsupported file type: \(path)") }
        print(kind.rawValue)
    case .version, .install, .installClipper:
        guard arguments.isEmpty else { throw Failure("This command takes no paths.", status: 2) }
        let app = try findApp(explicitApp)
        if command == .version { print(app.version) }
        else if command == .installClipper { try installClipper(app.url) }
        else { try install(app) }
    case .open:
        let paths = arguments.isEmpty ? ["."] : Array(arguments)
        let targets = try paths.map { path in
            let file = resolvePath(path).resolvingSymlinksInPath()
            guard !path.isEmpty, let properties = try? file.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey]),
                  properties.isRegularFile == true || properties.isDirectory == true else {
                throw Failure("Choose an accessible local file or folder: \(path)")
            }
            return file
        }
        try await openInFolio(findApp(explicitApp), targets: targets, newInstance: newInstance)
    case .preview:
        guard arguments.count <= 1 else { throw Failure("Preview accepts one local file.", status: 2) }
        let app = try findApp(explicitApp)
        var url = URLComponents()
        url.scheme = app.scheme
        url.host = "preview"
        if let path = arguments.first {
            let file = resolvePath(path).resolvingSymlinksInPath()
            guard (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
                throw Failure("Choose an accessible local file to preview: \(path)")
            }
            url.queryItems = [URLQueryItem(name: "path", value: file.path)]
        }
        guard let target = url.url else { throw Failure("Could not encode the preview URL.") }
        try await openInFolio(app, targets: [target], newInstance: newInstance)
    }
}

do {
    try await run()
} catch {
    let failure = error as? Failure
    FileHandle.standardError.write(Data("folio: \(failure?.message ?? error.localizedDescription)\n".utf8))
    exit(failure?.status ?? 1)
}
