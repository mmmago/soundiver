import Accelerate
import AVFoundation

/// The clip gain line over the waveform: a level that changes along the sound, apart from the gain fader. Like the gain, it's heard, shown
/// and spotted, never written in the file. Back to none with each sound.
///
/// Its points are in frames of the file. Their height is a place on the line: 0 is the middle (0 dB), 1 the top (+24 dB), -1 the bottom
/// (silence). Between two points the line is straight, as drawn, or bent; before the first and after the last it stays level. No point: 0 dB all along.
struct ClipGain: Equatable, Sendable {
    typealias Point = Envelope.Point

    var envelope: Envelope

    /// The top of the line, in dB: as far as the gain fader goes.
    static let maximum = 24.0

    init(_ points: [Point] = []) { envelope = Envelope(points) }
    init(_ envelope: Envelope) { self.envelope = envelope }

    var points: [Point] { envelope.points }
    var isEmpty: Bool { envelope.isEmpty }
    /// Leaves the sound as it is.
    var isUnity: Bool { envelope.isFlat }

    func height(at frame: Double) -> Double { envelope.height(at: frame) }
    func heights(from start: Double, step: Double, count: Int) -> [Double] { envelope.heights(from: start, step: step, count: count) }

    // MARK: Levels

    /// Over the middle, the dB rise evenly up to the top. Under it, the amplitude falls as the square of the distance to the bottom:
    /// -5 dB a quarter of the way down, -12 dB halfway, silence at the bottom.
    static func level(ofHeight height: Double) -> Float {
        height >= 0 ? Float(pow(10, maximum * min(1, height) / 20)) : Float(pow(max(0, 1 + height), 2))
    }

    /// -infinity at the bottom.
    static func decibels(ofHeight height: Double) -> Double { 20 * log10(Double(level(ofHeight: height))) }

    static func height(ofDecibels decibels: Double) -> Double {
        decibels >= 0 ? min(1, decibels / maximum) : sqrt(pow(10, decibels / 20)) - 1
    }

    /// "+3.5 dB", "-12.0 dB", "-∞ dB".
    static func text(ofHeight height: Double) -> String {
        let decibels = decibels(ofHeight: height)
        guard decibels.isFinite, decibels > -144 else { return "-∞ dB" }
        return decibels.formatted(.number.sign(strategy: .always(includingZero: false)).precision(.fractionLength(1))) + " dB"
    }

    func level(at frame: Double) -> Float { Self.level(ofHeight: height(at: frame)) }

    /// The loudest it gets over `frames`: the line only going up or down between two points, at one end or at a point.
    func peak(in frames: Range<Int>) -> Float {
        guard !points.isEmpty, !frames.isEmpty else { return points.isEmpty ? 1 : level(at: Double(frames.lowerBound)) }
        var height = max(height(at: Double(frames.lowerBound)), height(at: Double(frames.upperBound - 1)))
        for point in points where frames.contains(point.frame) { height = max(height, point.height) }
        return Self.level(ofHeight: height)
    }

    /// The loudest it gets in each of `count` stretches of `length` frames from the start of the file, as the bins of `WaveformData`.
    func peaks(count: Int, length: Int) -> [Float] {
        guard count > 0 else { return [] }
        let edges = heights(from: 0, step: Double(max(1, length)), count: count + 1)
        var result = (0..<count).map { max(edges[$0], edges[$0 + 1]) }
        for point in points where point.frame >= 0 && point.frame / max(1, length) < count {
            result[point.frame / max(1, length)] = max(result[point.frame / max(1, length)], point.height)
        }
        return result.map(Self.level(ofHeight:))
    }

    var highest: Float { Self.level(ofHeight: envelope.highest) }
    var lowest: Float { Self.level(ofHeight: envelope.lowest) }

    /// Multiplies `buffer` by the line, its first frame being `start` in the file.
    func apply(to buffer: AVAudioPCMBuffer, from start: Int) {
        guard !isUnity else { return }
        apply(buffer, into: buffer, from: start)
    }

    /// `source` multiplied by the line, written into `target`, which has the same format. `target` can be playing: each sample is
    /// written once, from the start.
    func apply(_ source: AVAudioPCMBuffer, into target: AVAudioPCMBuffer, from start: Int) {
        guard let input = source.floatChannelData, let output = target.floatChannelData else { return }
        let count = min(Int(source.frameLength), Int(target.frameCapacity))
        target.frameLength = AVAudioFrameCount(count)
        guard count > 0 else { return }
        if isUnity {
            for channel in 0..<Int(source.format.channelCount) where input[channel] != output[channel] {
                output[channel].update(from: input[channel], count: count)
            }
            return
        }
        let levels = heights(from: Double(start), step: 1, count: count).map(Self.level(ofHeight:))
        for channel in 0..<Int(source.format.channelCount) {
            vDSP_vmul(input[channel], 1, levels, 1, output[channel], 1, vDSP_Length(count))
        }
    }

    // MARK: Editing

    mutating func insert(at frame: Int) -> Int { envelope.insert(at: frame) }
    mutating func move(_ index: Int, to frame: Int, height: Double) { envelope.move(index, to: frame, height: height) }
    mutating func remove(_ index: Int) { envelope.remove(index) }
    func shifted(by frames: Int) -> ClipGain { ClipGain(envelope.shifted(by: frames)) }
    func scaled(by ratio: Double) -> ClipGain { ClipGain(envelope.scaled(by: ratio)) }
}
