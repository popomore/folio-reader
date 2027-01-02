import SwiftUI
import WebKit

struct ModelReader: View {
    let file: URL
    @Environment(\.colorScheme) private var colorScheme
    @State private var state = "loading"
    @State private var failure: String?

    var body: some View {
        ZStack {
            ModelWeb(file: file, dark: colorScheme == .dark) { state, failure in
                self.state = state
                self.failure = failure
            }
            .opacity(failure == nil ? 1 : 0)
            if state == "loading" { ProgressView("Opening 3D Model…") }
            if let failure {
                ContentUnavailableView("Preview Unavailable", systemImage: "cube", description: Text(failure))
            }
        }
    }
}

private struct ModelWeb: UIViewRepresentable {
    let file: URL
    let dark: Bool
    let changed: (String, String?) -> Void

    func makeCoordinator() -> ModelPreviewSession { ModelPreviewSession(file: file, changed: changed) }

    func makeUIView(context: Context) -> WKWebView {
        let view = context.coordinator.makeView()
        view.isOpaque = false
        view.scrollView.isScrollEnabled = false
        if #available(iOS 26, *) {
            view.addGestureRecognizer(ModelDrag())
        }
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        let url = try? FolioTheme.bundledURL(for: dark ? .dark : .light, in: .main)
        let theme = url.flatMap { try? FolioTheme.read($0) } ?? .system
        context.coordinator.appearance(dark ? "dark" : "light", colors: theme.readerVariables, in: view)
    }

    static func dismantleUIView(_ view: WKWebView, coordinator: ModelPreviewSession) { coordinator.dispose(view) }
}

// Let WebKit handle the drag while the navigation controller waits for it to fail.
@available(iOS 26, *)
private final class ModelDrag: UIPanGestureRecognizer, UIGestureRecognizerDelegate {
    init() {
        super.init(target: nil, action: nil)
        delegate = self
        cancelsTouchesInView = false
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        let navigation = other.view?.next as? UINavigationController
        return other === navigation?.interactiveContentPopGestureRecognizer
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }
}
