import SwiftUI
#if os(macOS)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

enum FolioColorPalette: String, CaseIterable, Identifiable, Sendable {
    case warm
    case slate
    var id: String { rawValue }
}

private struct FolioColorPaletteKey: EnvironmentKey {
    static let defaultValue: FolioColorPalette = .warm
}

extension EnvironmentValues {
    var folioColorPalette: FolioColorPalette {
        get { self[FolioColorPaletteKey.self] }
        set { self[FolioColorPaletteKey.self] = newValue }
    }
}

@MainActor
enum FolioPalette {
    static var activePalette: FolioColorPalette = .warm

    #if os(macOS)
    private static func adaptive(group: String, key: String, lightFallback: UInt32, darkFallback: UInt32, slateFallback: UInt32? = nil) -> Color {
        func color(_ mode: ThemeMode, fallback: UInt32) -> NSColor {
            let override = ThemeLibrary.shared.workspaceOverrides[mode]?[key]
            return nsColor(rgba: override?.rgba ?? ThemeStore.shared[mode][group][key]?.rgba ?? fallback)
        }
        let light = color(.light, fallback: lightFallback)
        let dark = color(.dark, fallback: darkFallback)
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

    private static func uiColor(group: String, key: String, lightFallback: UInt32, darkFallback: UInt32, slateFallback: UInt32? = nil) -> UIColor {
        let lightRGBA: UInt32
        if activePalette == .slate, let slateFallback {
            lightRGBA = slateFallback
        } else {
            lightRGBA = bundledLight[group][key]?.rgba ?? lightFallback
        }
        let light = uiColor(rgba: lightRGBA)
        let dark = uiColor(rgba: bundledDark[group][key]?.rgba ?? darkFallback)
        return makeDynamicUIColor(light: light, dark: dark)
    }

    private nonisolated static func makeDynamicUIColor(light: UIColor, dark: UIColor) -> UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark ? dark : light
        }
    }

    private static func adaptive(group: String, key: String, lightFallback: UInt32, darkFallback: UInt32, slateFallback: UInt32? = nil) -> Color {
        Color(uiColor: uiColor(group: group, key: key, lightFallback: lightFallback, darkFallback: darkFallback, slateFallback: slateFallback))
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
        uiColor(group: "reader", key: "paper", lightFallback: 0xfcfbf8ff, darkFallback: 0x211e1cff, slateFallback: 0xfcfcfdff)
    }

    static var surfaceUIColor: UIColor {
        uiColor(group: "workspace", key: "surface", lightFallback: 0xf3efe9ff, darkFallback: 0x181615ff, slateFallback: 0xf2f4f8ff)
    }
    #endif

    static var surface: Color {
        adaptive(group: "workspace", key: "surface", lightFallback: 0xf3efe9ff, darkFallback: 0x181615ff, slateFallback: 0xf2f4f8ff)
    }

    static var paper: Color {
        adaptive(group: "reader", key: "paper", lightFallback: 0xfcfbf8ff, darkFallback: 0x211e1cff, slateFallback: 0xfcfcfdff)
    }

    static var inset: Color {
        adaptive(group: "reader", key: "inset", lightFallback: 0xf2ede5ff, darkFallback: 0x2a2523ff, slateFallback: 0xf3f5f9ff)
    }

    static var editorBackground: Color {
        adaptive(group: "editor", key: "background", lightFallback: 0xf5f2ecff, darkFallback: 0x1b1817ff, slateFallback: 0xf6f8fbff)
    }

    static var line: Color {
        adaptive(group: "workspace", key: "line", lightFallback: 0xe5dfd6ff, darkFallback: 0x332e2bff, slateFallback: 0xdde2eaff)
    }

    static var selection: Color {
        adaptive(group: "workspace", key: "selection", lightFallback: 0xf2e4dcff, darkFallback: 0x3d2d27ff, slateFallback: 0xe1e8f3ff)
    }

    static var hover: Color {
        adaptive(group: "workspace", key: "hover", lightFallback: 0xefe9e0ff, darkFallback: 0x292422ff, slateFallback: 0xe8edf5ff)
    }

    static var accent: Color {
        adaptive(group: "workspace", key: "focus", lightFallback: 0xa3482eff, darkFallback: 0xdc7c5cff, slateFallback: 0x335892ff)
    }

    static var ink: Color {
        adaptive(group: "reader", key: "ink", lightFallback: 0x1e1b18ff, darkFallback: 0xeae5dfff, slateFallback: 0x1c2129ff)
    }

    static var secondaryInk: Color {
        adaptive(group: "workspace", key: "secondary-text", lightFallback: 0x5f574fff, darkFallback: 0x9e968dff, slateFallback: 0x5a6373ff)
    }

    static var warningBackground: Color {
        adaptive(group: "semantic", key: "warn-bg", lightFallback: 0xfbf1e6ff, darkFallback: 0x2b211aff, slateFallback: 0xfcf4e8ff)
    }

    static var warningBorder: Color {
        adaptive(group: "semantic", key: "warn-border", lightFallback: 0xdfb791ff, darkFallback: 0x63442fff, slateFallback: 0xe2c091ff)
    }

    static var warningInk: Color {
        adaptive(group: "semantic", key: "warn-ink", lightFallback: 0x945b12ff, darkFallback: 0xe6ac56ff, slateFallback: 0x9b5d12ff)
    }

    static var infoBackground: Color {
        adaptive(group: "semantic", key: "info-bg", lightFallback: 0xf6ece6ff, darkFallback: 0x2a201bff, slateFallback: 0xedf3fcff)
    }

    static var infoBorder: Color {
        adaptive(group: "semantic", key: "info-border", lightFallback: 0xdfc0b2ff, darkFallback: 0x5d3e32ff, slateFallback: 0xc3d5eeff)
    }

    static var addedInk: Color {
        adaptive(group: "semantic", key: "added", lightFallback: 0x27694aff, darkFallback: 0x73c499ff, slateFallback: 0x236b48ff)
    }

    static var removedInk: Color {
        adaptive(group: "semantic", key: "removed", lightFallback: 0xb13830ff, darkFallback: 0xe6766eff, slateFallback: 0xb8353eff)
    }

    static func iconTint(for symbol: String, isDirectory: Bool, scheme: ColorScheme) -> Color {
        if isDirectory { return accent }
        switch symbol {
        case "text.book.closed", "book.closed", "book", "doc.text":
            return accent
        case "chevron.left.forwardslash.chevron.right":
            return scheme == .dark ? .teal : Color(red: 0, green: 0.48, blue: 0.48)
        case "doc.richtext":
            return .red
        case "photo", "film", "waveform":
            return scheme == .dark ? .purple : Color(red: 0.48, green: 0.28, blue: 0.80)
        case "archivebox", "doc.zipper":
            return .orange
        case "cube":
            return Color(red: 0.32, green: 0.55, blue: 0.47)
        case "tablecells", "chart.bar.xaxis", "point.3.connected.trianglepath.dotted":
            return scheme == .dark ? .green : Color(red: 0.01, green: 0.52, blue: 0.23)
        case "globe":
            return accent
        default:
            return secondaryInk
        }
    }
}

