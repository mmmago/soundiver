import Foundation

/// What a MIDI keyboard sends besides its notes, whatever the channel.
enum SamplerMIDISource: Codable, Hashable, Sendable {
    /// Halfway at rest.
    case bend
    /// Of the whole keyboard, or of each key.
    case pressure, keyPressure
    case controller(Int)

    /// Those that have a name, in the order of the list.
    static let named: [SamplerMIDISource] = [.bend, .controller(1), .pressure, .keyPressure, .controller(64), .controller(66), .controller(67), .controller(11), .controller(2), .controller(4), .controller(7),
                                             .controller(10), .controller(8), .controller(74), .controller(71), .controller(5), .controller(65), .controller(68), .controller(69)]

    private static let names: [Int: String] = [1: "Mod Wheel", 2: "Breath", 4: "Foot Pedal", 5: "Portamento Time", 7: "MIDI Volume", 8: "MIDI Balance", 10: "MIDI Pan", 11: "Expression", 64: "Sustain Pedal", 65: "Portamento Pedal",
                                               66: "Sostenuto Pedal", 67: "Soft Pedal", 68: "Legato Pedal", 69: "Hold Pedal", 71: "Resonance", 74: "Brightness"]

    var title: String {
        switch self {
        case .bend: "Pitch Bend"
        case .pressure: "Aftertouch"
        case .keyPressure: "Aftertouch of Each Key"
        case .controller(let number): Self.names[number].map { "\($0) (CC \(number))" } ?? "CC \(number)"
        }
    }

    var shortTitle: String {
        switch self {
        case .bend: "Bend"
        case .pressure: "Touch"
        case .keyPressure: "Key Touch"
        case .controller(1): "Wheel"
        case .controller(64): "Sustain"
        case .controller(66): "Sostenuto"
        case .controller(67): "Soft"
        case .controller(let number): Self.names[number]?.replacingOccurrences(of: "MIDI ", with: "") ?? "CC \(number)"
        }
    }
}
