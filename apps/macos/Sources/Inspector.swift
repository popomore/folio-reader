import SwiftUI

struct Inspector: View {
    let tab: ReaderTab?
    let width: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text("Outline")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(FolioPalette.ink)
                Spacer(minLength: 0)
                if let count = tab?.preview?.headings.count, count > 0 {
                    FolioBadge(text: "\(count)")
                }
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .workspaceHeader()
            if let tab {
                TabOutline(tab: tab, compact: width < 170)
            } else {
                FolioEmptyState("No Headings", systemImage: "list.bullet.indent",
                                description: "Open a Markdown document to jump between sections.")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(WorkspaceStyle.surface)
    }
}

private struct TabOutline: View {
    @ObservedObject var tab: ReaderTab
    let compact: Bool

    var body: some View {
        let headings = tab.preview?.headings ?? []
        if headings.isEmpty {
            FolioEmptyState("No Headings", systemImage: "list.bullet.indent",
                            description: "Headings in this document will appear here.")
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(headings) { heading in
                        let primary = heading.level <= 2
                        Button {
                            tab.web?.heading(heading.id)
                        } label: {
                            Text(heading.title)
                                .font(.system(size: primary ? 12.5 : 12, weight: primary ? .medium : .regular))
                                .foregroundStyle(primary ? FolioPalette.ink : FolioPalette.secondaryInk)
                                .lineLimit(compact ? 3 : 2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.leading, 8 + CGFloat(max(0, heading.level - 1)) * (compact ? 6 : 10))
                                .padding(.trailing, 8)
                                .padding(.vertical, 5)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(WorkspaceButton())
                        .help(heading.title)
                        .disabled(tab.mode == .source || tab.previewError != nil)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 8)
            }
        }
    }
}
