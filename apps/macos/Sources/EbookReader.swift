import SwiftUI

struct EbookReader: View {
    @ObservedObject var parent: ReaderTab
    let file: URL
    let depth: Int
    let appearance: Appearance
    let setMediaActivity: (UUID, Bool) -> Void
    @State private var contents: EbookContents?
    @State private var tab: ReaderTab?
    @State private var selected: String?
    @State private var failure: String?
    @State private var chapterFailure: String?
    @State private var loading = true
    @State private var openingChapter = false
    @State private var chapterTask: Task<Void, Never>?
    @State private var request = UUID()

    private var chapterIndex: Int? { contents?.chapters.firstIndex { $0.path == selected } }

    var body: some View {
        Group {
            if loading {
                ProgressView("Opening book…").controlSize(.small)
            } else if let failure {
                ContentUnavailableView("Couldn’t open this book", systemImage: "book.closed", description: Text(failure))
            } else if let contents {
                VStack(spacing: 0) {
                    controls(contents)
                    Divider()
                    if openingChapter {
                        ProgressView("Opening chapter…").frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if let chapterFailure {
                        ContentUnavailableView("Couldn’t open this chapter", systemImage: "doc.text", description: Text(chapterFailure))
                    } else if let tab {
                        TabDocument(tab: tab, appearance: appearance, setMediaActivity: setMediaActivity, follow: follow)
                            .id(tab.id)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: file) { await load() }
        .onDisappear {
            if let tab { parent.bookPositions[tab.location.path] = tab.scrollOffset }
            chapterTask?.cancel()
            request = UUID()
            parent.bookChapter = nil
        }
    }

    private func controls(_ contents: EbookContents) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                chapterMenu(contents)
                VStack(alignment: .leading, spacing: 2) {
                    Text(contents.title).font(.headline).lineLimit(1)
                    if !contents.author.isEmpty { Text(contents.author).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer(minLength: 0)
                pageControls(contents)
            }
            HStack(spacing: 8) {
                chapterMenu(contents)
                Spacer(minLength: 0)
                pageControls(contents)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(WorkspaceStyle.surface)
    }

    private func chapterMenu(_ contents: EbookContents) -> some View {
        Menu {
            ForEach(contents.navigation) { entry in
                Button(String(repeating: "  ", count: min(entry.level, 8)) + entry.title) { show(entry.link) }
            }
        } label: {
            Label("Contents", systemImage: "list.bullet")
        }
        .help(contents.title)
        .fixedSize()
    }

    private func pageControls(_ contents: EbookContents) -> some View {
        HStack(spacing: 8) {
            Button("Previous Chapter", systemImage: "chevron.left") { move(-1) }
                .labelStyle(.iconOnly).disabled(chapterIndex == nil || chapterIndex == 0)
            Text(chapterIndex.map { "\($0 + 1) / \(contents.chapters.count)" } ?? "Supplement")
                .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                .accessibilityLabel(chapterIndex.map { "Chapter \($0 + 1) of \(contents.chapters.count)" } ?? "Supplement")
            Button("Next Chapter", systemImage: "chevron.right") { move(1) }
                .labelStyle(.iconOnly).disabled(chapterIndex == nil || chapterIndex == contents.chapters.count - 1)
            if let tab {
                Button("Find in Chapter", systemImage: "magnifyingglass") { tab.finding.toggle() }
                    .labelStyle(.iconOnly).disabled(!tab.canFind)
            }
        }
        .fixedSize()
    }

    private func move(_ offset: Int) {
        guard let contents, let index = chapterIndex, contents.chapters.indices.contains(index + offset) else { return }
        show(EbookLink(path: contents.chapters[index + offset].path, fragment: nil))
    }

    private func load() async {
        chapterTask?.cancel()
        request = UUID()
        loading = true
        contents = nil
        parent.bookChapter = nil
        tab = nil
        selected = nil
        failure = nil
        guard depth < 3 else {
            failure = "Books inside archives can be previewed up to three levels deep."
            loading = false
            return
        }
        let worker = Task.detached(priority: .userInitiated) { try EbookContents.open(file) }
        do {
            let opened = try await withTaskCancellationHandler {
                try await worker.value
            } onCancel: { worker.cancel() }
            try Task.checkCancellation()
            contents = opened
            loading = false
            let path = parent.bookPath.flatMap { opened.documents[$0] == nil ? nil : $0 } ?? opened.chapters[0].path
            show(EbookLink(path: path, fragment: nil))
        } catch is CancellationError {
            return
        } catch {
            failure = error.localizedDescription
            loading = false
        }
    }

    private func show(_ link: EbookLink) {
        guard let contents, contents.documents[link.path] != nil else { return }
        chapterTask?.cancel()
        let token = UUID()
        request = token
        if let tab { parent.bookPositions[tab.location.path] = tab.scrollOffset }
        selected = link.path
        parent.bookPath = link.path
        chapterFailure = nil
        if let existing = tab, existing.location.path == link.path {
            openingChapter = false
            if let fragment = link.fragment {
                existing.pendingFragment = fragment
                existing.web?.heading(fragment)
            }
            return
        }
        tab = nil
        parent.bookChapter = nil
        openingChapter = true
        chapterTask = Task {
            let worker = Task.detached(priority: .userInitiated) { try contents.document(at: link.path) }
            do {
                let document = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: { worker.cancel() }
                try Task.checkCancellation()
                guard request == token else { return }
                let opened = ReaderTab(location: FileLocation(root: contents.root, path: link.path), readOnly: true, archiveDepth: depth + 1)
                opened.pendingFragment = link.fragment
                opened.scrollOffset = parent.bookPositions[link.path] ?? 0
                opened.showBookDocument(document)
                tab = opened
                parent.bookChapter = opened
                openingChapter = false
            } catch is CancellationError {
                return
            } catch {
                guard request == token else { return }
                chapterFailure = error.localizedDescription
                openingChapter = false
            }
        }
    }

    private func follow(_ url: URL) {
        guard url.scheme == "folio", url.host == "files" else { return }
        show(EbookLink(path: String(url.path.dropFirst()), fragment: URLComponents(url: url, resolvingAgainstBaseURL: false)?.fragment))
    }
}
