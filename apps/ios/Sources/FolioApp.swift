import Observation
import SwiftUI

@MainActor @Observable
final class ReaderPreferences {
    private let defaults: UserDefaults
    var appearance: String { didSet { defaults.set(appearance, forKey: "appearance") } }
    var palette: FolioColorPalette {
        didSet {
            FolioPalette.activePalette = palette
            defaults.set(palette.rawValue, forKey: "folioColorPalette")
        }
    }
    var scale: Double { didSet { defaults.set(scale, forKey: "readingScale") } }
    var fontStyle: ReaderFontStyle {
        didSet {
            defaults.set(fontStyle.rawValue, forKey: "readingFontStyle")
            defaults.set(fontStyle.isSerif, forKey: "serif")
        }
    }
    var colorScheme: ColorScheme? { appearance == "light" ? .light : appearance == "dark" ? .dark : nil }

    enum QuickPreset: String, CaseIterable, Identifiable {
        case vellum, espresso, slate
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
    }

    var quickPreset: QuickPreset {
        get {
            if appearance == "dark" { return .espresso }
            return palette == .slate ? .slate : .vellum
        }
        set {
            switch newValue {
            case .vellum:
                palette = .warm
                appearance = "light"
            case .espresso:
                palette = .warm
                appearance = "dark"
            case .slate:
                palette = .slate
                appearance = "light"
            }
        }
    }

    var pointSize: Int { Int((17 * scale).rounded()) }

    func stepScale(by delta: Double) {
        let clamped = min(1.4, max(0.8, ((scale + delta) * 20).rounded() / 20))
        scale = clamped
    }

    func resetReadingAppearance() {
        palette = .warm
        appearance = "system"
        scale = 1.0
        fontStyle = .system
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        appearance = defaults.string(forKey: "appearance") ?? "system"
        let storedPalette = FolioColorPalette(rawValue: defaults.string(forKey: "folioColorPalette") ?? "") ?? .warm
        palette = storedPalette
        FolioPalette.activePalette = storedPalette
        scale = defaults.object(forKey: "readingScale") as? Double ?? 1
        fontStyle = ReaderFontStyle.resolve(stored: defaults.string(forKey: "readingFontStyle"),
                                            legacySerif: defaults.bool(forKey: "serif"))
    }
}

@main
struct FolioApp: App {
    @State private var library: LibraryStore
    @State private var preferences: ReaderPreferences
    @State private var cloud: CloudLibrary

    init() {
        var base: URL?
        var defaults = UserDefaults.standard
        #if DEBUG
        if let test = ProcessInfo.processInfo.environment["FOLIO_UI_TEST_LIBRARY"],
           UUID(uuidString: test) != nil {
            base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("UITests/\(test)")
            defaults = UserDefaults(suiteName: "FolioUITests.\(test)") ?? .standard
        }
        #endif
        let library = LibraryStore(base: base)
        #if DEBUG && targetEnvironment(simulator)
        if let base, let source = Bundle.main.url(forResource: "Reading Project", withExtension: nil, subdirectory: "Testing") {
            let project = base.appendingPathComponent("Documents/Reading Project")
            if !FileManager.default.fileExists(atPath: project.path) { try? FileManager.default.copyItem(at: source, to: project) }
            Task { _ = try? await library.add(project) }
        }
        #endif
        _library = State(initialValue: library)
        _preferences = State(initialValue: ReaderPreferences(defaults: defaults))
        let cloudStorage = library.storage.appendingPathComponent("Cloud")
        #if DEBUG
        if base != nil, ProcessInfo.processInfo.environment["FOLIO_CLOUD_TEST_LIBRARY"] == "1",
           let fixture = try? CloudFixture.library(storage: cloudStorage, device: UIDevice.current.name) {
            _cloud = State(initialValue: fixture)
            #if targetEnvironment(simulator)
            if ProcessInfo.processInfo.environment["FOLIO_UI_TEST_MIXED_INBOX"] == "1" {
                Task {
                    do {
                        let inbox = try ShareInbox(root: library.storage.appendingPathComponent("FixtureInbox"))
                        let stage = try inbox.stage()
                        try stage.text("Local notes", name: "Notes.md")
                        try stage.text("Reading list", name: "Reading List.txt")
                        try inbox.commit(stage)
                        _ = try await library.receiveShares(in: inbox)
                        await fixture.refresh()
                        guard let connection = fixture.inboxConnection else { return }
                        try InboxIO.prepare(connection.inbox, connection: connection)
                        try Data("Cloud notes".utf8).write(to: connection.inbox.appendingPathComponent("Notes.md"))
                        let plan = connection.inbox.appendingPathComponent("Project Research and Implementation Plan.md")
                        try Data("Plan".utf8).write(to: plan)
                        try FileManager.default.setAttributes([.creationDate: Date().addingTimeInterval(-86400)], ofItemAtPath: plan.path)
                    } catch { library.error = error.localizedDescription }
                }
            }
            #endif
        } else {
            _cloud = State(initialValue: CloudLibrary(storage: cloudStorage, deviceName: UIDevice.current.name))
        }
        #else
        _cloud = State(initialValue: CloudLibrary(storage: cloudStorage, deviceName: UIDevice.current.name))
        #endif
    }

