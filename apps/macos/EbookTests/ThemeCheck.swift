import AppKit
import SwiftUI
import WebKit

extension EbookCheck {
    @MainActor
    static func verifyThemes(root: URL, window: NSWindow) async throws {
        let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ThemeStore(bundle: .main, directory: folder)
        let library = ThemeLibrary(store: store, bundle: .main)
        let page = ThemeSlot(mode: .light, kind: .reader)
        let code = ThemeSlot(mode: .light, kind: .code)
        let night = ThemeSlot(mode: .dark, kind: .code)
        try require(library.problems.isEmpty && library.themes.count == 12, "Unexpected presets: \(library.problems) \(library.themes.keys)")
        try require(library.selected(page).id == "reader.vellum" && library.selected(code).id == "code.clay" &&
                    library.selected(night).id == "code.mocha", "The upgrade changed default colors.")
        for file in library.themes.values {
            try require(try ThemeFile.decode(file.data()) == file, "Failed to round trip \(file.id).")
        }
        func reject(_ operation: () throws -> Void) throws {
            do { try operation() } catch { return }
            throw CoreError(message: "Invalid or conflicting theme write succeeded.")
        }
        let preset = library.selected(page)
        try reject { try library.save(preset, replacing: preset) }
        var invalid = try ThemeJSON.object(preset.data())
        for (key, value): (String, Any) in [("schemaVersion", true), ("schemaVersion", 2), ("id", "reader../escape"),
                                           ("id", "code.wrong"), ("fonts", ["prose": "Menlo"]), ("extra", 0)] {
            var next = invalid
            next[key] = value
            try reject { _ = try ThemeFile.decode(ThemeJSON.data(next)) }
        }
        invalid["colors"] = ["paper": "#000"]
        try reject { _ = try ThemeFile.decode(ThemeJSON.data(invalid)) }
        try reject { _ = try ThemeJSON.object(Data(repeating: 32, count: 65537)) }

        let legacy = Data(##"{"reader":{"ink":"#113355","inset":"#eeffff"},"typography":{"code":"Menlo"}}"##.utf8)
        let original = folder.appendingPathComponent(ThemeMode.light.filename)
        try legacy.write(to: original)
        store.reload()
        library.reload()
        let theme = library.resolved(.light)
        try require(theme["reader"]["ink"]?.hex == "#113355" && theme["block"]["background"]?.hex == "#eeffff" &&
                    theme.typography.block == "Menlo" && theme.typography.editor == "" && theme.typography.code == "Menlo",
                    "Legacy migration lost colors or fonts.")
        let split = try library.splitLegacy(legacy, name: "Local", mode: .light)
        try require(split.count == 2 && split.first?.groups == library.selected(page).groups &&
                    split.last?.groups == library.selected(code).groups, "Legacy import and migration disagree.")
        let colors = library.settings(.system).workspace
        guard let indigo = library.themes["code.indigo"], let sage = library.themes["reader.sage"] else {
            throw CoreError(message: "Missing reader or code preset.")
        }
        try library.select(indigo, mode: .light, appearance: .system)
        try library.select(sage, mode: .light, appearance: .system)
        try require(library.selected(page) == sage && library.selected(code) == indigo &&
                    library.settings(.system).workspace == colors, "Independent selection changed the workspace or the other theme.")
        let editing = ThemeEditing(library: library)
        let reader = editing.draft(page)
        reader.setColor("#aabbcc55", group: "colors", key: "inline-code")
        reader.setColor("#bad", group: "colors", key: "paper")
        let source = editing.draft(code)
        source.setColor("#112233", group: "blockSyntax", key: "keyword")
        source.editJSON("{")
        let preview = editing.preview(.light)
        try require(source.error != nil && reader.error != nil && editing.dirtySlots.count == 2 &&
                    preview["reader"]["inline-code"]?.hex == "#aabbcc55" && preview["reader"]["paper"] == sage.color("colors", "paper") &&
                    preview["reader-syntax"]["keyword"]?.hex == "#112233" && preview["editor-syntax"]["keyword"] == indigo.color("syntax", "keyword"),
                    "Invalid input replaced a valid preview or discarded a draft.")
        source.undo()
        try require(source.error == nil && source.value.color("blockSyntax", "keyword")?.hex == "#112233",
                    "JSON undo discarded the last field edit.")
        source.redo()
        try require(source.error != nil && source.json == "{", "JSON redo lost the invalid input.")
        source.editJSON(String(decoding: try source.value.data(), as: UTF8.self))
        source.restore("blockSyntax", key: "keyword", inherit: true)
        try require(source.error == nil && source.value == indigo && editing.draft(page) === reader, "Restoring inheritance changed another draft.")
        editing.revert(page)
        try require(editing.dirtySlots.isEmpty, "Revert left a dirty draft.")

        var copy = indigo
        copy.id = "code.test"
        copy.name = "Test"
        try library.install([copy], mode: .light, appearance: .system)
        try library.install([copy], mode: .dark, appearance: .system)
        try require(library.uses(copy.id).count == 2, "Matching imports were duplicated.")
        var changed = copy
        changed.groups["block"]?["background"] = try ThemeColor("#020304")
        try library.save(changed, replacing: copy)
        try require(library.selected(code) == changed && library.selected(night) == changed, "Shared theme edits failed to propagate.")
        try reject { try library.save(copy, replacing: copy) }
        try library.install([copy], mode: .dark, appearance: .system)
        try require(library.selected(night).id != copy.id && library.selected(code) == changed, "ID collision overwrote a theme.")
        let saved = try library.settings(.system).data()
        let cold = ThemeLibrary(store: store, bundle: .main)
        try require(try cold.settings(.system).data() == saved && cold.selected(code) == changed, "Selections failed to persist.")
        var missing = try ThemeSettings.decode(saved)
        missing.selections[code] = "code.missing"
        try reject { try library.apply(missing) }
        try require(try library.settings(.system).data() == saved && Data(contentsOf: original) == legacy,
                    "Failed import mutated settings or the original file.")
        _ = try FolioTheme.decode(library.legacyData(.light))
        var portable = try ThemeSettings.decode(saved)
        portable.appearance = .dark
        portable.workspace[.light]?["ink"] = try ThemeColor("#00ff00")
        portable.selections[page] = preset.id
        try library.apply(portable)
        try require(library.selected(page) == preset && library.settings(.dark).workspace == colors,
                    "Settings import replaced local workspace colors or ignored a valid selection.")
        try library.apply(ThemeSettings.decode(saved))
        let space = ThemeSlot(mode: .light, kind: .workspace)
        let originalSpace = library.selected(space)
        let workspace = editing.draft(space)
        guard let matched = WorkspaceColors.matching(sage) else { throw CoreError(message: "Could not match the reader.") }
        try require(matched["surface"]?.controlScheme == .light &&
                    WorkspaceColors.matching(indigo)?["surface"]?.controlScheme == .dark,
                    "Control contrast followed the slot instead of the workspace background.")
        workspace.useWorkspace(matched)
        try require(workspace.dirty && library.selected(space) == originalSpace, "A workspace draft leaked before Apply.")
        let json = workspace.json
        workspace.editJSON("{}")
        try require(workspace.error != nil && workspace.value.groups["workspace"] == matched, "Invalid workspace JSON changed the preview.")
        workspace.editJSON(json)
        workspace.undo()
        workspace.redo()
        try require(workspace.error == nil && workspace.value.groups["workspace"] == matched, "Workspace undo/redo failed.")
        try reject { _ = try workspace.value.data() }
        try library.applyWorkspace(workspace.value, replacing: originalSpace, mode: .light, appearance: .system)
        let restored = ThemeLibrary(store: store, bundle: .main)
        try require(restored.workspaceColors(.light) == matched && restored.workspaceOverrides[.dark] == nil &&
                    restored.selected(page) == sage && restored.selected(code) == changed, "Applying workspace changed another slot.")
        try reject { try library.applyWorkspace(originalSpace, replacing: originalSpace, mode: .light, appearance: .system) }
        try library.apply(portable, includingWorkspace: true)
        try require(library.workspaceColors(.light)["ink"]?.hex == "#00ff00", "Opt-in workspace import failed.")
        try library.apply(ThemeSettings.decode(saved), includingWorkspace: true)
        try require(library.workspaceOverrides.isEmpty && library.settings(.system).workspace == colors, "Legacy settings did not restore the original workspace.")
        let blockedURL = library.directory.appendingPathComponent(split[1].id + ".json")
        let partialURL = library.directory.appendingPathComponent(split[0].id + ".json")
        try Data("other writer".utf8).write(to: blockedURL)
        try reject { try library.install(split, mode: .light, appearance: .system) }
        try require(try !FileManager.default.fileExists(atPath: partialURL.path) &&
                    String(contentsOf: blockedURL, encoding: .utf8) == "other writer" && library.settings(.system).data() == saved,
                    "Failed legacy import left partial writes or replaced external data.")
        try FileManager.default.removeItem(at: blockedURL)

        let file = library.directory.appendingPathComponent("code.test.json")
        try copy.data().write(to: file)
        try reject { try library.save(changed, replacing: changed) }
        try require(try ThemeFile.decode(Data(contentsOf: file)) == copy, "Overwrote an external edit.")
        try Data("{".utf8).write(to: file)
        library.reload()
        try require(!library.problems.isEmpty && library.selected(code) == changed, "Broken file discarded last known colors.")
        try changed.data().write(to: file)
        try library.select(indigo, mode: .light, appearance: .system)
        try reject { try cold.select(preset, mode: .light, appearance: .light) }
        library.reload()
        try require(library.problems.isEmpty, "Recovered library still has errors.")
        try await verifyThemeEditor(window: window, library: library)
        try await verifyDocumentThemes(root: folder, window: window, library: library)
        print("Verified theme presets, import, migration, shared saves, conflicts, independent drafts and native split preview.")
    }

    @MainActor
    private static func verifyThemeEditor(window: NSWindow, library: ThemeLibrary) async throws {
        let oldSize = window.contentLayoutRect.size
        defer {
            window.contentView = nil
            window.setContentSize(oldSize)
        }
        let model = ReaderModel()
        model.appearance.workspace = .light
        let session = ThemeEditing(library: library)
        let host = NSHostingView(rootView: ThemeEditor(model: model, editing: session))
        window.contentView = host
        window.setContentSize(NSSize(width: 1190, height: 720))
        window.makeKeyAndOrderFront(nil)
        func views<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
            if let match = view as? T { return [match] }
            return view.subviews.flatMap { views(type, in: $0) }
        }
        func ordered<T: NSView>(_ type: T.Type) -> [T] {
            views(type, in: host).sorted {
                $0.convert($0.bounds, to: host).minX < $1.convert($1.bounds, to: host).minX
            }
        }
        func check(_ web: WKWebView, _ target: [String]) async throws {
            var result: [String]?
            for _ in 0..<100 {
                result = try? await web.callAsyncJavaScript("""
                    const style = q => getComputedStyle(document.querySelector(q));
                    const colors = [style('pre').backgroundColor, style('pre .syntax-keyword').color];
                    if (document.querySelector('th')) colors.push(style('th').backgroundColor, style('p code').backgroundColor);
                    return colors
                    """, arguments: [:], contentWorld: .page) as? [String]
                if result == target { return }
                try await Task.sleep(for: .milliseconds(50))
            }
            throw CoreError(message: "Unexpected WebKit colors \(result ?? []) for \(target).")
        }
        _ = try await webView(in: host, containing: "Field Notes")
        let articles = ordered(WKWebView.self)
        try require(articles.count == 2 && ordered(SourceTextView.self).isEmpty, "Reader comparison must show the same article twice.")
        let page = session.draft(ThemeSlot(mode: .light, kind: .reader))
        let code = session.draft(ThemeSlot(mode: .light, kind: .code))
        let originalBlock = ["rgb(34, 43, 65)", "rgb(244, 162, 171)"]
        let originalPage = ["rgb(229, 237, 224)", "rgba(39, 97, 75, 0.106)"]
        let expected = ["rgb(17, 34, 51)", "rgb(171, 205, 239)"]
        page.setColor("#112233", group: "colors", key: "inset")
        page.setColor("#abcdef", group: "colors", key: "inline-code")
        try await check(articles[0], originalBlock + originalPage)
        try await check(articles[1], originalBlock + expected)
        session.targetKind = .code
        for _ in 0..<60 where ordered(SourceTextView.self).count != 2 {
            try await Task.sleep(for: .milliseconds(50))
        }
        let editors = ordered(SourceTextView.self)
        let blocks = ordered(WKWebView.self)
        try require(editors.count == 2 && blocks.count == 2 && editors[0].string == editors[1].string &&
                    editors.allSatisfy { !$0.isEditable && $0.string.contains("struct Tide") }, "Missing matching native source samples.")
        let editor = editors[1]
        let selection = NSRange(location: 4, length: 5)
        editor.setSelectedRange(selection)
        let previous = editor.style.theme
        code.setColor("#010203", group: "block", key: "background")
        code.setColor("#102030", group: "blockSyntax", key: "keyword")
        try await check(blocks[0], originalBlock)
        try await check(blocks[1], ["rgb(1, 2, 3)", "rgb(16, 32, 48)"])
        try require(editor.style.theme == previous && editor.selectedRange() == selection, "Block edits changed source style or selection.")
        code.setColor("#446688", group: "editor", key: "background")
        code.setFont("Menlo", key: "editor")
        for _ in 0..<60 where editor.style.theme["editor"]["background"]?.hex != "#446688" {
            try await Task.sleep(for: .milliseconds(50))
        }
        try require(editor.style.theme["editor"]["background"]?.hex == "#446688" && editor.font?.familyName == "Menlo" &&
                    editor.selectedRange() == selection && editors[0].style.theme == previous, "Source edits leaked into Before or lost selection.")
        session.targetKind = .workspace
        _ = try await webView(in: host, containing: "Field Notes")
        let workspace = session.draft(.init(mode: .light, kind: .workspace))
        workspace.setColor("#435465", group: "workspace", key: "surface")
        try require(ordered(WKWebView.self).count == 2 && library.workspaceColors(.light)["surface"]?.hex != "#435465",
                    "Workspace preview was incomplete or changed the live window.")
        session.targetKind = .reader
        try require(library.resolved(.light)["reader"]["inset"]?.hex != "#112233", "Preview leaked into saved settings.")
        window.setContentSize(NSSize(width: 740, height: 525))
        for _ in 0..<60 where ordered(WKWebView.self).count != 1 { try await Task.sleep(for: .milliseconds(50)) }
        let web = try await webView(in: host, containing: "Field Notes")
        try require(ordered(WKWebView.self).count == 1 && ordered(SourceTextView.self).isEmpty, "Narrow preview did not show only After.")
        page.showJSON = true
        page.editJSON("{")
        try await check(web, ["rgb(1, 2, 3)", "rgb(16, 32, 48)"] + expected)
        try require(page.error != nil && page.json == "{", "Invalid JSON was lost on a narrow screen.")
    }
}


