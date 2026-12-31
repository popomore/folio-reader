import AppKit
import SwiftUI

struct FolderSidebar: View {
    @ObservedObject var model: ReaderModel
    let width: CGFloat
    let scrollProxy: ScrollViewProxy
    @State private var keyboardFocus = false
    @State private var cursor: FileLocation?

    private struct Row: Identifiable {
        let folder: ReaderModel.Folder
        let path: String
        let title: String
        let depth: Int
        var kind: FileKind?
        var directory = false
        var rootFolder = false
        var message = false

        var id: FileLocation { FileLocation(root: folder.url, path: path) }
    }

    var body: some View {
        let visibleRows = rows
        LazyVStack(alignment: .leading, spacing: 1) {
            ForEach(visibleRows) { item in rowView(item).id(item.id) }
        }
        .background {
            FolderKeyTarget(request: model.folderTreeFocus, focused: $keyboardFocus) {
                handleKey($0, rows: visibleRows)
            }
            .frame(width: 0, height: 0)
        }
        .onChange(of: model.active?.location, initial: true) { _, location in
            if let location { cursor = location; scrollProxy.scrollTo(location) }
        }
        .onChange(of: model.folderTreeFocus, initial: true) { _, request in
            guard request != nil else { return }
            cursor = visibleRows.first { $0.id == model.active?.location }?.id ?? visibleRows.first?.id
        }
        .onChange(of: cursor) { _, row in
            if let row, keyboardFocus { scrollProxy.scrollTo(row) }
        }
        .accessibilityLabel("Folder Tree")
    }

    @ViewBuilder
    private func rowView(_ item: Row) -> some View {
        if item.message {
            Text(item.title)
                .font(.caption).foregroundStyle(WorkspaceStyle.secondaryText)
                .padding(.leading, 21 + indentation(for: item.depth))
                .padding(.vertical, 3)
        } else if item.rootFolder {
            rootDirectory(item)
        } else if item.directory {
            directory(item)
        } else {
            file(item)
        }
    }

    private func handleKey(_ key: KeyEquivalent, rows: [Row]) -> Bool {
        let items = rows.filter { !$0.message }
        guard let first = items.first else { return false }
        guard let index = items.firstIndex(where: { $0.id == cursor }) else {
            cursor = first.id
            return true
        }
        let item = items[index]
        let expanded = item.directory && item.folder.expanded.contains(item.path)
        switch key {
        case .upArrow:
            cursor = items[max(0, index - 1)].id
        case .downArrow:
            cursor = items[min(items.count - 1, index + 1)].id
        case .rightArrow:
            if item.directory && !expanded { toggle(item) }
            else if expanded, index + 1 < items.count, items[index + 1].depth > item.depth {
                cursor = items[index + 1].id
            }
        case .leftArrow:
            if expanded { toggle(item) }
            else if item.depth > 0, let parent = items[..<index].last(where: { $0.depth == item.depth - 1 }) {
                cursor = parent.id
            }
        case .return, .space:
            if item.directory { toggle(item) } else { model.open(item.id) }
        default:
            return false
        }
        return true
    }

    private func toggle(_ item: Row) {
        cursor = item.id
        model.toggleFolder(root: item.folder.url, path: item.path)
    }

    private func cursorBorder(_ item: Row) -> some View {
        RoundedRectangle(cornerRadius: 6)
            .strokeBorder(keyboardFocus && cursor == item.id ? WorkspaceStyle.focus : .clear)
            .allowsHitTesting(false)
    }

    private var rows: [Row] {
        var result: [Row] = []
        func append(_ folder: ReaderModel.Folder, path: String, title: String, depth: Int, rootFolder: Bool = false) {
            result.append(Row(folder: folder, path: path, title: title, depth: depth, directory: true, rootFolder: rootFolder))
            guard folder.expanded.contains(path) else { return }
            let entries = folder.entries[path] ?? []
            if let message = folder.failures[path] ?? (entries.isEmpty ? "No visible files" : nil) {
                result.append(Row(folder: folder, path: path + "/.", title: message, depth: depth + 1, message: true))
            }
            for entry in entries {
                if entry.directory {
                    append(folder, path: entry.path, title: entry.name, depth: depth + 1)
                } else {
                    result.append(Row(folder: folder, path: entry.path, title: entry.name, depth: depth + 1, kind: entry.kind))
                }
            }
        }
        for folder in model.folders {
            append(folder, path: "", title: folder.name, depth: 0, rootFolder: true)
        }
        return result
    }

