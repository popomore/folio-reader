import SwiftUI
#if os(macOS)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

@MainActor
enum FolioPalette {
    #if os(macOS)
    private static func adaptive(group: String, key: String, lightFallback: UInt32, darkFallback: UInt32) -> Color {
        let light = nsColor(rgba: ThemeStore.shared[.light][group][key]?.rgba ?? lightFallback)
        let dark = nsColor(rgba: ThemeStore.shared[.dark][group][key]?.rgba ?? darkFallback)
        return Color(nsColor: makeDynamicNSColor(light: light, dark: dark))
    }

    private nonisolated static func makeDynamicNSColor(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        }
    }

    private static func nsColor(rgba: UInt32) -> NSColor {
        NSColor(
            srgbRed: CGFloat((rgba >> 24) & 255) / 255,
            green: CGFloat((rgba >> 16) & 255) / 255,
            blue: CGFloat((rgba >> 8) & 255) / 255,
            alpha: CGFloat(rgba & 255) / 255
        )
    }
    #elseif canImport(UIKit)
    private static let bundledLight: FolioTheme = {
        guard let url = try? FolioTheme.bundledURL(for: .light, in: .main),
              let theme = try? FolioTheme.read(url) else { return .system }
        return theme
    }()

    private static let bundledDark: FolioTheme = {
        guard let url = try? FolioTheme.bundledURL(for: .dark, in: .main),
              let theme = try? FolioTheme.read(url) else { return .system }
        return theme
    }()

    private static func uiColor(group: String, key: String, lightFallback: UInt32, darkFallback: UInt32) -> UIColor {
        let light = uiColor(rgba: bundledLight[group][key]?.rgba ?? lightFallback)
        let dark = uiColor(rgba: bundledDark[group][key]?.rgba ?? darkFallback)
        return makeDynamicUIColor(light: light, dark: dark)
    }

    private nonisolated static func makeDynamicUIColor(light: UIColor, dark: UIColor) -> UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark ? dark : light
        }
    }

    private static func adaptive(group: String, key: String, lightFallback: UInt32, darkFallback: UInt32) -> Color {
        Color(uiColor: uiColor(group: group, key: key, lightFallback: lightFallback, darkFallback: darkFallback))
    }

    private static func uiColor(rgba: UInt32) -> UIColor {
        UIColor(
            red: CGFloat((rgba >> 24) & 255) / 255,
            green: CGFloat((rgba >> 16) & 255) / 255,
            blue: CGFloat((rgba >> 8) & 255) / 255,
            alpha: CGFloat(rgba & 255) / 255
        )
    }

    static var paperUIColor: UIColor {
        uiColor(group: "reader", key: "paper", lightFallback: 0xfcfcfdff, darkFallback: 0x12161dff)
    }

    static var surfaceUIColor: UIColor {
        uiColor(group: "workspace", key: "surface", lightFallback: 0xf2f4f8ff, darkFallback: 0x181c24ff)
    }
    #endif

    static var surface: Color {
        adaptive(group: "workspace", key: "surface", lightFallback: 0xf2f4f8ff, darkFallback: 0x181c24ff)
    }

    static var paper: Color {
        adaptive(group: "reader", key: "paper", lightFallback: 0xfcfcfdff, darkFallback: 0x12161dff)
    }

    static var inset: Color {
        adaptive(group: "reader", key: "inset", lightFallback: 0xf3f5f9ff, darkFallback: 0x1a202bff)
    }

    static var editorBackground: Color {
        adaptive(group: "editor", key: "background", lightFallback: 0xf7f8fbff, darkFallback: 0x151922ff)
    }

    static var line: Color {
        adaptive(group: "workspace", key: "line", lightFallback: 0xdde2eaff, darkFallback: 0x2b3240ff)
    }

    static var selection: Color {
        adaptive(group: "workspace", key: "selection", lightFallback: 0xe1e8f3ff, darkFallback: 0x273247ff)
    }

    static var hover: Color {
        adaptive(group: "workspace", key: "hover", lightFallback: 0xe9edf4ff, darkFallback: 0x212835ff)
    }

    static var accent: Color {
        adaptive(group: "workspace", key: "focus", lightFallback: 0x3b5d92ff, darkFallback: 0x7fa8e8ff)
    }

    static var ink: Color {
        adaptive(group: "reader", key: "ink", lightFallback: 0x1c2129ff, darkFallback: 0xe6ebf2ff)
    }

    static var secondaryInk: Color {
        adaptive(group: "workspace", key: "secondary-text", lightFallback: 0x5d6675ff, darkFallback: 0x8d97a8ff)
    }

    /// Subtle editorial category tints tuned for both light and dark archival slate surfaces.
    static func iconTint(for symbol: String, isDirectory: Bool = false) -> Color {
        if isDirectory { return accent }
        switch symbol {
        case "text.book.closed", "book.closed":
            return accent
        case "chevron.left.forwardslash.chevron.right":
            return Color(red: 0.25, green: 0.51, blue: 0.62)
        case "list.bullet.rectangle", "gearshape":
            return secondaryInk
        case "doc.richtext":
            return Color(red: 0.72, green: 0.34, blue: 0.31)
        case "photo", "film", "waveform":
            return Color(red: 0.54, green: 0.42, blue: 0.68)
        case "archivebox":
            return Color(red: 0.65, green: 0.49, blue: 0.24)
        case "cube":
            return Color(red: 0.32, green: 0.55, blue: 0.47)
        case "tablecells", "chart.bar.xaxis", "point.3.connected.trianglepath.dotted":
            return Color(red: 0.27, green: 0.54, blue: 0.44)
        case "globe":
            return accent
        default:
            return secondaryInk
        }
    }
}

