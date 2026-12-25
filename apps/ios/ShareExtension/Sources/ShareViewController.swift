import SwiftUI
import UIKit

@MainActor
final class ShareViewController: UIViewController {
    private static let inboxURL = URL(string: "folio-reader://inbox")!
    private static let verifyInboxURL = URL(string: "folio-reader://inbox?verify=1")!
    private var model: ShareSheetModel?

    override func viewDidLoad() {
        super.viewDidLoad()
        let inputs = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { item in
            (item.attachments ?? []).map { ($0, item.attributedTitle?.string) }
        }
        let model = ShareSheetModel(
            inputs: inputs,
            openFolio: { [weak self] verify in self?.openFolio(verify: verify) },
            close: { [weak self] in self?.complete() },
            cancel: { [weak self] in self?.cancel() }
        )
        self.model = model
        let host = UIHostingController(rootView: ShareSheetView(model: model))
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        host.view.backgroundColor = .clear
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        host.didMove(toParent: self)
        preferredContentSize = CGSize(width: 420, height: 480)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if isBeingDismissed {
            model?.cancelBackgroundWork()
        }
    }

    private func openFolio(verify: Bool = false) {
        let url = verify ? Self.verifyInboxURL : Self.inboxURL
        var responder: UIResponder? = self
        while let current = responder {
            if let application = current as? UIApplication {
                application.open(url, options: [:]) { [weak self] _ in
                    self?.complete()
                }
                return
            }
            responder = current.next
        }
        if let context = extensionContext {
            context.open(url) { [weak self] _ in
                Task { @MainActor in self?.complete() }
            }
        } else {
            complete()
        }
    }

    private func complete() {
        extensionContext?.completeRequest(returningItems: nil)
    }

    private func cancel() {
        extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
    }
}
