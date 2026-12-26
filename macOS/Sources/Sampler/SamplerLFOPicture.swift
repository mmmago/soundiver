/// Where an LFO really is along the sound, for its drawing: at the last note played, or in silence, where it has gone by itself.
struct SamplerLFOPicture: Equatable, Sendable {
    /// Where it is in its cycles at the very start of the sound, and how many of them go by with each frame of it, as it goes now. A loop, a rate that is
    /// turned or another key move them: what is drawn at the playhead is always what is heard.
    var origin = 0.0, pace = 0.0
    /// The frame it's at.
    var position = 0.0
    /// Where it is there, between the two ends of its range.
    var value = 0.0
    /// As the others move it.
    var shape = SamplerLFOShape.saw
    var low = 0.0, high = 1.0

    /// `phase`: in cycles, at `position`. `value`: what it gives.
    init(phase: Double, pace: Double, position: Double, value: Double, wave: SamplerLFO.Wave) {
        origin = phase - position * pace
        self.pace = pace
        self.position = position
        self.value = wave.level(of: value)
        (shape, low, high) = (wave.shape, wave.low, wave.high)
    }

    /// Without any note, it goes around from S to E, as many whole cycles as there is room for. nil when there isn't for one.
    init?(phase: Double, pace: Double, region: SampleRegion, value: Double, wave: SamplerLFO.Wave) {
        let cycles = (Double(region.length) * pace + 1e-6).rounded(.down)
        guard cycles >= 1 else { return nil }
        self.init(phase: phase, pace: pace, position: Double(region.start) + phase.truncatingRemainder(dividingBy: cycles) / pace, value: value, wave: wave)
    }

    // MARK: Between the threads

    static let fields = 7

    subscript(field: Int) -> UInt64 {
        switch field {
        case 0: origin.bitPattern
        case 1: pace.bitPattern
        case 2: position.bitPattern
        case 3: value.bitPattern
        case 4: UInt64(shape.rawValue)
        case 5: low.bitPattern
        default: high.bitPattern
        }
    }

    init(_ field: (Int) -> UInt64) {
        func number(_ index: Int) -> Double { Double(bitPattern: field(index)) }
        (origin, pace, position, value) = (number(0), number(1), number(2), number(3))
        shape = SamplerLFOShape(rawValue: Int(field(4))) ?? .saw
        (low, high) = (number(5), number(6))
    }
}
