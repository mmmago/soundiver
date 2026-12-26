import Accelerate
import AVFoundation

/// How much of each source channel goes to each output channel.
struct ChannelMap: Equatable, Sendable {
    /// `gains[output][source]`
    let gains: [[Float]]

    var isIdentity: Bool {
        gains.enumerated().allSatisfy { output, sources in
            sources.count == gains.count && sources.enumerated().allSatisfy { $1 == (output == $0 ? 1 : 0) }
        }
    }

    /// The source channel that `output` is, when it's that one alone, whatever its level: nil for a mix, or a silent one.
    func onlySource(of output: Int) -> Int? {
        guard gains.indices.contains(output) else { return nil }
        let heard = gains[output].indices.filter { gains[output][$0] != 0 }
        return heard.count == 1 ? heard[0] : nil
    }

    init(gains: [[Float]]) { self.gains = gains }

    init(from source: Int, to output: Int) {
        if source == output {
            gains = (0..<output).map { o in (0..<source).map { $0 == o ? 1 : 0 } }
        } else if source == 1 {
            // Mono goes to both sides of a stereo track, and to the front left and right of a wider one.
            gains = (0..<output).map { [$0 < 2 ? 1 : 0] }
        } else if output == 1 {
            gains = [.init(repeating: 1 / Float(source), count: source)]
        } else if output == 2 {
            gains = Self.stereo(from: source)
        } else {
            gains = (0..<output).map { o in (0..<source).map { $0 == o ? 1 : 0 } }
        }
    }

    /// Several destinations side by side, such as tracks: each takes some of the source's channels, and has its own number of outputs.
    init(source: Int, parts: [(channels: Range<Int>, outputs: Int)]) {
        gains = parts.flatMap { part in
            ChannelMap(from: part.channels.count, to: part.outputs).gains.map { levels in
                .init(repeating: 0, count: part.channels.lowerBound) + levels + .init(repeating: 0, count: source - part.channels.upperBound)
            }
        }
    }

    /// Middle and sides to left and right: L = M + S, R = M − S. A sound only in the middle keeps its level on both sides.
    static let midSideDecoding = ChannelMap(gains: [[1, 1], [1, -1]])

    /// nil leaves the channels as they are. `layout` is what the source's channels are, when the file says so: otherwise they are judged
    /// by their number, and a format of the same width only names them.
    init(converting source: Int, layout: ChannelFormat? = nil, to format: ChannelFormat?) {
        let layout = layout?.channelCount == source ? layout : nil
        guard let format, format != layout, layout != nil || source != format.channelCount else {
            self = ChannelMap(from: source, to: source)
            return
        }
        guard let from = layout ?? ChannelFormat.guess(channels: source) else {
            // No known layout: folded to stereo first, all the channels in the middle.
            self = ChannelMap(from: source, to: 2).followed(by: Self.converting(.stereo, to: format))
            return
        }
        self = Self.converting(from, to: format)
    }

    /// Keeps each speaker where it is. Those that `format` doesn't have go to the nearest ones at the usual levels (see `Speaker.fallbacks`):
    /// the center to the left and right at -3 dB, a surround to its own side at -3 dB, and the LFE is left out. Those that only `format`
    /// has stay silent. Ambisonics are encoded from the direction of each speaker, and decoded by a virtual microphone pointed at each.
    static func converting(_ source: ChannelFormat, to format: ChannelFormat) -> ChannelMap {
        if source == format { return ChannelMap(from: source.channelCount, to: source.channelCount) }
        switch (source.ambisonicOrder, format.ambisonicOrder) {
        case let (from?, _?):
            // Higher orders are dropped, or silent.
            let count = (from + 1) * (from + 1)
            return ChannelMap(gains: (0..<format.channelCount).map { output in (0..<count).map { $0 == output ? 1 : 0 } })
        case let (nil, order?):
            let encodings = source.speakers.map { speaker in
                speaker.direction.map { Ambisonics.encoding($0, order: order) } ?? .init(repeating: 0, count: format.channelCount)
            }
            return ChannelMap(gains: (0..<format.channelCount).map { channel in encodings.map { $0[channel] } })
        case let (order?, nil):
            let count = source.channelCount
            // W alone; the first order for stereo, as two cardioids facing left and right.
            if format == .mono { return ChannelMap(gains: [(0..<count).map { $0 == 0 ? 1 : 0 }]) }
            if format == .stereo {
                return ChannelMap(gains: [1, -1].map { side in (0..<count).map { $0 == 0 ? 0.5 : $0 == 1 ? 0.5 * side : 0 } })
            }
            return ChannelMap(gains: format.speakers.map { speaker in
                speaker.direction.map { Ambisonics.decoding($0, order: order) } ?? .init(repeating: 0, count: count)
            })
        case (nil, nil):
            // Both sides at -6 dB: a sound that is the same on the left and right keeps its level.
            if format == .mono { return converting(source, to: .stereo).followed(by: ChannelMap(gains: [[0.5, 0.5]])) }
            let targets = Set(format.speakers)
            let levels = source.speakers.map { distribution(of: $0, in: targets) }
            return ChannelMap(gains: format.speakers.map { output in levels.map { $0[output] ?? 0 } })
        }
    }

