/// What fills a slot of a track that isn't an LFO's or an ENV's, on the audio thread: only plain values.
enum SamplerFeed: Equatable, Sendable {
    // Each note has its own.
    case note(SamplerNoteSource), line(SamplerParameter), keyPressure
    /// How many notes the track plays.
    case count
    /// A place in `SamplerInputs`.
    case input(Int)
    case level(strip: Int), amp(strip: Int)
    case remote(Int, track: Int)
    case setting(SamplerParameter, strip: Int), lfoSetting(Int, SamplerParameter, strip: Int)
    /// The setting of a plugin that is moved, by its place in `SamplerWiring`.
    case plugin(Int)
    /// A source in the room, by its place among them, and where it's set.
    case source(SurroundParameter, Int, own: Double)
    case constant

    /// Only while something plays.
    var isOfNotes: Bool {
        switch self {
        case .note, .line, .keyPressure: true
        default: false
        }
    }

    /// One control that moves another, which may move the first: each goes only half of the way at a time, or they'd swap their places for ever.
    var isSmoothed: Bool {
        switch self {
        case .setting, .lfoSetting, .plugin, .remote, .source: true
        default: false
        }
    }
}
