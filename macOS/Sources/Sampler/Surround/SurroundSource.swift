import Foundation

/// Where a source is in the room, or the line it goes along and how.
struct SurroundSource: Codable, Equatable, Sendable {
    /// Where it is at first: on the speaker that its channel is for, a mono one in the middle of the front.
    let home: SIMD2<Double>
    /// While it has no line.
    var position: SIMD2<Double>
    var path: SurroundPath?
    /// Of the line: 1 goes from wall to wall.
    var center = SIMD2<Double>.zero, size = 1.0
    /// In degrees, clockwise.
    var angle = 0.0
    /// In turns per second: the line itself turns around its center.
    var spin = 0.0
    /// From the beginning of the line to its end.
    var seconds = 4.0
    /// From -1 to 1: slower at the beginning and faster at the end, or the reverse.
    var acceleration = 0.0
    var mode = SurroundMode.loop
    var isReversed = false
    /// How far along the line it starts, from 0 to 1.
    var start = 0.0
    /// It starts again with each note of its track. Otherwise it goes on by itself.
    var startsWithNotes = true
    /// What it sends to the LFE, on the travel of a fader (`ListeningVolume`).
    var lfe = 0.0
    /// Of that, only the lows, up to this frequency in Hz (`SurroundSend`). The other speakers get all of it.
    var lfeCutoff = firstCutoff

    static let cutoffs = 30.0...300.0, firstCutoff = 80.0
    static let times = 0.1...120.0, sizes = 0.05...1.5, spins = -4.0...4.0, angles = -180.0...180.0
    /// It never stops at either end of the line.
    static let mostAcceleration = 0.95
    static let accelerations = -mostAcceleration...mostAcceleration

    init(_ side: SurroundSourceID.Side) {
        home = side.home
        position = home
    }

    var isAtHome: Bool { path == nil && position == home && lfe == 0 }

    /// Where it is, or its line: what is dragged.
    var anchor: SIMD2<Double> {
        get { path == nil ? position : center }
        set {
            let place = newValue.clamped(lowerBound: SIMD2(-1, -1), upperBound: SIMD2(1, 1))
            if path == nil { position = place } else { center = place }
        }
    }

    /// Takes a line as it goes at first. What the user has changed since the last one stays: how fast it goes compared to how it was given, how it ends, its spin.
    mutating func follow(_ new: SurroundPath) {
        let old = path?.first, first = new.first
        if path == nil { (center, size, angle, start, acceleration, isReversed) = (.zero, 1, 0, 0, 0, false) }
        seconds = (first.seconds * (old.map { seconds / $0.seconds } ?? 1)).clamped(Self.times.lowerBound, Self.times.upperBound)
        if old == nil || mode == old?.mode { mode = first.mode }
        if old == nil || spin == old?.spin { spin = first.spin }
        path = new
    }

    /// On the travel of its knob: each part of it is as many times longer.
    static func position(ofSeconds seconds: Double) -> Double { log(seconds / times.lowerBound) / log(times.upperBound / times.lowerBound) }
    static func seconds(atPosition position: Double) -> Double {
        let seconds = times.lowerBound * pow(times.upperBound / times.lowerBound, position)
        let step = seconds < 1 ? 0.01 : seconds < 10 ? 0.1 : 1
        return ((seconds / step).rounded() * step).clamped(times.lowerBound, times.upperBound)
    }

    /// Evenly in octaves.
    static func position(ofCutoff cutoff: Double) -> Double { log(cutoff / cutoffs.lowerBound) / log(cutoffs.upperBound / cutoffs.lowerBound) }
    static func cutoff(atPosition position: Double) -> Double { cutoffs.lowerBound * pow(cutoffs.upperBound / cutoffs.lowerBound, position) }

    /// Where a setting is on its travel, from 0 to 1. A line that was drawn has the place of none: a modulation that goes there leaves it.
    func position(of parameter: SurroundParameter) -> Double {
        func place(_ value: Double, in range: ClosedRange<Double>) -> Double { ((value - range.lowerBound) / (range.upperBound - range.lowerBound)).clamped(0, 1) }
        func choice<Value: Equatable>(_ value: Value, of all: [Value]) -> Double { Double(all.firstIndex(of: value) ?? 0) / Double(all.count - 1) }
        return switch parameter {
        case .x: (anchor.x + 1) / 2
        case .y: (anchor.y + 1) / 2
        case .line: choice(path.flatMap { if case .preset(let preset) = $0 { preset } else { nil } }, of: [nil] + SurroundPreset.allCases)
        case .seconds: Self.position(ofSeconds: seconds)
        case .acceleration: place(acceleration, in: Self.accelerations)
        case .spin: place(spin, in: Self.spins)
        case .start: start
        case .size: place(size, in: Self.sizes)
        case .angle: place(angle, in: Self.angles)
        case .mode: choice(mode, of: SurroundMode.allCases)
        case .reverse: isReversed ? 1 : 0
        case .notes: startsWithNotes ? 1 : 0
        case .lfe: lfe
        case .lfeCutoff: Self.position(ofCutoff: lfeCutoff)
        }
    }

    /// What was read from a file, for one of the sources of a track: within its limits.
    func limited(_ side: SurroundSourceID.Side) -> SurroundSource {
        func limit(_ value: Double, _ range: ClosedRange<Double>) -> Double { value.clamped(range.lowerBound, range.upperBound) }
        func limit(_ place: SIMD2<Double>) -> SIMD2<Double> { place.clamped(lowerBound: SIMD2(-1, -1), upperBound: SIMD2(1, 1)) }
        var result = SurroundSource(side)
        (result.position, result.center, result.path) = (limit(position), limit(center), path)
        (result.size, result.angle, result.spin) = (limit(size, Self.sizes), limit(angle, Self.angles), limit(spin, Self.spins))
        (result.seconds, result.acceleration, result.start) = (limit(seconds, Self.times), limit(acceleration, Self.accelerations), limit(start, 0...1))
        (result.mode, result.isReversed, result.startsWithNotes, result.lfe) = (mode, isReversed, startsWithNotes, limit(lfe, 0...1))
        result.lfeCutoff = limit(lfeCutoff, Self.cutoffs)
        return result
    }

    // MARK: Text

    static func text(ofSeconds seconds: Double) -> String { seconds.formatted(.number.precision(.fractionLength(seconds < 1 ? 2 : seconds < 10 ? 1 : 0))) + " s" }
    static func text(ofSpin spin: Double) -> String { abs(spin) < 0.005 ? "Off" : spin.formatted(.number.precision(.fractionLength(2))) + "/s" }
    @MainActor static func text(ofLFE lfe: Double) -> String { lfe > 0 ? SamplerAmpBlock.decibels((ListeningVolume.decibels(at: lfe) * 10).rounded() / 10 + 0) : "Off" }
}
