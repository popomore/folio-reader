import AVFoundation
import Observation
import WebKit
import os

extension Document {
    var canReadAloud: Bool {
        [.markdown, .text, .html].contains(kind) && readerPage != nil
    }
}

// Only the synthesis thread waits. Pausing playback holds the outstanding
// buffers, so even a book-length article cannot fill memory with queued audio.
private final class SpeechStream: Sendable {
    private static let queue = DispatchQueue(label: "org.popomore.folio.speech", qos: .userInitiated)
    private let stopped = OSAllocatedUnfairLock(initialState: false)
    private let slots = DispatchSemaphore(value: 5)

    func cancel() {
        stopped.withLock { $0 = true }
        slots.signal()
    }

    func consumed() { slots.signal() }

    func start(passages: [SpeechText.Passage], models: URL, chineseVoice: String,
               play: @escaping @MainActor @Sendable ([Float]) -> Void,
               finish: @escaping @MainActor @Sendable (String?) -> Void) {
        Self.queue.async { [self] in
            do {
                guard !stopped.withLock({ $0 }) else { return }
                guard let folder = Bundle.main.resourceURL?.appendingPathComponent("NeuTTSVoices") else {
                    throw CoreError(message: "The NeuTTS voices are missing.")
                }
                let speech = try NeuTTSSpeech(models: models, voices: folder)
                for passage in passages {
                    guard !stopped.withLock({ $0 }) else { return }
                    try speech.render(passage.text, language: passage.language, chineseVoice: chineseVoice) { [self] samples in
                        slots.wait()
                        guard !stopped.withLock({ $0 }) else { return false }
                        DispatchQueue.main.async { play(samples) }
                        return true
                    }
                }
                DispatchQueue.main.async { finish(nil) }
            } catch {
                DispatchQueue.main.async { finish(error.localizedDescription) }
            }
        }
    }
}

@MainActor @Observable
final class ReadAloud {
    enum Phase { case idle, downloading, preparing, playing, paused }

    private static weak var current: ReadAloud?
    private(set) var phase: Phase = .idle
    var confirmDownload = false
    var error: String?
    weak var page: WKWebView?
    private let models: SpeechModels
    private var task: Task<Void, Never>?
    private var stream: SpeechStream?
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var observer: NSObjectProtocol?
    private var pending = 0
    private var finished = false

    init(models: SpeechModels = SpeechModels()) { self.models = models }

    var active: Bool { phase != .idle }

    func detach(_ view: WKWebView) {
        guard page === view else { return }
        page = nil
        stop()
    }

    func read(chineseVoice: String, allowDownload: Bool = false) {
        guard let page, !active else { return }
        if !allowDownload && !models.installed {
            confirmDownload = true
            return
        }
        Self.current?.stop()
        Self.current = self
        phase = .preparing
        error = nil
        task = Task { [self] in
            do {
                let text = try await SpeechText.extract(from: page)
                try Task.checkCancellation()
                let passages = try await Self.prepare(text)
                if !models.installed { phase = .downloading }
                try await models.prepare(allowDownload: allowDownload)
                try Task.checkCancellation()
                guard self.page === page else { stop(); return }
                phase = .preparing
                let stream = SpeechStream()
                self.stream = stream
                stream.start(passages: passages, models: models.directory, chineseVoice: chineseVoice) { [weak self] samples in
                    guard let self, self.stream === stream else { stream.cancel(); return }
                    do { try self.play(samples, stream: stream) }
                    catch { self.fail(error.localizedDescription) }
                } finish: { [weak self] message in
                    guard let self, self.stream === stream else { return }
                    if let message { self.fail(message); return }
                    self.finished = true
                    if self.pending == 0 { self.stop() }
                }
            } catch {
                if !Task.isCancelled { fail(error.localizedDescription) }
            }
        }
    }

    @concurrent private static func prepare(_ text: String) async throws -> [SpeechText.Passage] {
        try SpeechText.passages(text)
    }

    func togglePause() {
        if phase == .playing {
            player?.pause()
            phase = .paused
        } else if phase == .paused, engine?.isRunning == true {
            player?.play()
            phase = .playing
        }
    }

    func stop() {
        confirmDownload = false
        task?.cancel()
        task = nil
        stream?.cancel()
        stream = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        player?.stop()
        engine?.stop()
        player = nil
        engine = nil
        pending = 0
        finished = false
        phase = .idle
        if Self.current === self { Self.current = nil }
    }

    private func fail(_ message: String) {
        stop()
        error = message
    }

    private func play(_ samples: [Float], stream: SpeechStream) throws {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let output = buffer.floatChannelData?[0] else {
            throw CoreError(message: "Could not prepare audio for Read Aloud.")
        }
        buffer.frameLength = buffer.frameCapacity
        output.update(from: samples, count: samples.count)
        if engine == nil {
            let engine = AVAudioEngine()
            let player = AVAudioPlayerNode()
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: format)
            try engine.start()
            self.engine = engine
            self.player = player
            observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange,
                                                              object: engine, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    if self?.stream === stream { self?.stop() }
                }
            }
        }
        pending += 1
        player?.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            stream.consumed()
            Task { @MainActor in
                guard let self, self.stream === stream else { return }
                self.pending -= 1
                if self.finished && self.pending == 0 { self.stop() }
            }
        }
        if phase == .preparing {
            player?.play()
            phase = .playing
        }
    }
}