    var body: some Scene {
        WindowGroup {
            LibraryView()
                .environment(library)
                .environment(preferences)
                .environment(cloud)
                .environment(\.folioColorPalette, preferences.palette)
                .tint(FolioPalette.accent)
                .preferredColorScheme(preferences.colorScheme)
        }
    }
}

struct ReadingSettings: View {
    @AppStorage(ShareInbox.accountKey, store: UserDefaults(suiteName: ShareInbox.group)) private var inboxAccount: String?
    @Environment(ReaderPreferences.self) private var preferences
    @Environment(CloudLibrary.self) private var cloud: CloudLibrary?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var preferences = preferences
        NavigationStack {
            Form {
                if let cloud {
                    Section("iCloud") {
                        NavigationLink { CloudSettingsPane(cloud: cloud, inboxAccount: $inboxAccount) } label: {
                            Label("iCloud", systemImage: "icloud")
                        }.accessibilityIdentifier("icloud-settings")
                    }
                    .listRowBackground(FolioPalette.paper)
                }
                Section("Appearance") {
                    HStack(spacing: 12) {
                        ForEach(FolioAppearanceSwatch.Mode.allCases) { mode in
                            FolioAppearanceSwatch(mode: mode, selected: preferences.appearance == mode.rawValue) {
                                preferences.appearance = mode.rawValue
                            }
                        }
                    }
                    .padding(.vertical, 4)
                    Picker("Theme", selection: $preferences.appearance) {
                        Text("System").tag("system")
                        Text("Light").tag("light")
                        Text("Dark").tag("dark")
                    }
                    .accessibilityIdentifier("appearance-picker")
                    Picker("Palette", selection: $preferences.palette) {
                        Text("Vellum & Espresso").tag(FolioColorPalette.warm)
                        Text("Slate").tag(FolioColorPalette.slate)
                    }
                    .accessibilityIdentifier("palette-picker")
                }
                .listRowBackground(FolioPalette.paper)
                Section("Reading") {
                    FolioTypographyPreview(size: 16 * preferences.scale, style: preferences.fontStyle)
                        .listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
                    Picker("Text Size", selection: $preferences.scale) {
                        Text("Small").tag(0.9)
                        Text("Default").tag(1.0)
                        Text("Large").tag(1.15)
                        Text("Extra Large").tag(1.3)
                    }
                    Picker("Style", selection: $preferences.fontStyle) {
                        ForEach(ReaderFontStyle.allCases) { style in
                            Text(style.title).tag(style)
                        }
                    }
                    .accessibilityIdentifier("reading-style-picker")
                    Text("Text also follows your device's Dynamic Type setting.")
                        .font(.footnote).foregroundStyle(FolioPalette.secondaryInk)
                }
                .listRowBackground(FolioPalette.paper)
                Section("About Folio") {
                    Text("A reader for local project files.")
                        .foregroundStyle(FolioPalette.ink)
                    Text("Folders stay in their original location. Imported files are copied into Folio.")
                        .font(.footnote).foregroundStyle(FolioPalette.secondaryInk)
                    LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0")
                }
                .listRowBackground(FolioPalette.paper)
            }
            .scrollContentBackground(.hidden)
            .background(FolioPalette.surface)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .tint(FolioPalette.accent)
        .environment(\.folioColorPalette, preferences.palette)
        .preferredColorScheme(preferences.colorScheme)
    }
}

