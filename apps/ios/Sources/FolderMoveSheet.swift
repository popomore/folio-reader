import SwiftUI

struct FolderMove: Identifiable {
    let folder: SavedFolder
    let entry: Entry
    let account: String?
    var id: String { "\(folder.id)/\(entry.path)" }
}

struct FolderMoveSheet: View {
    @Environment(LibraryStore.self) private var library
    @Environment(CloudLibrary.self) private var cloud
    @Environment(\.dismiss) private var dismiss
    let source: FolderMove
    let inUse: @MainActor (URL) -> Bool
    let moved: () -> Void
    @State private var path: [FolderLocation] = []
    @State private var cloudRoot: SavedFolder?
    @State private var busy = false
    @State private var failure: String?

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if let cloudRoot {
                    Section("iCloud") {
                        destination(cloudRoot, path: "", name: "iCloud Folders")
                    }
                }
                if !library.listedFolders.isEmpty {
                    Section("Folders") {
                        ForEach(library.listedFolders) { folder in
                            destination(folder, path: "", name: folder.name)
                        }
                    }
                }
            }
            .navigationTitle("Move \(source.entry.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .navigationDestination(for: FolderLocation.self) { location in
                FolderDestination(location: location, source: source, isCloudRoot: location.folder == cloudRoot && location.path.isEmpty,
                                  move: { move(to: location) })
            }
        }
        .interactiveDismissDisabled(busy)
        .disabled(busy)
        .overlay { if busy { ProgressView("Moving…").padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14)) } }
        .alert("Unable to Move", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(failure ?? "") }
        .onChange(of: cloud.account) { _, _ in dismiss() }
        .task {
            guard let connection = cloud.inboxConnection, connection.account == source.account else { return }
            do {
                try connection.validate()
                try InboxIO.prepare(connection.folders, connection: connection)
                cloudRoot = try await library.add(connection.folders, listed: false)
            } catch { failure = error.localizedDescription }
        }
    }

    private func destination(_ folder: SavedFolder, path: String, name: String) -> some View {
        NavigationLink(value: FolderLocation(folder: folder, path: path)) {
            Label(name, systemImage: "folder")
        }
        .accessibilityIdentifier("move-root:\(name)")
    }

    private func move(to location: FolderLocation) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                guard cloud.account == source.account else { throw CloudFailure.accountChanged }
                try await library.move(source.entry, from: source.folder, to: location.folder, path: location.path,
                                       connection: cloud.inboxConnection, inUse: inUse)
                moved()
                dismiss()
                try? await cloud.refreshFolders()
            } catch { failure = error.localizedDescription }
        }
    }
}

private struct FolderDestination: View {
    let location: FolderLocation
    let source: FolderMove
    let isCloudRoot: Bool
    let move: () -> Void
    @State private var listing = FolderListing()

    private var url: URL? {
        (try? FolderAccess.bookmarkLocation(location.folder))?.appendingPathComponent(location.path).standardizedFileURL
    }

    private var original: URL? {
        (try? FolderAccess.bookmarkLocation(source.folder))?.appendingPathComponent(source.entry.path).standardizedFileURL
    }

    var body: some View {
        let current = url
        let item = original
        let folders = listing.entries.filter(\.directory)
        List {
            ForEach(folders) { entry in
                NavigationLink(value: FolderLocation(folder: location.folder, path: entry.path)) {
                    Label(entry.name, systemImage: "folder")
                }
                .accessibilityIdentifier("move-folder:\(entry.path)")
                .disabled(current?.appendingPathComponent(entry.name).path == item?.path)
            }
        }
        .overlay {
            if listing.loading { ProgressView() }
            else if let failure = listing.failure { ContentUnavailableView("Folder Unavailable", systemImage: "folder", description: Text(failure)) }
            else if folders.isEmpty { ContentUnavailableView("No Subfolders", systemImage: "folder") }
        }
        .navigationTitle(isCloudRoot ? "iCloud Folders" : current?.lastPathComponent ?? location.folder.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Move Here", action: move)
                    .disabled(listing.loading || listing.failure != nil || (isCloudRoot && !source.entry.directory)
                        || current?.path == item?.deletingLastPathComponent().path
                        || (source.entry.directory && current?.pathComponents.starts(with: item?.pathComponents ?? []) == true))
            }
        }
        .task { await listing.reload(location.folder, path: location.path) }
    }
}
