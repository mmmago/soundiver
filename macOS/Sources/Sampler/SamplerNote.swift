import Foundation

/// A key that was pressed: what never changes in its note, on the audio thread.
struct SamplerNote {
    var key = SamplerRenderer.rootNote
    /// The higher, the later, whatever the track.
    var order = 0
    /// How many the track had before it.
    var index = 0
    /// How hard it was hit: 1 is full level.
    var velocity: Float = 1
    /// The key before, on the same track, and how long ago, in seconds.
    var previous: Int?
    var pace = Double.infinity
    /// It starts as the key goes up ("REL. TRIG."): nothing will end it but its sound, played once.
    var isOnRelease = false

    /// nil for what changes while it plays.
    func value(of source: SamplerNoteSource) -> Double? {
        switch source {
        // As it was played: the level is its square.
        case .velocity: Double(max(0, velocity)).squareRoot().clamped(0, 1)
        case .key: (Double(key - PianoLayout.notes.lowerBound) / Double(PianoLayout.notes.count - 1)).clamped(0, 1)
        case .keyInOctave: Double(key % 12) / 11
        case .interval: (0.5 + Double(key - (previous ?? key)) / 24).clamped(0, 1)
        case .pace: (pace / SamplerNoteSource.longestPace).clamped(0, 1)
        case .random, .random2, .random3: source.chance(order)
        case .alternate: Double(index % 2)
        case .cycle4: Double(index % 4) / 3
        case .cycle8: Double(index % 8) / 7
        case .held, .time, .envelope, .position, .loopPosition, .count: nil
        }
    }

    /// As the note starts, at a frame of the sound: S by default.
    func firstValue(of feed: SamplerFeed, _ track: SamplerRenderer.Track, at start: Int? = nil) -> Double {
        switch feed {
        case .note(let source): value(of: source) ?? (source == .held ? 1 : 0)
        case .line(let parameter): SamplerVoice.linePosition(parameter, track.lines, at: Double(start ?? track.region.start))
        default: 0
        }
    }
}
