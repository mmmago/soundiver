import Accelerate
import AVFoundation

/// What frequencies a sound has along its length, for the spectrogram behind the big waveform (`SpectrogramImages`).
/// Each channel is `rows` bands, from 20 Hz at row 0 to half the sample rate, evenly on the mel scale, by `columns` slices of `range`:
/// their level in dB, 0 being a sine at full scale.
struct Spectrogram: Sendable {
    static let rows = 256
    /// The frames of the file it covers.
    let range: Range<Int>
    let columns: Int
    /// Per channel, row after row from the lowest (`rows` × `columns`).
    let levels: [[Float]]
    /// The loudest band.
    let peak: Float

    var framesPerColumn: Double { Double(range.count) / Double(columns) }

    /// Each column is the mean of up to 8 windows spread over its slice: a long sound isn't read whole.
    @concurrent static func load(_ url: URL, _ wanted: Range<Int>, columns: Int, converting conversion: ChannelConversion = .init()) async throws -> Spectrogram {
        let file = try AVAudioFile(forReading: url)
        let total = Int(file.length)
        let range = wanted.clamped(to: 0..<total)
        guard !range.isEmpty, columns > 0 else { throw CocoaError(.fileReadCorruptFile) }
        let map = conversion.map(from: Int(file.processingFormat.channelCount))
        let channelCount = map.gains.count
        let sampleRate = file.processingFormat.sampleRate
        // 2048 frames at 44.1 and 48 kHz, as long in time at higher rates.
        let log2n = vDSP_Length(11 + max(0, Int(log2(sampleRate / 48000).rounded())))
        let size = 1 << Int(log2n), half = size / 2
        guard let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else { throw CocoaError(.fileReadCorruptFile) }
        defer { vDSP_destroy_fftsetup(setup) }
        var window = [Float](repeating: 0, count: size)
        vDSP_hann_window(&window, vDSP_Length(size), Int32(vDSP_HANN_DENORM))
        let bands = bands(half: half, sampleRate: sampleRate)

        let hop = Double(range.count) / Double(columns)
        let perColumn = max(1, min(8, Int(hop / Double(size))))
        let spacing = hop / Double(perColumn)
        // Far apart, only the window is read; close together, a block that has many.
        let source = try file.makeBuffer(AVAudioFrameCount(spacing > 65536 ? size : 131_072 + size))
        var block: AVAudioPCMBuffer?
        var blockStart = 0

        var levels = [[Float]](repeating: [Float](repeating: -200, count: rows * columns), count: channelCount)
        // Worked on in place: pointers, not arrays, which can't be read and written in the same call.
        let power = (0..<channelCount).map { _ in UnsafeMutablePointer<Float>.allocate(capacity: half) }
        let frame = UnsafeMutablePointer<Float>.allocate(capacity: size)
        let real = UnsafeMutablePointer<Float>.allocate(capacity: half), imaginary = UnsafeMutablePointer<Float>.allocate(capacity: half)
        let magnitudes = UnsafeMutablePointer<Float>.allocate(capacity: half)
        let decibels = UnsafeMutablePointer<Float>.allocate(capacity: half)
        defer { (power + [frame, real, imaginary, magnitudes, decibels]).forEach { $0.deallocate() } }
        var split = DSPSplitComplex(realp: real, imagp: imaginary)
        // A sine at full scale: the window halves it, the FFT doubles it.
        var scale = 1 / (Float(half) * Float(half) * Float(perColumn))
        var floor: Float = 1e-20, reference: Float = 1
        var peak: Float = -200

        for column in 0..<columns {
            try Task.checkCancellation()
            for channel in 0..<channelCount { vDSP_vclr(power[channel], 1, vDSP_Length(half)) }
            for part in 0..<perColumn {
                let center = Double(range.lowerBound) + (Double(column) + (Double(part) + 0.5) / Double(perColumn)) * hop
                let start = max(0, min(total - size, Int(center) - half))
                let blockEnd = blockStart + Int(block?.frameLength ?? 0)
                if block == nil || start < blockStart || (start + size > blockEnd && blockEnd < total) {
                    file.framePosition = AVAudioFramePosition(start)
                    try source.fill(from: file)
                    block = try map.applied(to: source)
                    blockStart = start
                }
                guard let block, let data = block.floatChannelData else { continue }
                let available = max(0, min(size, blockStart + Int(block.frameLength) - start))
                for channel in 0..<channelCount {
                    frame.update(from: data[channel] + (start - blockStart), count: available)
                    if available < size { (frame + available).update(repeating: 0, count: size - available) }
                    vDSP_vmul(frame, 1, window, 1, frame, 1, vDSP_Length(size))
                    frame.withMemoryRebound(to: DSPComplex.self, capacity: half) { vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half)) }
                    vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                    vDSP_zvmags(&split, 1, magnitudes, 1, vDSP_Length(half))
                    // The first holds both ends: only the lowest is kept.
                    magnitudes[0] = real[0] * real[0]
                    vDSP_vadd(power[channel], 1, magnitudes, 1, power[channel], 1, vDSP_Length(half))
                }
            }
            for channel in 0..<channelCount {
                vDSP_vsmsa(power[channel], 1, &scale, &floor, power[channel], 1, vDSP_Length(half))
                vDSP_vdbcon(power[channel], 1, &reference, decibels, 1, vDSP_Length(half), 0)
                for (row, band) in bands.enumerated() {
                    let level: Float
                    if band.upperBound - band.lowerBound < 1 {
                        // Narrower than a bin, low down: between the two nearest.
                        let middle = (band.lowerBound + band.upperBound) / 2
                        let index = min(half - 2, Int(middle)), fraction = Float(middle - Double(index))
                        level = decibels[index] + (decibels[index + 1] - decibels[index]) * fraction
                    } else {
                        // The loudest bin: harmonics stay sharp.
                        let first = min(half - 1, Int(band.lowerBound)), last = min(half - 1, max(first, Int(band.upperBound.rounded(.up)) - 1))
                        var loudest: Float = -200
                        vDSP_maxv(decibels + first, 1, &loudest, vDSP_Length(last - first + 1))
                        level = loudest
                    }
                    levels[channel][row * columns + column] = level
                    peak = max(peak, level)
                }
            }
        }
        return Spectrogram(range: range, columns: columns, levels: levels, peak: peak)
    }

    /// The bins of each row, from 20 Hz up, evenly on the mel scale.
    private static func bands(half: Int, sampleRate: Double) -> [ClosedRange<Double>] {
        func mel(_ hertz: Double) -> Double { 2595 * log10(1 + hertz / 700) }
        func hertz(_ mel: Double) -> Double { 700 * (pow(10, mel / 2595) - 1) }
        let nyquist = sampleRate / 2, low = mel(20), high = mel(nyquist)
        return (0..<rows).map { row in
            let bottom = hertz(low + (high - low) * Double(row) / Double(rows))
            let top = hertz(low + (high - low) * Double(row + 1) / Double(rows))
            return bottom / nyquist * Double(half)...top / nyquist * Double(half)
        }
    }
}
