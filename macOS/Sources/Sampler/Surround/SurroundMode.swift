/// What a source does at the end of its line.
enum SurroundMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case once, loop, backAndForth

    var id: Self { self }

    /// Of three parts of a travel. Without any array: also on the audio thread.
    static func at(_ position: Double) -> SurroundMode {
        switch SamplerParameter.choice(position, of: 3) {
        case 0: .once
        case 1: .loop
        default: .backAndForth
        }
    }

    var title: String {
        switch self {
        case .once: "Once"
        case .loop: "Loop"
        case .backAndForth: "Back & Forth"
        }
    }

    var symbol: String {
        switch self {
        case .once: "arrow.right.to.line"
        case .loop: "repeat"
        case .backAndForth: "arrow.left.arrow.right"
        }
    }
}
