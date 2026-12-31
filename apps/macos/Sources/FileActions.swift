import SwiftUI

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

    var body: some View {
        CopyPathButton(url: location.url)
        ShareFileActions(location: location, model: model, readOnly: readOnly)
    }
}
