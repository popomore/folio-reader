import AppKit
import Observation
import UniformTypeIdentifiers

@Observable
final class ThemeDraft {
    let original: ThemeFile
    private(set) var value: ThemeFile
    private(set) var json: String
    private(set) var invalidColors: [String: String] = [:]
    private(set) var error: String?
    var showJSON = false

    private struct Snapshot {
        let file: ThemeFile
        let json: String
        let invalid: [String: String]
        let error: String?
        let showJSON: Bool
    }

    private var past: [Snapshot] = []
    private var future: [Snapshot] = []
    private var lastField: String?
    private var lastEdit = Date.distantPast
    var canUndo: Bool { !past.isEmpty }
    var canRedo: Bool { !future.isEmpty }

    private var snapshot: Snapshot {
        Snapshot(file: value, json: json, invalid: invalidColors, error: error, showJSON: showJSON)
    }

    private func record(_ field: String) {
        let now = Date()
        if lastField != field || now.timeIntervalSince(lastEdit) > 0.45 {
            past.append(snapshot)
            if past.count > 40 { past.removeFirst() }
        }
        future.removeAll()
        lastEdit = now
        lastField = field
    }

    func undo() {
        guard let previous = past.popLast() else { return }
        future.append(snapshot)
        load(previous)
    }

    func redo() {
        guard let next = future.popLast() else { return }
        past.append(snapshot)
        load(next)
    }

    private func load(_ state: Snapshot) {
        value = state.file
        json = state.json
        invalidColors = state.invalid
        error = state.error
        if error != nil { showJSON = state.showJSON }
        lastField = nil
    }

    init(_ file: ThemeFile) {
        original = file
        value = file
        json = (try? Self.text(file)) ?? ""
    }

    var dirty: Bool { error != nil || value != original }
    private static func text(_ file: ThemeFile) throws -> String {
        let data = try file.kind == .workspace
            ? ThemeJSON.data((file.groups["workspace"] ?? [:]).mapValues(\.hex))
            : file.data()
        return String(decoding: data, as: UTF8.self)
    }

    func useWorkspace(_ palette: FolioTheme.Palette) {
        guard value.kind == .workspace, Set(palette.keys) == Set(WorkspaceColors.fields) else { return }
        record("workspace")
        value.groups["workspace"] = palette
        invalidColors.removeAll()
        updateFields()
        lastField = nil
    }

