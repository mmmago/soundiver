import Accelerate
import Synchronization

/// A Host plug-in's side of `SamplerLink`, on the DAW's audio thread. The app and the DAW each have their own clock and their own blocks: it reads a little behind what is written, sample for
/// sample as long as they agree. When they drift apart, it reads a hair faster or slower until it's back in its place.
final class SamplerLinkReader: @unchecked Sendable {
    enum Status: Int {
        /// The app isn't playing.
        case silent
        case receiving
    }

    let link: SamplerLink
    private let currentStatus = Atomic<Int>(0)
    private let latencyFrames = Atomic<Int>(0)

    private var isAnchored = false
    private var epoch: UInt64 = 0
    /// In frames of the app, since the memory is there.
    private var position = 0.0
    /// How far behind it reads: more when the DAW works ahead by bursts.
    private var target = 0.0
    /// How far from `target` it is on average, and how far it was once settled: the blocks of both don't start together, that isn't drifting.
    private var drift = 0.0, rest = 0.0
    private var settling = 0.0
    private var isCorrecting = false
    /// Read until here when the last block was cut: it comes back little by little.
    private var fade: Float = 0
    /// What the interpolation reads, on both sides of the end of the ring.
    private let scratch: UnsafeMutablePointer<Float>
    private static let scratchSize = 1 << 15
    /// What an output gets, before it's added to what the DAW has there.
    private let mix: UnsafeMutablePointer<Float>
    /// The loudest sample of each output since they were last taken: the bit patterns of positive floats, which are in the same order as the floats.
    private let peaks: UnsafeMutablePointer<Atomic<UInt32>>
    private static let mostOutputs = 64
    private static let taps = 64
    /// How much faster or slower it reads: 2 cents.
    private static let correction = 0.0012
    private static let fresh = 0.2
    private static let settlingTime = 2.0

    init(_ link: SamplerLink) {
        self.link = link
        scratch = .allocate(capacity: Self.scratchSize)
        scratch.initialize(repeating: 0, count: Self.scratchSize)
        mix = .allocate(capacity: Self.scratchSize)
        mix.initialize(repeating: 0, count: Self.scratchSize)
        peaks = .allocate(capacity: Self.mostOutputs)
        for output in 0..<Self.mostOutputs { (peaks + output).initialize(to: Atomic(0)) }
        _ = SincTable.shared
    }

    deinit {
        scratch.deallocate()
        mix.deallocate()
        peaks.deinitialize(count: Self.mostOutputs)
        peaks.deallocate()
    }

    var status: Status { Status(rawValue: currentStatus.load(ordering: .relaxed)) ?? .silent }
    /// In frames of the app.
    var latency: Int { latencyFrames.load(ordering: .relaxed) }

    /// The loudest sample that each output got from the app since the last time. Only for one meter: they start again from 0.
    func takePeaks(outputs: Int) -> [Float] { (0..<min(outputs, Self.mostOutputs)).map { Float(bitPattern: peaks[$0].exchange(0, ordering: .relaxed)) } }

