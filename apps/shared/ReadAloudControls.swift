import SwiftUI

struct ReadAloudActions: View {
    let speech: ReadAloud
    @AppStorage("readAloudChineseVoice") private var voice = "lin"

    var body: some View {
        Button("Read Aloud", systemImage: "speaker.wave.2") { speech.read(chineseVoice: voice) }
            .disabled(speech.page == nil)
        Picker("Chinese Voice", selection: $voice) {
            Text("Lin").tag("lin")
            Text("Wei").tag("wei")
            Text("Jun").tag("jun")
        }
        .pickerStyle(.menu)
    }
}

struct ReadAloudPlayback: View {
    let speech: ReadAloud

    var body: some View {
        HStack(spacing: 4) {
            if speech.phase == .downloading || speech.phase == .preparing {
                ProgressView().controlSize(.small)
                Text(speech.phase == .downloading ? "Downloading voice…" : "Preparing…")
                    .font(.caption)
            } else {
                let paused = speech.phase == .paused
                control(paused ? "Resume Reading" : "Pause Reading", paused ? "play.fill" : "pause.fill") {
                    speech.togglePause()
                }
            }
            control("Stop Reading", "stop.fill") { speech.stop() }
        }
    }

    private func control(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                #if os(iOS)
                .frame(width: 44, height: 44)
                #else
                .frame(width: 25, height: 24)
                #endif
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .help(title)
    }
}

struct ReadAloudPrompts: ViewModifier {
    @Bindable var speech: ReadAloud
    @AppStorage("readAloudChineseVoice") private var voice = "lin"
    @Environment(\.openURL) private var openURL

    func body(content: Content) -> some View {
        content
            .alert("Download NeuTTS Mini 1?", isPresented: $speech.confirmDownload) {
                Button("Download and Read") { speech.read(chineseVoice: voice, allowDownload: true) }
                Button("View License") { openURL(URL(string: "https://github.com/neuphonic/neutts/blob/main/LICENSE")!) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Download 79 MB from the Brevitech mirror on Hugging Face. Folio verifies the model and reads on this device. Your article stays private. NeuTTS Open License 1.1 applies.")
            }
            .alert("Read Aloud Unavailable", isPresented: Binding(get: { speech.error != nil },
                set: { if !$0 { speech.error = nil } })) {
                Button("OK") { speech.error = nil }
            } message: { Text(speech.error ?? "") }
            .onDisappear { speech.stop() }
    }
}
