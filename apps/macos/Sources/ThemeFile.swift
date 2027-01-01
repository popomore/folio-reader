import Foundation

enum ThemeKind: String, CaseIterable, Sendable {
    case reader, code, workspace

    static let documentKinds: [Self] = [.reader, .code]
    var title: String { rawValue.capitalized }

    func accepts(_ id: String) -> Bool {
        guard self != .workspace else { return false }
        let prefix = rawValue + "."
        let suffix = id.dropFirst(prefix.count)
        return id.hasPrefix(prefix) && suffix.utf8.count <= 63 &&
            suffix.wholeMatch(of: /[a-z0-9][a-z0-9_-]*/) != nil
    }

    func newID() -> String { rawValue + "." + UUID().uuidString.lowercased() }
}

struct ThemeSlot: Hashable, Sendable {
    let mode: ThemeMode
    let kind: ThemeKind
}

enum ThemeJSON {
    static func data(_ object: Any) throws -> Data {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try checkSize(data)
        return data
    }

    static func object(_ data: Data) throws -> [String: Any] {
        try checkSize(data)
        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: data)
        } catch {
            let detail = (error as NSError).userInfo[NSDebugDescriptionErrorKey] as? String
            throw CoreError(message: detail ?? "Invalid JSON. Check the syntax and try again.")
        }
        guard let json = object as? [String: Any] else {
            throw CoreError(message: "Expected a JSON object.")
        }
        return json
    }

    static func checkSize(_ data: Data) throws {
        guard data.count <= 64 * 1024 else { throw CoreError(message: "Theme files may be up to 64 KiB.") }
    }

    static func checkVersion(_ json: [String: Any]) throws {
        guard let version = json["schemaVersion"] as? NSNumber,
              CFGetTypeID(version) != CFBooleanGetTypeID(), version == 1 else {
            throw CoreError(message: "Expected schemaVersion 1.")
        }
    }

    static func checkKeys(_ actual: Set<String>, _ expected: Set<String>, in section: String, partial: Bool = false) throws {
        if let unknown = actual.subtracting(expected).sorted().first {
            throw CoreError(message: "Unknown field \(section).\(unknown).")
        }
        if !partial, let missing = expected.subtracting(actual).sorted().first {
            throw CoreError(message: "Missing field \(section).\(missing).")
        }
    }

    static func palette(_ json: Any?, group: String, keys: Set<String>, partial: Bool = false) throws -> FolioTheme.Palette {
        guard let colors = json as? [String: Any] else {
            throw CoreError(message: "Expected a color map for \(group).")
        }
        try checkKeys(Set(colors.keys), keys, in: group, partial: partial)
        var result: FolioTheme.Palette = [:]
        for (key, raw) in colors {
            let field = "\(group).\(key)"
            guard let value = raw as? String else { throw CoreError(message: "Expected a hex color for \(field).") }
            result[key] = try ThemeColor(value, field: field)
        }
        return result
    }
}

/// Editable theme values. Only the reader and code kinds have standalone files.
struct ThemeFile: Identifiable, Equatable, Sendable {
    let kind: ThemeKind
    var id: String
    var name: String
    var groups: [String: FolioTheme.Palette]
    var fonts: [String: String]

