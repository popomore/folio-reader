import UIKit
import UniformTypeIdentifiers

@MainActor
final class ShareViewController: UIViewController {
    private let summary = UILabel()
    private let status = UILabel()
    private let progress = UIProgressView(progressViewStyle: .default)
    private var providers: [NSItemProvider] = []
    private var work: Task<Void, Never>?

    override func viewDidLoad() {
        super.viewDidLoad()
        providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
        let navigation = UINavigationBar()
        navigation.translatesAutoresizingMaskIntoConstraints = false
        let item = UINavigationItem(title: "Save to Folio")
        item.leftBarButtonItem = UIBarButtonItem(title: "Cancel", primaryAction: UIAction { [weak self] _ in self?.cancel() })
        item.rightBarButtonItem = UIBarButtonItem(title: "Save", primaryAction: UIAction { [weak self] _ in self?.save() })
        item.rightBarButtonItem?.accessibilityIdentifier = "save-to-folio"
        navigation.items = [item]
        summary.font = .preferredFont(forTextStyle: .body)
        summary.adjustsFontForContentSizeCategory = true
        summary.numberOfLines = 0
        summary.text = providers.prefix(4).enumerated().map { index, provider in
            provider.suggestedName ?? "Shared item \(index + 1)"
        }.joined(separator: "\n")
        if providers.count > 4 { summary.text = (summary.text ?? "") + "\nAnd \(providers.count - 4) more" }
        status.font = .preferredFont(forTextStyle: .footnote)
        status.adjustsFontForContentSizeCategory = true
        status.numberOfLines = 0
        status.textColor = .secondaryLabel
        status.text = "Saved on this device in Shared Files. Open Folio to read them."
        progress.isHidden = true
        let stack = UIStackView(arrangedSubviews: [summary, progress, status])
        stack.axis = .vertical
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.backgroundColor = .systemBackground
        view.addSubview(navigation)
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            navigation.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            navigation.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            navigation.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.topAnchor.constraint(equalTo: navigation.bottomAnchor, constant: 24),
            stack.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -24),
        ])
        preferredContentSize = CGSize(width: 400, height: 320)
        if providers.isEmpty || providers.count > ShareInbox.maximumFiles {
            status.text = "Choose between 1 and 20 files, links, or text items."
            item.rightBarButtonItem?.isEnabled = false
        }
    }

    private func save() {
        guard work == nil else { return }
        (view.subviews.first { $0 is UINavigationBar } as? UINavigationBar)?.topItem?.rightBarButtonItem?.isEnabled = false
        progress.isHidden = false
        progress.progress = 0
        work = Task {
            do {
                let inbox = try ShareInbox()
                let stage = try inbox.stage()
                defer { stage.discard() }
                for (index, provider) in providers.enumerated() {
                    try Task.checkCancellation()
                    status.text = "Saving \(index + 1) of \(providers.count)…"
                    try await ShareReceiver.receive(provider, into: stage)
                    progress.progress = Float(index + 1) / Float(providers.count)
                }
                try Task.checkCancellation()
                try inbox.commit(stage)
                extensionContext?.completeRequest(returningItems: nil)
            } catch is CancellationError { return }
            catch {
                status.text = error.localizedDescription
                status.textColor = .systemRed
                work = nil
                (view.subviews.first { $0 is UINavigationBar } as? UINavigationBar)?.topItem?.rightBarButtonItem?.isEnabled = true
            }
        }
    }

    private func cancel() {
        work?.cancel()
        extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
    }

}
