import Foundation
import Observation

/// A portable snapshot. The appearance mode still comes from the existing preference.
struct ThemeSettings {
    var appearance: WorkspaceAppearance
    var selections: [ThemeSlot: String]
    var workspace: [ThemeMode: FolioTheme.Palette]

    func data() throws -> Data {
        var json: [String: Any] = ["schemaVersion": 1, "appearance": appearance.rawValue]
        for mode in ThemeMode.allCases {
            var values: [String: Any] = ["workspace": workspace[mode, default: [:]].mapValues(\.hex)]
            for kind in ThemeKind.documentKinds {
                values[kind.rawValue] = selections[ThemeSlot(mode: mode, kind: kind)]
            }
            json[mode.rawValue] = values
        }
        return try ThemeJSON.data(json)
    }

    static func decode(_ data: Data) throws -> Self {
        let json = try ThemeJSON.object(data)
        try ThemeJSON.checkVersion(json)
        try ThemeJSON.checkKeys(Set(json.keys), ["schemaVersion", "appearance", "light", "dark"], in: "settings")
        guard let value = json["appearance"] as? String, let appearance = WorkspaceAppearance(rawValue: value) else {
            throw CoreError(message: "Choose system, light or dark appearance.")
        }
        var result = ThemeSettings(appearance: appearance, selections: [:], workspace: [:])
        for mode in ThemeMode.allCases {
            let name = mode.rawValue
            guard let values = json[name] as? [String: Any] else { throw CoreError(message: "Invalid \(name) settings.") }
            try ThemeJSON.checkKeys(Set(values.keys), ["reader", "code", "workspace"], in: name)
            let colors = values["workspace"] as? [String: Any]
            let custom = colors?["paper"] != nil || colors?["inset"] != nil
            let keys = custom ? Set(WorkspaceColors.fields) : FolioTheme.keys["workspace"]!.union(["ink"])
            result.workspace[mode] = try ThemeJSON.palette(values["workspace"], group: "\(name).workspace", keys: keys)
            for kind in ThemeKind.documentKinds {
                guard let id = values[kind.rawValue] as? String, kind.accepts(id) else {
                    throw CoreError(message: "Invalid \(name) \(kind.rawValue) theme ID.")
                }
                result.selections[ThemeSlot(mode: mode, kind: kind)] = id
            }
        }
        return result
    }
}

@MainActor
@Observable
final class ThemeLibrary {
    static let shared = ThemeLibrary(store: .shared, bundle: .main)
    private let store: ThemeStore
    private let bundle: Bundle
    let directory: URL
    private var settingsURL: URL { directory.appendingPathComponent("settings.json") }
    private var settingsRevision: Data?
    private(set) var workspaceOverrides: [ThemeMode: FolioTheme.Palette] = [:]
    private var selections: [ThemeSlot: String] = [:]
    private var defaults: [ThemeSlot: String] = [:]
    private var bundled = Set<String>()
    private(set) var themes: [String: ThemeFile] = [:]
    private(set) var problems: [String] = []

    init(store: ThemeStore, bundle: Bundle) {
        self.store = store
        self.bundle = bundle
        directory = store.directory.appendingPathComponent("Library", isDirectory: true)
        reload()
    }