    private static func distribution(of speaker: Speaker, in targets: Set<Speaker>) -> [Speaker: Float] {
        if targets.contains(speaker) { return [speaker: 1] }
        if speaker == .mono { return targets.contains(.center) ? [.center: 1] : [.left: 1, .right: 1] }
        let group = speaker.fallbacks.first { $0.allSatisfy { targets.contains($0.0) } } ?? []
        return Dictionary(group, uniquingKeysWith: +)
    }

    private static func stereo(from source: Int) -> [[Float]] {
        let half: Float = 0.7071
        switch source {
        case 3: return [[1, 0, half], [0, 1, half]]
        case 4: return [[1, 0, half, 0], [0, 1, 0, half]]
        case 5: return [[1, 0, half, half, 0], [0, 1, half, 0, half]]
        // L R C LFE Ls Rs (Lb Rb), without the LFE.
        case 6: return [[1, 0, half, 0, half, 0], [0, 1, half, 0, 0, half]]
        case 8: return [[1, 0, half, 0, half, 0, half, 0], [0, 1, half, 0, 0, half, 0, half]]
        // Several microphones in one file, most likely: all of them, in the middle.
        default: return .init(repeating: .init(repeating: 1 / Float(source).squareRoot(), count: source), count: 2)
        }
    }

    /// Each output at its level in `levels`.
    func scaled(by levels: [Float]) -> ChannelMap {
        ChannelMap(gains: gains.enumerated().map { output, sources in
            let level = levels.indices.contains(output) ? levels[output] : 1
            return sources.map { $0 * level }
        })
    }

    /// This map, then `next` on what comes out of it.
    func followed(by next: ChannelMap) -> ChannelMap {
        ChannelMap(gains: next.gains.map { levels in
            (gains.first ?? []).indices.map { source in zip(levels, gains).reduce(0) { $0 + $1.0 * $1.1[source] } }
        })
    }

    /// The buffer itself when there is nothing to change.
    func applied(to input: AVAudioPCMBuffer) throws -> AVAudioPCMBuffer {
        if isIdentity { return input }
        let format = AVAudioFormat.float(sampleRate: input.format.sampleRate, channels: gains.count)
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: max(1, input.frameLength)) else { throw CocoaError(.fileReadCorruptFile) }
        apply(input, into: output)
        return output
    }

    func apply(_ input: AVAudioPCMBuffer, into output: AVAudioPCMBuffer, gain: Float = 1) {
        let count = vDSP_Length(input.frameLength)
        output.frameLength = input.frameLength
        for (o, sources) in gains.enumerated() {
            let destination = output.floatChannelData![o]
            vDSP_vclr(destination, 1, count)
            for (s, level) in sources.enumerated() where level != 0 {
                var level = level * gain
                vDSP_vsma(input.floatChannelData![s], 1, &level, destination, 1, destination, 1, count)
            }
        }
    }
}

extension AVAudioFormat {
    /// Any number of channels, with no meaning given to each: more than two need a layout.
    static func float(sampleRate: Double, channels: Int) -> AVAudioFormat {
        if channels <= 2 { return AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: AVAudioChannelCount(channels))! }
        let layout = AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | UInt32(channels))!
        return AVAudioFormat(standardFormatWithSampleRate: sampleRate, channelLayout: layout)
    }
}
