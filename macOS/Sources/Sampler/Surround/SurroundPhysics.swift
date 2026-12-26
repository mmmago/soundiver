import Foundation
import simd

/// The lines of what falls and orbits, worked out once from the laws of motion, with gravity to the back of the room.
enum SurroundPhysics {
    typealias Line = [SIMD2<Double>]

    /// How long the pendulums fall for, and how much of it, at the end, brings them back to where they were.
    static let seconds = 30.0
    private static let closing = 3.0
    private static let gravity = 9.81
    /// A swing of the simple one, there and back, let go of at 80°, with a rod of 1 m.
    static let swing = 2.2925

    /// Rods of the same length with the same weight at the end of each, one hanging from the other. In degrees from the bottom, and in radians per second. `isSwing`: only once
    /// there and back, for one that repeats itself.
    static func pendulum(_ degrees: [Double], speeds: [Double]? = nil, isSwing: Bool = false) -> SurroundTable {
        let count = degrees.count, length = isSwing ? swing : seconds, before = isSwing ? 0 : closing, rate = 480.0, kept = 4
        let step = 1 / rate, first = (degrees.map { $0 * .pi / 180 }, speeds ?? .init(repeating: 0, count: count))
        func fall(_ state: (angles: [Double], speeds: [Double]), by step: Double) -> (angles: [Double], speeds: [Double]) {
            func moved(_ slope: (angles: [Double], speeds: [Double]), _ step: Double) -> (angles: [Double], speeds: [Double]) {
                (zip(state.angles, slope.angles).map { $0 + $1 * step }, zip(state.speeds, slope.speeds).map { $0 + $1 * step })
            }
            func slope(_ state: (angles: [Double], speeds: [Double])) -> (angles: [Double], speeds: [Double]) { (state.speeds, accelerations(state.angles, state.speeds)) }
            let a = slope(state), b = slope(moved(a, step / 2)), c = slope(moved(b, step / 2)), d = slope(moved(c, step))
            func sum(_ path: KeyPath<(angles: [Double], speeds: [Double]), [Double]>, _ index: Int) -> Double { a[keyPath: path][index] + 2 * b[keyPath: path][index] + 2 * c[keyPath: path][index] + d[keyPath: path][index] }
            return (state.angles.indices.map { state.angles[$0] + step / 6 * sum(\.angles, $0) }, state.speeds.indices.map { state.speeds[$0] + step / 6 * sum(\.speeds, $0) })
        }
        // Forward from there, and what came before it, which the end turns into: the loop has no seam.
        let steps = Int((length * rate).rounded()), samples = isSwing ? 1025 : steps / kept + 1
        var after = [first.0], state: (angles: [Double], speeds: [Double]) = first
        let fine = isSwing ? length / Double(samples - 1) / Double(kept) : step
        for _ in 1..<samples {
            for _ in 0..<kept { state = fall(state, by: fine) }
            after.append(state.angles)
        }
        if before > 0 {
            let closed = Int(before * rate) / kept
            var earlier: [[Double]] = []
            state = first
            for _ in 0...closed {
                earlier.append(state.angles)
                for _ in 0..<kept { state = fall(state, by: -step) }
            }
            for rod in 0..<count {
                // The shortest way around, chosen once for all of it: halfway through, where both count as much.
                let away = earlier[closed / 2][rod] - after[samples - 1 - closed / 2][rod]
                let turns = (away / (2 * .pi)).rounded() * 2 * .pi
                for index in 0...closed {
                    let place = samples - 1 - index, part = Double(index) / Double(closed), weight = 1 - part * part * (3 - 2 * part)
                    after[place][rod] += (earlier[index][rod] - turns - after[place][rod]) * weight
                }
            }
        }
        var joints = [Line](repeating: [], count: count)
        for angles in after {
            var place = SIMD2<Double>.zero
            for (rod, angle) in angles.enumerated() {
                place += SIMD2(sin(angle), -cos(angle)) / Double(count)
                joints[rod].append(place)
            }
        }
        return SurroundTable(joints[count - 1], isTangled: !isSwing, joints: joints)
    }

