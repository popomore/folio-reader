import AppKit
import SwiftUI

struct ReaderWindow: View {
    @ObservedObject var model: ReaderModel
    @State private var foldersWidth = WorkspaceColumns.defaultFolders
    @State private var outlineWidth = WorkspaceColumns.defaultOutline
    @GestureState private var foldersOffset: CGFloat = 0
    @GestureState private var outlineOffset: CGFloat = 0

    private var windowTitle: String { model.showingGit ? "Git" : model.active?.title ?? "Folio" }

    var body: some View {
        GeometryReader { geometry in
            let contentHeight = max(0, geometry.size.height - StatusBar.height - 1)
            let folders = model.sidebar ? foldersWidth + foldersOffset : nil
            let outline = model.inspector && !model.showingGit ? outlineWidth + outlineOffset : nil
            let target = ReaderSplitStyle.workspace.sideBySideWidth
            let columns = WorkspaceColumns(width: geometry.size.width, folders: folders, outline: outline,
                                           contentTarget: model.showingGit ? 480 : (model.split ? target : 350))
            let splitColumns = model.split ? columns : WorkspaceColumns(width: geometry.size.width,
                folders: folders, outline: outline, contentTarget: target)
            let splitDirection = ReaderSplitStyle.workspace.direction(
                for: CGSize(width: splitColumns.content, height: contentHeight)
            )
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    if folders != nil {
                        LibrarySidebar(model: model, width: columns.folders)
                            .frame(width: columns.folders, height: contentHeight)
                            .clipped()
                        PaneDivider(leadingFill: WorkspaceStyle.surface,
                                    trailingTopFill: WorkspaceStyle.inset, trailingTopHeight: 38,
                                    label: "Resize Sidebar",
                                    value: "\(Int(columns.folders.rounded())) points",
                                    offset: $foldersOffset) { movement in
                            foldersWidth = WorkspaceColumns.clamp(foldersWidth + movement, to: WorkspaceColumns.folderWidths)
                        } reset: { foldersWidth = WorkspaceColumns.defaultFolders }
                    }
                    Group {
                        if model.showingGit, let location = model.gitLocation {
                            GitView(location: location, refreshID: model.gitRefresh)
                                .id(location)
                        } else {
                            ReaderSplit(isSplit: model.split) {
                                ReaderPane(model: model, pane: .left, splitDirection: splitDirection)
                            } right: {
                                ReaderPane(model: model, pane: .right, splitDirection: splitDirection)
                            }
                        }
                    }
                    .frame(width: columns.content, height: contentHeight)
                    .clipped()
                    if outline != nil {
                        PaneDivider(growsForward: false, label: "Resize Outline", value: "\(Int(columns.outline.rounded())) points",
                                    offset: $outlineOffset) { movement in
                            outlineWidth = WorkspaceColumns.clamp(outlineWidth + movement, to: WorkspaceColumns.outlineWidths)
                        } reset: { outlineWidth = WorkspaceColumns.defaultOutline }
                        Inspector(tab: model.active, width: columns.outline)
                            .frame(width: columns.outline, height: contentHeight)
                            .clipped()
                    }
                }
                .frame(height: contentHeight)
                WorkspaceRule()
                StatusBar(model: model, splitDirection: splitDirection)
            }
        }
        .onChange(of: model.cloud.sharedFolders, initial: true) { _, urls in model.updateSharedFolders(urls) }
        .tint(FolioPalette.accent)
        .background(WorkspaceStyle.surface)
        .toolbarBackground(WorkspaceStyle.inset, for: .windowToolbar)
        .toolbarBackground(.visible, for: .windowToolbar)
        .navigationTitle(windowTitle)
        .toolbar {
            if #available(macOS 26, *) {
                ToolbarItem(placement: .principal) { titleView }
                    .sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .principal) { titleView }
            }
        }
        .alert("Folio", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button("OK") { model.error = nil }
        } message: { Text(model.error ?? "") }
    }

    private var titleView: some View {
        HStack(spacing: 8) {
            Text(windowTitle).foregroundStyle(FolioPalette.ink)
            if model.showingGit, let location = model.gitLocation {
                Text(location.displayPath).foregroundStyle(WorkspaceStyle.secondaryText)
            }
        }
        .font(.system(size: 13, weight: .medium))
        .lineLimit(1).truncationMode(.middle)
        .frame(maxWidth: 400)
    }
}

