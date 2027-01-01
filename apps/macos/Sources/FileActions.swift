import SwiftUI

struct RenameFileButton: View {
    let location: FileLocation
    let model: ReaderModel
    var account: String?

    var body: some View {
        Button("Rename…", systemImage: "pencil") {
            guard let file = location.url, let window = NSApp.keyWindow else { return }
            Task { @MainActor in
                do {
                    let connection = model.cloud.inboxConnection
                    let inInbox = file.deletingLastPathComponent().path == connection?.inbox.path
                    let entry = try InboxEntry(file, account: account ?? (inInbox ? connection?.account : nil))
                    let alert = NSAlert()
                    alert.messageText = "Rename File"
                    alert.informativeText = file.pathExtension.isEmpty ? entry.name :
                        "The .\(file.pathExtension) extension will be kept."
                    let field = NSTextField(string: file.deletingPathExtension().lastPathComponent)
                    field.frame.size = NSSize(width: 300, height: 24)
                    field.setAccessibilityLabel("File name")
                    alert.accessoryView = field
                    alert.window.initialFirstResponder = field
                    alert.addButton(withTitle: "Rename")
                    alert.addButton(withTitle: "Cancel")
                    guard await alert.beginSheetModal(for: window) == .alertFirstButtonReturn else { return }
                    try await model.renameFile(entry, to: field.stringValue)
                } catch {
                    let failure = NSAlert()
                    failure.messageText = "Couldn’t Rename File"
                    failure.informativeText = error.localizedDescription
                    await failure.beginSheetModal(for: window)
                }
            }
        }
    }
}

struct CopyPathButton: View {
    let url: URL?
    var folder = false

    var body: some View {
        Button(folder ? "Copy Folder Path" : "Copy File Path", systemImage: "doc.on.doc") {
            guard let url, url.isFileURL else { return }
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            if !pasteboard.setString(url.path, forType: .string) { NSSound.beep() }
        }
        .disabled(url?.isFileURL != true)
    }
}

struct ShareFileActions: View {
    let location: FileLocation
    @ObservedObject var model: ReaderModel
    var readOnly = false

    var body: some View {
        if let url = location.url {
            ShareLink(item: url) { Label("Share File…", systemImage: "square.and.arrow.up") }
            if !readOnly {
                Button("Send to iCloud Inbox", systemImage: "tray.and.arrow.up") {
                    model.sendToCloudInbox(location)
                }
                .disabled(!model.cloud.available || model.sendingToCloudInbox)
            }
        }
    }
}

struct FileActions: View {
    let location: FileLocation
    @ObservedObject var model: ReaderModel
    var readOnly = false
    var account: String?

    var body: some View {
        if !readOnly { RenameFileButton(location: location, model: model, account: account) }
        CopyPathButton(url: location.url)
        ShareFileActions(location: location, model: model, readOnly: readOnly)
    }
}