    /// Adds what `strip` plays to the outputs. `level` says how loud an output gets a channel, for the speakers there are now.
    func read(_ strip: Int, into outputs: UnsafePointer<UnsafeMutablePointer<Float>>, channels: Int, frames: Int, sampleRate: Double, level: (_ speakers: UInt64, _ output: Int, _ channel: Int) -> Float) {
        let now = SamplerLink.now
        link[.readTime] = now
        if strip < SamplerRenderer.trackCount { link[.trackReadTime] = now }
        let written = Int(link[.written]), epoch = link[.epoch], rate = Double(bitPattern: link[.sampleRate]), speakers = link[.speakers]
        guard link.isRecent(.writeTime, within: Self.fresh, now: now), rate > 0, sampleRate > 0, frames > 0 else {
            // The app has stopped: what the DAW needed in advance may be over by the next time.
            target = 0
            return lose()
        }
        let step = rate / sampleRate, blockSize = Double(link[.blockSize])
        let least = blockSize + Double(frames) * step + Double(Self.taps)
        if target < least { target = least }
        // More than there's room for: never with the blocks of a DAW.
        guard frames <= Self.scratchSize, Double(frames) * step + Double(Self.taps) < Double(Self.scratchSize), target < Double(SamplerLink.capacity) / 2 else { return lose() }
        if !isAnchored || epoch != self.epoch {
            position = Double(written) - target
            // Before the first frames there are.
            guard position >= Double(link[.start]) + Double(Self.taps) else { return lose() }
            (isAnchored, self.epoch, drift, rest, settling, isCorrecting, fade) = (true, epoch, 0, 0, Self.settlingTime, false, 0)
        }
        let behind = Double(written) - position
        // Too late: the DAW had stopped for a while. Too early: it works by bursts, and needs more in advance.
        if behind > target + max(target, 4096) || behind > Double(SamplerLink.capacity) - 8192 { return lose() }
        if behind < Double(frames) * step + Double(Self.taps) / 2 {
            target = min(target * 1.5, Double(SamplerLink.capacity) / 2 - 1)
            return lose()
        }
        drift += (behind - target - drift) * min(1, Double(frames) / sampleRate / 0.5)
        if settling > 0 {
            settling -= Double(frames) / sampleRate
            rest = drift
        }
        let distance = drift - rest
        if abs(distance) > max(96, target / 4) { isCorrecting = true } else if abs(distance) < 4 { isCorrecting = false }
        let isSame = step == 1 && !isCorrecting
        if isSame { position.round() }
        let speed = isCorrecting ? step * (1 + (distance > 0 ? Self.correction : -Self.correction)) : step
        let first = Int(position.rounded(.down)) - (isSame ? 0 : Self.taps / 2), needed = isSame ? frames : Int(Double(frames) * speed) + Self.taps + 2
        let rise = 1 / Float(0.005 * sampleRate)
        for output in 0..<channels {
            var isHeard = false
            for channel in 0..<SamplerLink.channels {
                let share = level(speakers, output, channel)
                guard share != 0 else { continue }
                if !isHeard {
                    mix.update(repeating: 0, count: frames)
                    isHeard = true
                }
                copy(link.buffer(strip, channel), from: first, needed)
                var level = fade
                if isSame {
                    for frame in 0..<frames {
                        mix[frame] += scratch[frame] * share * level
                        if level < 1 { level = min(1, level + rise) }
                    }
                } else {
                    let kernel = SincTable.shared.kernel(speed: speed)
                    var place = position - Double(first)
                    for frame in 0..<frames {
                        mix[frame] += SincTable.shared.read(kernel, scratch, scratch, frames: needed, at: place).0 * share * level
                        place += speed
                        if level < 1 { level = min(1, level + rise) }
                    }
                }
            }
            guard isHeard else { continue }
            vDSP_vadd(outputs[output], 1, mix, 1, outputs[output], 1, vDSP_Length(frames))
            guard output < Self.mostOutputs else { continue }
            var peak: Float = 0
            vDSP_maxmgv(mix, 1, &peak, vDSP_Length(frames))
            peaks[output].max(peak.bitPattern, ordering: .relaxed)
        }
        fade = min(1, fade + rise * Float(frames))
        position += Double(frames) * speed
        latencyFrames.store(Int(target), ordering: .relaxed)
        currentStatus.store(Status.receiving.rawValue, ordering: .relaxed)
    }

    /// From the ring, which goes around.
    private func copy(_ ring: UnsafeMutablePointer<Float>, from first: Int, _ count: Int) {
        let start = first & (SamplerLink.capacity - 1), before = min(count, SamplerLink.capacity - start)
        scratch.update(from: ring + start, count: before)
        if before < count { (scratch + before).update(from: ring, count: count - before) }
    }

    /// Nothing until it's there again.
    private func lose() {
        isAnchored = false
        currentStatus.store(Status.silent.rawValue, ordering: .relaxed)
    }
}
