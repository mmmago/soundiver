import Accelerate

/// The spectrum of short frames of a sound, and what the ear makes of it: mel bands and their cepstrum (MFCC).
/// One per frame size and sample rate, used by one task at a time.
final class SpectralAnalyzer {
    static let melBandCount = 40
    static let cepstrumCount = 12

    struct Frame {
        /// Level of the frame, in dB full scale.
        var level: Float
        /// log2 of Hz.
        var centroid: Float
        /// Around the centroid, in octaves.
        var bandwidth: Float
        /// Below which 85 % of the energy is, log2 of Hz.
        var rolloff: Float
        /// 0 dB for white noise, very negative for a pure tone.
        var flatness: Float
        /// How much the spectrum changed since the previous frame, 0 to 2.
        var flux: Float
        /// Sign changes per sample.
        var zeroCrossings: Float
        /// Coefficients 1 to 12: the shape of the spectrum, without its level.
        var cepstrum: [Float]
    }

    let size: Int
    let sampleRate: Double
    private let log2n: vDSP_Length
    private let setup: FFTSetup
    private let window: [Float]
    private var windowed: [Float]
    private var real: [Float]
    private var imag: [Float]
    private var power: [Float]
    private var magnitude: [Float]
    private var previousMagnitude: [Float]
    private var hasPrevious = false
    /// log2 of each bin's frequency, the first one being taken as the second's.
    private let logFrequencies: [Float]
    /// Bins 1 up to 20 kHz (or Nyquist): DC isn't sound.
    private let bins: Range<Int>
    private let melFilters: [(start: Int, weights: [Float])]
    /// `cepstrumCount` rows of `melBandCount`.
    private let dct: [Float]

    /// The frame size for this rate: about 43 ms.
    static func frameSize(for sampleRate: Double) -> Int {
        1 << Int(max(8, min(14, log2(sampleRate * 0.0427).rounded())))
    }

    init?(size: Int, sampleRate: Double) {
        let log2n = vDSP_Length(log2(Double(size)))
        guard size >= 256, 1 << log2n == size, sampleRate > 0, let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else { return nil }
        self.size = size
        self.sampleRate = sampleRate
        self.log2n = log2n
        self.setup = setup
        window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: size, isHalfWindow: false)
        windowed = [Float](repeating: 0, count: size)
        real = [Float](repeating: 0, count: size / 2)
        imag = [Float](repeating: 0, count: size / 2)
        power = [Float](repeating: 0, count: size / 2)
        magnitude = [Float](repeating: 0, count: size / 2)
        previousMagnitude = [Float](repeating: 0, count: size / 2)
        let binWidth = Float(sampleRate) / Float(size)
        logFrequencies = (0..<size / 2).map { log2(max(Float($0), 1) * binWidth) }
        bins = 1..<max(2, min(size / 2, Int(20_000 / binWidth) + 1))

