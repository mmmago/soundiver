import Synchronization

/// What the audio thread says of a track, for the meters, the playheads, the grains and the drawing of the LFOs. The peaks are the bit patterns of positive floats, which are
/// in the same order as the floats.
final class SamplerTrackOutput: @unchecked Sendable {
    /// For each channel there can be.
    private let amp: UnsafeMutablePointer<Atomic<UInt32>>, mix: UnsafeMutablePointer<Atomic<UInt32>>
    private let playhead = Atomic<Int>(-1)
    /// Of each note that isn't in grains.
    private let playheads: UnsafeMutablePointer<Atomic<Int>>
    private let playheadCount = Atomic<Int>(0)
    /// Two for each grain. One read while it's written is only drawn out of place once.
    private let grains: UnsafeMutablePointer<Atomic<UInt64>>
    private let grainCount = Atomic<Int>(0)
    /// The most that are shown, of all the notes.
    static let mostGrains = 4 * SamplerGrain.most
    static let mostPlayheads = SamplerRenderer.mostVoices
    /// The fields of each LFO, and how many times each was written, twice: odd while it is. The last bit of `lfosShown` is for the first one.
    private let lfos: UnsafeMutablePointer<Atomic<UInt64>>
    private let lfoVersions: UnsafeMutablePointer<Atomic<Int>>
    private let lfosShown = Atomic<Int>(0)

    /// A grain of a note: what it plays of the sound and where it is in it, in frames, how loud it is, and how high it's drawn, from 0 to 1.
    struct Grain {
        var start = 0, end = 0, position = 0
        var level: Float = 0, row: Float = 0
    }

    init() {
        amp = .allocate(capacity: SurroundLayout.mostChannels)
        mix = .allocate(capacity: SurroundLayout.mostChannels)
        for index in 0..<SurroundLayout.mostChannels {
            (amp + index).initialize(to: Atomic(0))
            (mix + index).initialize(to: Atomic(0))
        }
        grains = .allocate(capacity: 2 * Self.mostGrains)
        for index in 0..<2 * Self.mostGrains { (grains + index).initialize(to: Atomic(0)) }
        playheads = .allocate(capacity: Self.mostPlayheads)
        for index in 0..<Self.mostPlayheads { (playheads + index).initialize(to: Atomic(0)) }
        lfos = .allocate(capacity: SamplerLFO.count * SamplerLFOPicture.fields)
        for index in 0..<SamplerLFO.count * SamplerLFOPicture.fields { (lfos + index).initialize(to: Atomic(0)) }
        lfoVersions = .allocate(capacity: SamplerLFO.count)
        for index in 0..<SamplerLFO.count { (lfoVersions + index).initialize(to: Atomic(0)) }
    }

    deinit {
        for peaks in [amp, mix] {
            peaks.deinitialize(count: SurroundLayout.mostChannels)
            peaks.deallocate()
        }
        grains.deinitialize(count: 2 * Self.mostGrains)
        grains.deallocate()
        playheads.deinitialize(count: Self.mostPlayheads)
        playheads.deallocate()
        lfos.deinitialize(count: SamplerLFO.count * SamplerLFOPicture.fields)
        lfos.deallocate()
        lfoVersions.deinitialize(count: SamplerLFO.count)
        lfoVersions.deallocate()
    }

    func raise(amp: SIMD8<Float>) { for channel in 0..<SurroundLayout.mostChannels { self.amp[channel].max(amp[channel].bitPattern, ordering: .relaxed) } }

    func raise(mix: (Float, Float)) {
        self.mix[0].max(mix.0.bitPattern, ordering: .relaxed)
        self.mix[1].max(mix.1.bitPattern, ordering: .relaxed)
    }

    func raise(mix: SIMD8<Float>) { for channel in 0..<SurroundLayout.mostChannels { self.mix[channel].max(mix[channel].bitPattern, ordering: .relaxed) } }

    func setPlayhead(_ frame: Int?) { playhead.store(frame ?? -1, ordering: .relaxed) }

