import Foundation

/// Cuts a channel into passages where someone speaks, short enough for Parakeet, with Silero's detector of voices.
final class VoiceDetector {
    /// Low on purpose: a passage too many only takes time, one too few is never found.
    private static let threshold: Float = 0.3
    /// In seconds: what ends a passage, and how long one can be. Parakeet is at its best with less than half a minute.
    private static let silence: Float = 0.5, longest: Float = 20

    private let voices: OpaquePointer
    private let passage: (_ samples: UnsafePointer<Float>, _ count: Int, _ start: Double) throws -> Void

    /// `passage`: gets the samples of each one, at 16 kHz, and when it starts, in seconds from the first sample given.
    init(sampleRate: Double, passage: @escaping (_ samples: UnsafePointer<Float>, _ count: Int, _ start: Double) throws -> Void) throws {
        guard let model = Bundle.main.url(forResource: "silero_vad", withExtension: "onnx"),
              let voices = sd_voice_create(model.path(percentEncoded: false), sampleRate, Self.threshold, Self.silence, Self.longest) else {
            throw TranscriptionError.unavailable
        }
        self.voices = voices
        self.passage = passage
    }

    deinit { sd_voice_release(voices) }

    /// The blocks follow each other.
    func listen(_ samples: UnsafePointer<Float>, count: Int) throws {
        sd_voice_feed(voices, samples, Int32(count))
        try take()
    }

    /// After it, everything has been found.
    func finish() throws {
        sd_voice_finish(voices)
        try take()
    }

    private func take() throws {
        var start = 0.0, count: Int32 = 0
        while let samples = sd_voice_next(voices, &start, &count) { try passage(samples, Int(count), start) }
    }
}
