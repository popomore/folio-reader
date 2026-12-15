import AppKit
import SwiftUI

@MainActor
enum WorkspaceStyle {
    static let navigationTextSize: CGFloat = 13
    static let detailTextSize: CGFloat = 12

    static var surface: Color { FolioPalette.surface }
    static var paper: Color { FolioPalette.paper }
    static var inset: Color { FolioPalette.inset }
    static var line: Color { FolioPalette.line }
    static var selection: Color { FolioPalette.selection }
    static var hover: Color { FolioPalette.hover }
    static var focus: Color { FolioPalette.accent }
    static var secondaryText: Color { FolioPalette.secondaryInk }
}

extension ThemeColor {
    var nsColor: NSColor {
        NSColor(srgbRed: CGFloat((rgba >> 24) & 255) / 255,
                green: CGFloat((rgba >> 16) & 255) / 255,
                blue: CGFloat((rgba >> 8) & 255) / 255,
                alpha: CGFloat(rgba & 255) / 255)
    }
}

@MainActor
enum WorkspaceIcon {
    static let folderTree = template("folder-tree", fallback: "list.bullet.indent")
    static let outline = template("lucide-list-tree", fallback: "list.bullet.indent")
    static let openAs = template("lucide-external-link", fallback: "arrow.up.right.square")

    private static func template(_ name: String, fallback: String) -> Image {
        guard let url = Bundle.main.url(forResource: name, withExtension: "svg"),
              let image = NSImage(contentsOf: url), image.isValid else {
            return Image(systemName: fallback)
        }
        image.size = NSSize(width: 16, height: 16)
        image.isTemplate = true
        return Image(nsImage: image)
    }
}

extension View {
    func workspaceHeader() -> some View {
        frame(height: 34)
            .background(WorkspaceStyle.surface)
            .overlay(alignment: .bottom) { WorkspaceRule() }
    }
}

struct WorkspaceRule: View {
    var vertical = false

    var body: some View {
        Rectangle()
            .fill(WorkspaceStyle.line)
            .frame(width: vertical ? 1 : nil, height: vertical ? nil : 1)
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }
}

struct WorkspaceButton: ButtonStyle {
    var selected = false
    var cornerRadius: CGFloat = 6

    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration, selected: selected, cornerRadius: cornerRadius)
    }

    private struct Face: View {
        let configuration: Configuration
        let selected: Bool
        let cornerRadius: CGFloat
        @State private var hovered = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .background(background, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .opacity(enabled ? 1 : 0.45)
                .animation(.easeOut(duration: 0.12), value: hovered)
                .animation(.easeOut(duration: 0.12), value: selected)
                .onHover { hovered = $0 }
        }

        private var background: Color {
            if selected || configuration.isPressed { return WorkspaceStyle.selection }
            return hovered && enabled ? WorkspaceStyle.hover : .clear
        }
    }
}