extension EbookCheck {
    @MainActor
    private static func verifyDocumentThemes(root: URL, window: NSWindow, library: ThemeLibrary) async throws {
        let path = "Draft.md"
        let url = root.appendingPathComponent(path)
        let saved = "# Saved\n\n" + String(repeating: "An observation from the coast.\n\n", count: 120)
        try Data(saved.utf8).write(to: url)
        let tab = ReaderTab(location: FileLocation(root: root, path: path))
        tab.load()
        for _ in 0..<100 where tab.loading { try await Task.sleep(for: .milliseconds(50)) }
        try require(tab.canEdit, "Cannot edit the theme fixture.")
        tab.setMode(.split)
        let draft = "# Unsaved\n\n" + saved
        tab.draft = draft
        let host = NSHostingView(rootView: TabDocument(tab: tab, appearance: Appearance(),
                                  setMediaActivity: { _, _ in }, follow: { _ in }, themes: library)
            .environment(\.colorScheme, .light))
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.contentView = nil }
        let web = try await webView(in: host, containing: "Unsaved")
        guard let editor = tab.sourceView, let vellum = library.themes["reader.vellum"], let clay = library.themes["code.clay"] else {
            throw CoreError(message: "Missing source view or fixtures.")
        }
        let selection = NSRange(location: 13, length: 4)
        editor.setSelectedRange(selection)
        _ = try await web.callAsyncJavaScript("window.scrollTo(0, 480)", arguments: [:], contentWorld: .page)
        let previous = editor.style.theme
        try library.select(vellum, mode: .light, appearance: .system)
        var applied = false
        for _ in 0..<80 {
            let result = try await web.callAsyncJavaScript("""
                return getComputedStyle(document.documentElement).backgroundColor === 'rgb(252, 251, 248)' && scrollY === 480
                """, arguments: [:], contentWorld: .page)
            if result as? Bool == true { applied = true; break }
            try await Task.sleep(for: .milliseconds(50))
        }
        try require(applied && editor.style.theme == previous, "Reader selection reset scroll or changed source colors.")
        try library.select(clay, mode: .light, appearance: .system)
        for _ in 0..<80 where editor.style.theme["editor"] != clay.groups["editor"] {
            try await Task.sleep(for: .milliseconds(50))
        }
        try require(editor.style.theme["editor"] == clay.groups["editor"] && tab.sourceView === editor &&
                    editor.selectedRange() == selection && tab.mode == .split && tab.draft == draft && tab.dirty,
                    "Code selection lost the split, editor, selection or unsaved changes.")
        try require(try String(contentsOf: url, encoding: .utf8) == saved, "Changing themes wrote the open document.")
        try require(try tab.save() && String(contentsOf: url, encoding: .utf8) == draft, "The draft did not save after switching themes.")
    }
}
