/// What a program changes in a part of a file: the pitch slider's pitch, and the speed change.
struct PitchChange: Hashable, Sendable {
    var semitones = 0.0
    /// How much faster it plays, its pitch apart (`SpeedChange.ratio`): the result is that much shorter.
    var speed = 1.0
}
