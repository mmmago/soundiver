import Foundation

/// The grains of a note, on the audio thread.
struct SamplerGrainCloud {
    private struct Grain: BitwiseCopyable {
        /// Where it started in the sound, and where it is, in frames.
        var first = 0.0
        var position = 0.0
        /// How much faster than the note it goes.
        var ratio = 1.0
        /// Before it starts in the step it was born in.
        var delay = 0
        /// How long it has been heard and will be in all, and its fades, in frames heard.
        var age: Float = 0
        var length: Float = 0
        var fade: Float = 0
        var sides = SIMD2<Float>(1, 1)
        /// Of the channels in the middle, which the spread leaves there.
        var middle: Float = 1
        /// How high it's drawn, from 0 to 1.
        var row: Float = 0

        /// Two of these fades, one going as the other comes, always add up to 1.
        @inline(__always)
        var window: Float { window(at: age) }

        @inline(__always)
        func window(at age: Float) -> Float {
            let way = min(1, min(age, length - age) / fade)
            return way * way * (3 - 2 * way)
        }
    }

    /// The 16 frames of a step, for each pair of channels.
    struct Step {
        private var left = SIMD64<Float>.zero, right = SIMD64<Float>.zero

        subscript(index: Int) -> SIMD2<Float> {
            @inline(__always) get { SIMD2(left[index], right[index]) }
            @inline(__always) set {
                left[index] = newValue.x
                right[index] = newValue.y
            }
        }
    }

    /// `SamplerGrain.most` of them, one after the other. Only through `withGrains`.
    private var grains = SamplerFour(repeating: SamplerFour(repeating: SamplerFour(repeating: Grain())))
    private(set) var count = 0
    /// The frames left before the next one.
    private var wait = 0.0
    private var born = 0
    private var random: UInt64

    init(seed: Int = 0) { random = UInt64(truncatingIfNeeded: seed &+ 1) &* 0x9E37_79B9_7F4A_7C15 | 1 }

    var isEmpty: Bool { count == 0 }

    /// Where they are, once for a whole loop.
    @inline(__always)
    private mutating func withGrains<Result>(_ body: (UnsafeMutablePointer<Grain>, inout Int) -> Result) -> Result {
        withUnsafeMutableBytes(of: &grains) { body($0.baseAddress!.assumingMemoryBound(to: Grain.self), &count) }
    }

    /// The next one starts at once.
    mutating func clear() {
        count = 0
        wait = 0
    }

    /// From -1 to 1.
    private mutating func chance() -> Double {
        random ^= random << 13
        random ^= random >> 7
        random ^= random << 17
        return Double(random >> 11) / Double(1 << 52) - 1
    }

    /// Those that start in the next `frames`. `level`: that of the region and of the AMP line at the playhead, which each keeps. `position`, `speed`:
    /// the playhead's. `rate`: of the grains, the detuning aside. `own`: the frames of the sound for each one heard, at its own speed.
    mutating func add(_ frames: Int, _ grain: SamplerGrain, most: Int, level: Float, position: Double, speed: Double, rate: Double, own: Double,
                      region: SampleRegion, sampleRate: Double) {
        let most = min(most, SamplerGrain.most), every = grain.interval(most: most)
        // Turned up, the density is heard at once.
        wait = min(wait, every * sampleRate)
        while wait < Double(frames) {
            let delay = max(0, Int(wait))
            // With a spray, they aren't regular either.
            wait += max(1, every * sampleRate * (1 + 0.5 * chance() * min(1, grain.spray / every)))
            guard count < most else { continue }
            var new = Grain()
            new.delay = delay
            new.ratio = grain.detune > 0 ? exp2(chance() * grain.detune / 12) : 1
            let pace = rate * new.ratio, start = Double(region.start), end = Double(region.end)
            // From S to E at most.
            let length = min(grain.length * sampleRate, Double(region.length) / pace).rounded().clamped(32, 1_000_000)
            let last = max(start, end - length * pace), head = position + Double(delay) * speed
            new.first = head.clamped(start, last)
            if grain.spray > 0, last > start {
                // Past an end, it comes back: as far as from S to E, every place is as likely.
                let reach = min(grain.spray * own * sampleRate, Double(region.length))
                let way = abs(head + chance() * reach - start).truncatingRemainder(dividingBy: 2 * (last - start))
                new.first = start + min(way, 2 * (last - start) - way)
            }
            new.position = new.first
            new.length = Float(length)
            new.fade = Float(max(length * grain.smooth / 2, min(SamplerGrain.shortestFade * sampleRate, length / 2)))
            let side = chance() * grain.spread, far = Float(max(0, cos(abs(side) * .pi / 2)))
            new.middle = level * Float(grain.level(interval: every, rate: rate / own, speed: speed / own))
            new.sides = (side < 0 ? SIMD2(1, far) : SIMD2(far, 1)) * new.middle
            // Far from the ones before it.
            born += 1
            new.row = Float((Double(born) * 0.618_033_988_75).truncatingRemainder(dividingBy: 1))
            withGrains { grains, count in
                grains[count] = new
                count += 1
            }
        }
        wait -= Double(frames)
    }

    /// Adds the next `frames` of all of them. `rate`: the note's, which they follow. Those that are over make room.
    @inline(__always)
    mutating func render(_ frames: Int, rate: Double, _ channels: SamplerChannels, frames total: Int, into step: inout Step) {
        let table = SincTable.shared, plain = table.kernel(speed: rate)
        withGrains { grains, count in
            var index = 0
            while index < count {
                var grain = grains[index]
                let pace = rate * grain.ratio, kernel = grain.ratio == 1 ? plain : table.kernel(speed: pace)
                let end = min(frames, grain.delay + max(0, Int(grain.length - grain.age)))
                let first = (position: grain.position, age: grain.age)
                for pair in 0..<channels.pairCount {
                    let both = channels.pairs[pair]
                    guard let left = both.left, let right = both.right else { continue }
                    let sides = both.isPanned ? grain.sides : SIMD2(repeating: grain.middle), row = pair * SamplerVoice.step
                    // Each pair goes along the same frames.
                    (grain.position, grain.age) = first
                    for frame in grain.delay..<max(grain.delay, end) {
                        let sample = table.read(kernel, left, right, frames: total, at: grain.position)
                        step[row + frame] += SIMD2(sample.0, sample.1) * (sides * grain.window)
                        grain.position += pace
                        grain.age += 1
                    }
                }
                grain.delay = 0
                if grain.age >= grain.length {
                    count -= 1
                    grains[index] = grains[count]
                } else {
                    grains[index] = grain
                    index += 1
                }
            }
        }
    }

    /// For the waveform, after the `shown` grains of other notes. `level`: the note's. Returns how many are shown then.
    mutating func show(in output: SamplerTrackOutput, after shown: Int, level: Float) -> Int {
        withGrains { grains, count in
            let count = min(count, SamplerTrackOutput.mostGrains - shown)
            for index in 0..<count {
                let grain = grains[index], way = max(1, grain.age)
                // At the rate it had so far.
                let end = grain.first + (grain.position - grain.first) / Double(way) * Double(grain.length)
                output.setGrain(shown + index, .init(start: Int(grain.first), end: Int(grain.age > 0 ? end : grain.first), position: Int(grain.position), level: grain.window * min(1, level), row: grain.row))
            }
            return shown + count
        }
    }
}