        // Triangles evenly spaced on the mel scale, 40 Hz to 16 kHz (or Nyquist).
        func mel(_ hz: Float) -> Float { 2595 * log10(1 + hz / 700) }
        func hz(_ mel: Float) -> Float { 700 * (pow(10, mel / 2595) - 1) }
        let low = mel(40), high = mel(min(16_000, Float(sampleRate) / 2))
        let edges = (0...Self.melBandCount + 1).map { hz(low + (high - low) * Float($0) / Float(Self.melBandCount + 1)) }
        melFilters = (0..<Self.melBandCount).map { band in
            let (left, center, right) = (edges[band], edges[band + 1], edges[band + 2])
            // At least one bin, even where the bands are narrower than the bins.
            let first = max(1, Int((left / binWidth).rounded(.up)))
            let last = max(first, min(size / 2 - 1, Int((right / binWidth).rounded(.down))))
            var weights = (first...last).map { bin -> Float in
                let f = Float(bin) * binWidth
                return max(0, f < center ? (f - left) / (center - left) : (right - f) / (right - center))
            }
            if weights.allSatisfy({ $0 == 0 }) { weights = weights.map { _ in 1 } }
            return (first, weights)
        }
        dct = (1...Self.cepstrumCount).flatMap { k in
            (0..<Self.melBandCount).map { m in Float(cos(Double.pi * Double(k) * (Double(m) + 0.5) / Double(Self.melBandCount))) }
        }
    }

    deinit { vDSP_destroy_fftsetup(setup) }

    /// Flux is measured from one frame to the next: not across two excerpts.
    func startExcerpt() { hasPrevious = false }

    /// `samples` has `size` values.
    func analyze(_ samples: UnsafePointer<Float>) -> Frame {
        let n = vDSP_Length(size)
        let half = size / 2
        var rms: Float = 0
        vDSP_rmsqv(samples, 1, &rms, n)
        var crossings: vDSP_Length = 0
        var lastCrossing: vDSP_Length = 0
        vDSP_nzcros(samples, 1, n, &lastCrossing, &crossings, n)

        vDSP_vmul(samples, 1, window, 1, &windowed, 1, n)
        real.withUnsafeMutableBufferPointer { realPointer in
            imag.withUnsafeMutableBufferPointer { imagPointer in
                var split = DSPSplitComplex(realp: realPointer.baseAddress!, imagp: imagPointer.baseAddress!)
                windowed.withUnsafeBytes { bytes in
                    vDSP_ctoz(bytes.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(half))
                }
                vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                vDSP_zvmags(&split, 1, &power, 1, vDSP_Length(half))
                // The first pair holds DC and Nyquist.
                power[0] = realPointer[0] * realPointer[0]
            }
        }

        var total: Float = 0, weighted: Float = 0, logSum: Float = 0
        for bin in bins {
            let p = power[bin] + 1e-12
            total += p
            weighted += p * logFrequencies[bin]
            logSum += log(p)
        }
        let count = Float(bins.count)
        let centroid = weighted / total
        var spread: Float = 0, cumulative: Float = 0
        var rolloff = logFrequencies[bins.upperBound - 1]
        var rolloffFound = false
        for bin in bins {
            let p = power[bin] + 1e-12
            let distance = logFrequencies[bin] - centroid
            spread += p * distance * distance
            cumulative += p
            if !rolloffFound, cumulative >= 0.85 * total {
                rolloff = logFrequencies[bin]
                rolloffFound = true
            }
        }
        let flatness = 10 * log10(max(1e-12, exp(logSum / count) / (total / count)))

        // Spectral flux on the normalized magnitudes, so that it doesn't depend on the level.
        vvsqrtf(&magnitude, power, [Int32(half)])
        var norm: Float = 0
        vDSP_svesq(magnitude, 1, &norm, vDSP_Length(half))
        var scale = 1 / max(sqrt(norm), 1e-9)
        magnitude.withUnsafeMutableBufferPointer { vDSP_vsmul($0.baseAddress!, 1, &scale, $0.baseAddress!, 1, vDSP_Length(half)) }
        var flux: Float = 0
        if hasPrevious {
            vDSP_distancesq(magnitude, 1, previousMagnitude, 1, &flux, vDSP_Length(half))
        }
        swap(&magnitude, &previousMagnitude)
        hasPrevious = true

        var logMel = [Float](repeating: 0, count: Self.melBandCount)
        for (band, filter) in melFilters.enumerated() {
            var energy: Float = 0
            for (offset, weight) in filter.weights.enumerated() { energy += power[filter.start + offset] * weight }
            logMel[band] = log10(energy + 1e-10)
        }
        var cepstrum = [Float](repeating: 0, count: Self.cepstrumCount)
        vDSP_mmul(dct, 1, logMel, 1, &cepstrum, 1, vDSP_Length(Self.cepstrumCount), 1, vDSP_Length(Self.melBandCount))

        return Frame(level: 20 * log10(max(rms, 1e-9)), centroid: centroid, bandwidth: sqrt(spread / total), rolloff: rolloff,
                     flatness: flatness, flux: flux, zeroCrossings: Float(crossings) / Float(size), cepstrum: cepstrum)
    }
}