    /// Of each rod, from Lagrange's equations: the sum over the rods of what they carry together.
    private static func accelerations(_ angles: [Double], _ speeds: [Double]) -> [Double] {
        let count = angles.count
        var rows = (0..<count).map { row in
            var sum = -gravity * Double(count - row) * sin(angles[row])
            var line = (0..<count).map { other -> Double in
                let carried = Double(count - max(row, other))
                sum -= carried * sin(angles[row] - angles[other]) * speeds[other] * speeds[other]
                return carried * cos(angles[row] - angles[other])
            }
            line.append(sum)
            return line
        }
        for pivot in 0..<count {
            for row in pivot + 1..<count {
                let part = rows[row][pivot] / rows[pivot][pivot]
                for column in pivot...count { rows[row][column] -= part * rows[pivot][column] }
            }
        }
        var result = [Double](repeating: 0, count: count)
        for row in (0..<count).reversed() {
            result[row] = (rows[row][count] - (row + 1..<count).reduce(0) { $0 + rows[row][$1] * result[$1] }) / rows[row][row]
        }
        return result
    }

    /// The eight that three equal stars follow, a third of the way apart (Moore, then Chenciner and Montgomery). One turn of the first.
    static func threeBodies() -> Line {
        let period = 6.32591398, count = 2048, step = period / Double(count * 4)
        var places = [SIMD2(0.97000436, -0.24308753), SIMD2(-0.97000436, 0.24308753), .zero]
        let last = SIMD2(-0.93240737, -0.86473146)
        var speeds = [-last / 2, -last / 2, last]
        func pulls() -> [SIMD2<Double>] {
            (0..<3).map { star in
                (0..<3).reduce(SIMD2<Double>.zero) { sum, other in
                    guard other != star else { return sum }
                    let way = places[other] - places[star]
                    return sum + way / pow(length(way), 3)
                }
            }
        }
        var line = [places[0]], pull = pulls()
        for _ in 0..<count {
            for _ in 0..<4 {
                for star in 0..<3 { places[star] += step * speeds[star] + step * step / 2 * pull[star] }
                let new = pulls()
                for star in 0..<3 { speeds[star] += step / 2 * (pull[star] + new[star]) }
                pull = new
            }
            line.append(places[0])
        }
        line[count] = line[0]
        return line
    }

    /// Kepler's: the same area in the same time.
    static func comet() -> Line {
        let stretch = 0.8
        return (0...2048).map { index in
            let time = 2 * .pi * Double(index) / 2048
            var angle = time
            for _ in 0..<50 { angle -= (angle - stretch * sin(angle) - time) / (1 - stretch * cos(angle)) }
            return SIMD2((1 - stretch * stretch).squareRoot() * sin(angle), cos(angle) - stretch)
        }
    }

    /// Lorenz's, seen from its side. What came before the beginning brings the end back to it.
    static func lorenz() -> Line {
        func slope(_ p: SIMD3<Double>) -> SIMD3<Double> { SIMD3(10 * (p.y - p.x), p.x * (28 - p.z) - p.y, p.x * p.y - 8 / 3 * p.z) }
        var place = SIMD3(1.0, 1, 1), all: Line = []
        let step = 0.004, closed = 480, count = 8192
        for index in 0..<4000 + closed + count + 1 {
            let a = slope(place), b = slope(place + step / 2 * a), c = slope(place + step / 2 * b), d = slope(place + step * c)
            place += step / 6 * (a + 2 * b + 2 * c + d)
            if index >= 4000 { all.append(SIMD2(place.x, place.z)) }
        }
        return (0...count).map { index in
            let part = max(0, Double(index - (count - closed)) / Double(closed))
            guard part > 0 else { return all[closed + index] }
            return mix(all[closed + index], all[index - (count - closed)], t: part * part * (3 - 2 * part))
        }
    }
}
