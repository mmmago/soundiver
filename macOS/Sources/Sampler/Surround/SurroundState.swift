/// All that the surround panel sets: the speakers, and where the sources of every track are.
struct SurroundState: Equatable, Sendable {
    /// The speakers that the user chose. nil: those that the sounds of the tracks need.
    var chosenFormat: ChannelFormat?
    /// `SurroundLayout.format(for:)`, kept up to date by `SamplerSurround`: it isn't set by the user, nor undone.
    fileprivate(set) var neededFormat = ChannelFormat.stereo
    /// The speakers there are. Set, they're chosen.
    var format: ChannelFormat {
        get { chosenFormat ?? neededFormat }
        set { chosenFormat = newValue }
    }
    private(set) var sources = SurroundSourceID.all.map { SurroundSource($0.side) }

    func needing(_ format: ChannelFormat) -> SurroundState {
        var state = self
        state.neededFormat = format
        return state
    }

    subscript(id: SurroundSourceID) -> SurroundSource {
        get { sources[id.index] }
        set { sources[id.index] = newValue }
    }

    /// The lines that were drawn, which the audio thread may be reading.
    var drawnTables: [SurroundTable] { sources.compactMap { if case .drawn(let table)? = $0.path { table } else { nil } } }
}
