import Foundation
import simd

/// The lines of the presets that are drawn: 0 is the front, and they go clockwise.
enum SurroundShapes {
    typealias Line = [SIMD2<Double>]

    /// `point` is given an angle in radians.
    static func curve(turns: Double = 1, count: Int = 1025, _ point: (Double) -> SIMD2<Double>) -> Line {
        (0..<count).map { point(turns * 2 * .pi * Double($0) / Double(count - 1)) }
    }

    static func even(_ line: Line, count: Int = 1025) -> SurroundTable { SurroundTable(SurroundTable.even(line, count: count)) }

    /// As large as the room, in its middle.
    static func fitted(_ line: Line) -> Line {
        let low = line.reduce(line[0]) { min($0, $1) }, high = line.reduce(line[0]) { max($0, $1) }, size = (high - low).max() / 2
        return size > 0 ? line.map { ($0 - (low + high) / 2) / size } : line
    }

    /// `step` 2: a star.
    static func polygon(_ sides: Int, step: Int = 1) -> Line {
        (0...sides).map { let angle = 2 * .pi * Double($0 * step) / Double(sides); return SIMD2(sin(angle), cos(angle)) }
    }

    /// From one place to the next, staying at each. `moving`: the part of the time that it takes to go there.
    static func hops(_ places: Line, moving: Double) -> Line {
        let each = 64, moved = Int(Double(each) * moving)
        return places.indices.flatMap { index in
            (0..<each).map { step in
                guard step >= each - moved, index + 1 < places.count else { return places[index] }
                let part = Double(step - (each - moved)) / Double(moved)
                return mix(places[index], places[index + 1], t: part * part * (3 - 2 * part))
            }
        }
    }

    /// Always the same ones, neither too close to the one before.
    static func scattered(_ count: Int) -> Line {
        var random = SplitMix(state: 7), places: Line = []
        while places.count < count {
            let place = SIMD2(random.next(in: -1...1), random.next(in: -1...1))
            if places.last.map({ distance($0, place) > 0.7 }) ?? true { places.append(place) }
        }
        return places
    }

    private struct SplitMix {
        var state: UInt64
        mutating func next(in range: ClosedRange<Double>) -> Double {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return range.lowerBound + Double((z ^ (z >> 31)) >> 11) / Double(1 << 53) * (range.upperBound - range.lowerBound)
        }
    }

    /// Goes everywhere slowly, and comes back to where it was.
    static func wander() -> Line {
        var random = SplitMix(state: 21)
        let waves = (1...9).map { index in (Double(index), (0..<4).map { _ in random.next(in: -1...1) / Double(index).squareRoot() }) }
        return curve(count: 2049) { t in
            waves.reduce(SIMD2<Double>.zero) { $0 + SIMD2($1.1[0] * sin($1.0 * t) + $1.1[1] * cos($1.0 * t), $1.1[2] * sin($1.0 * t) + $1.1[3] * cos($1.0 * t)) }
        }
    }

    /// A ball from wall to wall, back where it was after `across` returns in width and `along` in depth.
    static func bounces(across: Int, along: Int) -> Line {
        func wave(_ phase: Double) -> Double { let part = phase - phase.rounded(.down); return part < 0.5 ? 4 * part - 1 : 3 - 4 * part }
        return (0...4096).map { let time = Double($0) / 4096; return SIMD2(wave(Double(across) * time), wave(Double(along) * time + 0.2)) }
    }

    /// Hilbert's curve: all over the room without crossing itself.
    static func hilbert(order: Int) -> Line {
        let side = 1 << order
        return (0..<side * side).map { index in
            var (x, y, left, size) = (0, 0, index, 1)
            while size < side {
                let right = 1 & (left / 2), up = 1 & (left ^ right)
                if up == 0 {
                    if right == 1 { (x, y) = (size - 1 - x, size - 1 - y) }
                    (x, y) = (y, x)
                }
                (x, y, left, size) = (x + size * right, y + size * up, left / 4, size * 2)
            }
            return SIMD2(Double(x), Double(y)) * 2 / Double(side - 1) - 1
        }
    }

    /// Koch's.
    static func snowflake(_ depth: Int) -> Line {
        var line = polygon(3)
        for _ in 0..<depth {
            line = zip(line, line.dropFirst()).flatMap { a, b -> Line in
                let third = (b - a) / 3, out = SIMD2(third.x * 0.5 - third.y * 0.75.squareRoot(), third.y * 0.5 + third.x * 0.75.squareRoot())
                return [a, a + third, a + third + out, a + 2 * third]
            } + [line[0]]
        }
        return line
    }
}
