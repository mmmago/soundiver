import AVFoundation

/// Reads a sound as a tape that is wound by hand: forward or backward, at a speed that rises while the key is held, its pitch following.
/// The tape is the portions, one after the other; it stops at its ends.
final class TapeReader {
    /// The speed it soon gets to, then the one it goes up to when the key stays down for longer than `cueTime` seconds. 1 is the sound's own.
    static let cueSpeed = 2.0
    static let topSpeed = 8.0
    static let cueTime = 0.8
    /// How much faster it goes each second: up to `cueSpeed` (or when it turns back), then up to `topSpeed`.
    private static let spinUp = 10.0
    private static let windUp = 3.0
    private static let chunkSize = 32768

    let length: Int
    /// In frames of the tape, from 0 to `length`.
    private(set) var position: Double
    /// Negative backward.
    private(set) var speed: Double
    /// Turned back, it slows down, stops, then goes the other way.
    var forward: Bool { didSet { if forward != oldValue { held = 0 } } }
    var clipGain: ClipGain { didSet { if clipGain != oldValue { chunks = [:] } } }
    var image: StereoImage {
        didSet {
            guard image != oldValue else { return }
            map = channels.map(image)
            chunks = [:]
        }
    }

    private let file: AVAudioFile
    private let portions: Portions
    private let channels: HeardChannels
    private var map: ChannelMap
    private let format: AVAudioFormat
    /// How many frames were read since the key went down.
    private var held = 0
    /// What was read around the position, ready to be heard but for the speed, by place on the tape.
    private var chunks: [Int: AVAudioPCMBuffer] = [:]

    init(file: AVAudioFile, portions: Portions, channels: HeardChannels, image: StereoImage, format: AVAudioFormat, clipGain: ClipGain,
         position: Int, speed: Double, forward: Bool) {
        self.file = file
        self.portions = portions
        self.channels = channels
        self.image = image
        map = channels.map(image)
        self.format = format
        self.clipGain = clipGain
        length = portions.length
        self.position = Double(position.clamped(0, portions.length))
        self.speed = speed
        self.forward = forward
    }

    /// The next `count` frames heard.
    func next(_ count: Int) -> AVAudioPCMBuffer? {
        guard count > 0, let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)) else { return nil }
        output.frameLength = AVAudioFrameCount(count)
        // Each frame heard is the mean of what passes by the head during it: between two samples at low speed, and without the
        // frequencies that would fold back at high speed.
        var starts = [Double](repeating: 0, count: count), widths = starts, levels = [Float](repeating: 0, count: count)
        for index in 0..<count {
            let width = max(1, abs(speed))
            // A sample fills half a frame on each side of it.
            starts[index] = position - width / 2 + 0.5
            widths[index] = width
            levels[index] = Self.level(at: abs(speed))
            advance()
        }
        let first = Int(starts.min()!.rounded(.down))
        let last = Int(zip(starts, widths).reduce(0) { max($0, $1.0 + $1.1) }.rounded(.down)) + 1
        let tape = first..<last + 1
        load(tape)
        var sums = [Double](repeating: 0, count: tape.count + 1)
        for channel in 0..<Int(format.channelCount) {
            sum(tape, channel: channel, into: &sums)
            let heard = output.floatChannelData![channel]
            for index in 0..<count {
                let start = starts[index] - Double(first)
                heard[index] = Float((Self.value(sums, at: start + widths[index]) - Self.value(sums, at: start)) / widths[index]) * levels[index]
            }
        }
        return output
    }

    /// A tape at rest is silent, and a fast one is lower: what it says is then shrill.
    private static func level(at speed: Double) -> Float {
        Float(speed < 1 ? min(1, speed * 4) : 1 / speed.squareRoot())
    }

    private func advance() {
        let rate = format.sampleRate, direction = forward ? 1.0 : -1.0
        let target = direction * (Double(held) < Self.cueTime * rate ? Self.cueSpeed : Self.topSpeed)
        let step = (speed * direction < Self.cueSpeed ? Self.spinUp : Self.windUp) / rate
        speed = speed < target ? min(target, speed + step) : max(target, speed - step)
        held += 1
        position += speed
        if position <= 0 || position >= Double(length) {
            position = position.clamped(0, Double(length))
            speed = 0
        }
    }

    /// `sums[i]` is the sum of the samples before the i-th: between two, it goes on evenly.
    private static func value(_ sums: [Double], at place: Double) -> Double {
        let index = Int(place).clamped(0, sums.count - 2)
        return sums[index] + (place - Double(index)) * (sums[index + 1] - sums[index])
    }

    private func sum(_ tape: Range<Int>, channel: Int, into sums: inout [Double]) {
        var total = 0.0
        var number = -1
        var samples: UnsafeMutablePointer<Float>?
        for (index, frame) in tape.enumerated() {
            sums[index] = total
            // Nothing before the start, nor after the end.
            guard frame >= 0, frame < length else { continue }
            if frame / Self.chunkSize != number {
                number = frame / Self.chunkSize
                samples = chunks[number]?.floatChannelData?[channel]
            }
            if let samples { total += Double(samples[frame % Self.chunkSize]) }
        }
        sums[tape.count] = total
    }

    // MARK: Reading

    private func load(_ tape: Range<Int>) {
        let wanted = tape.clamped(to: 0..<length)
        guard !wanted.isEmpty else { return }
        let numbers = wanted.lowerBound / Self.chunkSize...(wanted.upperBound - 1) / Self.chunkSize
        for number in numbers where chunks[number] == nil { chunks[number] = chunk(number) }
        if chunks.count > numbers.count + 2 {
            chunks = chunks.filter { $0.key >= numbers.lowerBound - 1 && $0.key <= numbers.upperBound + 1 }
        }
    }

    /// Silent where the file can't be read.
    private func chunk(_ number: Int) -> AVAudioPCMBuffer? {
        guard let chunk = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Self.chunkSize)) else { return nil }
        chunk.frameLength = chunk.frameCapacity
        for channel in 0..<Int(format.channelCount) { chunk.floatChannelData![channel].update(repeating: 0, count: Self.chunkSize) }
        var offset = 0
        for range in portions.dropping(number * Self.chunkSize).prefix(Self.chunkSize).ranges {
            defer { offset += range.count }
            guard range.lowerBound < Int(file.length) else { break }
            file.framePosition = AVAudioFramePosition(range.lowerBound)
            guard let input = try? file.makeBuffer(AVAudioFrameCount(range.count)), (try? input.fill(from: file)) != nil, input.frameLength > 0,
                  let heard = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: input.frameLength) else { continue }
            map.apply(input, into: heard)
            let frames = range.lowerBound..<range.lowerBound + Int(heard.frameLength)
            heard.fadeEdges(of: portions.portion(at: range.lowerBound) ?? range, over: max(1, Int(format.sampleRate * 0.005)), frames: frames)
            clipGain.apply(to: heard, from: range.lowerBound)
            for channel in 0..<Int(format.channelCount) {
                chunk.floatChannelData![channel].advanced(by: offset).update(from: heard.floatChannelData![channel], count: frames.count)
            }
        }
        return chunk
    }
}
