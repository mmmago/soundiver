import Accelerate
import AVFoundation

/// Where a file is first heard, past the silence before it: about 48 dB under its own peak, so that the hiss of a quiet recording counts as silence.
enum SoundOnset {
    /// Under half a step of the thumbnail's bins, whose loudest is 127: a bin that is all zeros has nothing to look for.
    static let threshold: Float = 0.5 / 127
    /// Kept before it, so that the attack is whole.
    static let lead = 0.01
    /// A shorter silence isn't worth skipping.
    static let shortest = 0.05

    /// In frames of the file, 0 when it starts at once or is silent. `thumbnail` is the one of the list, when it's drawn already.
    @concurrent static func frame(in url: URL, thumbnail: Thumbnail?) async throws -> Int {
        let thumbnail = try thumbnail ?? Thumbnail(of: url)
        guard thumbnail.peak > 0 else { return 0 }
        let file = try AVAudioFile(forReading: url)
        let rate = file.processingFormat.sampleRate, level = thumbnail.peak * threshold
        file.framePosition = AVAudioFramePosition(firstFrame(toRead: file, thumbnail: thumbnail))
        let buffer = try file.makeBuffer(16384)
        while file.framePosition < file.length {
            try Task.checkCancellation()
            let start = Int(file.framePosition)
            try file.read(into: buffer)
            guard buffer.frameLength > 0 else { break }
            guard let offset = firstSample(over: level, in: buffer) else { continue }
            let onset = start + offset
            return Double(onset) < shortest * rate ? 0 : max(0, onset - Int(lead * rate))
        }
        return 0
    }

    /// The bin before the first one with something in it. A thumbnail that only looked at a part of each slice may have missed a short sound: from the start.
    private static func firstFrame(toRead file: AVAudioFile, thumbnail: Thumbnail) -> Int {
        guard !Thumbnail.isSampled(file), let first = thumbnail.bins.firstIndex(where: { $0 != 0 }) else { return 0 }
        return Int(Double(max(0, first / 2 - 1)) * Double(file.length) / Double(Thumbnail.binCount))
    }

    private static func firstSample(over level: Float, in buffer: AVAudioPCMBuffer) -> Int? {
        guard let channels = buffer.floatChannelData else { return nil }
        return (0..<Int(buffer.format.channelCount)).compactMap { channel -> Int? in
            let samples = UnsafeBufferPointer(start: channels[channel], count: Int(buffer.frameLength))
            var peak: Float = 0
            vDSP_maxmgv(channels[channel], 1, &peak, vDSP_Length(samples.count))
            return peak >= level ? samples.firstIndex { abs($0) >= level } : nil
        }.min()
    }
}
