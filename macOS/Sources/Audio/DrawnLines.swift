/// The lines drawn over the waveform, together: what one step of ⌘Z brings back.
struct DrawnLines: Equatable, Sendable {
    var clipGain = ClipGain()
    var pitch = PitchLine()
}
