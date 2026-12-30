import SwiftUI

struct DocumentReader: View {
    @Environment(LibraryStore.self) private var library
    let selection: FileSelection
    var archiveDepth = 0
    var didOpen: () -> Void = {}
    let follow: (String, String?) -> Void
    @State private var webImport: WebImportRequest?
    @State private var webImportError: String?

    private struct WebImportRequest: Identifiable {
        let file: LibraryLooseFile
        let source: URL
        let original: Data
        var id: String { file.id }
    }

    var body: some View {
        ReaderContent(session: selection.session(storage: library.storage),
                      fragment: selection.fragment, cloudItem: selection.cloudItem, archiveDepth: archiveDepth,
                      title: library.looseFiles.first { $0.folderID == selection.folder.id && $0.path == selection.path }?.title,
                      didOpen: didOpen, follow: follow)
            .id(selection.id)
            .task(id: selection.id) {
                guard selection.openWebImport,
                      let clip = library.looseFiles.first(where: { $0.folderID == selection.folder.id && $0.path == selection.path }),
                      clip.webURL != nil, clip.clipState != "saved" else { return }
                openPage(clip)
            }
            .onChange(of: library.looseFiles.first { $0.folderID == selection.folder.id && $0.path == selection.path }?.clipState) { _, state in
                webImportError = nil
                if state == "saved" {
                    let session = selection.session(storage: library.storage)
                    Task { await session.revalidateObservedFile() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let clip = library.looseFiles.first(where: { $0.folderID == selection.folder.id && $0.path == selection.path }), clip.webURL != nil {
                    if clip.clipState == "fetching" || clip.clipState == "pending" {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Saving Web Content…")
                                .foregroundStyle(FolioPalette.secondaryInk)
                        }
                        .font(.footnote.weight(.medium))
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .frame(maxWidth: .infinity)
                        .background(FolioPalette.surface)
                        .overlay(alignment: .top) { Rectangle().fill(FolioPalette.line).frame(height: 1) }
                    } else if let error = clip.clipError {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(webImportError ?? error).font(.footnote).foregroundStyle(FolioPalette.secondaryInk)
                            HStack(spacing: 10) {
                                Button("Open Page to Import") { openPage(clip) }
                                    .buttonStyle(.borderedProminent).controlSize(.small)
                                if clip.clipState != "verification" {
                                    Button("Retry") { library.retryClip(clip) }
                                        .buttonStyle(.bordered).controlSize(.small)
                                }
                            }
                        }
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(FolioPalette.surface)
                        .overlay(alignment: .top) { Rectangle().fill(FolioPalette.line).frame(height: 1) }
                    }
                }
            }
            .sheet(item: $webImport) { request in
                WebArticleImportView(source: request.source) { content, images in
                    let session = selection.session(storage: library.storage)
                    guard !session.hasChanges, !session.recovered, !session.editing, !session.saving else {
                        throw CoreError(message: "Save or discard your draft before importing the article.")
                    }
                    try library.saveWebArticle(content, images: images, for: request.file, original: request.original)
                }
            }
    }

    private func openPage(_ clip: LibraryLooseFile) {
        do {
            let session = selection.session(storage: library.storage)
            guard !session.hasChanges, !session.recovered, !session.editing, !session.saving, let source = clip.webURL else {
                throw CoreError(message: "Save or discard your draft before importing the article.")
            }
            webImportError = nil
            webImport = WebImportRequest(file: clip, source: source, original: try library.webImportOriginal(clip))
        } catch { webImportError = error.localizedDescription }
    }
}

private struct ReaderContent: View {
    @Environment(ReaderPreferences.self) private var preferences
    @Environment(CloudLibrary.self) private var cloud: CloudLibrary?
    @Environment(\.scenePhase) private var scenePhase
    @ScaledMetric(relativeTo: .body) private var textSize: CGFloat = 17
    @State private var session: DocumentSession
    @State private var settings = false
    @State private var outline = false
    @State private var heading: HeadingTarget?
    @State private var export: PreviewFile?
    @State private var exporting = false
    @State private var didSend = false
    @State private var sendFolder = false
    @State private var discardRecovered = false
    @State private var speech = ReadAloud()
    let cloudItem: CloudItem?
    let archiveDepth: Int
    let didOpen: () -> Void
    let follow: (String, String?) -> Void
    let title: String?
    private var sharedItem: CloudItem? { session.sharedItem }