    func choices(_ kind: ThemeKind) -> [ThemeFile] {
        themes.values.filter { $0.kind == kind }.sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    func isBuiltIn(_ theme: ThemeFile) -> Bool { bundled.contains(theme.id) }

    func selected(_ slot: ThemeSlot) -> ThemeFile {
        if slot.kind == .workspace {
            return ThemeFile(kind: .workspace, id: "workspace.\(slot.mode.rawValue)",
                             name: "\(slot.mode.rawValue.capitalized) Workspace",
                             groups: ["workspace": workspaceColors(slot.mode)], fonts: [:])
        }
        if let id = selections[slot], let file = themes[id] { return file }
        // The legacy snapshot is also available if a referenced file was moved off disk.
        return themes[defaults[slot]!]!
    }

    func resolved(_ mode: ThemeMode) -> FolioTheme {
        ThemeFile.compose(reader: selected(.init(mode: mode, kind: .reader)),
                          code: selected(.init(mode: mode, kind: .code)))
    }

    func uses(_ id: String) -> [ThemeMode] {
        ThemeMode.allCases.filter { mode in
            ThemeKind.documentKinds.contains { selected(.init(mode: mode, kind: $0)).id == id }
        }
    }

    func reload() {
        var loaded: [String: ThemeFile] = [:]
        var failures: [String] = []
        for file in bundle.urls(forResourcesWithExtension: "json", subdirectory: "ReadingThemes") ?? [] {
            do {
                let theme = try ThemeFile.decode(FolioTheme.fileData(file))
                loaded[theme.id] = theme
            } catch { failures.append("\(file.lastPathComponent) — \(error.localizedDescription)") }
        }
        for mode in ThemeMode.allCases {
            let pair = ThemeFile.split(store[mode], suffix: "legacy-\(mode.rawValue)", name: "Local \(mode.rawValue.capitalized)")
            for theme in pair {
                let slot = ThemeSlot(mode: mode, kind: theme.kind)
                let id = loaded.values.first { $0.kind == theme.kind && $0.groups == theme.groups && $0.fonts == theme.fonts }?.id
                if id == nil { loaded[theme.id] = theme }
                defaults[slot] = id ?? theme.id
            }
        }
        let previousBuiltIns = bundled
        bundled = Set(loaded.keys)
        do {
            let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
            for file in files where file.pathExtension == "json" && file.lastPathComponent != "settings.json" {
                let id = file.deletingPathExtension().lastPathComponent
                do {
                    let theme = try ThemeFile.decode(FolioTheme.fileData(file))
                    guard theme.id == id, loaded[id] == nil else {
                        throw CoreError(message: "The ID must match the filename and be unique.")
                    }
                    loaded[id] = theme
                } catch {
                    if !previousBuiltIns.contains(id), loaded[id] == nil { loaded[id] = themes[id] }
                    failures.append("\(file.lastPathComponent) — \(error.localizedDescription)")
                }
            }
        } catch where Self.missing(error) {
            // No custom themes yet.
        } catch {
            failures.append(error.localizedDescription)
            for (id, file) in themes where !previousBuiltIns.contains(id) && loaded[id] == nil { loaded[id] = file }
        }
        do {
            let data = try FolioTheme.fileData(settingsURL)
            let settings = try ThemeSettings.decode(data)
            var next = settings.selections
            for (slot, id) in settings.selections where loaded[id] == nil {
                failures.append("Missing theme \(id). Restore it or choose another theme.")
                if let previous = selections[slot], loaded[previous] != nil {
                    next[slot] = previous
                } else if let cached = themes[id], !previousBuiltIns.contains(id) {
                    loaded[id] = cached
                } else {
                    next[slot] = defaults[slot]
                }
            }
            workspaceOverrides = settings.workspace.filter { $0.value["paper"] != nil }
            selections = next
            settingsRevision = data
        } catch where Self.missing(error) {
            settingsRevision = nil
            workspaceOverrides = [:]
            selections = [:]
        } catch {
            failures.append("settings.json — \(error.localizedDescription)")
        }
        themes = loaded
        problems = failures
    }

    private static func missing(_ error: Error) -> Bool {
        let e = error as NSError
        return e.domain == NSCocoaErrorDomain && [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(e.code)
    }

    func originalWorkspace(_ mode: ThemeMode) -> FolioTheme.Palette {
        WorkspaceColors.original(store[mode])
    }

    func workspaceColors(_ mode: ThemeMode) -> FolioTheme.Palette {
        workspaceOverrides[mode] ?? originalWorkspace(mode)
    }

    func applyWorkspace(_ file: ThemeFile, replacing original: ThemeFile, mode: ThemeMode, appearance: WorkspaceAppearance) throws {
        let slot = ThemeSlot(mode: mode, kind: .workspace)
        guard file.kind == .workspace, let colors = file.groups["workspace"], Set(colors.keys) == Set(WorkspaceColors.fields),
              selected(slot) == original else {
            throw CoreError(message: "Workspace colors changed. Revert to review the latest colors before applying.")
        }
        var next = settings(appearance)
        next.workspace[mode] = snapshot(colors, mode: mode)
        try commit(next)
    }

    private func snapshot(_ colors: FolioTheme.Palette, mode: ThemeMode) -> FolioTheme.Palette {
        // Seven-color snapshots continue following the legacy files until explicitly customized.
        colors == originalWorkspace(mode) ? colors.filter { !["paper", "inset"].contains($0.key) } : colors
    }

    func settings(_ appearance: WorkspaceAppearance) -> ThemeSettings {
        var colors: [ThemeMode: FolioTheme.Palette] = [:]
        for mode in ThemeMode.allCases {
            colors[mode] = snapshot(workspaceColors(mode), mode: mode)
        }
        return ThemeSettings(appearance: appearance, selections: defaults.merging(selections) { _, chosen in chosen }, workspace: colors)
    }

    func select(_ theme: ThemeFile, mode: ThemeMode, appearance: WorkspaceAppearance) throws {
        guard themes[theme.id] == theme else { throw CoreError(message: "Reload Themes and try again.") }
        var next = settings(appearance)
        next.selections[.init(mode: mode, kind: theme.kind)] = theme.id
        try commit(next)
    }

    func validate(_ settings: ThemeSettings) throws {
        for id in settings.selections.values where themes[id] == nil {
            throw CoreError(message: "Import \(id) before applying these settings.")
        }
    }

    func apply(_ settings: ThemeSettings, includingWorkspace: Bool = false) throws {
        try validate(settings)
        var next = self.settings(settings.appearance)
        next.selections = settings.selections
        if includingWorkspace {
            for (mode, colors) in settings.workspace {
                let imported = originalWorkspace(mode).merging(colors) { _, value in value }
                next.workspace[mode] = snapshot(imported, mode: mode)
            }
        }
        try commit(next)
    }

    func resetSelections(_ appearance: WorkspaceAppearance) throws {
        var next = settings(appearance)
        next.selections = defaults
        for mode in ThemeMode.allCases { next.workspace[mode] = snapshot(originalWorkspace(mode), mode: mode) }
        try commit(next)
    }

    /// Imported IDs are preserved when possible so exported references still resolve.
    func install(_ files: [ThemeFile], mode: ThemeMode, appearance: WorkspaceAppearance) throws {
        var new: [ThemeFile] = []
        var next = settings(appearance)
        for var file in files {
            if let existing = themes[file.id], existing != file { file.id = file.kind.newID() }
            let url = directory.appendingPathComponent(file.id + ".json")
            if themes[file.id] == nil || (!isBuiltIn(file) && !FileManager.default.fileExists(atPath: url.path)) {
                new.append(file)
            }
            next.selections[.init(mode: mode, kind: file.kind)] = file.id
        }
        try commit(next, adding: new)
    }

    func splitLegacy(_ data: Data, name: String, mode: ThemeMode) throws -> [ThemeFile] {
        let base = try FolioTheme.read(FolioTheme.bundledURL(for: mode, in: bundle))
        let palette = try FolioTheme.decode(data, over: base)
        return ThemeFile.split(palette, suffix: UUID().uuidString.lowercased(), name: name)
    }

    func legacyData(_ mode: ThemeMode) throws -> Data {
        let theme = resolved(mode)
        let page = theme["reader"]
        var syntax = theme["reader-syntax"]
        // Old versions always draw code blocks on the table inset.
        if theme["block"]["background"] != page["inset"], let inset = page["inset"] {
            for (key, color) in syntax where color.contrast(on: inset) < 4.5 {
                syntax[key] = page["ink"]
            }
        }
        return try ThemeJSON.data([
            "workspace": workspaceColors(mode).filter { FolioTheme.keys["workspace"]!.contains($0.key) }.mapValues(\.hex), "reader": page.mapValues(\.hex),
            "reader-syntax": syntax.mapValues(\.hex), "editor": theme["editor"].mapValues(\.hex),
            "editor-syntax": theme["editor-syntax"].mapValues(\.hex),
            "typography": ["prose": theme.typography.prose, "code": theme.typography.block ?? theme.typography.code]
        ])
    }

    func save(_ file: ThemeFile, replacing original: ThemeFile) throws {
        guard !isBuiltIn(original), file.id == original.id, file.kind == original.kind else {
            throw CoreError(message: "Save a copy to create a new theme.")
        }
        let data = try file.data()
        _ = try ThemeFile.decode(data)
        let url = directory.appendingPathComponent(file.id + ".json")
        try coordinated {
            guard (try? ThemeFile.decode(FolioTheme.fileData(url))) == original else {
                throw CoreError(message: "This theme changed or is unavailable on disk. Save a copy to keep your changes.")
            }
            try data.write(to: url, options: .atomic)
        }
        themes[file.id] = file
    }

    private func commit(_ next: ThemeSettings, adding files: [ThemeFile] = []) throws {
        let data = try next.data()
        _ = try ThemeSettings.decode(data)
        try coordinated {
            var created: [URL] = []
            do {
                for file in files {
                    let bytes = try file.data()
                    _ = try ThemeFile.decode(bytes)
                    let url = directory.appendingPathComponent(file.id + ".json")
                    // Publish only complete files and never replace another writer's import.
                    let temporary = directory.appendingPathComponent("." + UUID().uuidString)
                    defer { try? FileManager.default.removeItem(at: temporary) }
                    try bytes.write(to: temporary, options: .withoutOverwriting)
                    try FileManager.default.moveItem(at: temporary, to: url)
                    created.append(url)
                }
                try data.write(to: settingsURL, options: .atomic)
            } catch {
                for file in created { try? FileManager.default.removeItem(at: file) }
                throw error
            }
        }
        for file in files { themes[file.id] = file }
        settingsRevision = data
        selections = next.selections
        workspaceOverrides = next.workspace.filter { $0.value["paper"] != nil }
        if !problems.isEmpty { reload() }
    }

    private func checkSettingsRevision() throws {
        let current: Data?
        do { current = try FolioTheme.fileData(settingsURL) }
        catch where Self.missing(error) { current = nil }
        guard current == settingsRevision else {
            throw CoreError(message: "Theme settings changed on disk. Reload Themes before saving.")
        }
    }

    private func coordinated(_ write: () throws -> Void) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var coordinationError: NSError?
        var result: Result<Void, Error>?
        NSFileCoordinator().coordinate(writingItemAt: directory, options: [], error: &coordinationError) { _ in
            result = Result {
                try checkSettingsRevision()
                try write()
            }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw CoreError(message: "Could not access the theme folder.") }
        try result.get()
    }
}
