import AppKit
import SwiftUI

struct ThemePickers: View {
    @ObservedObject var model: ReaderModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ForEach(ThemeKind.documentKinds, id: \.self) { kind in
            ThemePicker(editing: .shared, slot: ThemeSlot(mode: scheme == .dark ? .dark : .light, kind: kind),
                        appearance: model.appearance.workspace)
        }
        Button("Customize Themes…") { ThemeEditorWindow.shared.show(model: model) }
    }
}

private struct ThemePicker: View {
    let editing: ThemeEditing
    let slot: ThemeSlot
    let appearance: WorkspaceAppearance
    var activate: () -> Void = {}

    var body: some View {
        let library = editing.library
        let choices = library.choices(slot.kind)
        Picker("\(slot.kind.title) Theme", selection: Binding(
            get: { library.selected(slot).id },
            set: { id in
                if let file = library.themes[id] {
                    activate()
                    editing.select(file, mode: slot.mode, appearance: appearance)
                }
            }
        )) {
            ForEach(choices) { theme in
                let duplicate = choices.contains { $0.id != theme.id && $0.name == theme.name }
                Text(duplicate ? "\(theme.name) · \(theme.id)" : theme.name).tag(theme.id)
            }
        }
        .pickerStyle(.menu)
    }
}

@MainActor
final class ThemeEditorWindow: NSObject, NSWindowDelegate, ObservableObject {
    static let shared = ThemeEditorWindow()
    @Published private(set) var active = false
    private var window: NSWindow?
    private weak var model: ReaderModel?

    func show(model: ReaderModel, kind: ThemeKind? = nil) {
        if let kind { ThemeEditing.shared.targetKind = kind }
        if let window {
            window.makeKeyAndOrderFront(nil)
            return
        }
        self.model = model
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 740),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        self.window = window
        window.title = "Themes"
        window.tabbingMode = .disallowed
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ThemeEditor(model: model, editing: .shared))
        window.contentMinSize = NSSize(width: 740, height: 520)
        window.center()
        window.setFrameAutosaveName("ThemeEditor")
        window.delegate = self
        window.makeKeyAndOrderFront(nil)
    }

    func windowDidBecomeKey(_ notification: Notification) { active = true }
    func windowDidResignKey(_ notification: Notification) { active = false }
    func windowWillClose(_ notification: Notification) { window = nil }

    func windowShouldClose(_ sender: NSWindow) -> Bool { allowClose() }

    func allowClose() -> Bool {
        guard let model else { return true }
        let editing = ThemeEditing.shared
        return editing.protect(editing.dirtySlots, appearance: model.appearance.workspace)
    }
}

struct ThemeEditor: View {
    enum Layout: String, CaseIterable { case before = "Before", compare = "Compare", after = "After" }

    @ObservedObject var model: ReaderModel
    let editing: ThemeEditing
    @Environment(\.colorScheme) private var scheme
    @State private var target: ThemeMode?
    private var kind: ThemeKind { editing.targetKind }
    @State private var layout = Layout.compare
    @State private var compactLayout: Layout?
    @State private var inspectorWidth: CGFloat = 330
    @GestureState private var drag: CGFloat = 0

    private var appearance: WorkspaceAppearance { model.appearance.workspace }
    private var liveMode: ThemeMode { (appearance.colorScheme ?? scheme) == .dark ? .dark : .light }
    private var mode: ThemeMode { target ?? liveMode }
    private var chrome: FolioTheme.Palette { editing.library.workspaceColors(liveMode) }
    private var controls: ColorScheme { chrome["surface"]?.controlScheme ?? scheme }

    private func color(_ key: String) -> Color {
        Color(nsColor: chrome[key]?.nsColor ?? .windowBackgroundColor)
    }
    private var slot: ThemeSlot { ThemeSlot(mode: mode, kind: kind) }

    var body: some View {
        let draft = editing.draft(slot)
        GeometryReader { geometry in
            let widths: ClosedRange<CGFloat> = 310...min(480, max(310, geometry.size.width - 380))
            let base = WorkspaceColumns.clamp(inspectorWidth, to: widths)
            let width = WorkspaceColumns.clamp(base + drag, to: widths)
            let compact = geometry.size.width - width < 600
            let selectedLayout = compact ? Binding<Layout>(
                get: { compactLayout ?? .after },
                set: { compactLayout = $0 }
            ) : $layout
            VStack(spacing: 0) {
                header(draft, layout: selectedLayout)
                Divider()
                HStack(spacing: 0) {
                    inspector(draft).frame(width: width)
                    PaneDivider(label: "Resize Theme Inspector", value: "\(Int(width)) points", offset: $drag,
                                resize: { inspectorWidth = WorkspaceColumns.clamp(base + $0, to: widths) },
                                reset: { inspectorWidth = 330 })
                        .focusable()
                        .onMoveCommand { direction in
                            if direction == .left { inspectorWidth = max(widths.lowerBound, base - 16) }
                            if direction == .right { inspectorWidth = min(widths.upperBound, base + 16) }
                        }
                    ThemeSamples(editing: editing, slot: slot, appearance: model.appearance, layout: selectedLayout.wrappedValue)
                        .environment(\.colorScheme, mode == .dark ? .dark : .light)
                }
                Divider()
                footer(draft)
            }
        }
        .background(color("surface"))
        .tint(color("focus"))
        .environment(\.colorScheme, controls)
        .preferredColorScheme(appearance == .system ? nil : controls)
    }

