import Accelerate
import AVFoundation

/// What a sound sounds like, in numbers: its timbre (MFCC), where its energy is in frequency, how noisy and how
/// steady it is, and the shape of its envelope. Two sounds that sound alike have close values.
/// Kept in the library (`features`), never in the sound file.
struct SoundFeatures: Equatable, Sendable {
    /// Raised when what is measured changes: every sound is listened to again.
    static let version: Int64 = 1
    static let count = 36

    /// How much each value counts in the distance between two sounds, once they're on the same scale.
    /// The timbre comes first; the envelope helps tell one-shots from ambiences.
    static let weights: [Float] = {
        var weights = [Float](repeating: 1, count: count)
        for index in 12..<24 { weights[index] = 0.45 } // How the timbre moves.
        weights[24] = 0.9 // Brightness.
        weights[25] = 0.5
        weights[26] = 0.6
        weights[27] = 0.8
        weights[28] = 0.8 // Noise or tone.
        weights[29] = 0.6
        weights[30] = 0.5
        weights[31] = 0.5
        weights[32] = 0.7 // Length.
        weights[33] = 0.5
        weights[34] = 0.5
        weights[35] = 0.4
        return weights
    }()

    let values: [Float]

    init(values: [Float]) {
        precondition(values.count == Self.count)
        self.values = values
    }