private extension Pane {
    func label(in direction: ReaderSplitStyle.Direction) -> String {
        guard direction == .vertical else { return label }
        return self == .left ? "Top" : "Bottom"
    }
}

struct ReaderPane: View {
    @ObservedObject var model: ReaderModel
    let pane: Pane
    let splitDirection: ReaderSplitStyle.Direction
    @State private var tabFrames: [UUID: CGRect] = [:]
    @State private var insertionX: CGFloat?
    @State private var targetingEmptyPane = false
    @State private var readerSize: CGSize = .zero
    @State private var targetingSplit = false

    var body: some View {
        let group = model.groups[pane] ?? ReaderModel.Group()
        let stack = splitDirection == .vertical
        let splitEdge: Alignment = stack ? .bottom : .trailing
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                tabBar(group)
                paneActions(group.active)
            }
            .frame(height: 38)
            .background(WorkspaceStyle.inset)
            .overlay(alignment: .bottom) { WorkspaceRule() }
            if let tab = group.active {
                ReaderBreadcrumbs(tab: tab, model: model) { location in
                    model.focus(pane)
                    model.open(location)
                }
                .id(tab.id)
                TabDocument(tab: tab, appearance: model.appearance, setMediaActivity: model.setMediaActivity, follow: { model.follow($0, from: tab) })
                    .id(tab.id)
                    .onGeometryChange(for: CGSize.self, of: { $0.size }) { readerSize = $0 }
                    .overlay(alignment: splitEdge) {
                        if !model.split {
                            Color.clear
                                .frame(width: stack ? nil : readerSize.width / 4,
                                       height: stack ? readerSize.height / 4 : nil)
                                .onDrop(of: [TabDrag.type], delegate: SplitOnTabDrop(model: model, targetingSplit: $targetingSplit))
                        }
                    }
                    .overlay(alignment: splitEdge) {
                        if targetingSplit && !model.split {
                            Rectangle().fill(WorkspaceStyle.focus.opacity(0.12))
                                .overlay { Rectangle().strokeBorder(WorkspaceStyle.focus, lineWidth: 1) }
                                .frame(width: stack ? nil : readerSize.width / 2,
                                       height: stack ? readerSize.height / 2 : nil)
                                .allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
            } else {
                FolioEmptyState(
                    model.split ? "Open a file in this pane" : "Open a file",
                    systemImage: "doc.text",
                    description: model.sidebar ? "Choose a file in the sidebar, or open one from disk." : "Show the sidebar or open a file from disk."
                ) {
                    VStack(spacing: 12) {
                        Button("Open File…") { model.focus(pane); model.choose() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.regular)
                        let suggestions = Array(model.visibleRecent.prefix(3))
                        if !suggestions.isEmpty {
                            VStack(spacing: 4) {
                                Text("CONTINUE READING")
                                    .font(.system(size: 10, weight: .semibold))
                                    .tracking(1.1)
                                    .foregroundStyle(WorkspaceStyle.secondaryText)
                                ForEach(suggestions, id: \.self) { entry in
                                    Button {
                                        model.focus(pane)
                                        model.openRecent(entry)
                                    } label: {
                                        HStack(spacing: 6) {
                                            FileIcon(name: entry.name, kind: nil)
                                            Text(entry.name)
                                                .font(.system(size: 13))
                                                .foregroundStyle(FolioPalette.ink)
                                                .lineLimit(1)
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(WorkspaceStyle.surface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                        .overlay {
                                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                .strokeBorder(WorkspaceStyle.line, lineWidth: 1)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.top, 4)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onDrop(of: [TabDrag.type], isTargeted: $targetingEmptyPane) { providers in
                    TabDrag.receive(providers, in: pane, before: nil, model: model)
                }
                .overlay {
                    if targetingEmptyPane {
                        Rectangle().strokeBorder(WorkspaceStyle.focus, lineWidth: 2)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(alignment: .center) {
            PaneFocus { model.focus(pane) }
        }
        .background(WorkspaceStyle.paper)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(pane.label(in: model.split ? splitDirection : .horizontal)) Reader")
    }

    private func tabBar(_ group: ReaderModel.Group) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 5) {
                    ForEach(group.tabs) { tab in
                        TabButton(model: model, pane: pane, tab: tab, selected: group.selected == tab.id,
                                  focused: model.focusedPane == pane)
                            .id(tab.id)
                            .background {
                                GeometryReader { geometry in
                                    Color.clear.preference(key: TabFrames.self, value: [tab.id: geometry.frame(in: .named(pane))])
                                }
                            }
                    }
                }.padding(.horizontal, 8).padding(.top, 6)
            }
            .scrollIndicators(.hidden)
            .onChange(of: group.selected, initial: true) { _, selected in
                if let selected { proxy.scrollTo(selected) }
            }
            .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { _ in
                if let selected = group.selected { proxy.scrollTo(selected) }
            }
        }
        .accessibilityLabel("\(pane.label(in: model.split ? splitDirection : .horizontal)) Tabs")
        .coordinateSpace(.named(pane))
        .onPreferenceChange(TabFrames.self) { tabFrames = $0 }
        .contentShape(Rectangle())
        .onDrop(of: [TabDrag.type], delegate: TabStripDrop(model: model, pane: pane, tabs: group.tabs.map(\.id),
                                                          frames: tabFrames, insertionX: $insertionX))
        .overlay(alignment: .topLeading) {
            if let insertionX {
                GeometryReader { geometry in
                    Rectangle().fill(WorkspaceStyle.focus).frame(width: 2)
                        .offset(x: max(0, min(insertionX, geometry.size.width - 2)))
                }
                .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }

    private func paneActions(_ tab: ReaderTab?) -> some View {
        let showingOutline = model.inspector && model.focusedPane == pane
        return HStack(spacing: 10) {
            Button {
                model.focus(pane)
                model.inspector = !showingOutline
            } label: {
                WorkspaceIcon.outline.frame(width: 26, height: 26)
            }
            .buttonStyle(WorkspaceButton(selected: showingOutline))
            .disabled(!showingOutline && tab?.preview == nil)
            .accessibilityLabel(showingOutline ? "Hide Outline" : "Show Outline")
            .help(showingOutline ? "Hide Outline" : "Show Outline")

            if let tab, let file = tab.location.url {
                Group {
                    CopyPathButton(url: file).help("Copy File Path")
                    DownloadFileButton(url: file, model: model)
                        .disabled(tab.loading || tab.dirty || tab.isRelocating)
                        .help("Download to Mac…")
                }
                .labelStyle(.iconOnly)
                .buttonStyle(WorkspaceButton())
                .frame(width: 26, height: 26)
                Menu {
                    ShareFileActions(location: tab.location, model: model, readOnly: tab.cloudReadOnly)
                } label: {
                    Label("Share", systemImage: "square.and.arrow.up")
                        .labelStyle(.iconOnly).frame(width: 26, height: 26)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("Share")
            }
            Button {
                if tab != nil { model.focus(pane) }
                model.toggleSplit()
            } label: {
                Image(systemName: splitDirection == .vertical ? "rectangle.split.1x2" : "rectangle.split.2x1")
                    .frame(width: 26, height: 26)
            }
            .buttonStyle(WorkspaceButton(selected: model.split))
            .accessibilityLabel(model.split ? "Merge Panes" : "Split Pane")
            .help(model.split ? "Merge Panes" : "Split Pane")
        }
        .font(.system(size: 15))
        .foregroundStyle(FolioPalette.ink)
        .tint(FolioPalette.ink)
        .padding(.trailing, 9)
    }
}

private struct TabFrames: PreferenceKey {
    static let defaultValue: [UUID: CGRect] = [:]

    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

private struct TabButton: View {
    let model: ReaderModel
    let pane: Pane
    @ObservedObject var tab: ReaderTab
    let selected: Bool
    let focused: Bool
    @State private var hovered = false

    var body: some View {
        let weight: Font.Weight = selected ? .semibold : .regular
        HStack(spacing: 2) {
            Button {
                model.activate(tab, in: pane)
            } label: {
                HStack(spacing: 8) {
                    FileIcon(name: tab.title, kind: tab.document?.kind)
                    Text(tab.title)
                        .font(.system(size: 14, weight: weight))
                        .foregroundStyle(selected ? FolioPalette.ink : WorkspaceStyle.secondaryText)
                        .lineLimit(1).truncationMode(.middle)
                }
                .frame(minWidth: 124, alignment: .leading)
                .padding(.leading, 12)
                .padding(.vertical, 5)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .onDrag { TabDrag.itemProvider(for: tab.id) }
            Button { model.close(tab, in: pane) } label: {
                Image(systemName: tab.dirty ? "circle.fill" : "xmark")
                    .font(.system(size: tab.dirty ? 6 : 8, weight: .semibold))
                    .foregroundStyle(tab.dirty ? WorkspaceStyle.focus : WorkspaceStyle.secondaryText)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close \(tab.title)")
            .opacity(selected || tab.dirty || hovered ? 1 : 0.0)
        }
        .font(.system(size: 12, weight: weight))
        .frame(maxWidth: 224)
        .padding(.trailing, 4)
        .frame(height: 32)
        .background {
            let shape = UnevenRoundedRectangle(topLeadingRadius: 8, topTrailingRadius: 8)
            shape
                .fill(selected ? (focused ? WorkspaceStyle.paper : WorkspaceStyle.selection.opacity(0.65)) : (hovered ? WorkspaceStyle.hover : WorkspaceStyle.line.opacity(0.36)))
                .overlay {
                    if selected {
                        shape.strokeBorder(WorkspaceStyle.line, lineWidth: 1)
                    }
                }
                .overlay(alignment: .top) {
                    if selected && focused {
                        Rectangle()
                            .fill(FolioPalette.accent)
                            .frame(height: 2)
                            .clipShape(UnevenRoundedRectangle(topLeadingRadius: 8, topTrailingRadius: 8))
                    }
                }
        }
        .animation(.easeOut(duration: 0.12), value: hovered)
        .animation(.easeOut(duration: 0.12), value: selected)
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .help(tab.location.displayPath)
        .contextMenu {
            Button("Move to Other Pane") { model.move(tab, from: pane, to: pane.other) }
            if let file = tab.location.url {
                FileActions(location: tab.location, model: model, readOnly: tab.cloudReadOnly)
                OpenWithMenu(file: file, model: model)
            }
            Divider()
            Button("Close Tab") { model.close(tab, in: pane) }
        }
    }
}

struct TabDocument: View {
    @ObservedObject var tab: ReaderTab
    let appearance: Appearance
    let setMediaActivity: (UUID, Bool) -> Void
    let follow: (URL) -> Void
    var themes: ThemeLibrary = .shared
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var findFocus: Bool

    private var theme: FolioTheme { themes.resolved(colorScheme == .dark ? .dark : .light) }

    var body: some View {
        Group {
            switch tab.mode {
            case .reading:
                readingPane
            case .source:
                SourceEditor(
                    text: $tab.draft, name: tab.title, theme: theme,
                    onAttach: { tab.sourceView = $0 },
                    onDetach: { if tab.sourceView === $0 { tab.sourceView = nil } }
                )
            case .split:
                ReaderSplit(isSplit: true, style: .sourcePreview) {
                    SourceEditor(
                        text: $tab.draft, name: tab.title, theme: theme,
                        onAttach: { tab.sourceView = $0 },
                        onDetach: { if tab.sourceView === $0 { tab.sourceView = nil } }
                    )
                } right: {
                    readingPane
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .alert("Folio", isPresented: Binding(get: { tab.error != nil }, set: { if !$0 { tab.error = nil } })) {
            Button("OK") { tab.error = nil }
        } message: { Text(tab.error ?? "") }
    }

    private var readingPane: some View {
        VStack(spacing: 0) {
            if tab.finding, tab.canFind, tab.mode != .source {
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(WorkspaceStyle.secondaryText)
                        TextField("Find in document", text: $tab.query)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                            .focused($findFocus)
                            .onAppear { findFocus = true }
                            .onSubmit { tab.web?.find(tab.query) }
                        if !tab.query.isEmpty {
                            Button("Clear", systemImage: "xmark.circle.fill") { tab.query = "" }
                                .labelStyle(.iconOnly)
                                .buttonStyle(.plain)
                                .foregroundStyle(WorkspaceStyle.secondaryText)
                        }
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 26)
                    .background(WorkspaceStyle.paper, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(WorkspaceStyle.line, lineWidth: 1)
                    }
                    Button("Previous Match", systemImage: "chevron.up") { tab.web?.find(tab.query, backwards: true) }
                        .labelStyle(.iconOnly).buttonStyle(WorkspaceButton()).frame(width: 26, height: 24).disabled(tab.query.isEmpty)
                    Button("Next Match", systemImage: "chevron.down") { tab.web?.find(tab.query) }
                        .labelStyle(.iconOnly).buttonStyle(WorkspaceButton()).frame(width: 26, height: 24).disabled(tab.query.isEmpty)
                    Button("Done") { tab.finding = false }
                        .buttonStyle(.borderless)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(WorkspaceStyle.focus)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(WorkspaceStyle.surface)
                .onExitCommand { tab.finding = false }
                WorkspaceRule()
            }
            readingContent.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private var readingContent: some View {
        if tab.loading {
            ProgressView("Opening \(tab.title)…").controlSize(.small)
        } else if let error = tab.previewError {
            ContentUnavailableView("Preview unavailable", systemImage: "doc", description: Text(error))
        } else if let error = tab.loadError {
            ContentUnavailableView {
                Label("Couldn’t open this file", systemImage: "exclamationmark.circle")
            } description: { Text(error) } actions: {
                Button("Reload from Disk", action: tab.load)
            }
        } else if let document = tab.document, let file = tab.location.url {
            if let preview = tab.preview {
                ReaderWeb(tab: tab, follow: follow, root: tab.location.root, path: tab.location.path,
                          page: preview, appearance: appearance, theme: theme)
                    .id(preview.isHTML)
            } else if document.kind == .ebook {
                EbookReader(parent: tab, file: file, depth: tab.archiveDepth, appearance: appearance,
                            setMediaActivity: setMediaActivity)
                    .id(tab.id)
            } else if document.kind == .archive {
                AnyView(ArchiveReader(file: file, depth: tab.archiveDepth, appearance: appearance,
                                      setMediaActivity: setMediaActivity))
                    .id(tab.id)
            } else {
                NativePreview(file: file, kind: document.kind, bytes: document.bytes,
                              playbackChanged: { setMediaActivity(tab.id, $0) },
                              initialPosition: tab.readingPosition, positionChanged: tab.updateReadingPosition)
            }
        }
    }
}

/// The reader contains AppKit and WebKit views, so track clicks without taking
/// their focus, selection or pointer events.
private struct PaneFocus: NSViewRepresentable {
    let focus: () -> Void

    func makeNSView(context: Context) -> Monitor { Monitor() }
    func updateNSView(_ view: Monitor, context: Context) { view.focus = focus }

    @MainActor
    final class Monitor: NSView {
        var focus: (() -> Void)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
                if let self, event.window === window, bounds.contains(convert(event.locationInWindow, from: nil)) {
                    focus?()
                }
                return event
            }
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

struct StatusBar: View {
    static let height: CGFloat = 34

    @ObservedObject var model: ReaderModel
    let splitDirection: ReaderSplitStyle.Direction

    var body: some View {
        HStack(spacing: 6) {
            workspaceControls
            Spacer(minLength: 12)
            if let tab = model.active, !model.showingGit {
                DocumentStatus(tab: tab, model: model, paneName: model.split ? model.focusedPane.label(in: splitDirection) : nil)
                WorkspaceRule(vertical: true).frame(height: 14)
            }
            readingControls
        }
        .foregroundStyle(WorkspaceStyle.secondaryText)
        .tint(FolioPalette.ink)
        .padding(.horizontal, 10)
        .frame(height: Self.height)
        .background(WorkspaceStyle.inset)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Status Bar")
    }

    private var workspaceControls: some View {
        HStack(spacing: 4) {
            iconButton(model.sidebar ? "Hide Sidebar" : "Show Sidebar", selected: model.sidebar,
                       action: { model.sidebar.toggle() }) {
                WorkspaceIcon.folderTree
            }
            iconButton(model.showingGit ? "Back to Reading" : "Open Git View", selected: model.showingGit,
                       action: { model.showingGit.toggle() }) {
                Image(systemName: "arrow.triangle.branch")
            }
            .disabled(model.gitLocation == nil)
        }
    }

    private var readingControls: some View {
        Menu {
            ThemePickers(model: model)
            Divider()
            Picker("Reading Style", selection: $model.appearance.fontStyle) {
                ForEach(ReaderFontStyle.allCases) { style in
                    Text(style.title).tag(style)
                }
            }
            Divider()
            Button("Increase Text Size") { model.appearance.size = min(30, model.appearance.size + 1) }
                .disabled(model.appearance.size >= 30)
            Button("Decrease Text Size") { model.appearance.size = max(13, model.appearance.size - 1) }
                .disabled(model.appearance.size <= 13)
            Button("Reset Text Size") { model.appearance.size = Appearance.defaultSize }
        } label: {
            Text("Aa").font(.system(size: 14, weight: .medium))
        }
        .menuStyle(.borderlessButton).fixedSize()
        .accessibilityLabel("Reading Appearance")
        .help("Reading Appearance")
        .padding(.horizontal, 6)
        .disabled(model.showingGit)
    }

    private func iconButton<Icon: View>(_ title: String, selected: Bool, action: @escaping () -> Void,
                                        @ViewBuilder icon: () -> Icon) -> some View {
        Button(action: action) {
            icon()
                .font(.system(size: 12, weight: .medium))
                .frame(width: 27, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(WorkspaceButton(selected: selected))
        .accessibilityLabel(title)
        .help(title)
    }
}

private struct DocumentStatus: View {
    @ObservedObject var tab: ReaderTab
    let model: ReaderModel
    let paneName: String?

    var body: some View {
        HStack(spacing: 9) {
            if let state {
                FolioBadge(text: state, prominent: tab.dirty || tab.editing)
            }
            if let paneName { Text(paneName + " Pane") }
            if let document = tab.document {
                if document.canReadAloud, !tab.editing, !tab.loading, tab.loadError == nil {
                    ArticleSpeechControls(speech: tab.speech, model: model, tabID: tab.id)
                        .id(tab.id)
                }
                Menu {
                    if tab.canEdit {
                        Picker("Document Mode", selection: Binding(get: { tab.mode }, set: { model.setMode($0, for: tab) })) {
                            Text("Reading").tag(ReaderMode.reading)
                            Text("Source").tag(ReaderMode.source)
                            Text("Source and Preview").tag(ReaderMode.split)
                        }
                        .pickerStyle(.inline)
                        Divider()
                    }
                    if let file = tab.location.url {
                        CopyPathButton(url: file)
                        DownloadFileButton(url: file, model: model).disabled(tab.dirty || tab.isRelocating)
                        OpenWithMenu(file: file, model: model)
                        Divider()
                    }
                    Text(ByteCountFormatter.string(fromByteCount: document.bytes, countStyle: .file))
                } label: {
                    Text(document.kind.label)
                        .font(.system(size: 14))
                }
                .menuStyle(.borderlessButton).fixedSize()
                .help("Document Mode and File Actions")
            }
        }
        .font(.system(size: WorkspaceStyle.detailTextSize))
        .foregroundStyle(WorkspaceStyle.secondaryText)
        .lineLimit(1)
        .padding(.horizontal, 4)
        .accessibilityElement(children: .contain)
    }

    private var state: String? {
        if tab.loading { return "Opening…" }
        if tab.loadError != nil { return "Unavailable" }
        if tab.dirty { return "Unsaved" }
        return tab.editing ? "Editing" : nil
    }
}

private struct ArticleSpeechControls: View {
    let speech: ReadAloud
    let model: ReaderModel
    let tabID: UUID
    @AppStorage("readAloudChineseVoice") private var voice = "lin"

    var body: some View {
        HStack(spacing: 4) {
            if speech.active {
                ReadAloudPlayback(speech: speech)
            } else {
                Menu {
                    ReadAloudActions(speech: speech)
                } label: {
                    Image(systemName: "speaker.wave.2").frame(height: 24)
                } primaryAction: {
                    speech.read(chineseVoice: voice)
                }
                .menuStyle(.borderlessButton).fixedSize()
                .accessibilityLabel("Read Aloud")
                .help("Read Aloud with NeuTTS Mini 1")
                .disabled(speech.page == nil)
                .workspaceControls(on: "inset")
            }
        }
        .modifier(ReadAloudPrompts(speech: speech))
        .onChange(of: speech.active) { _, active in model.setMediaActivity(tabID, active: active) }
        .onDisappear { model.setMediaActivity(tabID, active: false) }
    }
}