struct ReadingAppearanceSheet: View {
    @Environment(ReaderPreferences.self) private var preferences
    @Environment(\.dismiss) private var dismiss
    var openFullSettings: (() -> Void)? = nil

    var body: some View {
        @Bindable var preferences = preferences
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Reading Appearance")
                    .font(.headline)
                    .foregroundStyle(FolioPalette.ink)
                Spacer()
                Button("Reset") { preferences.resetReadingAppearance() }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(FolioPalette.accent)
                    .accessibilityIdentifier("reset-appearance")
            }

            Divider().overlay(FolioPalette.line)

            HStack {
                Text("Palette")
                    .font(.subheadline)
                    .foregroundStyle(FolioPalette.secondaryInk)
                Spacer()
                Picker("Palette", selection: $preferences.quickPreset) {
                    ForEach(ReaderPreferences.QuickPreset.allCases) { preset in
                        Text(preset.title).tag(preset)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 224)
                .accessibilityIdentifier("quick-palette-picker")
            }

            Divider().overlay(FolioPalette.line)

            HStack {
                Text("Typeface")
                    .font(.subheadline)
                    .foregroundStyle(FolioPalette.secondaryInk)
                Spacer()
                Picker("Typeface", selection: $preferences.fontStyle) {
                    Text("Sans").tag(ReaderFontStyle.system)
                    Text("Serif").tag(ReaderFontStyle.editorial)
                    Text("Mono").tag(ReaderFontStyle.quattro)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 224)
                .accessibilityIdentifier("quick-typeface-picker")
            }

            Divider().overlay(FolioPalette.line)

            HStack {
                Text("Text Size")
                    .font(.subheadline)
                    .foregroundStyle(FolioPalette.secondaryInk)
                Spacer()
                HStack(spacing: 10) {
                    Button {
                        preferences.stepScale(by: -0.05)
                    } label: {
                        Image(systemName: "minus")
                            .font(.subheadline.weight(.semibold))
                            .frame(width: 34, height: 30)
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .disabled(preferences.scale <= 0.8)
                    .accessibilityLabel("Decrease Text Size")
                    .accessibilityIdentifier("decrease-text-size")

                    Text("\(preferences.pointSize)pt")
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(FolioPalette.ink)
                        .frame(minWidth: 42)
                        .accessibilityIdentifier("text-size-value")

                    Button {
                        preferences.stepScale(by: 0.05)
                    } label: {
                        Image(systemName: "plus")
                            .font(.subheadline.weight(.semibold))
                            .frame(width: 34, height: 30)
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .disabled(preferences.scale >= 1.4)
                    .accessibilityLabel("Increase Text Size")
                    .accessibilityIdentifier("increase-text-size")
                }
            }

            if let openFullSettings {
                Divider().overlay(FolioPalette.line)
                Button {
                    dismiss()
                    openFullSettings()
                } label: {
                    HStack {
                        Label("All Settings", systemImage: "gearshape")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(FolioPalette.ink)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(FolioPalette.secondaryInk)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .frame(minWidth: 300)
        .background(FolioPalette.surface)
        .tint(FolioPalette.accent)
        .environment(\.folioColorPalette, preferences.palette)
        .preferredColorScheme(preferences.colorScheme)
    }
}
