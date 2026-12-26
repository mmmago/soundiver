/// What the sampler hears from a MIDI keyboard, whatever the channel.
enum MIDIMessage: Equatable, Sendable {
    /// `level`: 1 for a key hit as hard as it can be.
    case noteOn(Int, level: Float)
    case noteOff(Int)
    /// From 0 to 1. 64 is the sustain pedal, down from the middle on.
    case controller(Int, Double)
    /// Halfway at rest.
    case bend(Double)
    case pressure(Double)
    case keyPressure(Int, Double)
    case allNotesOff

    /// From the first word of a universal packet: only MIDI 1.0's channel messages, which the port asks for.
    init?(word: UInt32) {
        guard word >> 28 == 2 else { return nil }
        let status = word >> 20 & 0xF, first = Int(word >> 8 & 0x7F), second = Int(word & 0x7F)
        switch status {
        // Many keyboards release a key with a velocity of 0.
        case 0x9: self = second == 0 ? .noteOff(first) : .noteOn(first, level: Self.level(ofVelocity: second))
        case 0x8: self = .noteOff(first)
        // All sound off, all notes off.
        case 0xB where first == 120 || first == 123: self = .allNotesOff
        // The other modes of a channel.
        case 0xB where first < 120: self = .controller(first, Double(second) / 127)
        // 14 bits, the low ones first. The middle isn't half of the most.
        case 0xE:
            let value = second << 7 | first
            self = .bend(value <= 8192 ? Double(value) / 16384 : 0.5 + Double(value - 8192) / 16382)
        case 0xD: self = .pressure(Double(first) / 127)
        case 0xA: self = .keyPressure(first, Double(second) / 127)
        default: return nil
        }
    }

    /// -12 dB halfway, as most instruments do.
    static func level(ofVelocity velocity: Int) -> Float {
        let part = Float(velocity) / 127
        return part * part
    }
}
