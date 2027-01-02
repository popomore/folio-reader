import AVKit
import Combine
import ImageIO
import PDFKit
import QuickLook
import SwiftUI

struct NativeReader: View {
    let file: URL
    let kind: FileKind
    var initialPosition: CloudPosition? = nil
    var positionChanged: @MainActor @Sendable (CloudPosition) -> Void = { _ in }

    var body: some View {
        switch kind {
        case .pdf: PDFReader(file: file, initialPosition: initialPosition, positionChanged: positionChanged)
        case .image: ImageReader(file: file)
        case .audio, .video: MediaReader(file: file, audio: kind == .audio).id(file)
        case .rtf: RichTextReader(file: file)
        default: ContentUnavailableView("Preview Unavailable", systemImage: "doc")
        }
    }
}

private struct PDFReader: View {
    let file: URL
    let initialPosition: CloudPosition?
    let positionChanged: @MainActor @Sendable (CloudPosition) -> Void
    @State private var document: PDFDocument?
    @State private var loading = true
    var body: some View {
        Group {
            if let document { PDFCanvas(document: document, initialPosition: initialPosition, positionChanged: positionChanged) }
            else if loading { ProgressView("Opening PDF…") }
            else {
                ContentUnavailableView("PDF Unavailable", systemImage: "doc.richtext",
                                       description: Text("This file could not be decoded as a PDF."))
            }
        }
        .task { document = PDFDocument(url: file); loading = false }
    }
}

private final class RestoringPDFView: PDFView {
    var pendingPage: Int?
    private var remainingAttempts = 6
    private var retryScheduled = false

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil && pendingPage != nil {
            setNeedsLayout()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        restorePendingPage()
    }

    func restorePendingPage() {
        guard let index = pendingPage,
              window != nil,
              bounds.width > 0, bounds.height > 0,
              let document,
              document.pageCount > 0 else { return }
        let clamped = min(max(0, index), document.pageCount - 1)
        guard let page = document.page(at: clamped) else {
            pendingPage = nil
            return
        }
        go(to: page)
        if let current = currentPage, document.index(for: current) == clamped {
            pendingPage = nil
            return
        }
        remainingAttempts -= 1
        if remainingAttempts <= 0 {
            pendingPage = nil
            return
        }
        if !retryScheduled {
            retryScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.retryScheduled = false
                self.restorePendingPage()
            }
        }
    }
}

private struct PDFCanvas: UIViewRepresentable {
    let document: PDFDocument
    let initialPosition: CloudPosition?
    let positionChanged: @MainActor @Sendable (CloudPosition) -> Void
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> RestoringPDFView {
        let view = RestoringPDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.backgroundColor = .secondarySystemBackground
        view.document = document
        view.accessibilityIdentifier = "pdf-preview"
        view.pendingPage = initialPosition?.page
        context.coordinator.observe(view, changed: positionChanged)
        return view
    }
    func updateUIView(_ view: RestoringPDFView, context: Context) {
        if view.pendingPage != nil { view.setNeedsLayout() }
    }
    static func dismantleUIView(_ view: RestoringPDFView, coordinator: Coordinator) { coordinator.cancel() }

    @MainActor
    final class Coordinator {
        private var observer: (any NSObjectProtocol)?
        func observe(_ view: RestoringPDFView, changed: @escaping @MainActor @Sendable (CloudPosition) -> Void) {
            observer = NotificationCenter.default.addObserver(forName: .PDFViewPageChanged, object: view, queue: .main) { [weak view] _ in
                MainActor.assumeIsolated {
                    guard let view, view.pendingPage == nil, let document = view.document, let page = view.currentPage else { return }
                    changed(CloudPosition(page: document.index(for: page)))
                }
            }
        }
        func cancel() { if let observer { NotificationCenter.default.removeObserver(observer) }; observer = nil }
    }
}

private struct ImageReader: View {
    let file: URL
    @State private var image: UIImage?
    @State private var loading = true
    @State private var zoom = 1.0
    @GestureState private var magnification = 1.0