struct FolioFileIcon: View {
    enum Style { case compact, badge }

    let name: String
    let kind: FileKind?
    var isDirectory = false
    var isExpanded = false
    var isWebClip = false
    var style: Style = .compact

    var body: some View {
        let symbol = resolvedSymbol
        let tint = FolioPalette.iconTint(for: symbol, isDirectory: isDirectory)
        switch style {
        case .compact:
            Image(systemName: symbol)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 16)
                .accessibilityHidden(true)
        case .badge:
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 32, height: 32)
                .background(tint.opacity(0.11), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityHidden(true)
        }
    }

    var resolvedSymbol: String {
        if isDirectory { return isExpanded ? "folder.fill" : "folder" }
        if isWebClip { return "globe" }
        let lower = name.lowercased()
        let ext = (lower as NSString).pathExtension
        if ["cargo.toml", "package.json", "makefile", "dockerfile"].contains(lower) {
            return "gearshape"
        }
        switch ext {
        case "rs", "swift", "py", "go", "java", "kt", "js", "ts", "tsx", "jsx", "sh", "zsh", "c", "h", "cpp", "css", "lua":
            return "chevron.left.forwardslash.chevron.right"
        case "toml", "yaml", "yml", "ini", "json", "xml":
            return "list.bullet.rectangle"
        case "zip", "gz", "tar", "rar", "7z", "tgz", "txz", "bz2", "xz":
            return "archivebox"
        case "stl", "3mf", "obj", "gltf", "glb", "ply", "step":
            return "cube"
        case "md", "markdown", "mdown", "mkd":
            return "text.book.closed"
        case "epub":
            return "book.closed"
        case "pdf":
            return "doc.richtext"
        case "csv", "tsv":
            return "tablecells"
        default:
            return (kind ?? .other).icon
        }
    }
}

struct FolioBadge: View {
    let text: String
    var prominent = false

    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(prominent ? FolioPalette.accent : FolioPalette.secondaryInk)
            .padding(.horizontal, 6.5)
            .padding(.vertical, 2)
            .background(
                (prominent ? FolioPalette.accent.opacity(0.13) : FolioPalette.line.opacity(0.45)),
                in: Capsule()
            )
            .fixedSize()
    }
}

struct FolioEmptyState<Actions: View>: View {
    let title: String
    let systemImage: String
    let description: String
    @ViewBuilder var actions: () -> Actions

    init(_ title: String, systemImage: String, description: String, @ViewBuilder actions: @escaping () -> Actions = { EmptyView() }) {
        self.title = title
        self.systemImage = systemImage
        self.description = description
        self.actions = actions
    }

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(FolioPalette.accent)
                .frame(width: 52, height: 52)
                .background(FolioPalette.accent.opacity(0.10), in: Circle())
                .accessibilityHidden(true)
            VStack(spacing: 5) {
                Text(title)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(FolioPalette.ink)
                Text(description)
                    .font(.callout)
                    .foregroundStyle(FolioPalette.secondaryInk)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 300)
            }
            actions()
                .padding(.top, 4)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 32)
        .frame(maxWidth: .infinity)
    }
}

struct FolioAppearanceSwatch: View {
    enum Mode: String, CaseIterable, Identifiable {
        case system, light, dark
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
    }

