/// How several portions of one sound are laid out on the track.
enum PortionPlacement: String, CaseIterable, Identifiable {
    case attached, originalSpacing

    var id: Self { self }

    var title: String {
        switch self {
        case .attached: "Next to each other"
        case .originalSpacing: "Spaced as in the original file"
        }
    }

    var explanation: String {
        switch self {
        case .attached: "Each clip starts where the one before it ends."
        case .originalSpacing: "What's between the portions stays empty on the track."
        }
    }
}
