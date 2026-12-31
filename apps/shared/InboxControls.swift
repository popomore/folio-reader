import SwiftUI

extension View {
    func inboxSwipeToDelete(_ confirm: @escaping () -> Void) -> some View {
        swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button("Delete", systemImage: "trash", role: .destructive, action: confirm)
        }
    }
}

struct NewInboxFilePrompt: ViewModifier {
    @Binding var presented: Bool
    let create: (String) -> Void
    @State private var name = ""

    func body(content: Content) -> some View {
        content.alert("New File in Inbox", isPresented: $presented) {
            TextField("Untitled.md", text: $name)
                .autocorrectionDisabled()
            Button("Create") {
                create(name)
                name = ""
            }
            Button("Cancel", role: .cancel) { name = "" }
        } message: {
            Text("Enter a name for a Markdown file, or use .txt for plain text.")
        }
    }
}
