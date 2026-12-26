import Foundation
import simd

/// A source as it's worked out, on the audio thread and for the drawing: only plain values. Whoever makes it keeps the line alive.
struct SurroundMover: Sendable {
    /// How far a source is: how many times along its line, and how much the line has turned.
    struct Clock: Equatable, Sendable { var cycles = 0.0, turns = 0.0 }

    /// Where it is, or the center of its line.
    private(set) var place = SIMD2<Double>(0, 1)
    private nonisolated(unsafe) var points: UnsafePointer<SIMD2<Float>>?
    private var last = 0
    private var size = 1.0, angle = 0.0, spin = 0.0, seconds = 1.0, acceleration = 0.0, start = 0.0
    private var mode = SurroundMode.loop
    private var isReversed = false
    private(set) var startsWithNotes = true
    private(set) var lfe: Float = 0, lfeCutoff = SurroundSource.firstCutoff
    private(set) var isAtHome = true
    /// The line drawn by hand for it, if any.
    private nonisolated(unsafe) var drawn: UnsafePointer<SIMD2<Float>>?
    private var drawnLast = 0
    /// Where it is without a line, and the center of its line: a modulation may give it one.
    private var still = SIMD2<Double>(0, 1), center = SIMD2<Double>.zero
    private var isAcrossMoved = false, isAlongMoved = false

    /// The lines that can be chosen, for the audio thread: made once, never let go of. The first one is none: the source keeps the line that was drawn for it, or stays still.
    private nonisolated(unsafe) static let lines: UnsafePointer<(points: UnsafePointer<SIMD2<Float>>?, last: Int)> = {
        let tables = SurroundPreset.allCases.map(\.table)
        let lines = UnsafeMutablePointer<(points: UnsafePointer<SIMD2<Float>>?, last: Int)>.allocate(capacity: tables.count + 1)
        lines.initialize(to: (nil, 0))
        for (index, table) in tables.enumerated() { (lines + index + 1).initialize(to: (table.points, table.count - 1)) }
        return UnsafePointer(lines)
    }()
    private static let lineCount = SurroundPreset.allCases.count + 1
    /// Before the audio thread needs them.
    static func prepareLines() { _ = (lines, lineCount) }

    init() {}

    init(_ source: SurroundSource) {
        (place, still, center) = (source.anchor, source.position, source.center)
        if let table = source.path?.table { (points, last) = (table.points, table.count - 1) }
        if case .drawn? = source.path { (drawn, drawnLast) = (points, last) }
        (size, angle, spin, seconds) = (source.size, source.angle / 360, source.spin, source.seconds)
        (acceleration, start, mode, isReversed) = (source.acceleration, source.start, source.mode, source.isReversed)
        startsWithNotes = source.startsWithNotes
        (lfe, lfeCutoff) = (Float(ListeningVolume.level(at: source.lfe)), source.lfeCutoff)
        isAtHome = source.isAtHome
    }

    var isMoving: Bool { points != nil }

    /// A modulation brings one of its settings to a place on its travel, from 0 to 1. Also on the audio thread.
    mutating func move(_ parameter: SurroundParameter, to position: Double) {
        isAtHome = false
        switch parameter {
        case .x: (place.x, isAcrossMoved) = (2 * position - 1, true)
        case .y: (place.y, isAlongMoved) = (2 * position - 1, true)
        case .line:
            let line = SamplerParameter.choice(position, of: Self.lineCount)
            (points, last) = line == 0 ? (drawn, drawnLast) : Self.lines[line]
            let anchor = points == nil ? still : center
            if !isAcrossMoved { place.x = anchor.x }
            if !isAlongMoved { place.y = anchor.y }
        // Not rounded as the knob is: nothing steps.
        case .seconds: seconds = SurroundSource.times.lowerBound * pow(SurroundSource.times.upperBound / SurroundSource.times.lowerBound, position)
        case .acceleration: acceleration = SamplerParameter.value(position, in: SurroundSource.accelerations)
        case .spin: spin = SamplerParameter.value(position, in: SurroundSource.spins)
        case .start: start = position
        case .size: size = SamplerParameter.value(position, in: SurroundSource.sizes)
        case .angle: angle = SamplerParameter.value(position, in: SurroundSource.angles) / 360
        case .mode: mode = SurroundMode.at(position)
        case .reverse: isReversed = position >= 0.5
        case .notes: startsWithNotes = position >= 0.5
        case .lfe: lfe = Float(ListeningVolume.level(at: position))
        case .lfeCutoff: lfeCutoff = SurroundSource.cutoff(atPosition: position)
        }
    }

    /// The clock as it was that long ago, for what is drawn behind the source.
    func clock(_ elapsed: Double, before clock: Clock) -> Clock { Clock(cycles: clock.cycles - elapsed / seconds, turns: clock.turns - elapsed * spin) }

    /// How long ago what is drawn behind it began, in seconds, and in how many steps. Fast, it would go over the same places again and again, a tangle of straight lines:
    /// it's never longer than a part of the line, nor than a turn of it.
    func trail(along table: SurroundTable) -> (seconds: Double, steps: Int) {
        let longest = table.isTangled ? SurroundTable.tangledTrail : SurroundTable.trail
        let length = min(longest, table.longestTrail * seconds, 1 / max(abs(spin), 0.001))
        // Close enough for its corners and its curves.
        let way = size * (length / seconds * table.length + length * abs(spin) * 2 * .pi)
        return (length, Int((way / 0.02).clamped(160, 960)))
    }

    /// It has come to the end of its line, once.
    func isOver(_ clock: Clock) -> Bool { mode == .once && clock.cycles + start >= 1 }

    func advance(_ clock: inout Clock, by elapsed: Double) {
        guard !isOver(clock) else { return }
        clock.cycles += elapsed / seconds
        clock.turns += elapsed * spin
        // A line back and forth takes two. Far from the start, where what came before isn't drawn.
        if mode != .once, clock.cycles > 2000 { clock.cycles -= 1000 }
        if abs(clock.turns) > 1000 { clock.turns = clock.turns.truncatingRemainder(dividingBy: 1) }
    }

    /// How far along the line, from its beginning to its end.
    func progress(at clock: Clock) -> Double {
        let cycles = clock.cycles + start
        var progress = 0.0
        switch mode {
        case .once: progress = min(1, max(0, cycles))
        case .loop: progress = cycles - cycles.rounded(.down)
        case .backAndForth:
            progress = cycles - 2 * (cycles / 2).rounded(.down)
            if progress > 1 { progress = 2 - progress }
        }
        progress += acceleration * progress * (progress - 1)
        return isReversed ? 1 - progress : progress
    }

    /// A point of the line in the room.
    func place(of point: SIMD2<Double>, at clock: Clock) -> SIMD2<Double> {
        let turn = (angle + clock.turns) * 2 * .pi, (sine, cosine) = (sin(turn), cos(turn))
        return place + size * SIMD2(point.x * cosine + point.y * sine, point.y * cosine - point.x * sine)
    }

    /// Within the walls.
    func place(at clock: Clock) -> SIMD2<Double> {
        guard let points else { return place }
        let position = progress(at: clock).clamped(0, 1) * Double(last), index = min(Int(position), last - 1), part = Float(position - Double(index))
        let point = points[index] + (points[index + 1] - points[index]) * part
        return place(of: SIMD2<Double>(point), at: clock).clamped(lowerBound: SIMD2(-1, -1), upperBound: SIMD2(1, 1))
    }
}
