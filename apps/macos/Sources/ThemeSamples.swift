import SwiftUI

struct ThemeSamples: View {
    let editing: ThemeEditing
    let slot: ThemeSlot
    let appearance: Appearance
    let layout: ThemeEditor.Layout

    var body: some View {
        ReaderSplit(isSplit: layout == .compare, style: .themeComparison) {
            sample(before: layout != .after)
        } right: {
            sample(before: false)
        }
    }

    private func sample(before: Bool) -> some View {
        let draft = editing.draft(slot)
        let file = before ? draft.original : draft.value
        let theme = editing.preview(slot.mode, before: before ? slot.kind : nil)
        let chrome = editing.library.workspaceColors(slot.mode)
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Label(before ? "Before" : "After", systemImage: before ? "clock" : "pencil")
                    .font(.callout.weight(.semibold))
                Spacer(minLength: 4)
                Text(file.name).font(.callout).foregroundStyle(.secondary)
            }
            .lineLimit(1).padding(.horizontal, 14).frame(height: 34)
            .background(Color(nsColor: chrome["surface"]?.nsColor ?? .windowBackgroundColor))
            .environment(\.colorScheme, chrome["surface"]?.controlScheme ?? .light)
            Divider()
            switch slot.kind {
            case .reader:
                ThemeArticle(theme: theme, appearance: appearance)
            case .code:
                GeometryReader { geometry in
                    VStack(spacing: 0) {
                        SourceEditor(text: .constant(Self.swift), name: "Tide.swift", theme: theme, readOnly: true) { view in
                            view.sampleSelection = (view.string as NSString).range(of: "station")
                        }
                        Divider()
                        ThemeArticle(theme: theme, appearance: appearance, blockOnly: true)
                            .frame(height: min(geometry.size.height * 0.43, max(142, appearance.size * 8)))
                    }
                }
            case .workspace:
                WorkspaceSample(colors: file.groups["workspace"] ?? [:], theme: theme, appearance: appearance)
            }
        }
    }

    private static let swift = """
    import Foundation

    // Readings in metres
    struct Tide {
        let station: String
        let height: Double

        var isLow: Bool {
            height < 1.5
        }

        func describe() -> String {
            let label = isLow
                ? "Low tide"
                : "High tide"
            return label + " at " + station
        }
    }

    let tide = Tide(
        station: "North Cove",
        height: 1.4
    )

    print(tide.describe())
    """
}

private struct ThemeArticle: View {
    let theme: FolioTheme
    let appearance: Appearance
    var blockOnly = false
    // Each pane owns its own WebKit coordinator, independent of the open document.
    @StateObject private var tab = ReaderTab(location: FileLocation(root: Bundle.main.bundleURL, path: "Field Notes.md"), readOnly: true)

    var body: some View {
        if let preview = blockOnly ? Self.code : Self.article {
            ReaderWeb(tab: tab, follow: { _ in }, root: tab.location.root, path: tab.location.path,
                      page: .fragment(preview), appearance: appearance, theme: theme)
        } else {
            ContentUnavailableView("Preview unavailable", systemImage: "doc")
        }
    }

    private static let block = """
    ```swift
    // A reading at dawn
    let height = 1.4
    let path = "North Cove"
    ```
    """
    private static let code = try? Core.textPreview(for: "Field Notes.md", source: block)
    private static let article = try? Core.textPreview(for: "Field Notes.md", source: """
    # Field Notes

    At low tide, the **old stone path** is visible again. Check the [tide table](#observations) and record `height` in metres.

    > The first marker disappears an hour before the crossing closes.

    \(block)

    ## Observations

    | Station | Time | Height |
    | --- | --- | ---: |
    | North Cove | 06:20 | 1.4 m |
    | Beacon Hill | 07:45 | 2.1 m |
    """)
}

private struct WorkspaceSample: View {
    let colors: FolioTheme.Palette
    let theme: FolioTheme
    let appearance: Appearance

    private func color(_ key: String) -> Color {
        Color(nsColor: colors[key]?.nsColor ?? .clear)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                sidebar
                color("line").frame(width: 1)
                VStack(spacing: 0) {
                    tabs
                    color("line").frame(height: 1)
                    ThemeArticle(theme: theme, appearance: appearance)
                }
            }
            color("line").frame(height: 1)
            HStack {
                Image(systemName: "sidebar.left")
                Image(systemName: "arrow.triangle.branch")
                Spacer()
                Text("Markdown").font(.caption)
                Text("Aa").fontWeight(.semibold)
            }
            .padding(.horizontal, 10).frame(height: 32)
            .foregroundStyle(color("secondary-text")).background(color("inset"))
        }
        .foregroundStyle(color("ink"))
        .font(.system(size: 12))
        .lineLimit(1)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: "book.fill").foregroundStyle(color("focus"))
                Text("Folio").font(.system(size: 16, weight: .bold, design: .serif))
            }.padding(.horizontal, 6).frame(height: 35)
            row("Inbox", icon: "tray")
            Text("FOLDERS").font(.caption2.weight(.semibold))
                .foregroundStyle(color("secondary-text")).padding(.top, 12).padding(.leading, 6)
            row("Coast", icon: "folder")
            row("Field Notes", icon: "doc.text").background(color("selection"), in: RoundedRectangle(cornerRadius: 5))
            row("Tides", icon: "doc.text").background(color("hover"), in: RoundedRectangle(cornerRadius: 5))
                .help("Hover color")
            row("Archive", icon: "archivebox")
            Spacer(minLength: 0)
            row("Settings", icon: "gearshape").foregroundStyle(color("secondary-text"))
        }
        .padding(7).frame(width: 130).background(color("surface"))
    }

    private func row(_ name: String, icon: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).frame(width: 16).foregroundStyle(color("focus"))
            Text(name)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6).frame(height: 29)
    }

    private var tabs: some View {
        HStack(spacing: 6) {
            Label("Field Notes.md", systemImage: "doc.richtext")
                .padding(.horizontal, 8).frame(height: 30)
                .background(color("paper"), in: RoundedRectangle(cornerRadius: 5))
                .overlay(alignment: .top) { color("focus").frame(height: 2).padding(.horizontal, 4) }
            Text("Tide.swift").foregroundStyle(color("secondary-text"))
            Spacer(minLength: 0)
            Image(systemName: "rectangle.split.2x1").foregroundStyle(color("secondary-text"))
        }
        .padding(.horizontal, 8).frame(height: 40).background(color("inset"))
    }
}
