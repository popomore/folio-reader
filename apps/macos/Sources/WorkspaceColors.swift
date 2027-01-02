import Foundation

/// Workspace colors belong to one appearance in settings. They never become a document theme.
enum WorkspaceColors {
    static let fields = ["surface", "paper", "inset", "ink", "secondary-text", "focus", "selection", "hover", "line"]
    static let labels = ["surface": "Sidebar", "paper": "Active Tab", "inset": "Toolbars", "ink": "Text",
                         "secondary-text": "Secondary Text", "focus": "Accent", "selection": "Selection",
                         "hover": "Hover", "line": "Dividers"]

    static func original(_ theme: FolioTheme) -> FolioTheme.Palette {
        var colors = theme["workspace"]
        for key in ["ink", "paper", "inset"] { colors[key] = theme["reader"][key] }
        return colors
    }

    static func matching(_ theme: ThemeFile) -> FolioTheme.Palette? {
        let reader = theme.kind == .reader
        let group = reader ? "colors" : "editor"
        guard let paper = theme.color(group, reader ? "paper" : "background"),
              let ink = theme.color(group, reader ? "ink" : "foreground"),
              let focus = theme.color(group, reader ? "link" : "cursor") else { return nil }
        let surface = paper.mixed(with: ink, amount: 0.045)
        return ["paper": paper, "ink": ink, "surface": surface, "focus": focus,
                "inset": theme.color(group, "inset") ?? paper.mixed(with: ink, amount: 0.08),
                "line": theme.color(group, "line") ?? paper.mixed(with: ink, amount: 0.19),
                "secondary-text": theme.color(group, "muted") ?? paper.mixed(with: ink, amount: 0.72),
                "hover": surface.mixed(with: ink, amount: 0.05),
                "selection": surface.mixed(with: focus, amount: 0.17)]
    }
}

extension ThemeColor {
    fileprivate func mixed(with other: ThemeColor, amount: Double) -> ThemeColor {
        let rgb = [24, 16, 8].map { shift in
            let a = Double((rgba >> shift) & 255)
            let b = Double((other.rgba >> shift) & 255)
            return String(format: "%02x", Int((a + (b - a) * amount).rounded()))
        }
        return (try? ThemeColor("#" + rgb.joined())) ?? self
    }
}
