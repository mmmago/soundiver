import Foundation

/// A setting of a source in the room that a modulation can move, and that can move others: its value is then from 0 to 1 along its travel, as for `SamplerParameter`.
enum SurroundParameter: Int, CaseIterable, Identifiable, Sendable {
    /// Of the source, or of the center of its line.
    case x, y
    /// Which line it goes along (`SurroundMover.lines`).
    case line
    case seconds, acceleration, spin, start, size, angle
    case mode, reverse, notes
    case lfe, lfeCutoff

    var id: Self { self }

    static let count = allCases.count

    var title: String {
        switch self {
        case .x: "Left/Right"
        case .y: "Rear/Front"
        case .line: "Line"
        case .seconds: "Time"
        case .acceleration: "Accel"
        case .spin: "Spin"
        case .start: "Line Start"
        case .size: "Size"
        case .angle: "Angle"
        case .mode: "At the End"
        case .reverse: "Reverse"
        case .notes: "Notes"
        case .lfe: "LFE"
        case .lfeCutoff: "LFE Low-Pass"
        }
    }

    /// In a row of the list of modulations, which is narrow.
    var shortTitle: String {
        switch self {
        case .x: "L/R"
        case .y: "R/F"
        case .start: "Start"
        case .mode: "End"
        case .reverse: "Rev."
        case .lfeCutoff: "LFE LP"
        default: title
        }
    }

    var steps: SamplerParameter.Steps {
        switch self {
        case .line: .choices(SurroundPreset.allCases.count + 1)
        case .mode: .choices(SurroundMode.allCases.count)
        case .reverse, .notes: .choices(2)
        default: .none
        }
    }

    /// What a place on its travel means.
    @MainActor func text(at position: Double) -> String {
        func signed(_ value: Double) -> String { value.formatted(.number.sign(strategy: .always(includingZero: false)).precision(.fractionLength(0))) }
        switch self {
        case .x: return StereoPan(2 * position - 1).text
        case .y: return position == 0.5 ? "C" : "\(position < 0.5 ? "Rear" : "Front") \(abs(200 * position - 100).formatted(.number.precision(.fractionLength(0))))"
        case .line:
            let choice = SamplerParameter.choice(position, of: SurroundPreset.allCases.count + 1)
            return choice == 0 ? "Still" : SurroundPreset.allCases[choice - 1].title
        case .seconds: return SurroundSource.text(ofSeconds: SurroundSource.seconds(atPosition: position))
        case .acceleration: return signed(SamplerParameter.value(position, in: SurroundSource.accelerations) * 100) + "%"
        case .spin: return SurroundSource.text(ofSpin: SamplerParameter.value(position, in: SurroundSource.spins))
        case .start: return position.formatted(.percent.precision(.fractionLength(0)))
        case .size: return SamplerParameter.value(position, in: SurroundSource.sizes).formatted(.percent.precision(.fractionLength(0)))
        case .angle: return signed(SamplerParameter.value(position, in: SurroundSource.angles)) + "°"
        case .mode: return SurroundMode.allCases[SamplerParameter.choice(position, of: SurroundMode.allCases.count)].title
        case .reverse, .notes: return position >= 0.5 ? "On" : "Off"
        case .lfe: return SurroundSource.text(ofLFE: position)
        case .lfeCutoff: return SamplerLine.text(ofFrequency: SurroundSource.cutoff(atPosition: position))
        }
    }
}
