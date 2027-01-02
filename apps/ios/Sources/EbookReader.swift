import SwiftUI
import UIKit

struct EbookReader: View {
    let file: URL
    let depth: Int
    let size: Double
    let fontStyle: ReaderFontStyle
    @State private var book: EbookContents?
    @State private var access: FolderAccess?
    @State private var failure: String?

    var body: some View {
        Group {
            if let failure {
                ContentUnavailableView {
                    Label("Couldn’t open this book", systemImage: "book.closed")
                } description: {
                    Text(failure).accessibilityIdentifier("ebook-error")
                }
            } else if let book, let access {
                BookPages(book: book, access: access, size: size, fontStyle: fontStyle)
            } else {
                ProgressView("Opening book…")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            guard book == nil else { return }
            guard depth < 3 else {
                failure = "Books inside archives can be previewed up to three levels deep."
                return
            }
            let worker = Task.detached(priority: .userInitiated) { try EbookContents.open(file) }
            do {
                let opened = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
                try Task.checkCancellation()
                access = try FolderAccess(url: opened.root)
                book = opened
            } catch {
                if !Task.isCancelled { failure = error.localizedDescription }
            }
        }
    }
}

private struct BookPages: View {
    let book: EbookContents
    let access: FolderAccess
    let size: Double
    let fontStyle: ReaderFontStyle
    @State private var selected: String?
    @State private var page: ReaderPage?
    @State private var heading: HeadingTarget?
    @State private var positions: [String: CloudPosition] = [:]
    @State private var showContents = false
    @State private var invalidLink = false
    @State private var failure: String?
    @State private var finder: UIFindInteraction?

    private var path: String { selected ?? book.chapters[0].path }
    private var index: Int? { book.chapters.firstIndex { $0.path == path } }

    var body: some View {
        let current = path
        VStack(spacing: 0) {
            controls
            Divider()
            if let failure {
                ContentUnavailableView {
                    Label("Couldn’t open this chapter", systemImage: "doc.text")
                } description: {
                    Text(failure).accessibilityIdentifier("ebook-chapter-error")
                }
            } else if let page {
                ReaderWeb(access: access, path: current, page: page, size: size, fontStyle: fontStyle,
                          heading: heading, error: $failure, follow: { show(EbookLink(path: $0, fragment: $1)) },
                          initialPosition: positions[current], revision: current,
                          positionChanged: { positions[current] = $0 }, onFindAvailable: { finder = $0 })
                    .id(current)
            } else {
                ProgressView("Opening chapter…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: current) {
            guard page == nil else { return }
            let worker = Task.detached(priority: .userInitiated) { try book.document(at: current) }
            do {
                let document = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
                try Task.checkCancellation()
                guard let preview = document.preview else {
                    throw CoreError(message: "This EPUB chapter does not contain a readable preview.")
                }
                page = .fragment(preview)
            } catch {
                if !Task.isCancelled { failure = error.localizedDescription }
            }
        }
        .sheet(isPresented: $showContents) { contents }
        .alert("Link Unavailable", isPresented: $invalidLink) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("This link does not point to a chapter in this book.")
        }
    }

    private var controls: some View {
        HStack(spacing: 0) {
            Button { showContents = true } label: {
                Image(systemName: "list.bullet").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Book Contents")
            .accessibilityIdentifier("ebook-contents")
            VStack(alignment: .leading, spacing: 2) {
                Text(book.title).font(.subheadline.weight(.semibold)).accessibilityIdentifier("ebook-title")
                if !book.author.isEmpty {
                    Text(book.author).font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("ebook-author")
                }
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            Button { move(-1) } label: {
                Image(systemName: "chevron.left").frame(width: 44, height: 44)
            }
            .disabled(index == nil || index == 0)
            .accessibilityLabel("Previous Chapter")
            .accessibilityIdentifier("ebook-previous")
            Text(index.map { "\($0 + 1) / \(book.chapters.count)" } ?? "Supplement")
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                .lineLimit(1).minimumScaleFactor(0.75)
                .accessibilityLabel(index.map { "Chapter \($0 + 1) of \(book.chapters.count)" } ?? "Supplement")
                .accessibilityIdentifier("ebook-progress")
            Button { move(1) } label: {
                Image(systemName: "chevron.right").frame(width: 44, height: 44)
            }
            .disabled(index == nil || index == book.chapters.count - 1)
            .accessibilityLabel("Next Chapter")
            .accessibilityIdentifier("ebook-next")
            Button { finder?.presentFindNavigator(showingReplace: false) } label: {
                Image(systemName: "magnifyingglass").frame(width: 44, height: 44)
            }
            .disabled(finder == nil)
            .accessibilityLabel("Find in Chapter")
            .accessibilityIdentifier("ebook-find")
        }
        .tint(FolioPalette.accent)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(FolioPalette.surface)
    }

    private var contents: some View {
        NavigationStack {
            List(book.navigation) { entry in
                Button {
                    showContents = false
                    show(entry.link)
                } label: {
                    Text(entry.title)
                        .foregroundStyle(FolioPalette.ink)
                        .padding(.leading, CGFloat(min(entry.level, 8)) * 12)
                        .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                }
                .listRowBackground(FolioPalette.paper)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(FolioPalette.paper)
            .navigationTitle("Contents")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showContents = false } } }
        }
        .tint(FolioPalette.accent)
        .presentationDetents([.medium, .large])
    }

    private func move(_ delta: Int) {
        guard let index, book.chapters.indices.contains(index + delta) else { return }
        show(EbookLink(path: book.chapters[index + delta].path, fragment: nil))
    }

    private func show(_ link: EbookLink) {
        guard book.documents[link.path] != nil else { invalidLink = true; return }
        heading = link.fragment.map { HeadingTarget(fragment: $0) }
        guard link.path != path else { return }
        finder?.dismissFindNavigator()
        finder = nil
        page = nil
        failure = nil
        selected = link.path
    }
}
