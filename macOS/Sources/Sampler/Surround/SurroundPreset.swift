import Foundation

/// The lines that can be chosen, from a circle to what falls and orbits.
enum SurroundPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case line, circle, ellipse, triangle, square, hexagon, star
    case infinity, heart, rose, lissajous, spirograph, butterfly, spiral
    case zigzag, hilbert, snowflake, sunflower, bounce, wander, teleport
    case pendulum, doublePendulum, spinningPendulum, triplePendulum, threeBody, comet, lorenz

    var id: Self { self }

    /// How a line goes at first.
    struct First: Equatable {
        var seconds = 4.0
        var mode = SurroundMode.loop
        var spin = 0.0
    }

    var title: String {
        switch self {
        case .line: "Side to Side"
        case .circle: "Circle"
        case .ellipse: "Ellipse"
        case .triangle: "Triangle"
        case .square: "Square"
        case .hexagon: "Hexagon"
        case .star: "Star"
        case .infinity: "Infinity"
        case .heart: "Heart"
        case .rose: "Rose"
        case .lissajous: "Lissajous"
        case .spirograph: "Spirograph"
        case .butterfly: "Butterfly"
        case .spiral: "Spiral"
        case .zigzag: "Zigzag"
        case .hilbert: "Labyrinth"
        case .snowflake: "Snowflake"
        case .sunflower: "Sunflower"
        case .bounce: "Bouncing Ball"
        case .wander: "Firefly"
        case .teleport: "Teleport"
        case .pendulum: "Pendulum"
        case .doublePendulum: "Double Pendulum"
        case .spinningPendulum: "Spinning Double Pendulum"
        case .triplePendulum: "Triple Pendulum"
        case .threeBody: "Three Bodies"
        case .comet: "Comet"
        case .lorenz: "Strange Attractor"
        }
    }

    var help: String {
        switch self {
        case .sunflower: "\(title): from the middle to the walls, a golden angle further each time"
        case .teleport: "\(title): stays somewhere, then is elsewhere"
        case .doublePendulum: "\(title): let go of from high up, it never does the same thing twice"
        case .spinningPendulum: "\(title): thrown, it goes over the top, and the whole turns around"
        case .threeBody: "\(title): three stars that chase each other along an eight. Select three sources"
        case .comet: "\(title): slow far away, fast around its sun"
        case .lorenz: "\(title): Lorenz's butterfly"
        default: title
        }
    }

    var first: First {
        switch self {
        case .line: First(seconds: 2, mode: .backAndForth)
        case .spiral, .zigzag, .sunflower: First(seconds: 6, mode: .backAndForth)
        case .hilbert: First(seconds: 12, mode: .backAndForth)
        case .infinity, .heart, .ellipse, .comet: First(seconds: 5)
        case .rose, .lissajous, .snowflake, .teleport, .threeBody: First(seconds: 8)
        case .spirograph, .butterfly, .bounce, .wander: First(seconds: 16)
        // Those that fall take the time that they'd really take.
        case .pendulum: First(seconds: SurroundPhysics.swing, spin: 0.05)
        case .doublePendulum, .triplePendulum: First(seconds: SurroundPhysics.seconds)
        case .spinningPendulum: First(seconds: SurroundPhysics.seconds, spin: 0.1)
        case .lorenz: First(seconds: 30)
        default: First()
        }
    }

    /// Made once, never let go of.
    var table: SurroundTable { Self.tables[self]! }
    private static let tables = Dictionary(uniqueKeysWithValues: allCases.map { ($0, $0.makeTable()) })

    private func makeTable() -> SurroundTable {
        typealias Shapes = SurroundShapes
        return switch self {
        case .line: SurroundTable([SIMD2(-1, 0), SIMD2(1, 0)])
        case .circle: SurroundTable(Shapes.curve { SIMD2(sin($0), cos($0)) })
        case .ellipse: Shapes.even(Shapes.curve { SIMD2(sin($0), 0.45 * cos($0)) })
        case .triangle: Shapes.even(Shapes.polygon(3))
        case .square: Shapes.even([SIMD2(-1, 1), SIMD2(1, 1), SIMD2(1, -1), SIMD2(-1, -1), SIMD2(-1, 1)])
        case .hexagon: Shapes.even(Shapes.polygon(6))
        case .star: Shapes.even(Shapes.polygon(5, step: 2))
        case .infinity: Shapes.even(Shapes.curve { SIMD2(sin($0), sin(2 * $0) / 2) })
        case .heart: Shapes.even(Shapes.fitted(Shapes.curve { t in SIMD2(16 * pow(sin(t), 3), 13 * cos(t) - 5 * cos(2 * t) - 2 * cos(3 * t) - cos(4 * t)) }))
        case .rose: Shapes.even(Shapes.curve { cos(2.5 * 2 * $0) * SIMD2(sin($0), cos($0)) })
        case .lissajous: Shapes.even(Shapes.curve { SIMD2(sin(3 * $0 + .pi / 2), sin(2 * $0)) })
        case .spirograph: Shapes.even(Shapes.fitted(Shapes.curve(turns: 3, count: 4000) { t in 5 * SIMD2(sin(t), cos(t)) + 4 * SIMD2(-sin(t * 5 / 3), cos(t * 5 / 3)) }), count: 2049)
        case .butterfly: Shapes.even(Shapes.fitted(Shapes.curve(turns: 6, count: 6000) { t in (exp(cos(t)) - 2 * cos(4 * t) - pow(sin(t / 12), 5)) * SIMD2(sin(t), cos(t)) }), count: 4097)
        case .spiral: Shapes.even(Shapes.curve(turns: 4, count: 3000) { t in t / (8 * .pi) * SIMD2(sin(t), cos(t)) })
        case .zigzag: Shapes.even((0...8).map { SIMD2($0.isMultiple(of: 2) ? -1 : 1, 1 - Double($0) / 4) })
        case .hilbert: Shapes.even(Shapes.hilbert(order: 3), count: 2049)
        case .snowflake: Shapes.even(Shapes.fitted(Shapes.snowflake(3)), count: 2049)
        case .sunflower: SurroundTable(Shapes.hops((0..<34).map { index in
            let angle = Double(index) * .pi * (3 - 5.0.squareRoot())
            return (Double(index) / 33).squareRoot() * SIMD2(sin(angle), cos(angle))
        }, moving: 0.5))
        case .bounce: SurroundTable(Shapes.bounces(across: 5, along: 4))
        case .wander: SurroundTable(Shapes.fitted(Shapes.wander()))
        case .teleport: SurroundTable(Shapes.hops(Shapes.scattered(16), moving: 0))
        case .pendulum: SurroundPhysics.pendulum([80], isSwing: true)
        case .doublePendulum: SurroundPhysics.pendulum([130, 115])
        case .spinningPendulum: SurroundPhysics.pendulum([100, 170], speeds: [6.5, 5])
        case .triplePendulum: SurroundPhysics.pendulum([120, 140, 95])
        case .threeBody: SurroundTable(Shapes.fitted(SurroundPhysics.threeBodies()))
        case .comet: SurroundTable(Shapes.fitted(SurroundPhysics.comet()))
        case .lorenz: SurroundTable(Shapes.fitted(SurroundPhysics.lorenz()), isTangled: true)
        }
    }
}
