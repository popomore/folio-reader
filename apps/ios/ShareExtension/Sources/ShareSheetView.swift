import Observation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

enum SharePalette {
    private static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            let rgba = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(
                red: CGFloat((rgba >> 24) & 255) / 255,
                green: CGFloat((rgba >> 16) & 255) / 255,
                blue: CGFloat((rgba >> 8) & 255) / 255,
                alpha: CGFloat(rgba & 255) / 255
            )
        })
    }

    static var surface: Color { adaptive(light: 0xf2f4f8ff, dark: 0x181c24ff) }
    static var paper: Color { adaptive(light: 0xfcfcfdff, dark: 0x12161dff) }
    static var inset: Color { adaptive(light: 0xf3f5f9ff, dark: 0x1a202bff) }
    static var line: Color { adaptive(light: 0xdde2eaff, dark: 0x2b3240ff) }
    static var accent: Color { adaptive(light: 0x3b5d92ff, dark: 0x7fa8e8ff) }
    static var ink: Color { adaptive(light: 0x1c2129ff, dark: 0xe6ebf2ff) }
    static var secondaryInk: Color { adaptive(light: 0x5d6675ff, dark: 0x8d97a8ff) }
    static var success: Color { adaptive(light: 0x246b4dff, dark: 0x62c496ff) }
    static var danger: Color { adaptive(light: 0xb23b38ff, dark: 0xeb7d7aff) }
    static var onAccent: Color { adaptive(light: 0xfcfcfdff, dark: 0x12161dff) }
}

@MainActor @Observable
final class ShareSheetModel {
    struct SavedSummary: Equatable {
        enum Kind { case article, link, files }
        let kind: Kind
        let headline: String
        let detail: String
    }

    enum Phase: Equatable {
        case invalid(String)
        case ready
        case extracting
        case extracted(WebArticleImporter.ExtractedArticle)
        case extractFailed(message: String, verificationRequired: Bool)
        case saving(completed: Int, total: Int, label: String)
        case saved(SavedSummary)
    }

    let destination = ShareInbox.destination
    let inputs: [(NSItemProvider, String?)]
    private(set) var previews: [SharePreview]
    private(set) var phase: Phase
    private(set) var saveError: String?

    private var previewTask: Task<Void, Never>?
    private var extractTask: Task<Void, Never>?
    private var saveTask: Task<Void, Never>?
    private let openFolioAction: (Bool) -> Void
    private let closeAction: () -> Void
    private let cancelAction: () -> Void

    var destinationTitle: String {
        if destination != nil { return "iCloud Drive" }
        return UIDevice.current.userInterfaceIdiom == .pad ? "On This iPad" : "On This iPhone"
    }

    var isSingleWebLink: Bool {
        guard inputs.count == 1 else { return false }
        let provider = inputs[0].0
        return provider.hasItemConformingToTypeIdentifier(UTType.url.identifier)
            && !provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
    }

    var primaryPreview: SharePreview? { previews.first }

