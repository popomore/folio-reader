import AppKit
import SwiftUI

struct ClipperSettings: View {
    let isSelected: Bool
    #if !FOLIO_TESTFLIGHT
    @State private var status: ClipperStatus?
    @State private var chromeInstalled = false
    @State private var working = false
    @State private var error: String?
    @State private var copiedPath = false
    @State private var copyResetTask: Task<Void, Never>?
    #endif

    var body: some View {
        Form {
            #if FOLIO_TESTFLIGHT
            Section("Browser Clipper") {
                Text("Save web articles, PDFs, screenshots, and media from Chrome directly to your Folio Inbox.")
                    .foregroundStyle(.secondary)
                Text("Chrome clipping requires the macOS disk image build of Folio.")
                    .foregroundStyle(.secondary)
            }
            #else
            Section("Chrome Connection") {
                Text("Connect Google Chrome to this copy of Folio so clipped web pages and media save directly to your Inbox.")
                    .foregroundStyle(.secondary)
                LabeledContent("Status") {
                    if status == nil, working {
                        ProgressView().controlSize(.small).accessibilityLabel("Checking Chrome Clipper connection")
                    } else {
                        statusBadge
                    }
                }
                if case let .pointsToOtherApp(otherPath) = status?.state {
                    LabeledContent("Registered app", value: displayAppPath(otherPath))
                }
                LabeledContent("Google Chrome", value: chromeInstalled ? "Installed" : "Not found")
                HStack {
                    if let primary = primaryActionTitle {
                        Button(primary) { perform(.install) }
                            .buttonStyle(.borderedProminent)
                            .disabled(working)
                    }
                    if canDisconnect {
                        Button("Disconnect") { perform(.uninstall) }
                            .disabled(working)
                    }
                    Button("Refresh") { perform(.inspect) }
                        .disabled(working)
                }
                if let error {
                    Text(error).font(.footnote).foregroundStyle(.red)
                }
            }

            Section("Chrome Extension") {
                Text("Open chrome://extensions in Google Chrome, turn on Developer mode, click Load unpacked, and select Folio’s bundled Chrome folder.")
                    .foregroundStyle(.secondary)
                HStack {
                    Button("Reveal in Finder", action: revealExtension)
                        .disabled(status == nil || status?.state == .unavailable)
                    Button(copiedPath ? "Copied Path" : "Copy Extension Path", action: copyExtensionPath)
                        .disabled(status == nil || status?.state == .unavailable)
                    if chromeInstalled {
                        Button("Open Chrome", action: openChrome)
                    }
                }
                Text("In Chrome’s Load unpacked dialog, press ⌘⇧G and paste the copied path to select the folder inside Folio.app.")
                    .font(.footnote).foregroundStyle(.secondary)
                if let path = status?.extensionURL.path, status?.state != .unavailable {
                    Text(path)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
            #endif
        }
        .formStyle(.grouped)
        #if !FOLIO_TESTFLIGHT
        .onChange(of: isSelected, initial: true) { _, selected in
            if selected { perform(.inspect) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if isSelected { perform(.inspect) }
        }
        #endif
    }

    #if !FOLIO_TESTFLIGHT
    private enum Action { case inspect, install, uninstall }

    @ViewBuilder
    private var statusBadge: some View {
        switch status?.state {
        case .connected:
            Label("Connected", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .notInstalled:
            Text("Not installed")
        case .pointsToOtherApp:
            Label("Connected to another copy", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
        case .invalidManifest:
            Label("Needs repair", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
        case .unavailable:
            Text("Unavailable in this build")
                .foregroundStyle(.secondary)
        case nil:
            Text("Status unavailable")
                .foregroundStyle(.secondary)
        }
    }

    private var primaryActionTitle: String? {
        switch status?.state {
        case .notInstalled: "Install Connection"
        case .pointsToOtherApp: "Switch to This Copy"
        case .invalidManifest: "Repair Connection"
        case .connected, .unavailable, nil: nil
        }
    }

    private var canDisconnect: Bool {
        switch status?.state {
        case .connected, .pointsToOtherApp, .invalidManifest: true
        case .notInstalled, .unavailable, nil: false
        }
    }

    private func displayAppPath(_ hostPath: String) -> String {
        let url = URL(fileURLWithPath: hostPath)
        let candidate = url.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        if candidate.pathExtension.lowercased() == "app" {
            return candidate.path
        }
        return hostPath
    }

    private func perform(_ action: Action) {
        guard !working else { return }
        working = true
        error = nil
        chromeInstalled = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome") != nil
        let app = Bundle.main.bundleURL
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result {
                    switch action {
                    case .inspect: return inspectClipperStatus(for: app)
                    case .install: return try registerClipperHost(for: app)
                    case .uninstall: return try uninstallClipperHost(for: app)
                    }
                }
            }.value
            switch result {
            case let .success(current):
                status = current
            case let .failure(failure):
                error = failure.localizedDescription
            }
            working = false
        }
    }

    private func revealExtension() {
        guard let url = status?.extensionURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    private func copyExtensionPath() {
        guard let path = status?.extensionURL.path else { return }
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(path, forType: .string)
        copiedPath = true
        copyResetTask?.cancel()
        copyResetTask = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            copiedPath = false
        }
    }

    private func openChrome() {
        guard let chrome = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome") else {
            error = "Google Chrome wasn’t found on this Mac."
            return
        }
        NSWorkspace.shared.openApplication(at: chrome, configuration: NSWorkspace.OpenConfiguration()) { _, openError in
            if let openError {
                Task { @MainActor in
                    error = openError.localizedDescription
                }
            }
        }
    }
    #endif
}