    static func decode(_ data: Data) throws -> ThemeFile {
        let json = try ThemeJSON.object(data)
        try ThemeJSON.checkVersion(json)
        guard let raw = json["kind"] as? String, let kind = ThemeKind(rawValue: raw),
              let id = json["id"] as? String, kind.accepts(id) else {
            throw CoreError(message: "Use a reader or code theme with a matching ID.")
        }
        guard let name = json["name"] as? String, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              name.unicodeScalars.count <= 48 else {
            throw CoreError(message: "Enter a theme name of up to 48 characters.")
        }
        let required: [String: Set<String>] = kind == .reader
            ? ["colors": FolioTheme.keys["reader"]!]
            : ["editor": FolioTheme.keys["editor"]!, "syntax": FolioTheme.keys["editor-syntax"]!,
               "block": ["background", "foreground", "border"], "blockSyntax": FolioTheme.keys["reader-syntax"]!]
        try ThemeJSON.checkKeys(Set(json.keys), Set(required.keys).union(["schemaVersion", "kind", "id", "name", "fonts"]), in: "theme")
        guard let fonts = json["fonts"] as? [String: String], fonts.values.allSatisfy({ $0.unicodeScalars.count <= 128 }) else {
            throw CoreError(message: "Use font family names of up to 128 characters.")
        }
        try ThemeJSON.checkKeys(Set(fonts.keys), kind == .reader ? ["prose", "inline"] : ["editor", "block"], in: "fonts")
        var groups: [String: FolioTheme.Palette] = [:]
        for (group, keys) in required {
            groups[group] = try ThemeJSON.palette(json[group], group: group, keys: keys, partial: group == "blockSyntax")
        }
        return ThemeFile(kind: kind, id: id, name: name, groups: groups, fonts: fonts)
    }

    func data() throws -> Data {
        guard kind != .workspace else { throw CoreError(message: "Export workspace colors with Saved Settings.") }
        var json: [String: Any] = ["schemaVersion": 1, "kind": kind.rawValue, "id": id, "name": name, "fonts": fonts]
        for (key, palette) in groups { json[key] = palette.mapValues(\.hex) }
        return try ThemeJSON.data(json)
    }

    func color(_ group: String, _ key: String) -> ThemeColor? {
        groups[group]?[key] ?? (group == "blockSyntax" ? groups["syntax"]?[key] : nil)
    }

    static func split(_ theme: FolioTheme, suffix: String, name: String) -> [ThemeFile] {
        let page = theme["reader"]
        let overrides = theme["reader-syntax"].filter { theme["editor-syntax"][$0.key] != $0.value }
        var block: FolioTheme.Palette = [:]
        block["background"] = page["inset"]
        block["foreground"] = page["ink"]
        block["border"] = page["line-muted"]
        return [
            ThemeFile(kind: .reader, id: "reader." + suffix, name: name, groups: ["colors": page],
                      fonts: ["prose": theme.typography.prose, "inline": theme.typography.code]),
            ThemeFile(kind: .code, id: "code." + suffix, name: name,
                      groups: ["editor": theme["editor"], "syntax": theme["editor-syntax"],
                               "block": block, "blockSyntax": overrides],
                      fonts: ["editor": "", "block": theme.typography.code])
        ]
    }

    static func compose(reader: ThemeFile, code: ThemeFile) -> FolioTheme {
        let syntax = (code.groups["syntax"] ?? [:]).merging(code.groups["blockSyntax"] ?? [:]) { _, override in override }
        let typography = FolioTheme.Typography(prose: reader.fonts["prose"] ?? "", code: reader.fonts["inline"] ?? "",
                                               block: code.fonts["block"], editor: code.fonts["editor"])
        return FolioTheme(palettes: ["reader": reader.groups["colors"] ?? [:], "reader-syntax": syntax,
                                     "editor": code.groups["editor"] ?? [:], "editor-syntax": code.groups["syntax"] ?? [:],
                                     "block": code.groups["block"] ?? [:]], typography: typography)
    }
}

extension ThemeColor {
    private func luminance(over base: ThemeColor) -> Double {
        let alpha = Double(rgba & 255) / 255
        func channel(_ shift: Int) -> Double {
            let value = Double(rgba >> shift & 255) * alpha + Double(base.rgba >> shift & 255) * (1 - alpha)
            let s = value / 255
            return s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(24) + 0.7152 * channel(16) + 0.0722 * channel(8)
    }

    var prefersLightText: Bool {
        let value = luminance(over: self)
        return 1.05 / (value + 0.05) > (value + 0.05) / 0.05
    }

    func contrast(on background: ThemeColor) -> Double {
        let a = luminance(over: background)
        let b = background.luminance(over: background)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }
}
