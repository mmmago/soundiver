import AVFoundation

/// Where someone speaks in a file, as each channel's `SpeechListener` finds it: several times faster than the recognizer, which then only
/// listens there.
enum SpeechDetector {
    struct Speech: Equatable, Sendable {
        /// In seconds, in order, with room around them. They are those of all the channels listened to together: a voice too faint for the classifier
        /// on one is heard on another.
        var passages: [Range<Double>] = []
        /// The channels with nothing on them, among those listened to.
        var silentChannels: Set<Int> = []
    }

    /// The classifier listens to this much at a time, in seconds.
    static let window = 1.5
    /// Added before and after what was found, and the longest silence kept between two passages.
    static let margin = 2.0
    private static let silence: Float = 0.0001

    /// `wanted`: the channels to listen to, all of them when it's nil.
    static func detect(in url: URL, channels wanted: [Int]? = nil, progress: (Double) -> Void = { _ in }) throws -> Speech {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat, channels = wanted ?? Array(0..<Int(format.channelCount)), rate = format.sampleRate
        guard file.length > 0, !channels.isEmpty else { return Speech() }
        guard let monoFormat = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let block = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 65536),
              let mono = AVAudioPCMBuffer(pcmFormat: monoFormat, frameCapacity: 65536) else { throw TranscriptionError.unavailable }
        let listeners = try channels.map { _ in try SpeechListener(format: monoFormat) }
        var peaks = [Float](repeating: 0, count: channels.count)
        var position: AVAudioFramePosition = 0
        while position < file.length {
            try Task.checkCancellation()
            block.frameLength = 0
            try file.read(into: block)
            let count = Int(block.frameLength)
            guard count > 0, let source = block.floatChannelData, let target = mono.floatChannelData else { break }
            mono.frameLength = block.frameLength
            for (index, channel) in channels.enumerated() {
                target[0].update(from: source[channel], count: count)
                peaks[index] = UnsafeBufferPointer(start: source[channel], count: count).reduce(peaks[index]) { max($0, abs($1)) }
                listeners[index].listen(mono, at: position)
            }
            position += AVAudioFramePosition(count)
            progress(Double(position) / Double(file.length))
        }
        // The classifier says nothing of a window that isn't full: silence fills the last one, or the only one of a short sound.
        memset(mono.floatChannelData![0], 0, Int(mono.frameCapacity) * MemoryLayout<Float>.size)
        var missing = Int((window * rate).rounded(.up)), end = position
        while missing > 0 {
            mono.frameLength = AVAudioFrameCount(min(missing, Int(mono.frameCapacity)))
            for listener in listeners { listener.listen(mono, at: end) }
            end += AVAudioFramePosition(mono.frameLength)
            missing -= Int(mono.frameLength)
        }
        for listener in listeners {
            try listener.finish()
        }
        return Speech(passages: join(listeners.flatMap(\.found), duration: Double(position) / rate),
                      silentChannels: Set(channels.indices.filter { peaks[$0] < silence }.map { channels[$0] }))
    }

    /// Those that are close become one, with `margin` around them.
    static func join(_ found: [Range<Double>], duration: Double) -> [Range<Double>] {
        var passages: [Range<Double>] = []
        for range in found.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            let start = max(0, range.lowerBound - margin), end = min(duration, range.upperBound + margin)
            guard start < end else { continue }
            if let last = passages.last, start <= last.upperBound + margin {
                passages[passages.count - 1] = last.lowerBound..<max(last.upperBound, end)
            } else {
                passages.append(start..<end)
            }
        }
        return passages
    }
}
