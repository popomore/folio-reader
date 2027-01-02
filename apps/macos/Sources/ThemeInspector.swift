import SwiftUI

struct ThemeInspector: View {
    @Bindable var draft: ThemeDraft
    let appearance: Appearance
    let editing: ThemeEditing
    let mode: ThemeMode

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(draft.value.kind == .workspace ? "Workspace colors" : draft.value.kind.title + " theme").font(.headline)
                Spacer()
                Picker("Editor", selection: $draft.showJSON) {
                    Text("Fields").tag(false)
                    Text("JSON").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 126)
                .disabled(draft.error != nil)
            }
            .padding(.horizontal, 14).padding(.top, 12)
            if let error = draft.error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red).font(.callout).padding(.horizontal, 14)
                    .lineLimit(3).help(error)
            } else if let contrast = draft.contrast {
                Label(contrast.description, systemImage: contrast.low ? "exclamationmark.triangle" : "circle.lefthalf.filled")
                    .foregroundStyle(contrast.low ? Color.orange : Color.secondary)
                    .font(.callout).padding(.horizontal, 14)
            }
            if draft.showJSON {
                TextEditor(text: Binding(get: { draft.json }, set: { draft.editJSON($0) }))
                    .font(.system(size: 12, design: .monospaced))
                    .autocorrectionDisabled()
                    .accessibilityLabel("Theme JSON")
                    .padding(6).background(.background, in: RoundedRectangle(cornerRadius: 6))
                    .padding([.horizontal, .bottom], 12)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if draft.value.kind == .workspace {
                            workspacePresets
                            colors("Window", group: "workspace", keys: WorkspaceColors.fields)
                        } else if draft.value.kind == .reader {
                            colors("Page", group: "colors", keys: ["paper", "ink", "muted", "link", "inline-code",
                                                                   "line", "line-muted", "inset"])
                        } else {
                            colors("Source editor", group: "editor", keys: ["background", "foreground", "line-number",
                                                                          "active-line-number", "active-line", "cursor", "selection"])
                            colors("Syntax", group: "syntax", keys: Self.syntax)
                            colors("Code blocks", group: "block", keys: ["background", "foreground", "border"])
                            colors("Block syntax overrides", group: "blockSyntax", keys: Self.syntax)
                        }
                        if draft.value.kind != .workspace { fonts }
                    }
                    .padding(14)
                }
            }
        }
    }

    private var workspacePresets: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Start from").font(.headline)
            HStack {
                ForEach(ThemeKind.documentKinds, id: \.self) { kind in
                    let theme = editing.draft(.init(mode: mode, kind: kind)).value
                    Button("Match \(kind.title)") {
                        if let colors = WorkspaceColors.matching(theme) { draft.useWorkspace(colors) }
                    }
                    .help("Copy colors from \(theme.name) once")
                }
                Button("Default") { draft.useWorkspace(editing.library.originalWorkspace(mode)) }
                    .help("Use the original workspace colors for this appearance")
            }
            .controlSize(.small)
            Text("Adjust the colors below, then apply them to this appearance. Your documents keep their own themes.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private static let syntax = ["comment", "keyword", "string", "constant", "type", "function", "tag", "added", "removed"]

    private func colors(_ title: String, group: String, keys: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            if group == "blockSyntax" {
                Text("Empty overrides follow Syntax. Use the link button to restore inheritance.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            ForEach(keys, id: \.self) { key in
                if let value = draft.value.color(group, key) {
                    ThemeColorRow(draft: draft, group: group, key: key, color: value)
                }
            }
        }
    }

    private var fonts: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Fonts").font(.headline)
            let reader = draft.value.kind == .reader
            ForEach(reader ? ["prose", "inline"] : ["editor", "block"], id: \.self) { key in
                let value = draft.value.fonts[key] ?? ""
                let options = key == "prose" ? InstalledFonts.proseFamilies : InstalledFonts.monoFamilies
                Picker(key.capitalized, selection: Binding(get: { value }, set: { draft.setFont($0, key: key) })) {
                    Text("Default").tag("")
                    if !value.isEmpty && !options.contains(value) {
                        Text(InstalledFonts.proseFamilies.contains(value) ? value : "\(value) (Missing)").tag(value)
                    }
                    Divider()
                    ForEach(options, id: \.self) { family in Text(family).tag(family) }
                }
                if key == "prose" ? !appearance.proseFont.isEmpty : (key != "editor" && !appearance.codeFont.isEmpty) {
                    Text("Your font choice in Reading takes priority.").font(.callout).foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct ThemeColorRow: View {
    let draft: ThemeDraft
    let group: String
    let key: String
    let color: ThemeColor
    private var label: String {
        if group == "workspace" { return WorkspaceColors.labels[key] ?? key }
        return switch key {
        case "ink": "Text"
        case "muted": "Quotes"
        case "inset": "Table Header"
        case "line": "Rules"
        case "line-muted": "Table Lines"
        default: key.replacingOccurrences(of: "-", with: " ").capitalized
        }
    }
    private var invalid: String? { draft.invalidColors["\(group).\(key)"] }

    var body: some View {
        let override = group == "blockSyntax"
        let inherited = override && draft.value.groups[group]?[key] == nil
        HStack(spacing: 6) {
            Text(label).lineLimit(1).minimumScaleFactor(0.85)
            Spacer(minLength: 0)
            ColorPicker(label, selection: Binding(
                get: { Color(nsColor: color.nsColor) },
                set: { next in
                    guard let rgb = NSColor(next).usingColorSpace(.sRGB) else { return }
                    var parts = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent, rgb.alphaComponent]
                        .map { Int((min(1, max(0, $0)) * 255).rounded()) }
                    if parts.last == 255 { parts.removeLast() }
                    set("#" + parts.map { String(format: "%02x", $0) }.joined())
                }
            )).labelsHidden().frame(width: 45)
            TextField(label, text: Binding(get: { invalid ?? color.hex }, set: { set($0) }))
                .font(.system(size: 12, design: .monospaced)).frame(width: 87)
                .foregroundStyle(invalid == nil ? (inherited ? Color.secondary : Color.primary) : Color.red)
            Button(override ? "Use Syntax" : "Restore \(label)", systemImage: override ? "link" : "arrow.uturn.backward") {
                draft.restore(group, key: key, inherit: override)
            }
            .labelStyle(.iconOnly).buttonStyle(.borderless)
            .help(override ? "Use Syntax" : "Restore \(label)")
            .disabled(invalid == nil && (override ? inherited : draft.original.color(group, key) == color))
        }
    }

    private func set(_ hex: String) { draft.setColor(hex, group: group, key: key) }
}