    var linkHost: String? {
        guard let url = primaryPreview?.url else { return nil }
        return url.host?.replacingOccurrences(of: #"^www\."#, with: "", options: .regularExpression)
    }

    var isSaved: Bool {
        if case .saved = phase { return true }
        return false
    }

    var isBusy: Bool {
        if case .saving = phase { return true }
        return false
    }

    init(
        inputs: [(NSItemProvider, String?)],
        openFolio: @escaping (Bool) -> Void,
        close: @escaping () -> Void,
        cancel: @escaping () -> Void
    ) {
        self.inputs = inputs
        self.previews = inputs.map { SharePreview.placeholder($0.0, title: $0.1) }
        self.openFolioAction = openFolio
        self.closeAction = close
        self.cancelAction = cancel

        if inputs.isEmpty || inputs.count > ShareInbox.maximumFiles {
            self.phase = .invalid("Choose between 1 and 20 files, links, or text items.")
        } else {
            self.phase = .ready
            startLoadingPreviews()
        }
    }

    private func startLoadingPreviews() {
        previewTask = Task { [weak self] in
            guard let self else { return }
            for (index, input) in inputs.enumerated() {
                let loaded = await SharePreview.load(input.0, title: input.1)
                guard !Task.isCancelled else { return }
                previews[index] = loaded
            }
        }
    }

    func extractArticle() {
        guard isSingleWebLink, !isBusy else { return }
        if case .extracting = phase { return }
        saveError = nil
        extractTask?.cancel()
        phase = .extracting
        extractTask = Task { [weak self] in
            guard let self else { return }
            await previewTask?.value
            guard !Task.isCancelled else { return }
            guard let url = primaryPreview?.url else {
                phase = .extractFailed(
                    message: "This link could not be read as an HTTP or HTTPS address.",
                    verificationRequired: false
                )
                return
            }
            do {
                let article = try await WebArticleImporter.fetchArticle(url)
                guard !Task.isCancelled else { return }
                phase = .extracted(article)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                let verification = (error as? WebArticleImporter.Failure) == .verificationRequired
                let message = verification
                    ? "This site requires verification. Open it in Folio to verify and save the article."
                    : error.localizedDescription
                phase = .extractFailed(message: message, verificationRequired: verification)
            }
        }
    }

    func saveExtractedArticle() {
        guard case .extracted(let article) = phase, saveTask == nil else { return }
        saveError = nil
        phase = .saving(completed: 0, total: 1, label: "Saving extracted article…")
        saveTask = Task { [weak self] in
            guard let self else { return }
            defer { saveTask = nil }
            do {
                let inbox = try ShareInbox()
                let stage = try inbox.stage()
                defer { stage.discard() }
                try ShareReceiver.saveExtractedArticle(article, into: stage)
                try Task.checkCancellation()
                try inbox.commit(stage, account: destination)
                phase = .saved(SavedSummary(
                    kind: .article,
                    headline: "Article Saved",
                    detail: article.title
                ))
            } catch is CancellationError {
                return
            } catch {
                saveError = error.localizedDescription
                phase = .extracted(article)
            }
        }
    }

    func saveDirectly() {
        guard saveTask == nil else { return }
        let previous = phase
        let verificationRequired: Bool
        if case .extractFailed(_, true) = previous {
            verificationRequired = true
        } else {
            verificationRequired = false
        }
        extractTask?.cancel()
        extractTask = nil
        saveError = nil
        let total = inputs.count
        let initialLabel = isSingleWebLink ? "Saving link…" : "Saving 1 of \(total)…"
        phase = .saving(completed: 0, total: total, label: initialLabel)
        saveTask = Task { [weak self] in
            guard let self else { return }
            defer { saveTask = nil }
            do {
                await previewTask?.value
                try Task.checkCancellation()
                let inbox = try ShareInbox()
                let stage = try inbox.stage()
                defer { stage.discard() }
                if isSingleWebLink, let url = primaryPreview?.url {
                    try ShareReceiver.saveLink(url, into: stage)
                    phase = .saving(completed: 1, total: 1, label: "Saving link…")
                } else {
                    for (index, input) in inputs.enumerated() {
                        try Task.checkCancellation()
                        phase = .saving(completed: index, total: total, label: "Saving \(index + 1) of \(total)…")
                        try await ShareReceiver.receive(input.0, into: stage)
                        phase = .saving(completed: index + 1, total: total, label: "Saving \(index + 1) of \(total)…")
                    }
                }
                try Task.checkCancellation()
                try inbox.commit(stage, account: destination, verificationRequired: verificationRequired)
                if isSingleWebLink {
                    let detail = primaryPreview?.title == "Web Link"
                        ? (linkHost ?? primaryPreview?.detail ?? "Web Link")
                        : (primaryPreview?.title ?? "Web Link")
                    phase = .saved(SavedSummary(kind: .link, headline: "Link Saved", detail: detail))
                } else {
                    let detail = total == 1 ? (primaryPreview?.title ?? "1 item") : "\(total) items"
                    phase = .saved(SavedSummary(kind: .files, headline: "Saved to Folio", detail: detail))
                }
            } catch is CancellationError {
                return
            } catch {
                saveError = error.localizedDescription
                if case .extracting = previous {
                    phase = .ready
                } else {
                    phase = previous
                }
            }
        }
    }

    func saveAndVerifyInFolio() {
        guard isSingleWebLink, saveTask == nil else { return }
        let previous = phase
        extractTask?.cancel()
        extractTask = nil
        saveError = nil
        phase = .saving(completed: 0, total: 1, label: "Opening in Folio…")
        saveTask = Task { [weak self] in
            guard let self else { return }
            defer { saveTask = nil }
            do {
                await previewTask?.value
                try Task.checkCancellation()
                guard let url = primaryPreview?.url else {
                    throw ShareInbox.Failure(message: "This link could not be read as an HTTP or HTTPS address.")
                }
                let inbox = try ShareInbox()
                let stage = try inbox.stage()
                defer { stage.discard() }
                try ShareReceiver.saveLink(url, into: stage)
                phase = .saving(completed: 1, total: 1, label: "Opening in Folio…")
                try Task.checkCancellation()
                try inbox.commit(stage, account: destination, verificationRequired: true)
                openFolioAction(true)
            } catch is CancellationError {
                return
            } catch {
                saveError = error.localizedDescription
                phase = previous
            }
        }
    }

    func openInFolio() {
        cancelBackgroundWork()
        openFolioAction(false)
    }

    func close() {
        cancelBackgroundWork()
        closeAction()
    }

    func cancel() {
        cancelBackgroundWork()
        cancelAction()
    }

    func cancelBackgroundWork() {
        previewTask?.cancel()
        extractTask?.cancel()
        saveTask?.cancel()
    }
}

struct ShareSheetView: View {
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let model: ShareSheetModel

