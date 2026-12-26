import Foundation

/// The slots of a track while they run, on the audio thread: its LFOs, its ENVs, and what else moves its controls. Those of a note, or of the track itself.
/// The LFOs go on for as long as they're heard, whatever the loop does.
struct SamplerLFOState {
    /// Where each LFO is in its cycles, since its start.
    private var phases = SIMD8<Double>()
    /// From 0 to 1. They never jump, whatever the shape does.
    private var values = SIMD64<Double>(repeating: 0)
    /// A note was played: what only runs with the notes moves what it's wired to.
    private(set) var hasNote = false

    /// The bits of the LFOs, and of the ENVs.
    static let lfos: UInt64 = 0xFF, envs: UInt64 = 0xFF00
    /// From one end to the other in 5 ms at 48 kHz at least.
    static let fastest = 1.0 / 240

    init() {}

    /// `envs`: where they are.
    init(_ wiring: SamplerTrackWiring.Reader, _ slots: UInt64, envs: SIMD8<Double>? = nil) {
        follow(envs)
        restart(wiring, slots, jumps: true)
    }

    subscript(slot: Int) -> Double {
        @inline(__always) get { values[slot] }
        @inline(__always) set { values[slot] = newValue }
    }

    @inline(__always)
    func isRunning(_ slot: Int, _ wiring: SamplerTrackWiring.Reader) -> Bool { hasNote || wiring.ofNotes & 1 << UInt64(slot) == 0 }

    /// The ENVs are there. nil: no note was played.
    @inline(__always)
    mutating func follow(_ envs: SIMD8<Double>?) {
        hasNote = envs != nil
        guard let envs else { return }
        for index in 0..<SamplerENV.count { values[SamplerLFO.count + index] = envs[index] }
    }

    /// Towards a value, as fast as it can go in this many frames.
    @inline(__always)
    mutating func move(_ slot: Int, to value: Double, _ frames: Int, isSmoothed: Bool = false) {
        let farthest = Double(frames) * Self.fastest, distance = value - values[slot]
        values[slot] += (isSmoothed ? distance / 2 : distance).clamped(-farthest, farthest)
    }

    /// `jumps`: nothing is heard, the values are at once where they start. What moves them has to be there already.
    mutating func restart(_ wiring: SamplerTrackWiring.Reader, _ slots: UInt64, jumps: Bool) {
        phases = .zero
        guard jumps else { return }
        for index in 0..<SamplerLFO.count where slots & 1 << UInt64(index) != 0 { values[index] = wiring.wave(index).value(at: 0) }
        guard wiring.movesLFOs else { return }
        // Each may move another.
        let first = self
        for index in 0..<SamplerLFO.count where slots & 1 << UInt64(index) != 0 { values[index] = first.wave(index, wiring).value(at: 0) }
    }

    /// The LFOs of the set go on from where they are in another state.
    mutating func join(_ other: Self, _ slots: UInt64) {
        for index in 0..<SamplerLFO.count where slots & 1 << UInt64(index) != 0 { (phases[index], values[index]) = (other.phases[index], other.values[index]) }
    }

    /// Where a control is. nil: none moves it. `own`: where it's set, when that changes along the sound.
    @inline(__always)
    func value(of parameter: SamplerParameter, _ wiring: SamplerTrackWiring.Reader, own: Double? = nil) -> Double? { wiring.value(of: parameter, self, own: own) }

    /// Where it is in its cycles, since its start.
    func phase(_ index: Int) -> Double { phases[index] }

    /// As it is set, but for what the others move of it.
    func wave(_ index: Int, _ wiring: SamplerTrackWiring.Reader) -> SamplerLFO.Wave {
        var wave = wiring.wave(index)
        guard wiring.isMoved(index) else { return wave }
        if let value = wiring.value(ofLFO: index, 0, self) { wave.rate = SamplerLFO.rate(atPosition: value) }
        if let value = wiring.value(ofLFO: index, 1, self) { wave.low = min(value, wave.high) }
        if let value = wiring.value(ofLFO: index, 2, self) { wave.high = max(value, wave.low) }
        if let value = wiring.value(ofLFO: index, 3, self) { wave.shape = SamplerLFOShape(rawValue: SamplerParameter.choice(value, of: SamplerLFOShape.glitch.rawValue + 1)) ?? wave.shape }
        return wave
    }

    /// `frames` later, for the LFOs of the set. `speed`: how many frames of the sound are played for each, `length` from S to E: what an LFO without a
    /// rate follows.
    mutating func advance(_ frames: Int, _ wiring: SamplerTrackWiring.Reader, _ slots: UInt64, sampleRate: Double, speed: Double, length: Int) {
        let farthest = Double(frames) * Self.fastest, count = Double(frames)
        var next = SIMD8<Double>(), left = slots & Self.lfos
        while left != 0 {
            let index = left.trailingZeroBitCount
            left &= left - 1
            let wave = wave(index, wiring)
            phases[index] += wave.rate > 0 ? count * wave.rate / sampleRate : count * speed / Double(max(1, length))
            next[index] = values[index] + (wave.value(at: phases[index]) - values[index]).clamped(-farthest, farthest)
        }
        left = slots & Self.lfos
        while left != 0 {
            let index = left.trailingZeroBitCount
            left &= left - 1
            values[index] = next[index]
        }
    }
}
