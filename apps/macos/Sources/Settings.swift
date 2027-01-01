import AppKit
import SwiftUI

enum WorkspaceAppearance: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

struct Appearance: Equatable {
    var workspace: WorkspaceAppearance = .system
    static let defaultSize = 17.0
    var size = Self.defaultSize
    var width = 700.0
    var fontStyle: ReaderFontStyle = .system
    var proseFont = ""
    var codeFont = ""

    init() {
        let defaults = UserDefaults.standard
        workspace = WorkspaceAppearance(rawValue: defaults.string(forKey: "workspaceAppearance") ?? "") ?? .system
        size = min(30, max(13, defaults.object(forKey: "textSize") as? Double ?? size))
        width = defaults.object(forKey: "readerWidth") as? Double ?? width
        fontStyle = ReaderFontStyle.resolve(stored: defaults.string(forKey: "readingFontStyle"),
                                            legacySerif: defaults.bool(forKey: "serif"))
        proseFont = defaults.string(forKey: "proseFont") ?? ""
        codeFont = defaults.string(forKey: "codeFont") ?? ""
    }

    func persist() {
        let defaults = UserDefaults.standard
        defaults.set(workspace.rawValue, forKey: "workspaceAppearance")
        defaults.set(size, forKey: "textSize")
        defaults.set(width, forKey: "readerWidth")
        defaults.set(fontStyle.rawValue, forKey: "readingFontStyle")
        defaults.set(fontStyle.isSerif, forKey: "serif")
        defaults.set(proseFont, forKey: "proseFont")
        defaults.set(codeFont, forKey: "codeFont")
    }
}

@MainActor
final class SettingsNavigation: ObservableObject {
    enum Page: Hashable { case appearance, iCloud, quickLook, commandLine, updates }

    @Published var page: Page = .appearance
    var openSettings: OpenSettingsAction?
    private var showingQuickLookSetup = false
    private static let quickLookSetupKey = "folioQuickLookSetupSeen"

    func open(_ page: Page) {
        self.page = page
        openSettings?()
    }

    func presentQuickLookSetupIfNeeded() -> Bool {
        if showingQuickLookSetup { return true }
        guard !InstanceMode.isSeparate, openSettings != nil,
              !UserDefaults.standard.bool(forKey: Self.quickLookSetupKey) else { return false }
        showingQuickLookSetup = true
        open(.quickLook)
        return true
    }

    func didDisplayQuickLook() {
        guard !InstanceMode.isSeparate else { return }
        UserDefaults.standard.set(true, forKey: Self.quickLookSetupKey)
        showingQuickLookSetup = false
    }
}

