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
            Section("Storage") {
                Text("Files sent to iCloud Inbox can be edited, moved into a folder, or deleted directly from Inbox to free iCloud space.")
                Text("iCloud Folders open and sync in place across your devices.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("iCloud")
        .task { await cloud.refresh() }
    }
}
