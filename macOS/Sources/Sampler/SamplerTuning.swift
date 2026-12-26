/// How far a track is tuned from the pitch of its sound, added up. It plays faster or slower, like tape.
struct SamplerTuning: Codable, Equatable, Sendable {
    static let octaves = -4.0...4.0, semitoneRange = -12.0...12.0, centRange = -100.0...100.0

    var octave = 0.0
    var semitones = 0.0
    var cents = 0.0

    var total: Double { octave * 12 + semitones + cents / 100 }
}