    var body: some View {
        GeometryReader { geometry in
            ScrollView([.horizontal, .vertical]) {
                if let image {
                    Image(uiImage: image).resizable().scaledToFit()
                        .frame(width: geometry.size.width * zoom * magnification,
                               height: geometry.size.height * zoom * magnification)
                        .accessibilityLabel(file.lastPathComponent)
                        .gesture(MagnifyGesture().updating($magnification) { value, state, _ in
                            state = value.magnification
                        }.onEnded { value in zoom = min(4, max(1, zoom * value.magnification)) })
                        .onTapGesture(count: 2) { zoom = zoom > 1 ? 1 : 2 }
                        .accessibilityAction(named: "Zoom In") { zoom = min(4, zoom + 1) }
                        .accessibilityAction(named: "Reset Zoom") { zoom = 1 }
                }
            }
            .overlay {
                if loading { ProgressView("Opening Image…") }
                else if image == nil { ContentUnavailableView("Image Unavailable", systemImage: "photo") }
            }
        }
        .task {
            let file = file
            let data = await Task.detached {
                guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
                      let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: 4096
                      ] as CFDictionary) else { return nil as Data? }
                let result = NSMutableData()
                guard let destination = CGImageDestinationCreateWithData(result, "public.png" as CFString, 1, nil) else { return nil }
                CGImageDestinationAddImage(destination, cg, nil)
                guard CGImageDestinationFinalize(destination) else { return nil }
                return result as Data
            }.value
            image = data.flatMap(UIImage.init(data:))
            loading = false
        }
    }
}

private struct MediaReader: View {
    let file: URL
    let audio: Bool
    @State private var player: AVPlayer?
    @State private var playback: MediaAudioSession?
    @State private var playbackError: String?

    var body: some View {
        ZStack {
            if let player, let item = player.currentItem {
                ZStack {
                    if playback != nil {
                        VideoPlayer(player: player)
                            .accessibilityLabel("Media Player")
                    } else if audio {
                        VStack(spacing: 20) {
                            Image(systemName: "waveform").font(.largeTitle)
                                .foregroundStyle(.secondary).accessibilityHidden(true)
                            Text(file.lastPathComponent).font(.headline)
                                .lineLimit(2).multilineTextAlignment(.center)
                            playButton(player)
                        }
                        .padding()
                    } else {
                        VideoPoster(player: player)
                        playButton(player)
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification, object: item)
                    .receive(on: RunLoop.main)) { _ in
                    stopPlayback()
                    player.seek(to: .zero)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { player = AVPlayer(url: file) }
        .onDisappear {
            stopPlayback()
            player = nil
        }
        .alert("Unable to Play Media", isPresented: Binding(
            get: { playbackError != nil }, set: { if !$0 { playbackError = nil } }
        )) {
            Button("OK") { playbackError = nil }
        } message: {
            Text(playbackError ?? "")
        }
    }

    private func stopPlayback() {
        player?.pause()
        playback?.end()
        playback = nil
    }

    private func playButton(_ player: AVPlayer) -> some View {
        Button {
            do {
                playback = try MediaAudioSession(audio: audio)
                player.play()
            } catch {
                playbackError = error.localizedDescription
            }
        } label: {
            Image(systemName: "play.fill")
                .font(.title)
                .foregroundStyle(.white)
                .frame(width: 68, height: 68)
                .background(.black.opacity(0.7), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(audio ? "Play Audio" : "Play Video")
        .accessibilityIdentifier("media-play")
    }
}

// Only an explicit play action should interrupt other audio or bypass Silent mode.
@MainActor
struct MediaAudioSession {
    private let session = AVAudioSession.sharedInstance()
    private let category: AVAudioSession.Category
    private let mode: AVAudioSession.Mode
    private let options: AVAudioSession.CategoryOptions

    init(audio: Bool) throws {
        category = session.category
        mode = session.mode
        options = session.categoryOptions
        // AVPlayer activates the session when playback starts.
        try session.setCategory(.playback, mode: audio ? .default : .moviePlayback)
    }

    func end() {
        try? session.setCategory(category, mode: mode, options: options)
    }
}

// Show the paused first frame without a second set of playback controls.
private struct VideoPoster: UIViewRepresentable {
    final class FrameView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
    }

    let player: AVPlayer

    func makeUIView(context: Context) -> FrameView {
        let view = FrameView()
        view.backgroundColor = .black
        return view
    }

    func updateUIView(_ view: FrameView, context: Context) {
        (view.layer as? AVPlayerLayer)?.player = player
    }

    static func dismantleUIView(_ view: FrameView, coordinator: ()) {
        (view.layer as? AVPlayerLayer)?.player = nil
    }
}

private struct RichTextReader: UIViewControllerRepresentable {
    let file: URL
    func makeCoordinator() -> Coordinator { Coordinator(file: file) }
    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }
    func updateUIViewController(_ controller: QLPreviewController, context: Context) {}
    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        let file: URL
        init(file: URL) { self.file = file }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> any QLPreviewItem { file as NSURL }
    }
}
