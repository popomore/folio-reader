import SwiftUI

struct Inspector: View {
    let tab: ReaderTab?

    var body: some View {
        if let tab {
            TabOutline(tab: tab)
        } else {
            OutlineSurface(headings: [], disabled: true) { _ in }
        }
    }
}

private struct TabOutline: View {
    @ObservedObject var tab: ReaderTab

    var body: some View {
        OutlineSurface(headings: tab.preview?.headings ?? [], disabled: tab.mode == .source || tab.previewError != nil) { id in
            tab.web?.heading(id)
        }
    }
}

private struct OutlineSurface: View {
    @Environment(\.colorScheme) private var colorScheme
    let headings: [Heading]
    let disabled: Bool
    let jump: (String) -> Void

    struct State: Encodable, Equatable {
        struct Row: Encodable, Equatable {
            let id: String
            let title: String
            let depth: Int
        }

        let dark: Bool
        let disabled: Bool
        let rows: [Row]
        let title = "Outline"
        let details = "No headings in this file."
    }

    var body: some View {
        let rows = headings.map { State.Row(id: $0.id, title: $0.title, depth: max(0, $0.level - 1)) }
        NativeShellSurface(region: .outline,
                           state: State(dark: colorScheme == .dark, disabled: disabled, rows: rows)) { action, _ in
            if action.name == "heading", let id = action.id, !disabled { jump(id) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(WorkspaceStyle.surface)
        .accessibilityLabel("Outline")
    }
}
