import Foundation

/// The pitch line over the waveform, dotted: semitones added to the pitch slider's along the sound. Heard and spotted, with "Keep length"
/// through Time Pitch, without it like tape (the sound speeds up and slows down). Never written in the file; back to none with each sound.
/// Its height is a place on the line: 0 is the middle (no change), 1 the top (+24 semitones), -1 the bottom (-24), evenly in between.
struct PitchLine: Equatable, Sendable {
    typealias Point = Envelope.Point

    var envelope: Envelope

    /// The top of the line, in semitones: as far as the pitch slider goes.
    static let maximum = 24.0

    init(_ points: [Point] = []) { envelope = Envelope(points) }
    init(_ envelope: Envelope) { self.envelope = envelope }

    var points: [Point] { envelope.points }
    var isEmpty: Bool { envelope.isEmpty }

    static func semitones(ofHeight height: Double) -> Double { height * maximum }
    static func height(ofSemitones semitones: Double) -> Double { (semitones / maximum).clamped(-1, 1) }

    /// "+3.5 st", "-12.0 st".
    static func text(ofHeight height: Double) -> String {
        semitones(ofHeight: height).formatted(.number.sign(strategy: .always(includingZero: false)).precision(.fractionLength(1))) + " st"
    }

    /// What the line adds at `frame` of the file.
    func semitones(at frame: Double) -> Double { Self.semitones(ofHeight: envelope.height(at: frame)) }

    func shifted(by frames: Int) -> PitchLine { PitchLine(envelope.shifted(by: frames)) }
    func scaled(by ratio: Double) -> PitchLine { PitchLine(envelope.scaled(by: ratio)) }
}