    init(session: DocumentSession, fragment: String?, cloudItem: CloudItem?, archiveDepth: Int, title: String?,
         didOpen: @escaping () -> Void, follow: @escaping (String, String?) -> Void) {
        _session = State(initialValue: session)
        _heading = State(initialValue: fragment.map { HeadingTarget(fragment: $0) })
        self.follow = follow
        self.cloudItem = cloudItem
        self.archiveDepth = archiveDepth
        self.didOpen = didOpen
        self.title = title
    }

    var body: some View {
        @Bindable var session = session
        VStack(spacing: 0) {
            if session.recovered {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Unsaved draft recovered", systemImage: "arrow.uturn.backward")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(FolioPalette.ink)
                    HStack(spacing: 10) {
                        if session.canEdit {
                            Button("Review") { session.beginEditing() }
                                .buttonStyle(.borderedProminent).controlSize(.small)
                        }
                        if session.readOnly {
                            ShareLink("Share Recovered Draft", item: session.draft)
                                .buttonStyle(.bordered).controlSize(.small)
                            Button("Discard Draft", role: .destructive) { discardRecovered = true }
                                .buttonStyle(.borderless).controlSize(.small)
                        }
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(FolioPalette.surface)
                .overlay(alignment: .bottom) { Rectangle().fill(FolioPalette.line).frame(height: 1) }
            }
            if session.loading {
                ProgressView("Opening Document…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let opened = session.opened {
                if let page = opened.document.readerPage {
                    ReaderWeb(access: opened.access, path: session.path, page: page,
                              size: Double(textSize) * preferences.scale, fontStyle: preferences.fontStyle,
                              heading: heading, error: $session.error, follow: follow,
                              initialPosition: session.readingPosition,
                              revision: session.revision, positionChanged: updatePosition, speech: speech)
                        .id(page.isHTML)
                } else if opened.document.kind == .model, let file = Core.file(session.path, in: opened.access.root) {
                    ModelReader(file: file)
                } else if opened.document.kind == .archive, let file = opened.preview {
                    ArchiveReader(file: file.url, depth: archiveDepth)
                } else if let file = opened.preview {
                    NativeReader(file: file.url, kind: opened.document.kind,
                        initialPosition: session.readingPosition, positionChanged: updatePosition)
                } else {
                    ContentUnavailableView("Preview Unavailable", systemImage: opened.document.kind.icon,
                                           description: Text("This file type has no iOS preview. Use Share to open it in another app."))
                }
            } else {
                ContentUnavailableView {
                    Label("Document Unavailable", systemImage: "doc.badge.ellipsis")
                } description: { Text(session.error ?? "This file could not be opened.") } actions: {
                    Button("Try Again") { Task { await session.load() } }
                }
            }
            if speech.active {
                HStack {
                    Text("NeuTTS Mini 1").font(.footnote.weight(.medium))
                    Spacer()
                    ReadAloudPlayback(speech: speech)
                }
                .padding(.horizontal, 16)
                .foregroundStyle(FolioPalette.ink)
                .background(FolioPalette.surface)
                .overlay(alignment: .top) { Rectangle().fill(FolioPalette.line).frame(height: 1) }
            }
            if let error = session.error, session.opened != nil {
                Text(error)
                    .font(.footnote).foregroundStyle(.red)
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(FolioPalette.surface)
                    .overlay(alignment: .top) { Rectangle().fill(FolioPalette.line).frame(height: 1) }
            }
            if session.readOnly, cloudItem?.storage == .copy {
                HStack(spacing: 6) {
                    Image(systemName: "icloud").font(.caption).foregroundStyle(FolioPalette.accent)
                    Text("iCloud reading copy. Edit the original file to make changes.")
                        .font(.footnote).foregroundStyle(FolioPalette.secondaryInk)
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(FolioPalette.surface)
                .overlay(alignment: .top) { Rectangle().fill(FolioPalette.line).frame(height: 1) }
            }
            if didSend, let notice = cloud?.notice {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill").font(.caption).foregroundStyle(FolioPalette.accent)
                    Text(notice).font(.footnote).foregroundStyle(FolioPalette.secondaryInk)
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(FolioPalette.surface)
                .overlay(alignment: .top) { Rectangle().fill(FolioPalette.line).frame(height: 1) }
            }
        }
        .background(FolioPalette.paper)
        .navigationTitle(title ?? session.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(FolioPalette.paper, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .principal) {
                HStack(spacing: 4) {
                    Text(title ?? session.name)
                        .font(.system(.headline, design: .serif, weight: .bold))
                        .lineLimit(1)
                        .allowsTightening(true)
                        .minimumScaleFactor(0.82)
                        .truncationMode(.middle)
                        .foregroundStyle(FolioPalette.ink)
                        .accessibilityAddTraits(.isHeader)
                        .frame(maxWidth: .infinity)
                    readingTools.fixedSize()
                }
            }
        }
        .modifier(ReadAloudPrompts(speech: speech))
        .onChange(of: session.editing) { _, editing in if editing { speech.stop() } }
        .sheet(isPresented: $settings) { ReadingSettings() }
        .alert("Discard this recovery draft?", isPresented: $discardRecovered) {
            Button("Discard Draft", role: .destructive) { Task { await session.discard() } }
            Button("Cancel", role: .cancel) { }
        } message: { Text("The saved reading copy will be kept.") }
        .confirmationDialog("Read this folder on your other devices?", isPresented: $sendFolder, titleVisibility: .visible) {
            Button("Add Folder with Assets") { send(folder: true) }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("A reading copy of the selected folder and its visible files will be added to iCloud. The original folder will be kept.")
        }
        .sheet(isPresented: $outline) {
            NavigationStack {
                List(session.opened?.document.preview?.headings ?? []) { item in
                    let primary = item.level <= 2
                    Button {
                        heading = HeadingTarget(fragment: item.id)
                        outline = false
                    } label: {
                        Text(item.title)
                            .font(primary ? .body.weight(.medium) : .subheadline)
                            .foregroundStyle(primary ? FolioPalette.ink : FolioPalette.secondaryInk)
                            .padding(.leading, CGFloat(max(0, item.level - 1)) * 12)
                            .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                    }
                    .listRowBackground(FolioPalette.paper)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .background(FolioPalette.paper)
                .navigationTitle("Contents")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { outline = false } } }
            }
            .tint(FolioPalette.accent)
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $session.editing) { DocumentEditor(session: session) }
        .sheet(item: $export) { file in ShareSheet(file: file.url) }
        .task {
            await session.resumeObservation()
            await session.loadIfNeeded()
            guard !Task.isCancelled else { return }
            if session.opened != nil { didOpen() }
            if session.opened != nil, let item = sharedItem {
                var position = session.readingPosition
                position.path = session.path
                cloud?.recordPosition(item.identity, position: position)
            }
            updateProtection()
        }
        .onChange(of: session.revision) { _, _ in
            speech.stop()
            if session.opened != nil, !session.loading { didOpen() }
        }
        .onDisappear {
            session.stopObservation()
            if session.readOnly, let cloudItem { cloud?.releaseProtection(cloudItem.identity, owner: session.protectionOwner) }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { Task { await session.persistDraft() } }
        }
        .onChange(of: session.hasChanges) { _, dirty in
            updateProtection()
        }
        .onChange(of: session.recovered) { _, recovered in
            updateProtection()
        }
        .onChange(of: session.saving) { _, saving in
            updateProtection()
        }
        .userActivity(CloudEnvironment.activityType,
            isActive: sharedItem.map { cloud?.canContinue($0) == true } == true && session.opened != nil && cloud?.testOnly != true) { activity in
            if let item = sharedItem {
                var position = session.readingPosition
                position.path = session.path
                CloudContinuation.configure(activity, item: item, position: position,
                    folder: item.storage == .linked ? session.opened?.access.root : nil)
            }
        }
    }

    private var readingTools: some View {
        HStack(spacing: 0) {
            if let headings = session.opened?.document.preview?.headings, !headings.isEmpty {
                Button { outline = true } label: { toolLabel("Document Outline", icon: "list.bullet") }
            }
            Button { settings = true } label: { toolLabel("Reading Appearance", icon: "textformat") }
            shareFile
            documentActions
        }
        .buttonStyle(.plain)
    }

    private func toolLabel(_ title: LocalizedStringKey, icon: String) -> some View {
        Label(title, systemImage: icon)
            .labelStyle(.iconOnly)
            .font(.system(size: 20))
            .foregroundStyle(FolioPalette.accent)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .accessibilityLabel(title)
    }

    private var documentActions: some View {
        Menu {
            if session.opened?.document.canReadAloud == true, !speech.active {
                Section("NeuTTS Mini 1") { ReadAloudActions(speech: speech) }
            }
            if session.canEdit {
                Button("Edit Document", systemImage: "square.and.pencil") { session.beginEditing() }
            }
            if let cloud, !session.readOnly {
                Section("Read on Other Devices") {
                    if let opened = session.opened, FileManager.default.isUbiquitousItem(at: opened.access.root.appendingPathComponent(session.path)) {
                        Button("Link iCloud Original", systemImage: "icloud") { send(folder: false) }
                    } else {
                        Button("Create Reading Copy", systemImage: "icloud.and.arrow.up") { send(folder: false) }
                        Button("Add Folder with Assets", systemImage: "folder.badge.plus") { sendFolder = true }
                    }
                }.disabled(!cloud.available || cloud.sharing || session.opened == nil || session.hasChanges)
            }
            Button("Reload Document", systemImage: "arrow.clockwise") { Task { await session.load() } }
                .disabled(session.loading)
        } label: { toolLabel("Document Actions", icon: "ellipsis.circle") }
    }

    private var shareFile: some View {
        Button {
            exporting = true
            Task {
                defer { exporting = false }
                do { export = try await WorkspaceIO.export(session.folder, path: session.path) }
                catch { session.error = error.localizedDescription }
            }
        } label: { toolLabel("Share File", icon: "square.and.arrow.up") }
        .disabled(exporting || session.opened == nil)
    }

    private func updateProtection() {
        guard session.readOnly, let cloudItem else { return }
        cloud?.setProtected(cloudItem.identity, session.hasChanges || session.recovered || session.saving,
            owner: session.protectionOwner, document: session.path)
    }

    private func updatePosition(_ position: CloudPosition) {
        var position = position
        position.path = session.path
        position.revision = session.revision
        session.readingPosition = position
        if let sharedItem { cloud?.recordPosition(sharedItem.identity, position: position) }
    }

    private func send(folder: Bool) {
        guard let cloud, let opened = session.opened else { return }
        Task {
            do {
                session.sharedItem = try await cloud.send(root: opened.access.root, path: session.path, folder: folder,
                                                         position: session.readingPosition)
                didSend = true
            }
            catch { session.error = error.localizedDescription }
        }
    }
}

private struct DocumentEditor: View {
    @Bindable var session: DocumentSession
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDiscard = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let error = session.error {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(error).font(.subheadline).foregroundStyle(.red)
                        ShareLink("Copy or Share Draft", item: session.draft)
                    }.padding().frame(maxWidth: .infinity, alignment: .leading).background(.quaternary)
                }
                TextEditor(text: $session.draft)
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(FolioPalette.ink)
                    .scrollContentBackground(.hidden)
                    .background(FolioPalette.editorBackground)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(FolioPalette.editorBackground)
                    .accessibilityLabel("Document Source")
                    .accessibilityIdentifier("document-source")
                    .disabled(session.saving)
            }
            .navigationTitle(session.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if session.hasChanges { confirmDiscard = true }
                        else { dismiss() }
                    }.disabled(session.saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(session.saving ? "Saving…" : "Save") {
                        Task { if await session.save() { dismiss() } }
                    }
                    .disabled(!session.hasChanges || session.saving)
                    .keyboardShortcut("s", modifiers: .command)
                }
            }
            .confirmationDialog("Discard unsaved changes?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Discard Changes", role: .destructive) { Task { await session.discard() } }
                Button("Keep Editing") { confirmDiscard = false }
            }
        }
        .interactiveDismissDisabled(session.hasChanges || session.saving)
        .onChange(of: session.draft) { session.draftChanged() }
        .onDisappear { Task { await session.persistDraft() } }
    }
}

extension PreviewFile: Identifiable {
    var id: URL { url }
}

private struct ShareSheet: UIViewControllerRepresentable {
    let file: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        #if DEBUG && targetEnvironment(simulator)
        if let value = ProcessInfo.processInfo.environment["FOLIO_UI_TEST_SHARE_URL"],
           let url = URL(string: value), ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
            return UIActivityViewController(activityItems: [url], applicationActivities: nil)
        }
        #endif
        return UIActivityViewController(activityItems: [file], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