    private func header(_ draft: ThemeDraft, layout: Binding<Layout>) -> some View {
        HStack(spacing: 16) {
            Picker("Edit appearance", selection: Binding(get: { mode }, set: { target = $0 })) {
                Label("Edit Light", systemImage: "sun.max").tag(ThemeMode.light)
                Label("Edit Dark", systemImage: "moon").tag(ThemeMode.dark)
            }
            .labelsHidden().pickerStyle(.segmented).frame(width: 200)
            Spacer()
            Picker("Preview", selection: layout) {
                ForEach(Layout.allCases, id: \.self) { item in Text(item.rawValue).tag(item) }
            }
            .labelsHidden().pickerStyle(.segmented).frame(width: 238)
            Spacer()
            Button("Import…") { editing.importFile(mode: mode, model: model) }
            Menu("Export") {
                if kind != .workspace {
                    Button("\(kind.title) Theme…") {
                        editing.export(draft.value.id + ".json") { try draft.value.data() }
                    }.disabled(draft.error != nil)
                }
                Button("Saved Settings…") {
                    editing.export("settings.json") { try editing.library.settings(appearance).data() }
                }
                Button("Legacy Folio Format…") {
                    guard editing.confirm("Export saved themes?", "The old format shares table and code block colors. Independent fonts, some syntax colors and theme IDs will be lost.", action: "Export") else { return }
                    editing.export(mode.filename) { try editing.library.legacyData(mode) }
                }
            }.fixedSize()
        }
        .padding(.horizontal, 16).padding(.vertical, 11)
    }

    private func inspector(_ draft: ThemeDraft) -> some View {
        VStack(spacing: 0) {
            VStack(spacing: 6) {
                ForEach(ThemeKind.allCases, id: \.self) { item in
                    let other = ThemeSlot(mode: mode, kind: item)
                    let file = editing.draft(other)
                    HStack(spacing: 8) {
                        Button {
                            editing.targetKind = item
                        } label: {
                            HStack(spacing: 8) {
                                swatch(file.value)
                                Text(item.title).fontWeight(.medium)
                                if file.dirty {
                                    Circle().fill(color("focus")).frame(width: 6, height: 6)
                                        .accessibilityLabel("Unsaved changes")
                                }
                                Spacer(minLength: 0)
                            }
                            .frame(width: item == .workspace ? 148 : 112).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(item == kind ? .isSelected : [])
                        if item == .workspace {
                            Spacer(minLength: 0)
                            Text(mode.rawValue.capitalized).font(.callout).foregroundStyle(.secondary)
                            Image(systemName: "slider.horizontal.3").foregroundStyle(.secondary)
                        } else {
                            ThemePicker(editing: editing, slot: other, appearance: appearance) { editing.targetKind = item }
                                .labelsHidden().frame(maxWidth: .infinity, alignment: .trailing)
                        }
                    }
                    .padding(8)
                    .contentShape(Rectangle())
                    .onTapGesture { editing.targetKind = item }
                    .background(color("paper"), in: RoundedRectangle(cornerRadius: 8))
                    .environment(\.colorScheme, chrome["paper"]?.controlScheme ?? scheme)
                    .overlay {
                        RoundedRectangle(cornerRadius: 8).strokeBorder(color(item == kind ? "focus" : "line"))
                    }
                }
            }
            .padding(10)
            Divider()
            ThemeInspector(draft: draft, appearance: model.appearance, editing: editing, mode: mode)
                .id(ObjectIdentifier(draft))
        }
    }

    private func swatch(_ theme: ThemeFile) -> some View {
        let reader = theme.kind == .reader
        let workspace = theme.kind == .workspace
        let group = workspace ? "workspace" : (reader ? "colors" : "editor")
        let ink = theme.color(group, workspace ? "focus" : (reader ? "ink" : "foreground"))
        let paper = theme.color(group, workspace ? "surface" : (reader ? "paper" : "background"))
        return Group {
            if workspace { Image(systemName: "sidebar.left") }
            else { Text(reader ? "Aa" : "</>") }
        }
            .font(.system(size: 13, weight: .medium, design: reader ? .serif : .monospaced))
            .foregroundStyle(Color(nsColor: ink?.nsColor ?? .textColor))
            .frame(width: 38, height: 29)
            .background(Color(nsColor: paper?.nsColor ?? .textBackgroundColor), in: RoundedRectangle(cornerRadius: 5))
            .overlay { RoundedRectangle(cornerRadius: 5).stroke(.secondary.opacity(0.25)) }
    }

    private func footer(_ draft: ThemeDraft) -> some View {
        let builtIn = editing.library.isBuiltIn(draft.original)
        return HStack(spacing: 12) {
            ControlGroup {
                Button("Undo", systemImage: "arrow.uturn.backward", action: draft.undo).disabled(!draft.canUndo)
                Button("Redo", systemImage: "arrow.uturn.forward", action: draft.redo).disabled(!draft.canRedo)
            }
            .labelStyle(.iconOnly).fixedSize()
            Button("Revert") { editing.revert(slot) }.disabled(!draft.dirty)
            Text(kind == .workspace ? draft.value.name : "\(draft.value.name) · \(builtIn ? "Read-only original" : "Custom")")
                .font(.callout).foregroundStyle(.secondary).lineLimit(1)
            Spacer()
            if kind != .workspace {
                Button("Save Copy…") { editing.save(slot, copy: true, appearance: appearance) }
                    .disabled(draft.error != nil)
                    .keyboardShortcut("s", modifiers: builtIn ? [.command] : [.command, .shift])
            }
            if !builtIn {
                Button(kind == .workspace ? "Apply to \(mode.rawValue.capitalized)" : "Save") {
                    editing.save(slot, copy: false, appearance: appearance)
                }
                .buttonStyle(.borderedProminent).disabled(draft.error != nil || !draft.dirty)
                .keyboardShortcut("s")
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }
}
