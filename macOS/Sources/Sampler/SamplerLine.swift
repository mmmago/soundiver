import Foundation

/// The lines drawn under the waveform of a track, one per tab: what each one changes along the sound, for every note.
/// Their points are in frames of the sound: a note played faster goes through them faster.
enum SamplerLine: String, CaseIterable, Identifiable, Sendable {
    case amp, pan, pitch, highPass, lowPass

    var id: Self { self }

    var title: String {
        switch self {
        case .amp: "AMP"
        case .pan: "PAN"
        case .pitch: "PITCH"
        case .highPass: "HPF"
        case .lowPass: "LPF"
        }
    }

    var help: String {
        switch self {
        case .amp: "The level along the sound, before the effects and the fader"
        case .pan: "The balance along the sound: left at the top, right at the bottom"
        case .pitch: "Semitones along the sound, added to the tuning: it plays faster or slower, like tape"
        case .highPass: "High-pass filter: what is under the line is removed (12 dB per octave)"
        case .lowPass: "Low-pass filter: what is over the line is removed (12 dB per octave)"
        }
    }

    /// Where the line is without any point: it changes nothing.
    var rest: Double {
        switch self {
        case .amp, .pan, .pitch: 0
        case .highPass: -1
        case .lowPass: 1
        }
    }

    /// What a height, from -1 (bottom) to 1 (top), means.
    func text(ofHeight height: Double) -> String {
        switch self {
        case .amp: ClipGain.text(ofHeight: height)
        case .pan: StereoPan(-height).text
        case .pitch: PitchLine.text(ofHeight: height)
        case .highPass, .lowPass: Self.text(ofFrequency: Self.frequency(ofHeight: height))
        }
    }

    /// From 20 Hz to 20 kHz, evenly in octaves.
    static func frequency(ofHeight height: Double) -> Double { 20 * pow(1000, (height + 1) / 2) }

    static func text(ofFrequency frequency: Double) -> String {
        frequency < 1000 ? "\(Int(frequency.rounded())) Hz" : (frequency / 1000).formatted(.number.precision(.fractionLength(frequency < 9950 ? 1 : 0))) + " kHz"
    }
}
