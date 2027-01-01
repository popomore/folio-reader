import AppKit
import Combine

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

        board.clearContents()
        try require(board.writeObjects([item("Only a suggestion")]), "Cannot seed private clipboard.")
        model.detectInboxClipboard(board)
        try require(model.inboxClipboard.suggestion == "Text on clipboard" && !model.sidebar,
                    "Clipboard detection should only suggest a paste.")
        try require(!manager.fileExists(atPath: inbox.appendingPathComponent("Only a suggestion.txt").path),
                    "Detection saved a file before paste.")
        for (content, expected) in [
            ("\n  项目复盘：第一周\n正文", "项目复盘：第一周.txt"),
            ("Preface\n\n## Summer plans ##\nBody", "Summer plans.md"),
            ("../Hello: World/Notes", "Hello World Notes.txt"),
            ("https://example.com/a?token=secret", "example.com.md"),
            ("<html><title>Notes &amp; Files</title></html>", "Notes & Files.html"),
            ("{\"title\":\"Chart\"}", "Chart.json"),
            ("Password: private", "Clipboard.txt"),
            ("...", "Clipboard.txt")
        ] {
            try require(try ClipboardDocument.text(content).inboxName == expected, "Unexpected name for \(expected).")
        }
        let long = try ClipboardDocument.text(String(repeating: "文", count: 200)).inboxName
        try require(long.utf8.count <= 200 && long.hasSuffix(".txt"), "The generated name was too long.")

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
        try Data().write(to: root.appendingPathComponent("Background.md"))
        model.open(FileLocation(root: root, path: "Background.md"), editOnOpen: true)
        guard let background = model.active else { throw CoreError(message: "Missing new tab.") }
        model.activate(tab, in: .left)
        for _ in 0..<500 where background.loading { try await Task.sleep(for: .milliseconds(10)) }
        let backgroundView = SourceTextView(frame: .zero)
        background.sourceView = backgroundView
        try require(model.active === tab && tab.dirty && background.mode == .source &&
                    backgroundView.shouldFocusOnAttach?() == false, "Background load lost source mode or stole focus.")
        model.close(background, in: .left)

        let text = "# 记录\n\nFirst paragraph.\n"
        let rich = item(text)
        rich.setString("<p>Different text</p>", forType: .html)
        try await paste([rich]) { model.pasteToInbox(from: board) }
        try require(model.sidebar && model.libraryDestination == .inbox, "Paste did not reveal Inbox.")
        model.detectInboxClipboard(board)
        try require(model.inboxClipboard.suggestion == nil, "Pasted content was suggested again.")
        try require(model.active === tab && tab.dirty && tab.draft == "Unsaved", "Paste changed an open draft.")
        try await paste([item("# Second")])
        for _ in 0..<3 { try await paste([item("# Second")]) }
        try require(model.inboxClipboard.notice == "Already in Inbox", "Repeated paste did not report a duplicate.")
        try require(try manager.contentsOfDirectory(atPath: inbox.path).count == 2, "Repeated paste duplicated a numbered file.")
        try require(try Data(contentsOf: inbox.appendingPathComponent("记录.md")) == Data(text.utf8), "Original text changed.")
        try require(try String(contentsOf: inbox.appendingPathComponent("Second.md"), encoding: .utf8) == "# Second", "Wrong title.")
        try await paste([item("# Second\nMore details")])
        try await paste([item("# Second\nMore details")])
        try require(try String(contentsOf: inbox.appendingPathComponent("Second (2).md"), encoding: .utf8) == "# Second\nMore details",
                    "Different content with the same heading was lost.")

        let file = item(source.absoluteString, .fileURL)
        file.setString("Alternative", forType: .string)
        let image = NSPasteboardItem()
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")!
        image.setData(png, forType: .png)
        image.setString("https://example.com", forType: .URL)
        try await paste([file, image])
        try await paste([item(source.absoluteString, .fileURL), item("# Second")])
        try require(model.inboxClipboard.notice == "Skipped 2 duplicates", "Repeated file and text paste was not skipped.")
        try require(try Data(contentsOf: source) == original && Data(contentsOf: inbox.appendingPathComponent("Notes #1.md")) == original,
                    "Pasting a file must copy it and keep its name.")
        try require(try Data(contentsOf: inbox.appendingPathComponent("Clipboard.png")) == png, "Image bytes changed.")
        try await paste([], failing: true)
        try await paste([item("First"), item("   ")], failing: true)
        try await paste([item("Private")], failing: true) { model.inboxAccount = connection.account }
        try require(try manager.contentsOfDirectory(atPath: inbox.path).count == 5, "Unexpected extra files or sidecars.")

        try await paste([item("https://example.com", .URL)])
        try require(try manager.contentsOfDirectory(atPath: connection.inbox.path) == ["example.com.md"],
                    "Paste used the wrong account or saved unexpected files.")
        let downloads = root.appendingPathComponent("Downloads")
        try manager.createDirectory(at: downloads, withIntermediateDirectories: false)
        let cloudFile = connection.inbox.appendingPathComponent("example.com.md")
        let entry = try InboxEntry(cloudFile, account: connection.account)
        CopyPathButton.copy(cloudFile, to: board)
        try require(board.string(forType: .string) == cloudFile.path, "Copy File Path did not use the local path.")
        let firstCopy = try await model.downloadFile(entry, to: downloads)
        let secondCopy = try await model.downloadFile(entry, to: downloads)
        try require(firstCopy.lastPathComponent == entry.name && secondCopy.lastPathComponent == "example.com (2).md",
                    "Downloads should keep the name and avoid overwriting files.")
        let bytes = try Data(contentsOf: cloudFile)
        try require(try Data(contentsOf: firstCopy) == bytes && Data(contentsOf: secondCopy) == bytes,
                    "Downloading changed the file contents.")
        do {
            _ = try await model.downloadFile(entry, to: connection.inbox)
            throw CoreError(message: "Downloaded a file into iCloud.")
        } catch CloudFailure.message {}
        do {
            _ = try await model.downloadFile(InboxEntry(source), to: downloads)
            throw CoreError(message: "Downloaded an unsaved draft.")
        } catch CloudFailure.message {}
        model.inboxAccount = ""
        let removed = root.appendingPathComponent("Removed.txt")
        try Data("Temporary".utf8).write(to: removed)
        try await paste([item("Keep this"), item(removed.absoluteString, .fileURL)], failing: true) {
            try? manager.removeItem(at: removed)
        }
        try require(model.error?.contains("Saved 1 of 2") == true, "A partial copy must report the saved count.")
        try require(try Data(contentsOf: inbox.appendingPathComponent("Keep this.txt")) == Data("Keep this".utf8),
                    "A failed transfer removed a successful copy.")
        try await model.renameFile(InboxEntry(inbox.appendingPathComponent("Keep this.txt")), to: "Custom title")
        try await paste([item("Keep this")])
        try require(model.inboxClipboard.notice == "Already in Inbox" &&
                    !manager.fileExists(atPath: inbox.appendingPathComponent("Keep this.txt").path),
                    "A manual rename caused an identical paste to be imported again.")
        func create(_ name: String) async throws -> ReaderTab {
            model.error = nil
            model.createInboxFile(name)
            try require(model.hasUpdateActivity, "Creation must block an update restart.")
            for _ in 0..<500 where model.creatingInboxFile || model.active?.loading == true {
                try await Task.sleep(for: .milliseconds(10))
            }
            guard let active = model.active, active.editing, active.canEdit, active.draft.isEmpty,
                  !model.creatingInboxFile, model.error == nil else {
                throw CoreError(message: model.error ?? "The new file did not open for editing.")
            }
            return active
        }
        let note = try await create("Notes #1")
        try require(note.title == "Notes #1 (2).md" && tab.dirty, "Creation overwrote the original or lost a draft.")
        let url = inbox.appendingPathComponent(note.title)
        note.draft = "# New content"
        let listed = try await InboxIO.list(inbox)
        guard let listedNote = listed.first(where: { $0.name == note.title }) else {
            throw CoreError(message: "Created file does not appear in Inbox.")
        }
        do {
            try await model.renameFile(listedNote, to: "Unsaved")
            throw CoreError(message: "Renamed an unsaved draft.")
        } catch CloudFailure.message {}
        do {
            try await model.relocateInboxEntry(listedNote, to: nil)
            throw CoreError(message: "Deleted an unsaved draft.")
        } catch CloudFailure.protectedDraft {}
        try require(note.save(), "Cannot save new Inbox document.")
        try require(try String(contentsOf: url, encoding: .utf8) == note.draft, "Saved file did not match the draft.")
        let editor = SourceTextView(frame: .zero)
        note.sourceView = editor
        note.isRelocating = true
        try require(!editor.isEditable && !note.canEdit, "The moving file still accepts edits.")
        let reattached = SourceTextView(frame: .zero)
        note.sourceView = reattached
        try require(!reattached.isEditable, "Reattaching the editor bypassed the move lock.")
        note.isRelocating = false

        var locks: [Bool] = []
        let observation = note.$isRelocating.sink { locks.append($0) }
        do {
            // The entry listed before saving now has a stale size.
            try await model.relocateInboxEntry(listedNote, to: root)
            throw CoreError(message: "Moved a stale entry.")
        } catch CloudFailure.message {}
        observation.cancel()
        try require(locks == [false, true, false] && reattached.isEditable && note.canEdit && model.relocatingInboxURLs.isEmpty,
                    "A failed move did not protect and then restore the editor.")
        try await model.relocateInboxEntry(InboxEntry(listedNote.url), to: nil)
        try require(!manager.fileExists(atPath: url.path) && model.active !== note && !model.recent.contains { $0.name == note.title },
                    "Confirmed delete left the file, tab or recent item behind.")
        try require(try Data(contentsOf: inbox.appendingPathComponent("Notes #1.md")) == original, "Removed the wrong file.")
        let rename = try await create("Before")
        rename.draft = "![photo](Before.assets/image.png)"
        try require(rename.save(), "Cannot save the rename fixture.")
        let before = try InboxEntry(inbox.appendingPathComponent("Before.md"))
        let assets = inbox.appendingPathComponent("Before.assets")
        try manager.createDirectory(at: assets, withIntermediateDirectories: false)
        try png.write(to: assets.appendingPathComponent("image.png"))
        model.keepFile(rename.location)
        for invalid in ["", "..", "/escape", "a\\b", ".hidden", "Second", "记录.md"] {
            do {
                try await model.renameFile(before, to: invalid)
                throw CoreError(message: "Accepted an invalid rename or overwrote another document.")
            } catch CloudFailure.message {}
        }
        try await model.renameFile(before, to: "New Name.md")
        for _ in 0..<500 where rename.loading { try await Task.sleep(for: .milliseconds(10)) }
        try require(model.active === rename && rename.title == "New Name.md" && rename.editing && !rename.dirty &&
                    rename.draft == "![photo](New%20Name.assets/image.png)" && !manager.fileExists(atPath: before.url.path),
                    "Rename did not preserve the editor or update its companion assets.")
        try require(model.savedFiles == [rename.location] && model.recent.contains { $0.location == rename.location } &&
                    !model.recent.contains { $0.name == "Before.md" }, "Rename left stale library entries.")
        try require(try Data(contentsOf: inbox.appendingPathComponent("New Name.assets/image.png")) == png, "Lost the attachment.")
        rename.draft = "Saved after rename"
        try require(rename.save(), "The renamed file could not be saved.")
        try require(try String(contentsOf: inbox.appendingPathComponent("New Name.md"), encoding: .utf8) == rename.draft,
                    "Save used the old file name.")
        model.inboxAccount = connection.account
        let cloudNote = try await create("New.txt")
        let cloudURL = connection.inbox.appendingPathComponent("New.txt")
        try require(cloudNote.location.url == cloudURL, "New file ignored its iCloud destination.")
        try await model.renameFile(InboxEntry(cloudURL, account: connection.account), to: "Renamed")
        for _ in 0..<500 where cloudNote.loading { try await Task.sleep(for: .milliseconds(10)) }
        let renamedURL = connection.inbox.appendingPathComponent("Renamed.txt")
        try require(cloudNote.location.url == renamedURL && !manager.fileExists(atPath: cloudURL.path), "Wrong cloud file name.")
        try await model.relocateInboxEntry(InboxEntry(renamedURL, account: connection.account), to: nil)
        try require(!manager.fileExists(atPath: renamedURL.path), "iCloud file was not deleted.")
        print("Verified Inbox detection, paste naming, renaming, assets, editing, saving, deletion, drafts, collisions, and isolated destinations.")
    }
}
