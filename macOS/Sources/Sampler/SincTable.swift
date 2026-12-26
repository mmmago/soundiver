import Foundation

/// Reads a sound between its samples: a windowed sinc, 8 zero crossings on each side. Played faster than it was recorded, the sinc is
/// wider, so that what goes over half the sample rate is filtered instead of folding back (up to 4 times faster). Worked out in advance, for
/// 512 places between two samples and a width per semitone: 128 notes are heard at once.
struct SincTable: @unchecked Sendable {
    /// The sinc of a width.
    struct Kernel {
        fileprivate let rows: UnsafePointer<Float>
        /// The samples it reads, a multiple of 8.
        fileprivate let taps: Int
    }

    private static let crossings = 8, resolution = 512
    private static let widest = 4.0, widthsPerOctave = 12.0

    static let shared = SincTable()

    /// From 1 to `widest`. Never freed: there is one table.
    private let kernels: UnsafeMutablePointer<Kernel>
    private let kernelCount: Int

    private init() {
        func bessel(_ x: Double) -> Double {
            var sum = 1.0, term = 1.0
            for k in 1..<30 {
                term *= (x / 2 / Double(k)) * (x / 2 / Double(k))
                sum += term
            }
            return sum
        }
        // The sinc itself, that the kernels are read from.
        let count = Self.crossings * Self.resolution
        let sinc: [Double] = (0..<count + 2).map { index in
            let x = Double(index) / Double(Self.resolution)
            // Exactly 1 on the sample itself, and 0 on every other one.
            let sinc = index == 0 ? 1 : index % Self.resolution == 0 ? 0 : sin(.pi * x) / (.pi * x)
            return x < Double(Self.crossings) ? sinc * bessel(8 * (1 - pow(x / Double(Self.crossings), 2)).squareRoot()) / bessel(8) : 0
        }
        kernelCount = Int(log2(Self.widest) * Self.widthsPerOctave) + 1
        kernels = .allocate(capacity: kernelCount)
        for index in 0..<kernelCount {
            let width = exp2(Double(index) / Self.widthsPerOctave)
            let half = (Int((Double(Self.crossings) * width).rounded(.up)) + 3) / 4 * 4, taps = half * 2
            // One more row: each place is read between two of them.
            let rows = UnsafeMutablePointer<Float>.allocate(capacity: taps * (Self.resolution + 1))
            for row in 0...Self.resolution {
                for tap in 0..<taps {
                    let place = abs(Double(tap - half + 1) - Double(row) / Double(Self.resolution)) / width * Double(Self.resolution)
                    let whole = Int(place)
                    rows[row * taps + tap] = whole > count ? 0 : Float((sinc[whole] + (sinc[whole + 1] - sinc[whole]) * (place - Double(whole))) / width)
                }
            }
            kernels[index] = Kernel(rows: UnsafePointer(rows), taps: taps)
        }
    }

    /// To read a sound `speed` frames at a time.
    func kernel(speed: Double) -> Kernel {
        // Never narrower than it takes, but for a rounding error.
        let index = speed <= 1 ? 0 : (log2(speed) * Self.widthsPerOctave - 0.001).rounded(.up)
        return kernels[Int(index.clamped(0, Double(kernelCount - 1)))]
    }

    /// The left and right samples at `position`. `right` is `left` for a mono sound. Silent around the sound.
    @inline(__always)
    func read(_ kernel: Kernel, _ left: UnsafePointer<Float>, _ right: UnsafePointer<Float>, frames: Int, at position: Double) -> (Float, Float) {
        let isMono = left == right, taps = kernel.taps
        let whole = position.rounded(.down), place = (position - whole) * Double(Self.resolution)
        let row = Int(place), between = Float(place - Double(row))
        let weights = kernel.rows + row * taps, nextWeights = weights + taps
        let first = Int(whole) - taps / 2 + 1
        guard first >= 0, first + taps <= frames else {
            // Over an end of the sound.
            var sums: (Float, Float) = (0, 0)
            for tap in max(0, -first)..<max(0, -first, min(taps, frames - first)) {
                let weight = weights[tap] + (nextWeights[tap] - weights[tap]) * between
                sums.0 += left[first + tap] * weight
                sums.1 += right[first + tap] * weight
            }
            return sums
        }
        @inline(__always) func eight(_ pointer: UnsafePointer<Float>, _ offset: Int) -> SIMD8<Float> {
            UnsafeRawPointer(pointer + offset).loadUnaligned(as: SIMD8<Float>.self)
        }
        var sums = (SIMD8<Float>(), SIMD8<Float>())
        var tap = 0
        while tap < taps {
            let low = eight(weights, tap)
            let weight = low + (eight(nextWeights, tap) - low) * between
            sums.0 += eight(left, first + tap) * weight
            if !isMono { sums.1 += eight(right, first + tap) * weight }
            tap += 8
        }
        let sum = sums.0.sum()
        return (sum, isMono ? sum : sums.1.sum())
    }
}
