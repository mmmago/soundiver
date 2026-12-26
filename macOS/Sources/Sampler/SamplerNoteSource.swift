/// What a note is like, from 0 to 1: each note has its own. What isn't in the notes (a fader, a plugin) follows the last one.
enum SamplerNoteSource: Int, CaseIterable, Sendable {
    case velocity, key, keyInOctave, interval, pace
    case random, random2, random3, alternate, cycle4, cycle8
    case held, time, envelope, position, loopPosition
    /// How many the track plays: the same for all of them.
    case count

    var title: String {
        switch self {
        case .velocity: "Velocity"
        case .key: "Key"
        case .keyInOctave: "Key in Octave"
        case .interval: "Interval"
        case .pace: "Pace"
        case .random: "Random 1"
        case .random2: "Random 2"
        case .random3: "Random 3"
        case .alternate: "Every Other Note"
        case .cycle4: "Cycle of 4 Notes"
        case .cycle8: "Cycle of 8 Notes"
        case .held: "Key Held"
        case .time: "Note Time"
        case .envelope: "ADSR"
        case .position: "Playhead"
        case .loopPosition: "Playhead in Loop"
        case .count: "Notes Playing"
        }
    }

    /// In a row of the list, which is narrow.
    var shortTitle: String {
        switch self {
        case .keyInOctave: "Key Oct."
        case .random, .random2, .random3: "Rand. \(rawValue - Self.random.rawValue + 1)"
        case .alternate: "Alternate"
        case .cycle4: "Cycle 4"
        case .cycle8: "Cycle 8"
        case .loopPosition: "Loop Pos."
        case .count: "Notes"
        default: title
        }
    }

    var help: String {
        switch self {
        case .velocity: "How hard the key was hit"
        case .key: "Which key: from C0 to C7"
        case .keyInOctave: "Which key of its octave: from C to B"
        case .interval: "How far from the key before: halfway for the same one, an octave down at 0%, up at 100%"
        case .pace: "How long since the note before: 2 seconds at 100%"
        case .random, .random2, .random3: "By chance, another value for each note"
        case .alternate: "0%, then 100%, from one note to the next"
        case .cycle4: "One step up with each note, 4 in all"
        case .cycle8: "One step up with each note, 8 in all"
        case .held: "100% while the key is down"
        case .time: "How long the note has been playing: 4 seconds at 100%"
        case .envelope: "The envelope of the notes: attack, decay, sustain, release"
        case .position: "Where the note is, from S to E"
        case .loopPosition: "Where the note is in the loop"
        case .count: "How many notes the track plays: 8 at 100%"
        }
    }

    /// How long a note plays, and how long there is between two, for the whole way.
    static let longestTime = 4.0, longestPace = 2.0
    static let mostNotes = 8.0

    /// From 0 to 1, another one for each note and each of the three. The same for the same note.
    func chance(_ order: Int) -> Double {
        var bits = UInt64(bitPattern: Int64(order)) &* 0x9E37_79B9_7F4A_7C15 &+ UInt64(rawValue + 1) &* 0xD1B5_4A32_D192_ED03
        bits = (bits ^ (bits >> 30)) &* 0xBF58_476D_1CE4_E5B9
        bits = (bits ^ (bits >> 27)) &* 0x94D0_49BB_1331_11EB
        return Double((bits ^ (bits >> 31)) >> 11) / Double(1 << 53)
    }
}