struct FolioLogoMark: View {
    @Environment(\.folioColorPalette) private var colorPalette
    var size: CGFloat = 22

    var body: some View {
        let _ = colorPalette
        let scale = size / 24.0
        ZStack {
            RoundedRectangle(cornerRadius: 2.75 * scale, style: .continuous)
                .strokeBorder(FolioPalette.ink, lineWidth: max(1.2, 1.65 * scale))
                .frame(width: 16 * scale, height: 18.5 * scale)
            Path { path in
                path.move(to: CGPoint(x: 13.5 * scale, y: 2.75 * scale))
                path.addLine(to: CGPoint(x: 13.5 * scale, y: 10.5 * scale))
                path.addLine(to: CGPoint(x: 15.75 * scale, y: 8.85 * scale))
                path.addLine(to: CGPoint(x: 18.0 * scale, y: 10.5 * scale))
                path.addLine(to: CGPoint(x: 18.0 * scale, y: 2.75 * scale))
                path.closeSubpath()
            }
            .fill(FolioPalette.accent)
            Path { path in
                path.move(to: CGPoint(x: 7.5 * scale, y: 13.75 * scale))
                path.addLine(to: CGPoint(x: 14.5 * scale, y: 13.75 * scale))
                path.move(to: CGPoint(x: 7.5 * scale, y: 17.0 * scale))
                path.addLine(to: CGPoint(x: 12.0 * scale, y: 17.0 * scale))
            }
            .stroke(FolioPalette.ink.opacity(0.55), style: StrokeStyle(lineWidth: max(1.0, 1.5 * scale), lineCap: .round))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct FolioWordmark: View {
    @Environment(\.folioColorPalette) private var colorPalette
    var compact = false

    var body: some View {
        let _ = colorPalette
        HStack(spacing: compact ? 6 : 8) {
            FolioLogoMark(size: compact ? 18 : 25)
            Text("Folio")
                .font(.system(size: compact ? 17 : 26, weight: .bold, design: .serif))
                .foregroundStyle(FolioPalette.ink)
                .lineLimit(1)
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Folio")
    }
}

struct FolioSearchField: View {
    let prompt: String
    @Binding var query: String
    var focus: FocusState<Bool>.Binding? = nil
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(FolioPalette.secondaryInk)
                .accessibilityHidden(true)
            TextField(prompt, text: $query, prompt: Text(prompt).foregroundColor(FolioPalette.secondaryInk))
                .textFieldStyle(.plain)
                .foregroundStyle(FolioPalette.ink)
                .focused(focus ?? $focused)
                .accessibilityLabel(prompt)
                #if os(iOS)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .onSubmit { (focus ?? $focused).wrappedValue = false }
                #else
                .onExitCommand { query = ""; focused = false }
                #endif
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(FolioPalette.secondaryInk)
                        #if os(iOS)
                        .frame(width: 44, height: 44)
                        #endif
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear Search")
            }
        }
        #if os(macOS)
        .font(.system(size: 13))
        .padding(.horizontal, 9)
        .frame(height: 30)
        .background(FolioPalette.paper, in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder((focus ?? $focused).wrappedValue ? FolioPalette.accent : FolioPalette.line, lineWidth: 1)
                .allowsHitTesting(false)
        }
        #else
        .padding(.leading, 12)
        .padding(.trailing, query.isEmpty ? 12 : 0)
        .frame(minHeight: 44)
        .background(FolioPalette.inset, in: RoundedRectangle(cornerRadius: 9))
        .overlay {
            if (focus ?? $focused).wrappedValue {
                RoundedRectangle(cornerRadius: 9)
                    .strokeBorder(FolioPalette.accent, lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
        #endif
    }
}

struct FolioFileIcon: View {
    enum Style { case compact, badge }

    @Environment(\.colorScheme) private var scheme
    @Environment(\.folioColorPalette) private var colorPalette
    let name: String
    let kind: FileKind?
    var isDirectory = false
    var isExpanded = false
    var isWebClip = false
    var style: Style = .compact

    var body: some View {
        let _ = colorPalette
        let symbol = resolvedSymbol
        let tint = FolioPalette.iconTint(for: symbol, isDirectory: isDirectory, scheme: scheme)
        switch style {
        case .compact:
            Image(systemName: symbol)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 16)
                .accessibilityHidden(true)
        case .badge:
            #if os(macOS)
            let side: CGFloat = 38
            #else
            let side: CGFloat = 48
            #endif
            Image(systemName: symbol)
                .font(.system(size: side * 0.49, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: side, height: side)
                .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: side * 0.24, style: .continuous))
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
            return "doc.zipper"
        case "stl", "3mf", "obj", "gltf", "glb", "ply", "step":
            return "cube"
        case "md", "markdown", "mdown", "mkd":
            #if os(macOS)
            return "doc.text"
            #else
            return "book"
            #endif
        case "png", "jpg", "jpeg", "gif", "heic", "webp", "tif", "tiff", "svg", "avif":
            return "photo"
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
    @Environment(\.folioColorPalette) private var colorPalette
    let text: String
    var prominent = false

    var body: some View {
        let _ = colorPalette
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
                    .font(.system(.title3, design: .serif, weight: .bold))
                    .multilineTextAlignment(.center)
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
        case .light: miniWindow.environment(\.colorScheme, .light)
        case .dark: miniWindow.environment(\.colorScheme, .dark)
        case .system:
            HStack(spacing: 0) {
                miniWindow.environment(\.colorScheme, .light)
                miniWindow.environment(\.colorScheme, .dark)
            }
        }
    }

    private var miniWindow: some View {
        let ink = FolioPalette.ink
        let accent = FolioPalette.accent
        return HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                RoundedRectangle(cornerRadius: 1.5).fill(accent.opacity(0.65)).frame(width: 14, height: 3)
                RoundedRectangle(cornerRadius: 1.5).fill(ink.opacity(0.2)).frame(width: 12, height: 2.5)
                RoundedRectangle(cornerRadius: 1.5).fill(ink.opacity(0.2)).frame(width: 10, height: 2.5)
                Spacer(minLength: 0)
            }
            .padding(5)
            .frame(width: 24)
            .background(FolioPalette.surface)
            VStack(alignment: .leading, spacing: 4) {
                RoundedRectangle(cornerRadius: 1.5).fill(ink.opacity(0.75)).frame(width: 24, height: 3.5)
                RoundedRectangle(cornerRadius: 1).fill(ink.opacity(0.28)).frame(maxWidth: .infinity, maxHeight: 2)
                RoundedRectangle(cornerRadius: 1).fill(ink.opacity(0.28)).frame(width: 30, height: 2)
                Spacer(minLength: 0)
            }
            .padding(6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(FolioPalette.paper)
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
                .font(style == .system && (proseFontName ?? "").isEmpty
                      ? .system(size: min(24, max(16, size * 1.3)), weight: .bold, design: .serif)
                      : proseFont(size: min(22, max(15, size * 1.15)), weight: .semibold))
                .foregroundStyle(FolioPalette.ink)
            Text("A narrow path opens between the rocks, leading out to the old lighthouse.")
                .font(proseFont(size: min(19, max(12, size * 0.88)), weight: .regular))
                .foregroundStyle(FolioPalette.secondaryInk)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
            Text("let chapter = 1")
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
