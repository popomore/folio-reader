import Foundation

enum ThemeMode: String, CaseIterable, Sendable {
    case light, dark

    var filename: String { "folio-" + legacyFilename }
    var legacyFilename: String { rawValue + ".json" }
}

struct ThemeColor: Decodable, Equatable, Sendable {
    let hex: String
    let rgba: UInt32

    init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer()
        let hex = try value.decode(String.self)
        try self.init(hex, field: decoder.codingPath.map(\.stringValue).joined(separator: "."))
    }

    init(_ hex: String, field: String = "Color") throws {
        let digits = hex.utf8.dropFirst()
        guard hex.utf8.first == 35, [6, 8].contains(digits.count),
              digits.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }),
              let parsed = UInt32(hex.dropFirst(), radix: 16) else {
            throw CoreError(message: "\(field) must use #RRGGBB or #RRGGBBAA.")
        }
        self.hex = hex.lowercased()
        rgba = digits.count == 6 ? (parsed << 8) | 0xff : parsed
    }
}

struct FolioTheme: Equatable, Sendable {
    typealias Palette = [String: ThemeColor]
    struct Typography: Equatable, Sendable {
        var prose: String = ""
        var code: String = ""
        var block: String?
        var editor: String?

        var proseFont: String? {
            let trimmed = prose.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }

        var codeFont: String? {
            let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
    }

    private static let syntaxKeys = Set(["comment", "keyword", "string", "constant", "type", "function", "tag", "added", "removed"])
    static let keys: [String: Set<String>] = [
        "workspace": ["surface", "line", "selection", "hover", "focus", "secondary-text"],
        "editor": ["background", "foreground", "line-number", "active-line-number", "active-line", "cursor", "selection"],
        "editor-syntax": syntaxKeys,
        "reader": ["paper", "ink", "muted", "line", "line-muted", "inset", "inline-code", "link"],
        "reader-syntax": syntaxKeys,
    ]
    private static let typographyKeys = Set(["prose", "code"])
    private let palettes: [String: Palette]
    let typography: Typography

    static let system = FolioTheme(palettes: [:], typography: Typography())

    init(palettes: [String: Palette], typography: Typography = Typography()) {
        self.palettes = palettes
        self.typography = typography
    }

    subscript(_ group: String) -> Palette { palettes[group] ?? [:] }

    var readerVariables: [String: String] {
        var variables: [String: String] = [:]
        for (key, color) in self["reader"] { variables["--" + key] = color.hex }
        for (key, color) in self["reader-syntax"] { variables["--syntax-" + key] = color.hex }
        for (key, color) in self["block"] { variables["--block-" + key] = color.hex }
        return variables
    }

    var readerDeclarations: String {
        readerVariables.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value);" }.joined()
    }

    static func bundledURL(for mode: ThemeMode, in bundle: Bundle) throws -> URL {
        guard let url = bundle.url(forResource: mode.filename, withExtension: nil, subdirectory: "Themes") else {
            throw CoreError(message: "The bundled \(mode.filename) is missing.")
        }
        return url
    }

    private struct RawTheme: Decodable {
        var palettes: [String: Palette] = [:]
        var typography: [String: String]?

        private struct DynamicKey: CodingKey {
            var stringValue: String
            var intValue: Int? { nil }
            init?(stringValue: String) { self.stringValue = stringValue }
            init?(intValue: Int) { nil }
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: DynamicKey.self)
            for key in container.allKeys {
                if key.stringValue == "typography" {
                    typography = try container.decode([String: String].self, forKey: key)
                } else {
                    palettes[key.stringValue] = try container.decode(Palette.self, forKey: key)
                }
            }
        }
    }

    static func fileData(_ url: URL) throws -> Data {
        guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw CoreError(message: "Choose a regular JSON file.")
        }
        let limit = 64 * 1024
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let data = try file.read(upToCount: limit + 1) ?? Data()
        guard data.count <= limit else { throw CoreError(message: "Theme files may be up to 64 KiB.") }
        return data
    }

    static func read(_ url: URL, over fallback: FolioTheme? = nil) throws -> FolioTheme {
        try decode(fileData(url), over: fallback)
    }

    static func decode(_ data: Data, over fallback: FolioTheme? = nil) throws -> FolioTheme {
        let decoded = try JSONDecoder().decode(RawTheme.self, from: data)
        var palettes = fallback?.palettes ?? [:]
        for (group, colors) in decoded.palettes {
            guard let allowed = keys[group] else { throw CoreError(message: "Unknown theme section \(group).") }
            if let unknown = colors.keys.sorted().first(where: { !allowed.contains($0) }) {
                throw CoreError(message: "Unknown theme color \(group).\(unknown).")
            }
            palettes[group, default: [:]].merge(colors) { _, new in new }
        }
        for (group, required) in keys {
            if let missing = required.sorted().first(where: { palettes[group]?[$0] == nil }) {
                throw CoreError(message: "Missing theme color \(group).\(missing).")
            }
        }
        var typography = fallback?.typography ?? Typography()
        if let overrides = decoded.typography {
            if let unknown = overrides.keys.sorted().first(where: { !typographyKeys.contains($0) }) {
                throw CoreError(message: "Unknown theme typography key typography.\(unknown).")
            }
            if let prose = overrides["prose"] { typography.prose = prose }
            if let code = overrides["code"] { typography.code = code }
        }
        return FolioTheme(palettes: palettes, typography: typography)
    }
}
