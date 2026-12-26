import Foundation
import simd

/// A line as the audio thread reads it: points evenly spaced in time, from its beginning to its end, in the square from -1 to 1. It never changes.
final class SurroundTable: @unchecked Sendable, Equatable, Codable {
    let points: UnsafePointer<SIMD2<Float>>
    let count: Int
    /// It ends where it begins.
    let isClosed: Bool
    /// Goes all over the room, again and again: only where the source has just been is drawn.
    let isTangled: Bool
    /// The joints of a pendulum from its pivot, one after the other, with as many points.
    let joints: [[SIMD2<Float>]]
    /// From its beginning to its end.
    let length: Double

    init(_ points: [SIMD2<Double>], isTangled: Bool = false, joints: [[SIMD2<Double>]] = []) {
        // Between two of them at least.
        let points = points.count > 1 ? points : Array(repeating: points.first ?? .zero, count: 2)
        let pointer = UnsafeMutablePointer<SIMD2<Float>>.allocate(capacity: points.count)
        for (index, point) in points.enumerated() { (pointer + index).initialize(to: SIMD2<Float>(point)) }
        self.points = UnsafePointer(pointer)
        count = points.count
        isClosed = distance(points[0], points[points.count - 1]) < 0.02
        self.isTangled = isTangled
        self.joints = joints.map { $0.map { SIMD2<Float>($0) } }
        length = zip(points, points.dropFirst()).reduce(0) { $0 + distance($1.0, $1.1) }
    }

    /// Only for those that were drawn: the others are known by their name.
    convenience init(from decoder: any Decoder) throws {
        let numbers = try decoder.singleValueContainer().decode([Double].self).prefix(16384), limit = SIMD2(repeating: 1.5)
        self.init(stride(from: 0, to: numbers.count - 1, by: 2).map { SIMD2(numbers[$0], numbers[$0 + 1]).clamped(lowerBound: -limit, upperBound: limit) })
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode((0..<count).flatMap { [points[$0].x, points[$0].y] })
    }

    deinit { UnsafeMutablePointer(mutating: points).deallocate() }

    /// How much of it is drawn behind a source at most, however fast it goes: once around the room. Of a tangled one, what is behind it when it takes the time of the laws of motion.
    var longestTrail: Double { isTangled ? Self.tangledTrail / SurroundPhysics.seconds : min(1, 2 * .pi / max(length, 0.001)) }
    /// In seconds.
    static let tangledTrail = 2.5, trail = 0.5

    static func == (a: SurroundTable, b: SurroundTable) -> Bool { a === b }

    /// The same line gone along at the same speed all the way, whatever its points are.
    static func even(_ points: [SIMD2<Double>], count: Int = 1025) -> [SIMD2<Double>] {
        var lengths = [0.0]
        for (a, b) in zip(points, points.dropFirst()) { lengths.append(lengths.last! + distance(a, b)) }
        guard let whole = lengths.last, whole > 0 else { return points }
        var next = 1
        return (0..<count).map { index in
            let aim = whole * Double(index) / Double(count - 1)
            while next < points.count - 1, lengths[next] < aim { next += 1 }
            let step = lengths[next] - lengths[next - 1]
            return mix(points[next - 1], points[next], t: step > 0 ? ((aim - lengths[next - 1]) / step).clamped(0, 1) : 0)
        }
    }

    /// Drawn by hand, in the room: its center, how large it is, and the line itself, a little smoother. One that ends near its beginning is closed. nil for a mere click.
    static func drawn(_ points: [SIMD2<Double>]) -> (center: SIMD2<Double>, size: Double, table: SurroundTable)? {
        guard points.count > 2 else { return nil }
        let length = zip(points, points.dropFirst()).reduce(0) { $0 + distance($1.0, $1.1) }
        guard length > 0.05 else { return nil }
        let isClosed = length > 0.6 && distance(points[0], points[points.count - 1]) < 0.15
        var line = even(isClosed ? points + [points[0]] : points, count: 513)
        for _ in 0..<6 {
            let old = line
            for index in 1..<line.count - 1 { line[index] = (old[index - 1] + 2 * old[index] + old[index + 1]) / 4 }
        }
        let low = line.reduce(line[0]) { min($0, $1) }, high = line.reduce(line[0]) { max($0, $1) }
        let center = (low + high) / 2, size = max(0.01, (high - low).max() / 2)
        return (center, size, SurroundTable(even(line.map { ($0 - center) / size }, count: 513)))
    }
}
