import UIKit
import UniformTypeIdentifiers

@MainActor
final class ShareViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    private let destination = ShareInbox.destination
    private let table = UITableView(frame: .zero, style: .insetGrouped)
    private let status = UILabel()
    private let progress = UIProgressView(progressViewStyle: .default)
    private let navigation = UINavigationBar()
    private let navigationItemView = UINavigationItem(title: "Save to Folio")
    private var providers: [NSItemProvider] = []
    private var previews: [SharePreview] = []
    private var work: Task<Void, Never>?
    private var previewWork: Task<Void, Never>?

    override func viewDidLoad() {
        super.viewDidLoad()
        let inputs = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { item in
            (item.attachments ?? []).map { ($0, item.attributedTitle?.string) }
        }
        providers = inputs.map(\.0)
        previews = inputs.map { SharePreview.placeholder($0.0, title: $0.1) }
        view.backgroundColor = .systemGroupedBackground
        view.accessibilityIdentifier = "share-import-surface"
        view.tintColor = .systemBlue
        navigation.translatesAutoresizingMaskIntoConstraints = false
        navigationItemView.leftBarButtonItem = UIBarButtonItem(title: "Cancel", primaryAction: UIAction { [weak self] _ in self?.cancel() })
        navigationItemView.rightBarButtonItem = UIBarButtonItem(title: "Save", primaryAction: UIAction { [weak self] _ in self?.save() })
        navigationItemView.rightBarButtonItem?.style = .done
        navigationItemView.rightBarButtonItem?.accessibilityIdentifier = "save-to-folio"
        navigation.items = [navigationItemView]
        table.translatesAutoresizingMaskIntoConstraints = false
        table.dataSource = self
        table.delegate = self
        table.rowHeight = UITableView.automaticDimension
        table.estimatedRowHeight = 76
        table.sectionFooterHeight = UITableView.automaticDimension
        table.estimatedSectionFooterHeight = 76
        status.font = .preferredFont(forTextStyle: .footnote)
        status.adjustsFontForContentSizeCategory = true
        status.numberOfLines = 0
        status.textColor = .secondaryLabel
        status.accessibilityIdentifier = "share-status"
        status.text = destination == nil ? "Open Folio to read your saved items." : "Open Folio to sync these items to iCloud."
        progress.isHidden = true
        progress.accessibilityLabel = "Saving shared items"
        view.addSubview(navigation)
        view.addSubview(table)
        NSLayoutConstraint.activate([
            navigation.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 16),
            navigation.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            navigation.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            table.topAnchor.constraint(equalTo: navigation.bottomAnchor),
            table.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            table.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            table.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        preferredContentSize = CGSize(width: 400, height: 360)
        guard !providers.isEmpty, providers.count <= ShareInbox.maximumFiles else {
            status.text = "Choose between 1 and 20 files, links, or text items."
            navigationItemView.rightBarButtonItem?.isEnabled = false
            return
        }
        previewWork = Task { [weak self] in
            for (index, input) in inputs.enumerated() {
                let preview = await SharePreview.load(input.0, title: input.1)
                guard !Task.isCancelled, let self else { return }
                self.previews[index] = preview
                self.table.reloadRows(at: [IndexPath(row: index, section: 0)], with: .none)
            }
        }
    }

    func numberOfSections(in tableView: UITableView) -> Int { 2 }
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { section == 0 ? previews.count : 1 }
    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        section == 0 ? (previews.count == 1 ? "Item" : "\(previews.count) Items") : "Destination"
    }
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        cell.selectionStyle = .none
        var content = cell.defaultContentConfiguration()
        if indexPath.section == 0 {
            let preview = previews[indexPath.row]
            content.text = preview.title
            content.secondaryText = preview.detail
            content.image = UIImage(systemName: preview.icon)
            cell.accessibilityIdentifier = "share-preview-\(indexPath.row)"
        } else {
            content.text = "Inbox"
            content.secondaryText = destination != nil ? "iCloud Drive" :
                (UIDevice.current.userInterfaceIdiom == .pad ? "On This iPad" : "On This iPhone")
            content.image = UIImage(systemName: "tray")
        }
        content.textProperties.font = .preferredFont(forTextStyle: .body)
        content.textProperties.numberOfLines = 3
        content.secondaryTextProperties.font = .preferredFont(forTextStyle: .footnote)
        content.secondaryTextProperties.color = .secondaryLabel
        content.secondaryTextProperties.numberOfLines = 3
        content.imageProperties.tintColor = .systemBlue
        cell.contentConfiguration = content
        return cell
    }
    func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        guard section == 1 else { return nil }
        let footer = UIView()
        let stack = UIStackView(arrangedSubviews: [progress, status])
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        footer.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: footer.topAnchor, constant: 12),
            stack.leadingAnchor.constraint(equalTo: footer.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: footer.trailingAnchor, constant: -16),
            stack.bottomAnchor.constraint(equalTo: footer.bottomAnchor, constant: -12),
        ])
        return footer
    }
    func tableView(_ tableView: UITableView, heightForFooterInSection section: Int) -> CGFloat {
        guard section == 1 else { return 0 }
        let width = max(1, tableView.bounds.width - tableView.layoutMargins.left - tableView.layoutMargins.right - 32)
        let textHeight = status.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        return ceil(textHeight) + 24 + (progress.isHidden ? 0 : progress.intrinsicContentSize.height + 12)
    }

    private func setStatus(_ text: String, failed: Bool = false) {
        status.text = text
        status.textColor = failed ? .systemRed : .secondaryLabel
        table.beginUpdates()
        table.endUpdates()
    }

    private func save() {
        guard work == nil else { return }
        navigationItemView.rightBarButtonItem?.isEnabled = false
        progress.isHidden = false
        progress.progress = 0
        work = Task {
            do {
                let inbox = try ShareInbox()
                let stage = try inbox.stage()
                defer { stage.discard() }
                for (index, provider) in providers.enumerated() {
                    try Task.checkCancellation()
                    setStatus("Saving \(index + 1) of \(providers.count)…")
                    try await ShareReceiver.receive(provider, into: stage)
                    progress.progress = Float(index + 1) / Float(providers.count)
                }
                try Task.checkCancellation()
                try inbox.commit(stage, account: destination)
                extensionContext?.completeRequest(returningItems: nil)
            } catch is CancellationError { return }
            catch {
                progress.isHidden = true
                setStatus(error.localizedDescription, failed: true)
                work = nil
                navigationItemView.rightBarButtonItem?.isEnabled = true
            }
        }
    }

    private func cancel() {
        previewWork?.cancel()
        work?.cancel()
        extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
    }
}