    private func rootDirectory(_ item: Row) -> some View {
        let folder = item.folder
        let expanded = folder.expanded.contains("")
        return Button {
            toggle(item)
        } label: {
            HStack(spacing: 7) {
                Image(systemName: expanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(WorkspaceStyle.secondaryText)
                    .frame(width: 10)
                    .accessibilityHidden(true)
                FolioFileIcon(name: folder.name, kind: nil, isDirectory: true, isExpanded: expanded, style: .compact)
                Text(folder.name)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(FolioPalette.ink)
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                StorageIcon(source: folder.shared ? .iCloud : LibraryLocation.source(folder.url))
            }
            .padding(.horizontal, 8)
            .frame(minHeight: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(WorkspaceButton())
        .overlay { cursorBorder(item) }
        .accessibilityLabel(folder.name)
        .accessibilityValue(expanded ? "Expanded" : "Collapsed")
        .accessibilityIdentifier("source-\(folder.name)")
        .help(folder.url.path)
        .contextMenu {
            CopyPathButton(url: folder.url, folder: true)
            Button("Reload Folder") { model.refreshFolder(folder.url) }
            Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder.url]) }
            if !folder.shared {
                Divider()
                Button("Remove Library Entry") { model.removeFolder(folder.url) }
            }
        }
    }

    private func directory(_ item: Row) -> some View {
        let expanded = item.folder.expanded.contains(item.path)
        return Button {
            toggle(item)
        } label: {
            row(depth: item.depth, disclosure: expanded) {
                FolioFileIcon(name: item.title, kind: nil, isDirectory: true, isExpanded: expanded, style: .compact)
                Text(item.title)
                    .font(.system(size: WorkspaceStyle.navigationTextSize))
                    .foregroundStyle(FolioPalette.ink)
            }
        }
        .buttonStyle(WorkspaceButton())
        .overlay { cursorBorder(item) }
        .accessibilityLabel(item.title)
        .accessibilityValue(expanded ? "Expanded" : "Collapsed")
        .help(item.id.url?.path ?? item.path)
        .contextMenu { CopyPathButton(url: item.id.url, folder: true) }
    }

    private func file(_ item: Row) -> some View {
        let location = item.id
        let selected = model.active?.location == location
        return Button {
            cursor = item.id
            if NSEvent.modifierFlags.contains(.option) {
                model.open(location, in: model.focusedPane.other)
            } else {
                model.open(location)
            }
        } label: {
            row(depth: item.depth, disclosure: nil) {
                FileIcon(name: item.title, kind: item.kind)
                Text(item.title)
                    .font(.system(size: WorkspaceStyle.navigationTextSize, weight: selected ? .medium : .regular))
                    .foregroundStyle(selected ? FolioPalette.accent : FolioPalette.ink)
            }
        }
        .buttonStyle(WorkspaceButton(selected: selected))
        .overlay { cursorBorder(item) }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(item.id.url?.path ?? item.path)
        .contextMenu {
            Button("Open in Other Pane") { model.open(location, in: model.focusedPane.other) }
            if let url = location.url {
                FileActions(location: location, model: model)
                OpenWithMenu(file: url, model: model)
                Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
        }
    }

    private func row<Content: View>(depth: Int, disclosure: Bool?, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 6) {
            if let disclosure {
                Image(systemName: disclosure ? "chevron.down" : "chevron.right")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(WorkspaceStyle.secondaryText)
                    .frame(width: 9)
                    .accessibilityHidden(true)
            } else {
                Color.clear.frame(width: 9, height: 1)
            }
            content()
            Spacer(minLength: 0)
        }
        .font(.system(size: 12))
        .lineLimit(1).truncationMode(.middle)
        .padding(.leading, 8 + indentation(for: depth))
        .padding(.trailing, 6)
        .frame(minHeight: 26)
        .contentShape(Rectangle())
    }

