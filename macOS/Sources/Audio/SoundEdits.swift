import Foundation

/// What ⌘Z and ⇧⌘Z bring back: the lines drawn over the waveform, the gain, the pitch and speed, the pan and width, and the listening
/// volume. A step only gives back what it changed (`moving(from:to:)`), so that undoing a line doesn't touch a gain set since.
struct SoundEdits: Equatable, Sendable {
    var clipGain = ClipGain()
    var pitchLine = PitchLine()
    var gain = 0.0
    var semitones = 0.0
    var speedChange = SpeedChange()
    var pan = StereoPan()
    var width = StereoWidth()
    var volume = ListeningVolume.unity

    /// The same, with what differs between `from` and `to` as it is in `to`.
    func moving(from: SoundEdits, to: SoundEdits) -> SoundEdits {
        var result = self
        func take<Value: Equatable>(_ field: WritableKeyPath<SoundEdits, Value>) {
            if from[keyPath: field] != to[keyPath: field] { result[keyPath: field] = to[keyPath: field] }
        }
        take(\.clipGain)
        take(\.pitchLine)
        take(\.gain)
        take(\.semitones)
        take(\.speedChange)
        take(\.pan)
        take(\.width)
        take(\.volume)
        return result
    }
}
