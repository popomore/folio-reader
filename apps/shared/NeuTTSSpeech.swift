import Foundation
import NeuTTS

// Each instance and its C handles live on one synthesis queue.
final class NeuTTSSpeech {
    private struct Voice: Decodable {
        let language: String
        let transcript: String
    }

    private static let defaults = [
        "zh": "lin", "en": "nora", "fr": "camille", "de": "jonas",
        "es": "javier", "it": "giulia", "pt": "rafael", "ko": "minji"
    ]

    private let model: OpaquePointer
    private let voices: URL
    private let catalog: [String: Voice]
    private var handles: [String: OpaquePointer] = [:]

    init(models: URL, voices: URL) throws {
        self.voices = voices
        catalog = try JSONDecoder().decode([String: Voice].self, from: Data(contentsOf: voices.appendingPathComponent("voices.json")))
        guard let data = Bundle(identifier: "com.neuphonic.NeuTTS")?.path(forResource: "neutts-data", ofType: nil) else {
            throw CoreError(message: "The NeuTTS pronunciation data is missing.")
        }
        var options = neutts_options_default()
        options.telemetry = 0
        var handle: OpaquePointer?
        let status = data.withCString { path in
            options.data_dir = path
            return neutts_model_open(models.appendingPathComponent("neutts-backbone-q8_0.gguf").path,
                                     models.appendingPathComponent("neutts-decoder-q8_0.gguf").path, &options, &handle)
        }
        guard status == NEUTTS_OK, let handle else { throw Self.failure() }
        model = handle
    }

    deinit {
        for handle in handles.values { neutts_voice_close(handle) }
        neutts_model_close(model)
    }

    private static func failure() -> CoreError {
        CoreError(message: "NeuTTS Mini 1 could not read this article. " + String(cString: neutts_last_error()))
    }

    private func voice(for language: String, chineseVoice: String) throws -> OpaquePointer {
        let name = language == "zh" ? chineseVoice : Self.defaults[language]
        guard let name, let voice = catalog[name], voice.language == language else {
            throw CoreError(message: "No NeuTTS voice is available for this language.")
        }
        if let cached = handles[name] { return cached }
        var handle: OpaquePointer?
        let file = voices.appendingPathComponent(name + ".mtv")
        guard neutts_voice_open(model, file.path, voice.transcript, language, &handle) == NEUTTS_OK,
              let handle else { throw Self.failure() }
        handles[name] = handle
        return handle
    }

    // NeuTTS invokes the callback synchronously. Its samples are valid only until it returns.
    private final class Sink {
        let receive: ([Float]) -> Bool
        init(_ receive: @escaping ([Float]) -> Bool) { self.receive = receive }
    }

    func render(_ text: String, language: String, chineseVoice: String, receive: @escaping ([Float]) -> Bool) throws {
        let voice = try voice(for: language, chineseVoice: chineseVoice)
        let sink = Sink(receive)
        var audio: OpaquePointer?
        defer { if let audio { neutts_audio_free(audio) } }
        let status = withExtendedLifetime(sink) {
            neutts_synthesize_stream(model, voice, text, language, 0, { samples, count, context in
                guard let samples, let context else { return 0 }
                let sink = Unmanaged<Sink>.fromOpaque(context).takeUnretainedValue()
                return sink.receive(Array(UnsafeBufferPointer(start: samples, count: count))) ? 1 : 0
            }, Unmanaged.passUnretained(sink).toOpaque(), &audio)
        }
        guard status == NEUTTS_OK else { throw Self.failure() }
        if let audio, neutts_audio_cut_short(audio) != 0 {
            throw CoreError(message: "A sentence took longer than 30 seconds to read.")
        }
    }
}
