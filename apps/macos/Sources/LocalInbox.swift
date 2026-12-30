import Foundation

func localInboxDirectory(for identifier: String) -> URL {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent(identifier, isDirectory: true)
        .appendingPathComponent("Inbox", isDirectory: true)
}
