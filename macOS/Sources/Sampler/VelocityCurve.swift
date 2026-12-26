import Foundation

/// What the sampler makes of how hard a key is hit: from one velocity to another, both from 0 to 1. Straight at first, which changes nothing.
struct VelocityCurve: Codable, Equatable, Sendable {
    /// What the softest and the hardest keys become.
    var low = 0.0
    var high = 1.0
    /// As the lines of the sampler bend: over 0, it takes a harder touch to be loud.
    var bend = 0.0

    enum Preset: String, CaseIterable, Identifiable {
        case linear = "Linear", soft = "Soft", hard = "Hard", fixed = "Fixed"

        var id: Self { self }
        var curve: VelocityCurve {
            switch self {
            case .linear: VelocityCurve()
            case .soft: VelocityCurve(bend: -2)
            case .hard: VelocityCurve(bend: 2)
            case .fixed: VelocityCurve(low: 1)
            }
        }
    }

    /// nil once it was changed by hand.
    var preset: Preset? { Preset.allCases.first { $0.curve == self } }

    private static let width = 1000
    private var line: Envelope { Envelope([Envelope.Point(frame: 0, height: low, bend: bend), Envelope.Point(frame: Self.width, height: high)]) }

    func output(_ velocity: Double) -> Double { line.height(at: velocity.clamped(0, 1) * Double(Self.width)).clamped(0, 1) }

    /// The curve goes through `output` at `velocity`. A level one can't be bent: it moves up or down.
    mutating func bend(through output: Double, at velocity: Double) {
        guard low != high else {
            low = output.clamped(0, 1)
            high = low
            return
        }
        var line = line
        line.bend(0, through: output, at: velocity * Double(Self.width))
        bend = line.points[0].bend
    }
}
