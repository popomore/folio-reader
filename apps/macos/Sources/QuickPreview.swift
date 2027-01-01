import AppKit
import SwiftUI

enum QuickPreviewRequest {
    static let windowID = "quick-preview"
    static let windowIdentifier = NSUserInterfaceItemIdentifier("folio.quick-preview")
    static let scheme = Bundle.main.object(forInfoDictionaryKey: "FolioPreviewScheme") as? String ?? "folio-reader-preview"
    #if FOLIO_TESTFLIGHT
    static let routes: Set<String> = ["\(scheme)://preview", PreviewFileRequest.marker.absoluteString]
    #else
    static let routes: Set<String> = ["\(scheme)://preview"]
    #endif

    static func matches(_ url: URL) -> Bool {
        #if FOLIO_TESTFLIGHT
        if url.isFileURL { return url.path == PreviewFileRequest.marker.path }
        #endif
        return url.scheme == scheme && url.host == "preview"
    }

    @MainActor
    static func target(in url: URL) throws -> URL? {
        #if FOLIO_TESTFLIGHT
        if url.isFileURL, matches(url) { return PreviewFileRequest.currentFile }
        #endif
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              matches(url), components.user == nil, components.password == nil, components.port == nil,
              components.path.isEmpty || components.path == "/", components.fragment == nil else {
            throw CoreError(message: "This quick preview link is invalid.")
        }
        let items = components.queryItems ?? []
        guard !items.isEmpty else { return nil }
        guard items.count == 1, items[0].name == "path", let path = items[0].value,
              path.hasPrefix("/"), !path.utf8.contains(0) else {
            throw CoreError(message: "Quick Preview requires an absolute file path.")
        }
        return URL(fileURLWithPath: path)
    }

    static func file(at url: URL) throws -> FileLocation {
        let file = url.resolvingSymlinksInPath().standardizedFileURL
        guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw CoreError(message: "Choose a regular file to preview.")
        }
        return FileLocation(root: file.deletingLastPathComponent(), path: file.lastPathComponent)
    }
}

struct QuickPreview: View {
    @ObservedObject var model: ReaderModel
    let openInWorkspace: (URL) -> Void
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var tab: ReaderTab?
    @State private var error: String?
    @State private var inboxMessage: String?
    @State private var saving = false
    @State private var chooser: NSOpenPanel?
    @State private var currentRequest = UUID()