    let mode: Mode
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                preview
                    .frame(height: 52)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(selected ? FolioPalette.accent : FolioPalette.line, lineWidth: selected ? 2 : 1)
                    }
                Text(mode.title)
                    .font(.caption.weight(selected ? .semibold : .regular))
                    .foregroundStyle(selected ? FolioPalette.accent : FolioPalette.secondaryInk)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Appearance: \(mode.title)")
        .accessibilityIdentifier("appearance-swatch-\(mode.rawValue)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private var preview: some View {
        switch mode {
        case .light:
            miniWindow(surface: Color(red: 0.949, green: 0.957, blue: 0.973),
                       paper: Color(red: 0.988, green: 0.988, blue: 0.992),
                       ink: Color(red: 0.11, green: 0.13, blue: 0.16),
                       accent: Color(red: 0.23, green: 0.36, blue: 0.57))
        case .dark:
            miniWindow(surface: Color(red: 0.094, green: 0.110, blue: 0.141),
                       paper: Color(red: 0.071, green: 0.086, blue: 0.114),
                       ink: Color(red: 0.90, green: 0.92, blue: 0.95),
                       accent: Color(red: 0.50, green: 0.66, blue: 0.91))
        case .system:
            HStack(spacing: 0) {
                miniWindow(surface: Color(red: 0.949, green: 0.957, blue: 0.973),
                           paper: Color(red: 0.988, green: 0.988, blue: 0.992),
                           ink: Color(red: 0.11, green: 0.13, blue: 0.16),
                           accent: Color(red: 0.23, green: 0.36, blue: 0.57))
                miniWindow(surface: Color(red: 0.094, green: 0.110, blue: 0.141),
                           paper: Color(red: 0.071, green: 0.086, blue: 0.114),
                           ink: Color(red: 0.90, green: 0.92, blue: 0.95),
                           accent: Color(red: 0.50, green: 0.66, blue: 0.91))
            }
        }
    }

    private func miniWindow(surface: Color, paper: Color, ink: Color, accent: Color) -> some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                RoundedRectangle(cornerRadius: 1.5).fill(accent.opacity(0.65)).frame(width: 14, height: 3)
                RoundedRectangle(cornerRadius: 1.5).fill(ink.opacity(0.2)).frame(width: 12, height: 2.5)
                RoundedRectangle(cornerRadius: 1.5).fill(ink.opacity(0.2)).frame(width: 10, height: 2.5)
                Spacer(minLength: 0)
            }
            .padding(5)
            .frame(width: 24)
            .background(surface)
            VStack(alignment: .leading, spacing: 4) {
                RoundedRectangle(cornerRadius: 1.5).fill(ink.opacity(0.75)).frame(width: 24, height: 3.5)
                RoundedRectangle(cornerRadius: 1).fill(ink.opacity(0.28)).frame(maxWidth: .infinity, maxHeight: 2)
                RoundedRectangle(cornerRadius: 1).fill(ink.opacity(0.28)).frame(width: 30, height: 2)
                Spacer(minLength: 0)
            }
            .padding(6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(paper)
        }
    }
}

enum ReaderFontStyle: String, CaseIterable, Identifiable, Sendable {
    case system
    case editorial
    case quattro

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: "Default"
        case .editorial: "Editorial"
        case .quattro: "Quattro"
        }
    }

    var isSerif: Bool { self == .editorial }

    static func resolve(stored: String?, legacySerif: Bool) -> ReaderFontStyle {
        if let stored, let parsed = ReaderFontStyle(rawValue: stored) { return parsed }
        return legacySerif ? .editorial : .system
    }
}

struct FolioTypographyPreview: View {
    let size: Double
    let style: ReaderFontStyle
    var proseFontName: String? = nil
    var codeFontName: String? = nil

    private var previewDesign: Font.Design {
        switch style {
        case .system: .default
        case .editorial: .serif
        case .quattro: .monospaced
        }
    }

    private func proseFont(size: CGFloat, weight: Font.Weight) -> Font {
        if let name = proseFontName, !name.isEmpty {
            return .custom(name, size: size)
        }
        return .system(size: size, weight: weight, design: previewDesign)
    }

    private func codeFont(size: CGFloat) -> Font {
        if let name = codeFontName, !name.isEmpty {
            return .custom(name, size: size)
        }
        return .system(size: size, weight: .regular, design: .monospaced)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("The Quiet Reading Room")
                .font(proseFont(size: min(22, max(15, size * 1.15)), weight: .semibold))
                .foregroundStyle(FolioPalette.ink)
            Text("Clear margins, measured line length, and restrained slate tones keep your focus on the page.")
                .font(proseFont(size: min(19, max(12, size * 0.88)), weight: .regular))
                .foregroundStyle(FolioPalette.secondaryInk)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
            Text("let leading = 1.66 // independent code font")
                .font(codeFont(size: min(15, max(11, size * 0.76))))
                .foregroundStyle(FolioPalette.secondaryInk)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(FolioPalette.inset, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(FolioPalette.paper, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(FolioPalette.line, lineWidth: 1)
        }
    }
}