struct ReaderSettings: View {
    @ObservedObject var model: ReaderModel
    @ObservedObject var updates: FolioUpdates
    @ObservedObject var navigation: SettingsNavigation
    @State private var themeMessage: String?
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        TabView(selection: $navigation.page) {
            appearance.tabItem { Label("Appearance", systemImage: "textformat") }.tag(SettingsNavigation.Page.appearance)
            NavigationStack {
                CloudSettingsPane(cloud: model.cloud, inboxAccount: Binding(
                    get: { model.inboxAccount.isEmpty ? nil : model.inboxAccount },
                    set: { model.inboxAccount = $0 ?? "" }
                ))
            }
                .tabItem { Label("iCloud", systemImage: "icloud") }.tag(SettingsNavigation.Page.iCloud)
            QuickLookSettings(isSelected: navigation.page == .quickLook)
                .tabItem { Label("Quick Look", systemImage: "eye") }.tag(SettingsNavigation.Page.quickLook)
            CommandLineSettings()
                .tabItem { Label("Command Line", systemImage: "terminal") }.tag(SettingsNavigation.Page.commandLine)
            UpdateSettings(updates: updates)
                .tabItem { Label("Updates", systemImage: "arrow.clockwise") }.tag(SettingsNavigation.Page.updates)
        }
        .frame(width: 580, height: 500)
        .onChange(of: navigation.page, initial: true) { _, page in
            if page == .quickLook { navigation.didDisplayQuickLook() }
        }
    }

    private var appearance: some View {
        Form {
            Section("Workspace") {
                HStack(spacing: 12) {
                    ForEach(FolioAppearanceSwatch.Mode.allCases) { mode in
                        FolioAppearanceSwatch(mode: mode, selected: model.appearance.workspace.rawValue == mode.rawValue) {
                            if let next = WorkspaceAppearance(rawValue: mode.rawValue) {
                                model.appearance.workspace = next
                            }
                        }
                    }
                }
                .padding(.vertical, 4)
            }
            Section("Themes") {
                ThemePickers(model: model)
                Button("Workspace Colors…") { ThemeEditorWindow.shared.show(model: model, kind: .workspace) }
                ForEach(ThemeLibrary.shared.problems, id: \.self) { problem in
                    Text(problem).font(.callout).foregroundStyle(.red)
                }
            }
            Section("Reading") {
                let activeTheme = ThemeLibrary.shared.resolved(colorScheme == .dark ? .dark : .light)
                let effectiveProse = model.appearance.proseFont.isEmpty ? activeTheme.typography.proseFont : model.appearance.proseFont
                let effectiveCode = model.appearance.codeFont.isEmpty ? activeTheme.typography.codeFont : model.appearance.codeFont
                FolioTypographyPreview(size: model.appearance.size, style: model.appearance.fontStyle,
                                       proseFontName: effectiveProse, codeFontName: effectiveCode)
                    .padding(.vertical, 2)
                Picker("Style", selection: $model.appearance.fontStyle) {
                    ForEach(ReaderFontStyle.allCases) { style in
                        Text(style.title).tag(style)
                    }
                }
                Picker("Reading font", selection: $model.appearance.proseFont) {
                    Text(activeTheme.typography.proseFont.map { "Theme (\($0))" } ?? "Preset Default").tag("")
                    Divider()
                    ForEach(InstalledFonts.proseFamilies, id: \.self) { family in
                        Text(family).tag(family)
                    }
                }
                Picker("Code font", selection: $model.appearance.codeFont) {
                    Text(activeTheme.typography.codeFont.map { "Theme (\($0))" } ?? "Preset Default").tag("")
                    Divider()
                    ForEach(InstalledFonts.monoFamilies, id: \.self) { family in
                        Text(family).tag(family)
                    }
                }
                Stepper("Text size · \(Int(model.appearance.size)) pt", value: $model.appearance.size, in: 13...30)
                Picker("Reading width", selection: $model.appearance.width) {
                    Text("Narrow").tag(570.0)
                    Text("Standard").tag(700.0)
                    Text("Wide").tag(920.0)
                }
            }
            Section("Theme Files") {
                HStack {
                    Button("Open Theme Folder", action: openThemeFolder)
                    Button("Reload Themes") {
                        ThemeStore.shared.reload()
                        ThemeLibrary.shared.reload()
                        themeMessage = ThemeStore.shared.problems.isEmpty && ThemeLibrary.shared.problems.isEmpty ? "Themes reloaded." : nil
                    }
                    Button("Reset to Defaults") {
                        let editing = ThemeEditing.shared
                        guard editing.confirm("Restore default themes?", "This removes legacy workspace palette files and resets light and dark selections. Custom themes in the library will be kept.", action: "Reset") else { return }
                        editing.protect(editing.dirtySlots, appearance: model.appearance.workspace) {
                            try ThemeStore.shared.resetToDefaults()
                            ThemeLibrary.shared.reload()
                            try ThemeLibrary.shared.resetSelections(model.appearance.workspace)
                            themeMessage = "Restored bundled default themes."
                        }
                    }
                }
                Text("Edit \(ThemeMode.light.filename) or \(ThemeMode.dark.filename) for legacy colors and fonts. Reload after editing files. Finder uses the bundled themes.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                if let themeMessage { Text(themeMessage).font(.callout) }
                ForEach(ThemeStore.shared.problems, id: \.self) { problem in
                    Text(problem).font(.callout).foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func openThemeFolder() {
        let themes = ThemeStore.shared
        do {
            try themes.prepareDirectory()
            themeMessage = NSWorkspace.shared.open(themes.directory) ? nil : "Could not open the theme folder."
        } catch {
            themeMessage = error.localizedDescription
        }
    }
}


private struct CommandLineSettings: View {
    @State private var installed: URL?
    @State private var installing = false
    @State private var error: String?

    var body: some View {
        Form {
            Section("Folio Command Line Tool") {
                #if FOLIO_TESTFLIGHT
                Text("Choose a folder on your PATH, such as ~/.local/bin, to install or repair the folio command.")
                #else
                Text("Install or repair the link at ~/.local/bin/folio to open files and folders from Terminal.")
                #endif
                Button("Install Command Line Tool", action: install)
                    .disabled(installing)
                if let error {
                    Text(error).foregroundStyle(.red)
                } else if let installed {
                    Label("Installed at \(installed.path)", systemImage: "checkmark.circle")
                    Text("Run folio -v in Terminal to check the version. If the command is missing, add the installation folder to your PATH.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func install() {
        #if FOLIO_TESTFLIGHT
        guard let directory = chooseCommandDirectory() else { return }
        #else
        let directory = folioCommandDirectory
        #endif
        installing = true
        error = nil
        let app = Bundle.main.bundleURL
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { try installFolioCommand(in: app, directory: directory) }
            }.value
            switch result {
            case .success(let link):
                installed = link
            case .failure(let failure):
                installed = nil
                error = failure.localizedDescription
            }
            installing = false
        }
    }
}

private struct UpdateSettings: View {
    @ObservedObject var updates: FolioUpdates
    #if FOLIO_TESTFLIGHT
    var body: some View {
        Form {
            Section("TestFlight") {
                LabeledContent("Installed version", value: updates.currentVersion)
                LabeledContent("Build", value: updates.build)
                Text("Open TestFlight to update Folio or send feedback.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
    #else
    @State private var githubToken = ""

    var body: some View {
        Form {
            if updates.isConfigured, let repository = updates.privateRepository {
                Section("GitHub Access") {
                    LabeledContent("Repository", value: repository)
                    SecureField("GitHub access token", text: $githubToken)
                    HStack {
                        Button("Save Token") {
                            updates.savePrivateCredential(githubToken)
                            githubToken = ""
                        }
                        .disabled(githubToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        if updates.hasPrivateCredential {
                            Button("Remove Token") { updates.savePrivateCredential("") }
                        }
                    }
                    .disabled(!updates.canEditPrivateCredential)
                    Text("Use a read-only token with Contents access to this repository. Folio saves it in the macOS Keychain.")
                        .font(.footnote).foregroundStyle(.secondary)
                    if let releases = updates.releasesURL { Link("Open Releases", destination: releases) }
                }
            }
            Section("Software Update") {
                LabeledContent("Installed version", value: updates.currentVersion)
                if updates.isConfigured {
                    TimelineView(.periodic(from: .now, by: 0.4)) { _ in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(updates.status)
                            if let progress = updates.downloadProgress {
                                ProgressView(value: progress)
                            } else if updates.isWorking {
                                ProgressView().controlSize(.small)
                            }
                        }
                    }
                    if let version = updates.version {
                        LabeledContent("Available version", value: version)
                        ScrollView {
                            Text(updates.notes).frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }
                        .frame(maxHeight: 100)
                        .accessibilityLabel("Release Notes")
                    }
                    HStack {
                        Button(updates.lastCheckFailed ? "Retry Check" : "Check for Updates", action: updates.check)
                            .disabled(!updates.canCheck)
                        if updates.canDownload { Button("Download", action: updates.download) }
                        if updates.canInstall { Button("Install and Restart", action: updates.install) }
                        if updates.canDefer { Button("Install Later", action: updates.deferInstallation) }
                        if updates.canCancel { Button("Cancel", action: updates.cancel) }
                    }
                } else if InstanceMode.isSeparate {
                    Text("Use the main Folio instance to check for updates.").foregroundStyle(.secondary)
                } else {
                    Text("This preview is updated by installing a new preview build.").foregroundStyle(.secondary)
                }
            }
            if updates.isConfigured {
                Section("Automatic Updates") {
                    Toggle("Check every 24 hours", isOn: Binding(get: { updates.automaticChecks }, set: { updates.setAutomaticChecks($0) }))
                    Toggle("Download available updates", isOn: $updates.automaticDownloads)
                    Toggle("Install and restart when Folio is idle", isOn: $updates.automaticInstalls)
                    Text("Automatic download applies to scheduled checks. Installation waits for edits, file opening, and media playback.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }
    #endif
}
