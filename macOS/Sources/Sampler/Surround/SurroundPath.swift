/// The line that a source goes along.
enum SurroundPath: Codable, Equatable, Sendable {
    case preset(SurroundPreset)
    /// By the user, in the room.
    case drawn(SurroundTable)

    var table: SurroundTable {
        switch self {
        case .preset(let preset): preset.table
        case .drawn(let table): table
        }
    }

    /// How it goes at first.
    var first: SurroundPreset.First {
        switch self {
        case .preset(let preset): preset.first
        case .drawn(let table): .init(seconds: 4, mode: table.isClosed ? .loop : .backAndForth)
        }
    }
}
