import SwiftUI
import UIKit

struct InboxMoveDestination: Identifiable {
    let id: String
    let title: String
    let isCloud: Bool
    let move: () -> Void
}

struct InboxTriageActions {
    let originLabel: String
    let folders: [InboxMoveDestination]
    let onDelete: () -> Void
}

struct DocumentReader: View {
    @Environment(LibraryStore.self) private var library
    let selection: FileSelection
    var archiveDepth = 0
    var inboxTriage: InboxTriageActions? = nil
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
                      inboxTriage: inboxTriage,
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
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.subheadline)
                                    .foregroundStyle(FolioPalette.warningInk)
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(clip.clipState == "verification" ? "Verification required to import article" : "Web import incomplete")
                                        .font(.footnote.weight(.semibold))
                                        .foregroundStyle(FolioPalette.ink)
                                    Text(webImportError ?? error)
                                        .font(.footnote)
                                        .foregroundStyle(FolioPalette.secondaryInk)
                                }
                            }
                            HStack(spacing: 10) {
                                Button("Open Page to Import") { openPage(clip) }
                                    .buttonStyle(.borderedProminent).controlSize(.small)
                                if clip.clipState != "verification" {
                                    Button("Retry") { library.retryClip(clip) }
                                        .buttonStyle(.bordered).controlSize(.small)
                                }
                            }
                            .padding(.leading, 24)
                        }
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(FolioPalette.warningBackground)
                        .overlay(alignment: .top) { Rectangle().fill(FolioPalette.warningBorder).frame(height: 1) }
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
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.verticalSizeClass) private var heightClass
    @Environment(\.folioColorPalette) private var colorPalette
    @ScaledMetric(relativeTo: .body) private var textSize: CGFloat = 17
    @State private var session: DocumentSession
    @State private var appearanceSheet = false
    @State private var fullSettings = false
    @State private var outline = false
    @State private var movingFromInbox = false
    @State private var heading: HeadingTarget?
    @State private var export: PreviewFile?
    @State private var exporting = false
    @State private var sendingToInbox = false
    @State private var sendNotice: String?
    @State private var discardRecovered = false
    @State private var speech = ReadAloud()
    let cloudItem: CloudItem?
    let archiveDepth: Int
    let inboxTriage: InboxTriageActions?
    let didOpen: () -> Void
    let follow: (String, String?) -> Void
    let title: String?
    private var sharedItem: CloudItem? { session.sharedItem }
    private var compactLayout: Bool {
        // In phone landscape the toolbar has room for the actions. Give the height back to the preview.
        if heightClass == .compact && session.opened?.document.kind == .model { return false }
        return sizeClass == .compact || UIDevice.current.userInterfaceIdiom == .phone
    }
    private var hasHeadings: Bool { !(session.opened?.document.preview?.headings ?? []).isEmpty }
    private var showThumbDock: Bool {
        compactLayout && !session.editing && !session.loading && session.opened != nil && session.evictedURL == nil && !speech.active
    }

    init(session: DocumentSession, fragment: String?, cloudItem: CloudItem?, archiveDepth: Int, title: String?,
         inboxTriage: InboxTriageActions?, didOpen: @escaping () -> Void, follow: @escaping (String, String?) -> Void) {
        _session = State(initialValue: session)
        _heading = State(initialValue: fragment.map { HeadingTarget(fragment: $0) })
        self.follow = follow
        self.cloudItem = cloudItem
        self.archiveDepth = archiveDepth
        self.inboxTriage = inboxTriage
        self.didOpen = didOpen
        self.title = title
    }

    var body: some View {
        @Bindable var session = session
        let _ = colorPalette
        VStack(spacing: 0) {
            if let triage = inboxTriage, !session.editing, session.opened != nil {
                inboxTriageBanner(triage)
            }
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
                .background(FolioPalette.warningBackground)
                .overlay(alignment: .bottom) { Rectangle().fill(FolioPalette.warningBorder).frame(height: 1) }
            }
            if session.evictedURL != nil {
                offlineCloudState
            } else if session.loading {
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
                } else if opened.document.kind == .ebook, let file = opened.preview {
                    EbookReader(file: file.url, depth: archiveDepth,
                                size: Double(textSize) * preferences.scale, fontStyle: preferences.fontStyle)
                        .id(file.url)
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
                    .font(.footnote).foregroundStyle(FolioPalette.removedInk)
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(FolioPalette.warningBackground)
                    .overlay(alignment: .top) { Rectangle().fill(FolioPalette.warningBorder).frame(height: 1) }
            }
            if let sendNotice {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill").font(.caption).foregroundStyle(FolioPalette.accent)
                    Text(sendNotice).font(.footnote).foregroundStyle(FolioPalette.secondaryInk)
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(FolioPalette.surface)
                .overlay(alignment: .top) { Rectangle().fill(FolioPalette.line).frame(height: 1) }
            }
            if showThumbDock {
                floatingThumbDock
                    .padding(.vertical, 8)
                    .padding(.horizontal, 16)
            }
        }
        .background(FolioPalette.paper)
        .navigationTitle(title ?? session.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(FolioPalette.paper, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text(title ?? session.name)
                    .font(.system(.headline, design: .serif, weight: .bold))
                    .lineLimit(1)
                    .allowsTightening(true)
                    .minimumScaleFactor(0.84)
                    .truncationMode(.middle)
                    .foregroundStyle(FolioPalette.ink)
                    .accessibilityAddTraits(.isHeader)
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                if compactLayout {
                    appearanceButton
                    documentActions
                } else {
                    if hasHeadings {
                        Button { outline = true } label: { toolLabel("Document Outline", icon: "list.bullet") }
                    }
                    appearanceButton
                    if session.canEdit {
                        Button { session.beginEditing() } label: { toolLabel("Quick Edit", icon: "square.and.pencil") }
                            .accessibilityIdentifier("toolbar-edit")
                    }
                    if let cloud, !session.readOnly {
                        Button { sendToCloudInbox() } label: { toolLabel("Quick Send to Inbox", icon: "paperplane") }
                            .accessibilityIdentifier("toolbar-send-inbox")
                            .disabled(!cloud.available || sendingToInbox || session.opened == nil || session.hasChanges)
                    }
                    shareFile
                    documentActions
                }
            }
        }
        .modifier(ReadAloudPrompts(speech: speech))
        .onChange(of: session.editing) { _, editing in if editing { speech.stop() } }
        .sheet(isPresented: $fullSettings) { ReadingSettings() }
        .sheet(isPresented: $movingFromInbox) {
            if let triage = inboxTriage {
                moveToFolderSheet(triage)
            }
        }
        .alert("Discard this recovery draft?", isPresented: $discardRecovered) {
            Button("Discard Draft", role: .destructive) { Task { await session.discard() } }
            Button("Cancel", role: .cancel) { }
        } message: { Text("The saved file will be kept.") }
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
            if let file = session.evictedURL, let connection = cloud?.inboxConnection,
               file.deletingLastPathComponent().standardizedFileURL.path == connection.inbox.standardizedFileURL.path,
               connection.isCurrent() {
                session.downloadFromCloud()
            }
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
            session.cancelCloudDownload()
            if session.readOnly, let cloudItem { cloud?.releaseProtection(cloudItem.identity, owner: session.protectionOwner) }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { Task { await session.persistDraft() } }
        }
        .onChange(of: session.hasChanges) { _, _ in updateProtection() }
        .onChange(of: session.recovered) { _, _ in updateProtection() }
        .onChange(of: session.saving) { _, _ in updateProtection() }
    }

    private func inboxTriageBanner(_ triage: InboxTriageActions) -> some View {
        HStack(spacing: 8) {
            Text("In Inbox · \(triage.originLabel)")
                .font(.caption.weight(.medium))
                .foregroundStyle(FolioPalette.secondaryInk)
                .lineLimit(1)
            Spacer(minLength: 4)
            if !triage.folders.isEmpty {
                Button("Move to Folder") { movingFromInbox = true }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(FolioPalette.ink)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(FolioPalette.paper, in: Capsule())
                    .overlay { Capsule().strokeBorder(FolioPalette.line, lineWidth: 1) }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("reader-inbox-move")
            }
            Button("Delete") { triage.onDelete() }
                .font(.caption.weight(.semibold))
                .foregroundStyle(FolioPalette.removedInk)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(FolioPalette.paper, in: Capsule())
                .overlay { Capsule().strokeBorder(FolioPalette.removedInk.opacity(0.35), lineWidth: 1) }
                .buttonStyle(.plain)
                .accessibilityIdentifier("reader-inbox-delete")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(FolioPalette.infoBackground)
        .overlay(alignment: .bottom) { Rectangle().fill(FolioPalette.infoBorder).frame(height: 1) }
    }

    private func moveToFolderSheet(_ triage: InboxTriageActions) -> some View {
        NavigationStack {
            List(triage.folders) { target in
                Button {
                    movingFromInbox = false
                    target.move()
                } label: {
                    HStack(spacing: 12) {
                        FolioFileIcon(name: target.title, kind: nil, isDirectory: true, style: .compact)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(target.title)
                                .font(.body.weight(.medium))
                                .foregroundStyle(FolioPalette.ink)
                            Text(target.isCloud ? "iCloud" : "Local")
                                .font(.caption)
                                .foregroundStyle(FolioPalette.secondaryInk)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 44)
                }
                .listRowBackground(FolioPalette.paper)
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(FolioPalette.surface)
            .navigationTitle("Move to Folder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { movingFromInbox = false }
                }
            }
        }
        .tint(FolioPalette.accent)
        .presentationDetents([.medium])
    }

    private var offlineCloudState: some View {
        VStack(spacing: 14) {
            Image(systemName: "icloud.and.arrow.down")
                .font(.system(size: 34, weight: .medium))
                .foregroundStyle(FolioPalette.accent)
                .accessibilityHidden(true)
            Text(session.downloadingCloud ? "Downloading from iCloud…" : "Not downloaded locally")
                .font(.system(.title3, design: .serif, weight: .bold))
                .foregroundStyle(FolioPalette.ink)
            Text(session.downloadingCloud
                 ? "Fetching \(session.name) (\(Int((session.downloadProgress * 100).rounded()))%)"
                 : "\(session.name) is stored in iCloud Drive. Download to read offline.")
                .font(.callout)
                .foregroundStyle(FolioPalette.secondaryInk)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 280)
            if session.downloadingCloud {
                ProgressView(value: session.downloadProgress)
                    .tint(FolioPalette.accent)
                    .frame(width: 200)
                Button("Cancel") { session.cancelCloudDownload() }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
            } else {
                Button("Download Now") { session.downloadFromCloud() }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .accessibilityIdentifier("download-cloud-file")
            }
            if let error = session.error {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(FolioPalette.removedInk)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 280)
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(FolioPalette.paper)
    }

    private var floatingThumbDock: some View {
        HStack(spacing: 4) {
            if hasHeadings {
                dockButton(title: "Outline", accessibilityLabel: "Document Outline", icon: "list.bullet", active: outline) {
                    outline = true
                }
                dockDivider
            }
            if session.canEdit {
                dockButton(title: "Edit", accessibilityLabel: "Edit", icon: "square.and.pencil") {
                    session.beginEditing()
                }
                dockDivider
            }
            if let cloud, !session.readOnly {
                dockIconButton(label: "Quick Send to Inbox", id: "dock-send-inbox", icon: "paperplane",
                               disabled: !cloud.available || sendingToInbox || session.hasChanges) {
                    sendToCloudInbox()
                }
                dockDivider
            }
            dockIconButton(label: "Share File", id: "dock-share", icon: "square.and.arrow.up", disabled: exporting) {
                triggerShare()
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background {
            Capsule()
                .fill(.ultraThinMaterial)
                .overlay { Capsule().fill(FolioPalette.paper.opacity(0.76)) }
        }
        .overlay {
            Capsule().strokeBorder(FolioPalette.line, lineWidth: 1)
        }
        .shadow(color: Color.black.opacity(0.14), radius: 14, x: 0, y: 6)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("reader-thumb-dock")
    }

    private var dockDivider: some View {
        Rectangle()
            .fill(FolioPalette.line)
            .frame(width: 1, height: 18)
    }

    private func dockButton(title: String, accessibilityLabel: String, icon: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 14.5, weight: .medium))
                Text(title)
                    .font(.system(size: 13, weight: .medium))
            }
            .foregroundStyle(active ? FolioPalette.accent : FolioPalette.secondaryInk)
            .padding(.horizontal, 12)
            .frame(minWidth: 44, minHeight: 44)
            .background(active ? FolioPalette.selection : Color.clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
    }

    private func dockIconButton(label: String, id: String, icon: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(disabled ? FolioPalette.secondaryInk.opacity(0.4) : FolioPalette.secondaryInk)
                .frame(width: 44, height: 44)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }

    @ViewBuilder
    private var appearanceButton: some View {
        if compactLayout {
            Button { appearanceSheet = true } label: {
                Text("Aa")
                    .font(.system(size: 16, weight: .semibold, design: .serif))
                    .foregroundStyle(FolioPalette.accent)
                    .frame(minWidth: 34, minHeight: 34)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Reading Appearance")
            .accessibilityIdentifier("reading-appearance-button")
            .sheet(isPresented: $appearanceSheet) {
                ReadingAppearanceSheet(openFullSettings: { fullSettings = true })
                    .presentationDetents([.height(292), .medium])
                    .presentationDragIndicator(.visible)
                    .presentationBackground(FolioPalette.surface)
            }
        } else {
            Button { appearanceSheet = true } label: {
                Text("Aa")
                    .font(.system(size: 16, weight: .semibold, design: .serif))
                    .foregroundStyle(FolioPalette.accent)
                    .frame(minWidth: 34, minHeight: 34)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Reading Appearance")
            .accessibilityIdentifier("reading-appearance-button")
            .popover(isPresented: $appearanceSheet) {
                ReadingAppearanceSheet(openFullSettings: { fullSettings = true })
                    .frame(width: 328)
            }
        }
    }

    private func toolLabel(_ title: LocalizedStringKey, icon: String) -> some View {
        Label(title, systemImage: icon)
            .labelStyle(.iconOnly)
            .font(.system(size: 18))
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
                Button("Send to iCloud Inbox", systemImage: "tray.and.arrow.up") {
                    sendToCloudInbox()
                }
                .disabled(!cloud.available || sendingToInbox || session.opened == nil || session.hasChanges)
            }
            Button("Reload Document", systemImage: "arrow.clockwise") { Task { await session.load() } }
                .disabled(session.loading)
        } label: { toolLabel("Document Actions", icon: "ellipsis.circle") }
    }

    private var shareFile: some View {
        Button(action: triggerShare) { toolLabel("Share File", icon: "square.and.arrow.up") }
            .disabled(exporting || session.opened == nil)
    }

    private func triggerShare() {
        exporting = true
        Task {
            defer { exporting = false }
            do { export = try await WorkspaceIO.export(session.folder, path: session.path) }
            catch { session.error = error.localizedDescription }
        }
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

    private func sendToCloudInbox() {
        guard let cloud, let opened = session.opened,
              let file = Core.file(session.path, in: opened.access.root) else { return }
        sendingToInbox = true
        Task {
            defer { sendingToInbox = false }
            do {
                if !cloud.available { await cloud.refresh() }
                guard let connection = cloud.inboxConnection else { throw CloudFailure.unavailable }
                let saved = try await InboxIO.sendToCloudInbox(file, connection: connection)
                sendNotice = "Sent \(saved.lastPathComponent) to iCloud Inbox."
            } catch { session.error = error.localizedDescription }
        }
    }
}

private struct DocumentEditor: View {
    @Bindable var session: DocumentSession
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDiscard = false
    @State private var confirmReload = false
    @State private var showDiff = false
    @State private var copiedDraft = false

    private struct DiffLine: Identifiable {
        let id: Int
        let prefix: String
        let text: String
        let isAdded: Bool
    }

    private var diffLines: [DiffLine] {
        guard let remote = session.conflictRemoteSource else { return [] }
        let remoteLines = remote.components(separatedBy: .newlines)
        let draftLines = session.draft.components(separatedBy: .newlines)
        let remoteSet = Set(remoteLines)
        let draftSet = Set(draftLines)
        var result: [DiffLine] = []
        var idx = 0
        for line in remoteLines where !draftSet.contains(line) && !line.trimmingCharacters(in: .whitespaces).isEmpty {
            result.append(DiffLine(id: idx, prefix: "- ", text: line, isAdded: false))
            idx += 1
            if result.count >= 8 { break }
        }
        for line in draftLines where !remoteSet.contains(line) && !line.trimmingCharacters(in: .whitespaces).isEmpty {
            result.append(DiffLine(id: idx, prefix: "+ ", text: line, isAdded: true))
            idx += 1
            if result.count >= 16 { break }
        }
        return result
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if session.hasConflict || session.error != nil {
                    conflictBanner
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
            .safeAreaInset(edge: .bottom) {
                markdownAccessoryBar
            }
            .navigationTitle(session.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(FolioPalette.surface, for: .navigationBar)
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
            .confirmationDialog("Reload latest file?", isPresented: $confirmReload, titleVisibility: .visible) {
                Button("Reload and Discard Draft", role: .destructive) {
                    Task {
                        await session.reloadDiscardingDraft()
                        dismiss()
                    }
                }
                Button("Keep Draft", role: .cancel) { confirmReload = false }
            } message: {
                Text("Copy or share your draft first if you want to keep your local edits.")
            }
        }
        .tint(FolioPalette.accent)
        .interactiveDismissDisabled(session.hasChanges || session.saving)
        .onChange(of: session.draft) { session.draftChanged() }
        .onDisappear { Task { await session.persistDraft() } }
    }

    private var conflictBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.subheadline)
                    .foregroundStyle(FolioPalette.warningInk)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.hasConflict ? "File updated elsewhere — save paused" : "Could not save changes")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(FolioPalette.ink)
                    Text(session.error ?? "Your unsaved draft is preserved below.")
                        .font(.footnote)
                        .foregroundStyle(FolioPalette.secondaryInk)
                }
            }
            HStack(spacing: 8) {
                Button(copiedDraft ? "Copied" : "Copy Draft") {
                    UIPasteboard.general.string = session.draft
                    copiedDraft = true
                    Task {
                        try? await Task.sleep(for: .seconds(2))
                        copiedDraft = false
                    }
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(FolioPalette.ink)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(FolioPalette.paper, in: Capsule())
                .overlay { Capsule().strokeBorder(FolioPalette.line, lineWidth: 1) }
                .buttonStyle(.plain)

                if session.conflictRemoteSource != nil {
                    Button(showDiff ? "Hide Diff" : "Compare") { showDiff.toggle() }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(FolioPalette.ink)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(FolioPalette.paper, in: Capsule())
                        .overlay { Capsule().strokeBorder(FolioPalette.line, lineWidth: 1) }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("conflict-compare")
                }

                Button("Reload") { confirmReload = true }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(FolioPalette.removedInk)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(FolioPalette.paper, in: Capsule())
                    .overlay { Capsule().strokeBorder(FolioPalette.removedInk.opacity(0.35), lineWidth: 1) }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("conflict-reload")

                ShareLink("Copy or Share Draft", item: session.draft)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(FolioPalette.accent)
                    .lineLimit(1)
            }
            .padding(.leading, 24)

            if showDiff, !diffLines.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(diffLines) { line in
                        Text(line.prefix + line.text)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(line.isAdded ? FolioPalette.addedInk : FolioPalette.removedInk)
                            .lineLimit(2)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(FolioPalette.editorBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(FolioPalette.line, lineWidth: 1) }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(FolioPalette.warningBackground)
        .overlay(alignment: .bottom) { Rectangle().fill(FolioPalette.warningBorder).frame(height: 1) }
    }

    private var markdownAccessoryBar: some View {
        HStack(spacing: 6) {
            ForEach([("#", "\n## "), ("**", "**bold**"), ("`", "`code`"), ("[ ]", "\n- [ ] "), (">", "\n> ")], id: \.0) { key, snippet in
                Button(key) {
                    session.draft.append(snippet)
                }
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundStyle(FolioPalette.ink)
                .frame(minWidth: 34, minHeight: 30)
                .padding(.horizontal, 6)
                .background(FolioPalette.paper, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(FolioPalette.line, lineWidth: 1) }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 4)
            Button(session.saving ? "Saving…" : "Save") {
                Task { if await session.save() { dismiss() } }
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 13)
            .frame(height: 30)
            .background(
                (!session.hasChanges || session.saving) ? FolioPalette.accent.opacity(0.42) : FolioPalette.accent,
                in: Capsule()
            )
            .buttonStyle(.plain)
            .disabled(!session.hasChanges || session.saving)
            .accessibilityLabel("Quick Save")
            .accessibilityIdentifier("editor-bar-save")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(FolioPalette.surface)
        .overlay(alignment: .top) { Rectangle().fill(FolioPalette.line).frame(height: 1) }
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