    var body: some View {
        VStack(spacing: 0) {
            if let tab {
                TabDocument(tab: tab, appearance: model.appearance, setMediaActivity: model.setMediaActivity,
                            follow: { follow($0, from: tab) })
                    .id(tab.id)
                    .focusedSceneObject(tab)
            } else {
                ContentUnavailableView {
                    Label(error == nil ? "Open a file to preview" : "Preview unavailable",
                          systemImage: error == nil ? "doc" : "exclamationmark.circle")
                } description: {
                    if let error { Text(error) }
                } actions: {
                    Button("Choose File…") { choose() }
                }
            }
        }
        .frame(minWidth: 360, minHeight: 260)
        .background(Color(nsColor: .textBackgroundColor))
        .background(PreviewWindowStyle())
        .navigationTitle(tab?.title ?? "Quick Preview")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Choose File", systemImage: "folder") { choose() }
                if let tab, let url = tab.location.url {
                    RenameFileButton(location: tab.location, model: model).help("Rename File")
                    CopyPathButton(url: url).help("Copy File Path")
                    DownloadFileButton(url: url, model: model)
                        .disabled(tab.loading || tab.dirty || tab.isRelocating)
                        .help("Download to Mac…")
                    Button("Save to Inbox", systemImage: "tray.and.arrow.down") {
                        saving = true
                        Task {
                            defer { saving = false }
                            do {
                                try await model.addToInbox([url])
                                inboxMessage = "Saved to Inbox"
                            } catch { inboxMessage = error.localizedDescription }
                        }
                    }.disabled(saving || tab.dirty).help("Save a copy to Inbox")
                    Button("Add Containing Folder", systemImage: "folder.badge.plus") {
                        openInWorkspace(url.deletingLastPathComponent())
                    }.help("Add Containing Folder")
                    Button("Open in Folio", systemImage: "arrow.up.right.square") {
                        openInWorkspace(url)
                        dismissWindow(id: QuickPreviewRequest.windowID)
                    }
                }
            }
        }
        .alert(inboxMessage ?? "", isPresented: Binding(get: { inboxMessage != nil }, set: { if !$0 { inboxMessage = nil } })) {
            Button("OK") { inboxMessage = nil }
        }
        .focusedSceneValue(\.quickPreviewActive, true)
        .handlesExternalEvents(preferring: QuickPreviewRequest.routes, allowing: QuickPreviewRequest.routes)
        .onOpenURL { url in
            guard QuickPreviewRequest.matches(url) else { return }
            currentRequest = UUID()
            chooser?.cancel(nil)
            do {
                guard let file = try QuickPreviewRequest.target(in: url) else {
                    DispatchQueue.main.async { choose() }
                    return
                }
                #if FOLIO_TESTFLIGHT
                if !FileManager.default.isReadableFile(atPath: file.path) {
                    DispatchQueue.main.async { choose(requested: file) }
                    return
                }
                #endif
                show(try QuickPreviewRequest.file(at: file))
            } catch {
                showError(error)
            }
        }
    }

    private func show(_ location: FileLocation, fragment: String? = nil) {
        error = nil
        let next = ReaderTab(location: location)
        next.pendingFragment = fragment
        tab = next
        model.previewTab = next
        next.load(preferDefaultMode: false)
    }

    private func follow(_ url: URL, from tab: ReaderTab) {
        let location = FileLocation(root: tab.location.root, path: String(url.path.dropFirst()))
        let fragment = url.fragment?.removingPercentEncoding
        if location == tab.location, let fragment {
            tab.web?.heading(fragment)
        } else if let file = location.url,
                  (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
            show(location, fragment: fragment)
        }
    }

    private func showError(_ error: any Error) {
        tab = nil
        model.previewTab = nil
        self.error = error.localizedDescription
    }

    private func choose(requested: URL? = nil) {
        guard let window = NSApp.windows.first(where: { $0.identifier == QuickPreviewRequest.windowIdentifier }) else { return }
        guard chooser == nil else { return }
        let panel = NSOpenPanel()
        let request = currentRequest
        chooser = panel
        panel.canChooseDirectories = false
        if let requested {
            panel.directoryURL = requested.deletingLastPathComponent()
            panel.message = "Select “\(requested.lastPathComponent)” to allow Folio to preview it."
        }
        panel.beginSheetModal(for: window) { response in
            chooser = nil
            guard request == currentRequest, response == .OK, let file = panel.url else { return }
            do {
                show(try QuickPreviewRequest.file(at: file))
            } catch {
                showError(error)
            }
        }
    }
}

extension FocusedValues {
    @Entry var quickPreviewActive: Bool?
}

private struct PreviewWindowStyle: NSViewRepresentable {
    func makeNSView(context: Context) -> WindowObserver { WindowObserver() }
    func updateNSView(_ view: WindowObserver, context: Context) {}

    static func dismantleNSView(_ view: WindowObserver, coordinator: ()) {
        view.stopMonitoring()
    }

    final class WindowObserver: NSView {
        private var keyMonitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopMonitoring()
            guard let window else { return }
            window.identifier = QuickPreviewRequest.windowIdentifier
            window.level = .floating
            window.tabbingMode = .disallowed
            window.isRestorable = false
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak window] event in
                guard let window, event.window === window, window.attachedSheet == nil else { return event }
                let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
                let escape = event.charactersIgnoringModifiers == "\u{1b}" && modifiers.isEmpty
                let close = event.charactersIgnoringModifiers == "w" && modifiers == .command
                guard escape || close else { return event }
                window.performClose(nil)
                return nil
            }
        }

        func stopMonitoring() {
            if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
            keyMonitor = nil
        }
    }
}
