import Foundation

/// What an LFO draws in each of its cycles, from 0 to 1. Always the same from one note to the next, the random ones too: what is heard is what
/// is shown.
enum SamplerLFOShape: Int, CaseIterable, Identifiable, Sendable {
    case saw, sawDown, triangle, sine, square, pulse
    case stairs, sharkFin, bounce, heartbeat, wobble
    case random, drift, glitch

    var id: Self { self }

    /// How menus show them.
    static let sections: [[SamplerLFOShape]] = [[.saw, .sawDown, .triangle, .sine, .square, .pulse], [.stairs, .sharkFin, .bounce, .heartbeat, .wobble], [.random, .drift, .glitch]]

    var title: String {
        switch self {
        case .saw: "Saw"
        case .sawDown: "Saw Down"
        case .triangle: "Triangle"
        case .sine: "Sine"
        case .square: "Square"
        case .pulse: "Pulse"
        case .stairs: "Stairs"
        case .sharkFin: "Shark Fin"
        case .bounce: "Bounce"
        case .heartbeat: "Heartbeat"
        case .wobble: "Wobble"
        case .random: "Random"
        case .drift: "Drift"
        case .glitch: "Glitch"
        }
    }

    /// No cycle is like the one before.
    var isRandom: Bool { self == .random || self == .drift || self == .glitch }

    /// How many values the random ones take in a cycle.
    private static let steps = 8.0

    /// `phase` in cycles since the start. `seed`: another one for each LFO, so that two random ones differ. Also read on the audio thread.
    func level(at phase: Double, seed: Int) -> Double {
        let time = phase - phase.rounded(.down)
        switch self {
        case .saw: return time
        case .sawDown: return 1 - time
        case .triangle: return 1 - abs(2 * time - 1)
        case .sine: return 0.5 + 0.5 * sin(2 * .pi * time)
        case .square: return time < 0.5 ? 1 : 0
        case .pulse: return time < 0.15 ? 1 : 0
        case .stairs: return (time * 8).rounded(.down) / 7
        // It fills, then empties.
        case .sharkFin: return time < 0.5 ? (1 - exp(-10 * time)) / (1 - exp(-5)) : (exp(-10 * (time - 0.5)) - exp(-5)) / (1 - exp(-5))
        // A ball that falls lower each time.
        case .bounce:
            var start = 0.0, length = 0.4, height = 1.0
            while start + length < time, length > 0.03 {
                start += length
                length *= 0.625
                height *= 0.55
            }
            let place = ((time - start) / length).clamped(0, 1)
            return 4 * place * (1 - place) * height
        case .heartbeat:
            func beat(_ center: Double, _ width: Double) -> Double { exp(-pow((time - center) / width, 2)) }
            return min(1, beat(0.12, 0.04) + 0.6 * beat(0.32, 0.06))
        // Faster and faster: 6 waves in the cycle.
        case .wobble: return 0.5 - 0.5 * cos(2 * .pi * 6 * time * time)
        case .random: return Self.noise((phase * Self.steps).rounded(.down), seed)
        case .drift:
            let place = phase * Self.steps, step = place.rounded(.down), between = place - step
            let from = Self.noise(step, seed), to = Self.noise(step + 1, seed)
            return from + (to - from) * between * between * (3 - 2 * between)
        // Silence, a value held, or a stutter.
        case .glitch:
            let step = (phase * 2 * Self.steps).rounded(.down), kind = Self.noise(step, seed)
            if kind < 0.4 { return 0 }
            if kind < 0.7 { return Self.noise(step, seed &+ 1000) }
            let stutter = phase * 8 * Self.steps
            return stutter - stutter.rounded(.down) < 0.5 ? 1 : 0
        }
    }

    /// From 0 to 1, the same for the same step.
    private static func noise(_ step: Double, _ seed: Int) -> Double {
        var bits = UInt64(bitPattern: Int64(step)) &+ UInt64(bitPattern: Int64(seed &+ 1)) &* 0x9E37_79B9_7F4A_7C15
        bits = (bits ^ (bits >> 30)) &* 0xBF58_476D_1CE4_E5B9
        bits = (bits ^ (bits >> 27)) &* 0x94D0_49BB_1331_11EB
        return Double((bits ^ (bits >> 31)) >> 11) / Double(1 << 53)
    }
}
