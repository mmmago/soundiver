import SoundiverKit

/// Finds the voices on one channel, with Silero's detector.
final class SpeechListener {
    /// In seconds, from the start of what was given.
    private(set) var found: [Range<Double>] = []
    private var voices: VoiceDetector?

    init(format: AVAudioFormat) throws {
        voices = try VoiceDetector(sampleRate: format.sampleRate) { [unowned self] _, count, start in found.append(start..<start + Double(count) / 16000) }
    }

    /// The blocks follow each other.
    func listen(_ block: AVAudioPCMBuffer, at position: AVAudioFramePosition) {
        guard let samples = block.floatChannelData?[0] else { return }
        try? voices?.listen(samples, count: Int(block.frameLength))
    }

    /// After it, everything has been found.
    func finish() throws { try voices?.finish() }
}
