/// A part of the sampler's window, which the user puts where they want (`SamplerTile`). Each is there once at most.
enum SamplerModule: String, Codable, CodingKeyRepresentable, CaseIterable, Identifiable {
    case keys, velocity, modulations, amp, pitch, waveform, playback, lines, mixer, effects

    var id: Self { self }

    var title: String {
        switch self {
        case .keys: "Keyboard"
        case .velocity: "Velocity"
        case .modulations: "Modulations"
        case .amp: "Amp"
        case .pitch: "Pitch"
        case .waveform: "Waveform"
        case .playback: "Playback"
        case .lines: "Envelope"
        case .mixer: "Mixer"
        case .effects: "Effects"
        }
    }

    /// The waveform runs all that moves in the window: it's always there.
    var canBeHidden: Bool { self != .waveform }
}
