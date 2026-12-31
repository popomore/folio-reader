import AppKit

enum InstanceMode { static let isSeparate = true }

@main
struct ClipboardCheck {
    static func require(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
        guard try condition() else { throw CoreError(message: message) }
    }

    @MainActor
    static func main() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? manager.removeItem(at: root) }
        func application(_ name: String, identifier: String) throws -> URL {
            let url = root.appendingPathComponent(name + ".app", isDirectory: true)
            try manager.createDirectory(at: url.appendingPathComponent("Contents"), withIntermediateDirectories: true)
            let plist = try PropertyListEncoder().encode(["CFBundleIdentifier": identifier, "CFBundlePackageType": "APPL"])
            try plist.write(to: url.appendingPathComponent("Contents/Info.plist"))
            return url
        }
        let own = try application("Folio", identifier: "example.folio")
        let ownCopy = try application("Folio Copy", identifier: "example.folio")
        let first = try application("Editor", identifier: "example.editor")
        let preferred = try application("Preferred", identifier: "example.editor")
        let other = try application("Other", identifier: "example.other")
        let apps = OpenWithMenu.applications([own, first, ownCopy, other, preferred, first],
                                             current: own, defaultApplication: preferred)
        try require(apps == [preferred, other], "Open With should exclude this app and group copies by bundle ID.")
        let cloud = try CloudFixture.library(storage: root, device: "Clipboard Test")
        await cloud.refresh()
        guard cloud.testOnly, let connection = cloud.inboxConnection else {
            throw CoreError(message: "The local cloud fixture could not start.")
        }
        let model = ReaderModel(cloud: cloud)
        model.inboxAccount = ""
        model.sidebar = false
        let inbox = model.inboxDirectory

        func paste(_ items: [NSPasteboardItem], failing: Bool = false, afterStart: () -> Void = {}) async throws {
            board.clearContents()
            if !items.isEmpty { try require(board.writeObjects(items), "Cannot seed the private pasteboard.") }
            let change = board.changeCount
            model.error = nil
            model.pasteToInbox(from: board)
            afterStart()
            for _ in 0..<500 where model.pastingToInbox { try await Task.sleep(for: .milliseconds(10)) }
            try require(!model.pastingToInbox, "Timed out waiting for Inbox.")
            try require(failing == (model.error != nil), model.error ?? "An invalid paste was accepted.")
            try require(board.changeCount == change, "Paste changed the clipboard.")
        }

        func item(_ value: String, _ type: NSPasteboard.PasteboardType = .string) -> NSPasteboardItem {
            let result = NSPasteboardItem()
            result.setString(value, forType: type)
            return result
        }

        var blockedRestart = false
        try await paste([item("   ")], failing: true) { blockedRestart = model.hasUpdateActivity }
        try require(blockedRestart && !model.hasUpdateActivity, "Only an active paste should block an update restart.")

        let source = root.appendingPathComponent("Notes #1.md")
        let original = Data("# Source\n".utf8)
        try original.write(to: source)
        try manager.createDirectory(at: root.appendingPathComponent("Notes #1.assets"), withIntermediateDirectories: false)
        model.openURLs([source])
        for _ in 0..<500 where model.active?.loading == true { try await Task.sleep(for: .milliseconds(10)) }
        guard let tab = model.active, tab.canEdit else { throw CoreError(message: "Cannot open the draft fixture.") }
        tab.setMode(.source)
        tab.draft = "Unsaved"
        let text = "# 记录\n\nFirst paragraph.\n"
        let rich = item(text)
        rich.setString("<p>Different text</p>", forType: .html)
        try await paste([rich]) { model.pasteToInbox(from: board) }
        try require(model.sidebar && model.libraryDestination == .inbox, "Paste did not reveal Inbox.")
        try require(model.active === tab && tab.dirty && tab.draft == "Unsaved", "Paste changed an open draft.")
        try await paste([item("# Second")])
        try require(try Data(contentsOf: inbox.appendingPathComponent("Clipboard.md")) == Data(text.utf8), "Original text changed.")
        try require(try String(contentsOf: inbox.appendingPathComponent("Clipboard (2).md"), encoding: .utf8) == "# Second", "Name collision.")

        let file = item(source.absoluteString, .fileURL)
        file.setString("Alternative", forType: .string)
        let image = NSPasteboardItem()
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")!
        image.setData(png, forType: .png)
        image.setString("https://example.com", forType: .URL)
        try await paste([file, image])
        try require(try Data(contentsOf: source) == original && Data(contentsOf: inbox.appendingPathComponent("Notes #1.md")) == original,
                    "Pasting a file must copy it and keep its name.")
        try require(try Data(contentsOf: inbox.appendingPathComponent("Clipboard.png")) == png, "Image bytes changed.")
        try await paste([], failing: true)
        try await paste([item("First"), item("   ")], failing: true)
        try await paste([item("Private")], failing: true) { model.inboxAccount = connection.account }
        try require(try manager.contentsOfDirectory(atPath: inbox.path).count == 4, "Unexpected extra files or sidecars.")

        try await paste([item("https://example.com", .URL)])
        try require(try manager.contentsOfDirectory(atPath: connection.inbox.path) == ["Clipboard Link.md"],
                    "Paste used the wrong account or saved unexpected files.")
        model.inboxAccount = ""
        let removed = root.appendingPathComponent("Removed.txt")
        try Data("Temporary".utf8).write(to: removed)
        try await paste([item("Keep this"), item(removed.absoluteString, .fileURL)], failing: true) {
            try? manager.removeItem(at: removed)
        }
        try require(model.error?.contains("Saved 1 of 2") == true, "A partial copy must report the saved count.")
        try require(try Data(contentsOf: inbox.appendingPathComponent("Clipboard.txt")) == Data("Keep this".utf8),
                    "A failed transfer removed a successful copy.")
        print("Verified explicit paste, drafts, text, collisions, file and image representations, failed batches, and isolated Inbox destinations.")
    }
}