    init?(data: Data) {
        guard data.count == Self.count * 4 else { return nil }
        values = (0..<Self.count).map { index in
            Float(bitPattern: UInt32(littleEndian: data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: index * 4, as: UInt32.self) }))
        }
    }

    var data: Data {
        var data = Data(capacity: Self.count * 4)
        for value in values { withUnsafeBytes(of: value.bitPattern.littleEndian) { data.append(contentsOf: $0) } }
        return data
    }

    /// Up to this much of a stereo sound is listened to, in `excerptCount` excerpts at its loudest places.
    /// Less with more channels: all of them are read, and a poly recording would take seconds to read.
    static func listenedSeconds(channels: Int) -> Double { channels <= 2 ? 3 : max(1.2, 6 / Double(channels)) }
    static let excerptCount = 4

    /// nil when there is nothing to hear in it. `analyzers` are reused from one sound to the next.
    static func analyze(_ url: URL, thumbnail: Thumbnail?, analyzers: inout [Int: SpectralAnalyzer]) throws -> SoundFeatures? {
        let file = try AVAudioFile(forReading: url)
        let rate = file.processingFormat.sampleRate
        let total = Int(file.length)
        guard total > 0, rate > 0 else { return nil }
        let size = SpectralAnalyzer.frameSize(for: rate)
        let key = size ^ Int(rate) << 16
        guard let analyzer = analyzers[key] ?? SpectralAnalyzer(size: size, sampleRate: rate) else { return nil }
        analyzers[key] = analyzer

        let listened = listenedSeconds(channels: Int(file.processingFormat.channelCount))
        let excerptLength = max(size, Int(listened / Double(excerptCount) * rate))
        let excerpts: [Range<Int>]
        if total <= Int(listened * rate) {
            excerpts = [0..<total]
        } else {
            excerpts = loudestPlaces(thumbnail, count: excerptCount).map { center in
                let start = min(max(0, Int(center * Double(total)) - excerptLength / 2), total - excerptLength)
                return start..<start + excerptLength
            }
        }

        var frames: [SpectralAnalyzer.Frame] = []
        let buffer = try file.makeBuffer(AVAudioFrameCount(excerpts.map(\.count).max() ?? 0))
        var mono = [Float](repeating: 0, count: max(size, Int(buffer.frameCapacity)))
        for excerpt in excerpts {
            try Task.checkCancellation()
            file.framePosition = AVAudioFramePosition(excerpt.lowerBound)
            try buffer.fill(from: file, limit: AVAudioFrameCount(excerpt.count))
            let length = Int(buffer.frameLength)
            guard length > 0, let channels = buffer.floatChannelData else { continue }
            let channelCount = Int(buffer.format.channelCount)
            analyzer.startExcerpt()
            mono.withUnsafeMutableBufferPointer { samples in
                // All the channels together.
                let base = samples.baseAddress!
                vDSP_vclr(base, 1, vDSP_Length(samples.count))
                for channel in 0..<channelCount {
                    vDSP_vadd(base, 1, channels[channel], 1, base, 1, vDSP_Length(length))
                }
                var scale = 1 / Float(channelCount)
                vDSP_vsmul(base, 1, &scale, base, 1, vDSP_Length(length))
                // A sound shorter than a frame is one frame, padded with silence.
                var start = 0
                repeat {
                    frames.append(analyzer.analyze(base + start))
                    start += size / 2
                } while start + size <= length
            }
        }
        return make(frames, thumbnail: thumbnail, seconds: Double(total) / rate)
    }

    /// Where the sound is loudest, as fractions of its length, apart from each other. Evenly spread without a thumbnail.
    static func loudestPlaces(_ thumbnail: Thumbnail?, count: Int) -> [Double] {
        guard let thumbnail, thumbnail.peak > 0 else { return (0..<count).map { (Double($0) + 0.5) / Double(count) } }
        let bins = Thumbnail.binCount
        let levels: [Int] = (0..<bins).map { amplitude(of: thumbnail, bin: $0) }
        let spacing = bins / (count * 2)
        var chosen: [Int] = []
        let loudestFirst = levels.indices.sorted { (a: Int, b: Int) -> Bool in levels[a] != levels[b] ? levels[a] > levels[b] : a < b }
        for bin in loudestFirst {
            guard chosen.allSatisfy({ abs($0 - bin) >= spacing }) else { continue }
            chosen.append(bin)
            if chosen.count == count { break }
        }
        return chosen.sorted().map { (Double($0) + 0.5) / Double(bins) }
    }

    /// 0 to 127, relative to the thumbnail's peak.
    private static func amplitude(of thumbnail: Thumbnail, bin: Int) -> Int {
        let low = Int(thumbnail.bins[bin * 2])
        let high = Int(thumbnail.bins[bin * 2 + 1])
        return max(-low, high)
    }

    private static func make(_ frames: [SpectralAnalyzer.Frame], thumbnail: Thumbnail?, seconds: Double) -> SoundFeatures? {
        // The frames that can be heard: up to 45 dB under the loudest.
        guard let loudest = frames.map(\.level).max(), loudest > -80 else { return nil }
        let heard = frames.filter { $0.level > max(loudest - 45, -85) }
        guard !heard.isEmpty else { return nil }

        func mean(_ values: [Float]) -> Float { values.reduce(0, +) / Float(values.count) }
        func deviation(_ values: [Float]) -> Float {
            let average = mean(values)
            return sqrt(values.reduce(0) { $0 + ($1 - average) * ($1 - average) } / Float(values.count))
        }

        var values: [Float] = []
        let cepstra = (0..<SpectralAnalyzer.cepstrumCount).map { k in heard.map { $0.cepstrum[k] } }
        values += cepstra.map(mean)
        values += cepstra.map(deviation)
        let centroids = heard.map(\.centroid)
        values.append(mean(centroids))
        values.append(deviation(centroids))
        values.append(mean(heard.map(\.bandwidth)))
        values.append(mean(heard.map(\.rolloff)))
        values.append(mean(heard.map(\.flatness)))
        // The first frame of each excerpt has no flux.
        let fluxes = heard.map(\.flux).filter { $0 > 0 }
        values.append(fluxes.isEmpty ? 0 : mean(fluxes))
        values.append(mean(heard.map(\.zeroCrossings)))
        values.append(deviation(heard.map(\.level)))
        values.append(Float(log2(min(max(seconds, 0.02), 3600))))
        values += envelope(thumbnail, frames: frames)
        return SoundFeatures(values: values)
    }

    /// The shape of the whole sound, from its thumbnail: how much of it is loud, how much its level moves, where its peak is.
    private static func envelope(_ thumbnail: Thumbnail?, frames: [SpectralAnalyzer.Frame]) -> [Float] {
        let levels: [Float]
        if let thumbnail, thumbnail.peak > 0 {
            levels = (0..<Thumbnail.binCount).map { (bin: Int) -> Float in
                20 * log10(max(Float(amplitude(of: thumbnail, bin: bin)) / 127, 0.001))
            }
        } else {
            let loudest = frames.map(\.level).max() ?? 0
            levels = frames.map { max($0.level - loudest, -60) }
        }
        guard !levels.isEmpty else { return [0, 0, 0] }
        let loudFraction = Float(levels.count { $0 > -12 }) / Float(levels.count)
        let average = levels.reduce(0, +) / Float(levels.count)
        let deviation = sqrt(levels.reduce(0) { $0 + ($1 - average) * ($1 - average) } / Float(levels.count))
        let peakPosition = Float(levels.indices.max { levels[$0] < levels[$1] } ?? 0) / Float(max(1, levels.count - 1))
        return [loudFraction, deviation, peakPosition]
    }
}
