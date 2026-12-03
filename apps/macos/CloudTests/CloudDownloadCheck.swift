import Foundation

private actor UnusedMetadata: CloudMetadata {
    func snapshot() throws -> CloudSnapshot { throw CloudFailure.unsafe }
    func create(_ item: CloudItem) throws { throw CloudFailure.unsafe }
    func record(_ reading: CloudReading) throws { throw CloudFailure.unsafe }
    func beginDeletion(_ request: CloudDeletion) throws -> CloudItem { throw CloudFailure.unsafe }
    func finishDeletion(_ request: CloudDeletion) throws { throw CloudFailure.unsafe }
}

@main struct CloudDownloadCheck {
    static func main() async {
        do { try await check() }
        catch {
            FileHandle.standardError.write(Data("Cloud download check failed: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }

    private static func check() async throws {
        let arguments = CommandLine.arguments
        guard (3...4).contains(arguments.count), arguments.count == 3 || arguments[3] == "--evict" else {
            throw CloudFailure.message("Usage: check-cloud-download CLOUD_ROOT GENERATION_DIRECTORY [--evict]")
        }
        let root = URL(fileURLWithPath: arguments[1]).resolvingSymlinksInPath()
        let generation = URL(fileURLWithPath: arguments[2]).resolvingSymlinksInPath()
        let manifestURL = generation.appendingPathComponent(".folio-copy.json")
        let manifest = try JSONDecoder().decode(CloudManifest.self, from: Data(contentsOf: manifestURL))
        guard manifest.owner == CloudManifest.ownerID, let hashes = manifest.files,
              hashes.count <= 5_000, hashes[manifest.path] != nil,
              CloudManifest.snapshotRevision(hashes) == manifest.revision,
              let mode = CloudMode(rawValue: generation.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent) else {
            throw CloudFailure.unsafe
        }
        for path in hashes.keys { _ = try CloudPaths.relative(path) }
        let item = CloudItem(id: manifest.identity.id, generation: manifest.identity.generation,
            name: URL(fileURLWithPath: manifest.path).lastPathComponent, sourceDevice: "Download check",
            created: Date(), storage: .copy, path: manifest.path, folderName: "Download check",
            folderCopy: true, byteCount: nil, fileCount: hashes.count, revision: manifest.revision)
        let connection = CloudConnection(account: "download-check", root: root,
            metadata: UnusedMetadata(), isCurrent: { true }, environment: mode)
        guard connection.copies.appendingPathComponent(item.directoryName).standardizedFileURL == generation.standardizedFileURL,
              FileManager.default.isUbiquitousItem(at: generation) else { throw CloudFailure.unsafe }
        let local = FileManager.default.temporaryDirectory.appendingPathComponent("FolioDownloadCheck-\(UUID().uuidString)")
            .resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: local, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: local) }
        let files = CloudFiles(connection: connection, local: local)
        if arguments.count == 4 {
            for file in [manifestURL] + hashes.keys.map({ generation.appendingPathComponent("payload/\($0)") }) {
                try CloudPaths.rejectLinks(file, under: generation)
                _ = try CloudPaths.contained(file, in: generation)
                let values = try file.resourceValues(forKeys: [.ubiquitousItemIsUploadedKey, .ubiquitousItemIsUploadingKey,
                                                              .ubiquitousItemUploadingErrorKey])
                guard values.ubiquitousItemIsUploaded == true, values.ubiquitousItemIsUploading != true,
                      values.ubiquitousItemUploadingError == nil else {
                    throw CloudFailure.message("Wait for every fixture file to finish uploading before evicting its local download.")
                }
            }
            try await files.evict(item)
        }
        let start = ContinuousClock.now
        let opened = try await files.open(item)
        for (path, hash) in hashes {
            let file = try CloudPaths.contained(opened.root.appendingPathComponent(try CloudPaths.relative(path)), in: opened.root)
            guard CloudPaths.digest(try Data(contentsOf: file)) == hash else { throw CloudFailure.stale }
        }
        print("Verified \(hashes.count) iCloud files in \(start.duration(to: .now)). Cloud copy preserved.")
    }
}