    /// The frame of the sound that the last note plays.
    var position: Int? {
        let frame = playhead.load(ordering: .relaxed)
        return frame < 0 ? nil : frame
    }

    /// On the audio thread, for each note whose sound itself is heard, then their number.
    func setPlayhead(_ index: Int, _ frame: Int) { playheads[index].store(frame, ordering: .relaxed) }
    func setPlayheadCount(_ count: Int) { playheadCount.store(count, ordering: .releasing) }

    /// The frames of the sound that all the notes play, but for those in grains.
    var shownPlayheads: [Int] { (0..<playheadCount.load(ordering: .acquiring)).map { playheads[$0].load(ordering: .relaxed) } }

    /// On the audio thread, or in its place. nil: it doesn't run.
    func setLFO(_ index: Int, _ picture: SamplerLFOPicture?) {
        guard let picture else {
            lfosShown.bitwiseAnd(~(1 << index), ordering: .releasing)
            return
        }
        // What is read meanwhile isn't kept: its fields go together.
        lfoVersions[index].wrappingAdd(1, ordering: .relaxed)
        atomicMemoryFence(ordering: .releasing)
        for field in 0..<SamplerLFOPicture.fields { lfos[index * SamplerLFOPicture.fields + field].store(picture[field], ordering: .relaxed) }
        lfoVersions[index].wrappingAdd(1, ordering: .releasing)
        lfosShown.bitwiseOr(1 << index, ordering: .releasing)
    }

    /// Where an LFO is. nil when it doesn't run.
    func lfo(_ index: Int) -> SamplerLFOPicture? {
        // Written a hundred times a second, it's never in the way twice in a row.
        for _ in 0..<8 where lfosShown.load(ordering: .acquiring) & 1 << index != 0 {
            let version = lfoVersions[index].load(ordering: .acquiring)
            guard version & 1 == 0 else { continue }
            let picture = SamplerLFOPicture { lfos[index * SamplerLFOPicture.fields + $0].load(ordering: .relaxed) }
            atomicMemoryFence(ordering: .acquiring)
            if lfoVersions[index].load(ordering: .relaxed) == version { return picture }
        }
        return nil
    }

    /// On the audio thread, for each one, then their number.
    func setGrain(_ index: Int, _ grain: Grain) {
        func bits(_ frame: Int) -> UInt64 { UInt64(UInt32(clamping: frame)) }
        func bits(_ share: Float) -> UInt64 { UInt64(share.clamped(0, 1) * 65535) }
        grains[2 * index].store(bits(grain.start) << 32 | bits(grain.end), ordering: .relaxed)
        grains[2 * index + 1].store(bits(grain.position) << 32 | bits(grain.level) << 16 | bits(grain.row), ordering: .relaxed)
    }

    func setGrainCount(_ count: Int) { grainCount.store(count, ordering: .releasing) }

    var shownGrains: [Grain] {
        (0..<grainCount.load(ordering: .acquiring)).map { index in
            let ends = grains[2 * index].load(ordering: .relaxed), rest = grains[2 * index + 1].load(ordering: .relaxed)
            return Grain(start: Int(ends >> 32), end: Int(ends & 0xFFFF_FFFF), position: Int(rest >> 32), level: Float(rest >> 16 & 0xFFFF) / 65535, row: Float(rest & 0xFFFF) / 65535)
        }
    }

    /// The loudest samples of each channel since the last time, after the gain and the envelope. Only for one meter: they start again from 0.
    func takeAmpPeaks(channels: Int = 2) -> [Float] { take(amp, channels) }

    /// The same after the effects, the fader, mute, solo and the pan.
    func takeMixPeaks(channels: Int = 2) -> [Float] { take(mix, channels) }

    private func take(_ peaks: UnsafeMutablePointer<Atomic<UInt32>>, _ channels: Int) -> [Float] {
        (0..<min(channels, SurroundLayout.mostChannels)).map { Float(bitPattern: peaks[$0].exchange(0, ordering: .relaxed)) }
    }
}