    func editJSON(_ text: String) {
        guard text != json else { return }
        record("json")
        json = text
        do {
            let data = Data(text.utf8)
            if original.kind == .workspace {
                value.groups["workspace"] = try ThemeJSON.palette(ThemeJSON.object(data), group: "workspace",
                                                                  keys: Set(WorkspaceColors.fields))
                error = nil
                return
            }
            let updated = try ThemeFile.decode(data)
            guard updated.id == original.id else {
                throw CoreError(message: "Keep the original ID. Save Copy creates a new ID.")
            }
            value = updated
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    func setColor(_ hex: String, group: String, key: String) {
        let field = "\(group).\(key)"
        record(field)
        guard let color = try? ThemeColor(hex) else {
            invalidColors[field] = hex
            updateFields()
            return
        }
        invalidColors[field] = nil
        value.groups[group]?[key] = color
        updateFields()
    }

    func restore(_ group: String, key: String, inherit: Bool = false) {
        record("restore.\(group).\(key)")
        invalidColors["\(group).\(key)"] = nil
        value.groups[group]?[key] = inherit ? nil : original.groups[group]?[key]
        updateFields()
    }

    func setFont(_ family: String, key: String) {
        record("fonts." + key)
        value.fonts[key] = family
        updateFields()
    }

    private func updateFields() {
        error = invalidColors.keys.sorted().first.map { "\($0) must use #RRGGBB or #RRGGBBAA." }
        do { json = try Self.text(value) }
        catch { self.error = error.localizedDescription }
    }

    var contrast: (description: String, low: Bool)? {
        var pairs: [(String, String, String, String)] = value.kind == .reader
            ? [("Text", "colors", "ink", "paper"), ("Links", "colors", "link", "paper"),
               ("Quotes", "colors", "muted", "paper"), ("Table", "colors", "ink", "inset")]
            : [("Source", "editor", "foreground", "background"), ("Block", "block", "foreground", "background")]
        if value.kind == .workspace {
            pairs = [("Sidebar", "workspace", "ink", "surface"), ("Tab", "workspace", "ink", "paper"),
                     ("Toolbar", "workspace", "secondary-text", "inset"), ("Selection", "workspace", "ink", "selection"),
                     ("Hover", "workspace", "ink", "hover"), ("Secondary", "workspace", "secondary-text", "surface")]
        }
        if value.kind == .code {
            for role in (value.groups["syntax"] ?? [:]).keys.sorted() {
                pairs.append(("Source " + role, "syntax", role, "background"))
                pairs.append(("Block " + role, "blockSyntax", role, "background"))
            }
        }
        var first: String?
        for (name, group, foreground, background) in pairs {
            let surface = group == "syntax" ? "editor" : (group == "blockSyntax" ? "block" : group)
            guard let ink = value.color(group, foreground), let paper = value.color(surface, background) else { continue }
            if surface != group, ink == original.color(group, foreground), paper == original.color(surface, background) { continue }
            let ratio = ink.contrast(on: paper)
            let text = "\(name) contrast " + String(format: "%.2f:1", ratio)
            if ratio < 4.5 { return (text + " · Aim for 4.5:1", true) }
            if first == nil { first = text }
        }
        return first.map { ($0, false) }
    }
}

@MainActor
@Observable
final class ThemeEditing {
    static let shared = ThemeEditing(library: .shared)
    let library: ThemeLibrary
    var targetKind = ThemeKind.reader
    // Resolving a clean cached draft during a SwiftUI read should not trigger a second update.
    // Each draft observes its own edits. Explicit discards invalidate the cache.
    private var generation = 0
    @ObservationIgnored private var drafts: [ThemeSlot: ThemeDraft] = [:]

    init(library: ThemeLibrary) { self.library = library }

    func draft(_ slot: ThemeSlot) -> ThemeDraft {
        _ = generation
        if let draft = drafts[slot], draft.dirty || draft.original == library.selected(slot) { return draft }
        let draft = ThemeDraft(library.selected(slot))
        drafts[slot] = draft
        return draft
    }

    func revert(_ slot: ThemeSlot) {
        drafts[slot] = nil
        generation += 1
    }

    func preview(_ mode: ThemeMode, before kind: ThemeKind? = nil) -> FolioTheme {
        let reader = draft(.init(mode: mode, kind: .reader))
        let code = draft(.init(mode: mode, kind: .code))
        // Hold the other draft constant so only the selected theme changes between panes.
        return ThemeFile.compose(reader: kind == .reader ? reader.original : reader.value,
                                 code: kind == .code ? code.original : code.value)
    }

    var dirtySlots: [ThemeSlot] {
        ThemeMode.allCases.flatMap { mode in ThemeKind.allCases.map { ThemeSlot(mode: mode, kind: $0) } }
            .filter { drafts[$0]?.dirty == true }
    }

    func select(_ theme: ThemeFile, mode: ThemeMode, appearance: WorkspaceAppearance) {
        let slot = ThemeSlot(mode: mode, kind: theme.kind)
        guard theme.id != library.selected(slot).id else { return }
        protect([slot], appearance: appearance) {
            try library.select(theme, mode: mode, appearance: appearance)
        }
    }

    @discardableResult
    func protect(_ slots: [ThemeSlot], appearance: WorkspaceAppearance, changes: () throws -> Void = {}) -> Bool {
        for slot in slots {
            guard let draft = drafts[slot], draft.dirty else { continue }
            let alert = NSAlert()
            alert.messageText = "Keep changes to “\(draft.value.name)”?"
            alert.informativeText = "This affects the \(slot.mode.rawValue) \(slot.kind.rawValue) draft."
            alert.addButton(withTitle: slot.kind == .workspace ? "Apply" : "Save Copy…").isEnabled = draft.error == nil
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Discard Changes").hasDestructiveAction = true
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                guard save(slot, copy: slot.kind != .workspace, appearance: appearance) else { return false }
            case .alertThirdButtonReturn: break
            default: return false
            }
        }
        // Delay discards until every prompt and the replacement write have succeeded.
        do {
            try changes()
            for slot in slots { revert(slot) }
            return true
        } catch {
            report(error)
            return false
        }
    }

    @discardableResult
    func save(_ slot: ThemeSlot, copy: Bool, appearance: WorkspaceAppearance) -> Bool {
        let draft = draft(slot)
        guard draft.error == nil else { return false }
        var file = draft.value
        if let contrast = draft.contrast, contrast.low,
           !confirm("Low contrast", contrast.description, action: "Continue") { return false }
        do {
            if slot.kind == .workspace {
                try library.applyWorkspace(file, replacing: draft.original, mode: slot.mode, appearance: appearance)
            } else if copy {
                let proposed = file.name == draft.original.name ? String(file.name.prefix(40)) + " Copy" : file.name
                guard let name = copyName(proposed, kind: slot.kind) else { return false }
                file.id = slot.kind.newID()
                file.name = name
                try library.install([file], mode: slot.mode, appearance: appearance)
            } else {
                let modes = library.uses(file.id).map { $0.rawValue.capitalized }.joined(separator: " and ")
                if !confirm("Save “\(file.name)”?", "Updates \(slot.kind.rawValue) colors and fonts for \(modes). Use Save Copy to keep the original.",
                            action: "Save") { return false }
                try library.save(file, replacing: draft.original)
            }
            revert(slot)
            return true
        } catch { report(error); return false }
    }

    private func copyName(_ proposed: String, kind: ThemeKind) -> String? {
        let alert = NSAlert()
        alert.messageText = "Save \(kind.title) Theme"
        alert.informativeText = "Enter a unique name of up to 48 characters."
        let field = NSTextField(string: proposed)
        field.frame.size = NSSize(width: 270, height: 24)
        field.setAccessibilityLabel("Theme Name")
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: "Save Copy")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.unicodeScalars.count <= 48,
              !library.choices(kind).contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
            report(CoreError(message: alert.informativeText))
            return nil
        }
        return name
    }

    func importFile(mode: ThemeMode, model: ReaderModel) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try FolioTheme.fileData(url)
            let json = try ThemeJSON.object(data)
            let appearance = model.appearance.workspace
            if json["kind"] != nil {
                let file = try ThemeFile.decode(data)
                let copy = library.themes[file.id].map { $0 != file } ?? false
                let detail = "Use this \(file.kind.rawValue) theme in \(mode.rawValue) appearance."
                    + (copy ? " A theme with this ID exists. A separate copy will be created." : "")
                let slot = ThemeSlot(mode: mode, kind: file.kind)
                guard confirm("Import “\(file.name)”?", detail, action: "Import") else { return }
                protect([slot], appearance: appearance) {
                    try library.install([file], mode: mode, appearance: appearance)
                }
            } else if json["schemaVersion"] != nil {
                let settings = try ThemeSettings.decode(data)
                try library.validate(settings)
                let summary = ThemeMode.allCases.map { m in
                    let names = ThemeKind.documentKinds.map { k in
                        let id = settings.selections[.init(mode: m, kind: k)] ?? ""
                        return library.themes[id]?.name ?? id
                    }
                    return m.rawValue.capitalized + " · " + names.joined(separator: " / ")
                }.joined(separator: "\n")
                let alert = NSAlert()
                alert.messageText = "Apply theme settings?"
                alert.informativeText = summary + "\nAppearance · \(settings.appearance.rawValue.capitalized)"
                let option = NSButton(checkboxWithTitle: "Include workspace colors for Light and Dark", target: nil, action: nil)
                option.sizeToFit()
                alert.accessoryView = option
                alert.addButton(withTitle: "Apply")
                alert.addButton(withTitle: "Cancel")
                guard alert.runModal() == .alertFirstButtonReturn else { return }
                let include = option.state == .on
                protect(dirtySlots.filter { include || $0.kind != .workspace }, appearance: appearance) {
                    try library.apply(settings, includingWorkspace: include)
                    model.appearance.workspace = settings.appearance
                }
            } else {
                let name = String(url.deletingPathExtension().lastPathComponent.prefix(48))
                let files = try library.splitLegacy(data, name: name, mode: mode)
                guard confirm("Split legacy theme?", "Import reader and code colors for \(mode.rawValue) appearance. Keep existing workspace colors and the original file.", action: "Import") else { return }
                protect(dirtySlots.filter { $0.mode == mode && $0.kind != .workspace }, appearance: appearance) {
                    try library.install(files, mode: mode, appearance: appearance)
                }
            }
        } catch { report(error) }
    }

    func export(_ filename: String, data: () throws -> Data) {
        do {
            let bytes = try data()
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.json]
            panel.nameFieldStringValue = filename
            guard panel.runModal() == .OK, let url = panel.url else { return }
            try bytes.write(to: url, options: .atomic)
        } catch { report(error) }
    }

    func confirm(_ title: String, _ detail: String, action: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: action)
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func report(_ error: Error) {
        let alert = NSAlert()
        alert.messageText = "Couldn’t update themes"
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }
}