    private func indentation(for depth: Int) -> CGFloat {
        min(CGFloat(min(depth, 10)) * 12, max(0, width - 96))
    }
}

private struct FolderKeyTarget: NSViewRepresentable {
    let request: UUID?
    @Binding var focused: Bool
    let handle: (KeyEquivalent) -> Bool

    func makeNSView(context: Context) -> KeyView { KeyView() }

    func updateNSView(_ view: KeyView, context: Context) {
        view.handle = handle
        view.onFocus = { active in focused = active }
        if let request, request != view.request {
            view.request = request
            DispatchQueue.main.async { [weak view] in
                guard let view, view.request == request else { return }
                view.window?.makeFirstResponder(view)
            }
        }
    }

    @MainActor
    final class KeyView: NSView {
        var request: UUID?
        var handle: ((KeyEquivalent) -> Bool)?
        var onFocus: ((Bool) -> Void)?
        override var acceptsFirstResponder: Bool { true }

        override func becomeFirstResponder() -> Bool {
            onFocus?(true)
            return true
        }

        override func resignFirstResponder() -> Bool {
            onFocus?(false)
            return true
        }

        override func keyDown(with event: NSEvent) {
            if !event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
                super.keyDown(with: event)
                return
            }
            let key: KeyEquivalent? = switch event.keyCode {
            case 123: .leftArrow
            case 124: .rightArrow
            case 125: .downArrow
            case 126: .upArrow
            case 36, 76: .return
            case 49: .space
            default: nil
            }
            if let key, handle?(key) == true { return }
            super.keyDown(with: event)
        }
    }
}

struct FileIcon: View {
    let name: String
    let kind: FileKind?

    var body: some View {
        FolioFileIcon(name: name, kind: kind, style: .compact)
    }
}

struct OpenWithMenu: View {
    let file: URL
    let model: ReaderModel

    // Launch Services may list the same app from several build directories and aliases.
    static func applications(_ urls: [URL], current: URL, defaultApplication: URL?) -> [URL] {
        let installed = FileManager.default.urls(for: .applicationDirectory, in: [.localDomainMask, .userDomainMask])
        func identity(_ url: URL) -> String {
            Bundle(url: url)?.bundleIdentifier ?? url.resolvingSymlinksInPath().standardizedFileURL.path
        }
        func priority(_ url: URL) -> Int {
            let inApplications = installed.contains { url.pathComponents.starts(with: $0.pathComponents) }
            return (inApplications ? 2 : 0) + (url == defaultApplication ? 1 : 0)
        }

        let ownID = identity(current)
        var order: [String] = []
        var choices: [String: URL] = [:]
        for url in urls {
            let id = identity(url)
            guard id != ownID else { continue }
            if let previous = choices[id] {
                guard priority(url) > priority(previous) else { continue }
            } else { order.append(id) }
            choices[id] = url
        }
        return order.compactMap { choices[$0] }
    }

    var body: some View {
        Menu("Open With") {
            let workspace = NSWorkspace.shared
            let defaultApplication = workspace.urlForApplication(toOpen: file)
            let candidates = Self.applications(workspace.urlsForApplications(toOpen: file), current: Bundle.main.bundleURL,
                                               defaultApplication: defaultApplication)
            ForEach(candidates, id: \.self) { application in
                let name = application.deletingPathExtension().lastPathComponent
                let title = application == defaultApplication ? name + " (Default)" : name
                Button {
                    model.openExternally(file, application: application)
                } label: {
                    Label {
                        Text(title)
                    } icon: {
                        Image(nsImage: menuIcon(for: application))
                    }
                    .labelStyle(.titleAndIcon)
                }
            }
            Button("Other Application…") { model.chooseApplication(for: file) }
        }
    }

    private func menuIcon(for application: URL) -> NSImage {
        let icon = NSWorkspace.shared.icon(forFile: application.path).copy() as! NSImage
        icon.size = NSSize(width: 16, height: 16)
        return icon
    }
}
