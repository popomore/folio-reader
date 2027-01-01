import SwiftUI

struct CloudSettingsPane: View {
    @Bindable var cloud: CloudLibrary
    @Binding var inboxAccount: String?

    private var inboxSync: Binding<Bool> {
        Binding(get: { inboxAccount != nil }, set: { inboxAccount = $0 ? cloud.account : nil })
    }

    var body: some View {
        Form {
            Section("iCloud") {
                LabeledContent("Status", value: cloud.available ? (cloud.testOnly ? "Local Test Library" : "Connected") : "Unavailable")
                Text("Sync shared folders and send files to your iCloud Inbox across your Mac, iPhone, and iPad using the same Apple account.")
                    .font(.callout).foregroundStyle(.secondary)
                if let error = cloud.error { Text(error).font(.callout).foregroundStyle(.secondary) }
                Button(cloud.refreshing ? "Refreshing…" : "Refresh iCloud") { Task { await cloud.refresh() } }
                    .disabled(cloud.refreshing)
            }
            Section {
                Toggle("Save new files to iCloud", isOn: inboxSync)
                    .disabled(inboxAccount == nil && !cloud.available)
                    .accessibilityIdentifier("icloud-inbox")
            } header: {
                Text("Inbox")
            } footer: {
                if let inboxAccount, let current = cloud.account, inboxAccount != current {
                    Text("This setting belongs to a different Apple account. Turn it off and on again to use the current account.")
                } else {
                    #if os(macOS)
                    Text("Applies to new files added to Inbox on this Mac. Existing files stay where they are.")
                    #else
                    Text("Open Folio to sync new shares from this device. Existing files stay where they are.")
                    #endif
                }
            }
            if let account = cloud.account, cloud.available {
                InboxStorage(cloud: cloud, account: account).id(account)
            } else {
                Section("Storage") {
                    Text("Connect to iCloud to manage Inbox downloads on this device.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("iCloud")
        .task { await cloud.refresh() }
    }
}

private struct InboxStorage: View {
    let cloud: CloudLibrary
    let account: String
    @State private var summary: InboxCacheSummary?
    @State private var loadError: String?
    @State private var result: String?
    @State private var confirming = false
    @State private var removing = false

    private var canMeasure: Bool { !cloud.refreshing && !confirming && !removing }

    var body: some View {
        Section {
            if let summary {
                if summary.count > 0 {
                    LabeledContent("Removable Inbox Downloads", value: description(summary))
                        .accessibilityIdentifier("inbox-cache-summary")
                } else {
                    Text("No Inbox downloads to remove.")
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("inbox-cache-empty")
                }
                if summary.skipped > 0 {
                    Text("Excluded \(summary.skipped) protected or unavailable \(summary.skipped == 1 ? "item" : "items").")
                        .font(.callout).foregroundStyle(.secondary)
                }
            } else if let loadError {
                Text(loadError).foregroundStyle(.secondary)
            } else {
                ProgressView("Checking Inbox downloads…")
            }
            Button(removing ? "Removing Downloads…" : "Remove Inbox Downloads…") {
                confirming = true
            }
            .accessibilityIdentifier("remove-inbox-downloads")
            .disabled(removing || (summary?.count ?? 0) == 0)
            .alert("Remove Inbox downloads?", isPresented: $confirming, presenting: summary) { _ in
                Button("Remove Downloads", role: .destructive) {
                    removing = true
                    Task { await removeDownloads() }
                }
                Button("Cancel", role: .cancel) {}
            } message: { items in
                Text("Remove \(description(items)) from this device? Your originals stay in iCloud. These files will download again only when you open them online.")
            }
            if let result {
                Text(result).font(.callout).foregroundStyle(.secondary)
            }
        } header: {
            Text("Storage")
        } footer: {
            Text("Folio automatically downloads new iCloud Inbox files for offline reading. Removing downloads keeps your Inbox entries and drafts.")
        }
        .task(id: canMeasure) {
            guard canMeasure else { return }
            do {
                let current = try await cloud.inboxCacheSummary()
                guard !Task.isCancelled else { return }
                summary = current
                loadError = nil
            } catch {
                guard !Task.isCancelled else { return }
                summary = nil
                loadError = error.localizedDescription
            }
        }
    }

    private func description(_ items: InboxCacheSummary) -> String {
        let size = ByteCountFormatter.string(fromByteCount: items.bytes, countStyle: .file)
        return "\(items.count) \(items.count == 1 ? "item" : "items") (\(size))"
    }

    private func removeDownloads() async {
        defer { removing = false }
        guard cloud.account == account else { return }
        result = nil
        do {
            let removed = try await cloud.clearInboxCache()
            summary = nil
            result = removed.count == 0 ? "No downloads were removed." : "Removed \(description(removed)) from this device."
        } catch {
            result = error.localizedDescription
        }
    }
}