    private var compactHeight: Bool { verticalSizeClass == .compact }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(SharePalette.line)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    content
                    if let error = model.saveError {
                        errorCallout(error)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, compactHeight ? 12 : 16)
                .frame(maxWidth: 620, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .background(SharePalette.surface)
        }
        .background(SharePalette.surface)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            bottomDock
        }
        .tint(SharePalette.accent)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("share-import-surface")
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: model.phase)
    }

    private var header: some View {
        ZStack {
            Text(model.isSaved ? "Saved to Folio" : "Save to Folio")
                .font(.headline.weight(.semibold))
                .foregroundStyle(SharePalette.ink)
                .lineLimit(1)
                .padding(.horizontal, 84)
            HStack {
                if !model.isSaved {
                    Button { model.cancel() } label: {
                        Text("Cancel")
                            .font(.body)
                            .foregroundStyle(SharePalette.accent)
                            .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 8)
        .background(SharePalette.paper)
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .invalid(let message):
            errorCallout(message)
        case .saved(let summary):
            savedCard(summary)
        case .extracted(let article):
            extractedArticleCard(article)
        case .extracting:
            linkCard(extracting: true)
        case .extractFailed(let message, _):
            linkCard(extracting: false)
            errorCallout(message)
        case .ready, .saving:
            if model.isSingleWebLink {
                linkCard(extracting: false)
                if case .ready = model.phase {
                    Text("Extract now to preview and save readable text, or save the link directly.")
                        .font(.footnote)
                        .foregroundStyle(SharePalette.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("share-status")
                }
            } else {
                itemsCard
                if case .ready = model.phase {
                    Text(model.destination == nil
                         ? "Open Folio to read your saved items."
                         : "Open Folio to sync these items to iCloud.")
                        .font(.footnote)
                        .foregroundStyle(SharePalette.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("share-status")
                }
            }
        }
    }

    private func linkCard(extracting: Bool) -> some View {
        let preview = model.primaryPreview ?? SharePreview(title: "Web Link", detail: "Loading link…", icon: "link", url: nil)
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "globe")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(SharePalette.accent)
                        .frame(width: 34, height: 34)
                        .background(SharePalette.accent.opacity(0.11), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.linkHost ?? "Web Link")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(SharePalette.secondaryInk)
                            .lineLimit(1)
                        Text(preview.title)
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(SharePalette.ink)
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                Text(preview.detail)
                    .font(.footnote)
                    .foregroundStyle(SharePalette.secondaryInk)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("share-preview-0")
            }
            .padding(14)

            if extracting {
                Divider().overlay(SharePalette.line)
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Fetching and extracting article…")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(SharePalette.accent)
                    }
                    .accessibilityIdentifier("share-status")
                    VStack(alignment: .leading, spacing: 7) {
                        RoundedRectangle(cornerRadius: 3).fill(SharePalette.inset).frame(height: 10)
                        RoundedRectangle(cornerRadius: 3).fill(SharePalette.inset).frame(height: 10)
                        RoundedRectangle(cornerRadius: 3).fill(SharePalette.inset).frame(maxWidth: 210, minHeight: 10, maxHeight: 10)
                    }
                    .accessibilityHidden(true)
                }
                .padding(14)
            }

            Divider().overlay(SharePalette.line)
            destinationRow
        }
        .background(SharePalette.paper, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(SharePalette.line, lineWidth: 1)
        }
    }

    private func extractedArticleCard(_ article: WebArticleImporter.ExtractedArticle) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Label("Article Extracted", systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(SharePalette.success)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(SharePalette.success.opacity(0.12), in: Capsule())
                    Spacer(minLength: 8)
                    Text(articleSummaryLabel(article))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(SharePalette.secondaryInk)
                }

                Text(article.title)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(SharePalette.ink)
                    .fixedSize(horizontal: false, vertical: true)

                if let byline = article.byline {
                    Text(byline)
                        .font(.footnote)
                        .foregroundStyle(SharePalette.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let host = model.linkHost {
                    Text(host)
                        .font(.caption)
                        .foregroundStyle(SharePalette.secondaryInk)
                }
            }
            .padding(14)

            Divider().overlay(SharePalette.line)

            Text(article.bodyPreview)
                .font(.system(size: 15))
                .foregroundStyle(SharePalette.ink)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("share-extracted-preview")

            Divider().overlay(SharePalette.line)
            destinationRow
        }
        .background(SharePalette.paper, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(SharePalette.line, lineWidth: 1)
        }
    }

    private var itemsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(model.previews.enumerated()), id: \.offset) { index, preview in
                if index > 0 {
                    Divider().overlay(SharePalette.line).padding(.leading, 56)
                }
                HStack(spacing: 12) {
                    Image(systemName: preview.icon)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(SharePalette.accent)
                        .frame(width: 32, height: 32)
                        .background(SharePalette.accent.opacity(0.11), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(preview.title)
                            .font(.body.weight(.medium))
                            .foregroundStyle(SharePalette.ink)
                            .lineLimit(2)
                        Text(preview.detail)
                            .font(.footnote)
                            .foregroundStyle(SharePalette.secondaryInk)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .accessibilityIdentifier("share-preview-\(index)")
            }
            Divider().overlay(SharePalette.line)
            destinationRow
        }
        .background(SharePalette.paper, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(SharePalette.line, lineWidth: 1)
        }
    }

    private var destinationRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "tray")
                .font(.footnote.weight(.medium))
                .foregroundStyle(SharePalette.secondaryInk)
                .accessibilityHidden(true)
            Text("Inbox")
                .font(.footnote.weight(.medium))
                .foregroundStyle(SharePalette.ink)
            Spacer(minLength: 8)
            Text(model.destinationTitle)
                .font(.footnote)
                .foregroundStyle(SharePalette.secondaryInk)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func savedCard(_ summary: ShareSheetModel.SavedSummary) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "checkmark")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(SharePalette.success)
                .frame(width: 52, height: 52)
                .background(SharePalette.success.opacity(0.12), in: Circle())
                .accessibilityHidden(true)
            VStack(spacing: 5) {
                Text(summary.headline)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(SharePalette.ink)
                Text(summary.detail)
                    .font(.subheadline)
                    .foregroundStyle(SharePalette.secondaryInk)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Added to Inbox · \(model.destinationTitle)")
                .font(.footnote)
                .foregroundStyle(SharePalette.secondaryInk)
                .padding(.top, 2)
                .accessibilityIdentifier("share-status")
        }
        .padding(.horizontal, 24)
        .padding(.vertical, compactHeight ? 20 : 34)
        .frame(maxWidth: .infinity)
        .background(SharePalette.paper, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(SharePalette.line, lineWidth: 1)
        }
        .padding(.top, compactHeight ? 4 : 32)
    }

    private func errorCallout(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(SharePalette.danger)
                .padding(.top, 1)
                .accessibilityHidden(true)
            Text(message)
                .font(.footnote)
                .foregroundStyle(SharePalette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("share-status")
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(SharePalette.danger.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(SharePalette.danger.opacity(0.28), lineWidth: 1)
        }
    }

    @ViewBuilder
    private var bottomDock: some View {
        VStack(spacing: 0) {
            Divider().overlay(SharePalette.line)
            Group {
                switch model.phase {
                case .invalid:
                    secondaryButton("Close", identifier: "close-share-sheet") { model.cancel() }
                case .saving(let completed, let total, let label):
                    VStack(spacing: 8) {
                        ProgressView(value: Double(completed), total: Double(max(1, total)))
                            .tint(SharePalette.accent)
                        Text(label)
                            .font(.footnote)
                            .foregroundStyle(SharePalette.secondaryInk)
                            .accessibilityIdentifier("share-status")
                    }
                    .padding(.vertical, 6)
                case .saved:
                    actionGroup {
                        primaryButton("Open in Folio", systemImage: "arrow.up.forward.app", identifier: "open-in-folio") {
                            model.openInFolio()
                        }
                        secondaryButton("Close", identifier: "close-share-sheet") {
                            model.close()
                        }
                    }
                case .ready:
                    if model.isSingleWebLink {
                        actionGroup {
                            primaryButton("Extract Article", systemImage: "doc.text.magnifyingglass", identifier: "extract-web-article") {
                                model.extractArticle()
                            }
                            secondaryButton("Save Link Only", identifier: "save-to-folio") {
                                model.saveDirectly()
                            }
                        }
                    } else {
                        let title = model.inputs.count > 1 ? "Save \(model.inputs.count) Items" : "Save to Folio"
                        primaryButton(title, systemImage: nil, identifier: "save-to-folio") {
                            model.saveDirectly()
                        }
                    }
                case .extracting:
                    actionGroup {
                        primaryLoadingButton("Extracting…", identifier: "extract-web-article")
                        secondaryButton("Save Link Only", identifier: "save-to-folio") {
                            model.saveDirectly()
                        }
                    }
                case .extracted:
                    actionGroup {
                        primaryButton("Save Article", systemImage: nil, identifier: "save-article") {
                            model.saveExtractedArticle()
                        }
                        secondaryButton("Save Link Only", identifier: "save-to-folio") {
                            model.saveDirectly()
                        }
                    }
                case .extractFailed(_, let verificationRequired):
                    if verificationRequired {
                        actionGroup {
                            primaryButton("Verify in Folio", systemImage: "arrow.up.forward.app", identifier: "verify-in-folio") {
                                model.saveAndVerifyInFolio()
                            }
                            secondaryButton("Save Link Only", identifier: "save-to-folio") {
                                model.saveDirectly()
                            }
                        }
                    } else {
                        actionGroup {
                            primaryButton("Save Link", systemImage: nil, identifier: "save-to-folio") {
                                model.saveDirectly()
                            }
                            secondaryButton("Try Again", identifier: "extract-web-article") {
                                model.extractArticle()
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
        }
        .background(SharePalette.paper)
    }

    @ViewBuilder
    private func actionGroup<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        if compactHeight {
            HStack(spacing: 10) { content() }
        } else {
            VStack(spacing: 10) { content() }
        }
    }

    private func primaryButton(_ title: String, systemImage: String?, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if let systemImage {
                    Label(title, systemImage: systemImage)
                } else {
                    Text(title)
                }
            }
            .font(.body.weight(.semibold))
            .foregroundStyle(SharePalette.onAccent)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(SharePalette.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }

    private func primaryLoadingButton(_ title: String, identifier: String) -> some View {
        Button(action: {}) {
            HStack(spacing: 8) {
                ProgressView()
                    .tint(SharePalette.onAccent)
                    .controlSize(.small)
                Text(title)
            }
            .font(.body.weight(.semibold))
            .foregroundStyle(SharePalette.onAccent)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(SharePalette.accent.opacity(0.72), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(true)
        .accessibilityIdentifier(identifier)
    }

    private func secondaryButton(_ title: String, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.body.weight(.medium))
                .foregroundStyle(SharePalette.ink)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(SharePalette.inset, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(SharePalette.line, lineWidth: 1)
                }
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }

    private func articleSummaryLabel(_ article: WebArticleImporter.ExtractedArticle) -> String {
        let length = lengthLabel(for: article.bodyPreview)
        guard !article.images.isEmpty else { return length }
        let count = article.images.count
        let imageText = count == 1 ? "1 image" : "\(count) images"
        return "\(imageText) · \(length)"
    }

    private func lengthLabel(for text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let cjkCount = trimmed.unicodeScalars.filter {
            (0x4E00...0x9FFF).contains($0.value) || (0x3400...0x4DBF).contains($0.value)
        }.count
        if cjkCount > trimmed.count / 4 {
            return "\(trimmed.count) chars"
        }
        let words = trimmed.split { $0.isWhitespace || $0.isNewline }.count
        return words == 1 ? "1 word" : "\(words) words"
    }
}
