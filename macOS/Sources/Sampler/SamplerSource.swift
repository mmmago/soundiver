import AppKit

/// What can move a control: an LFO or an ENV of the track, what its notes are like, a MIDI keyboard, how loud a track is, the mouse, or any other
/// control, by where it is.
enum SamplerSource: Codable, Hashable, Identifiable, Sendable {
    case env(Int), lfo(Int)
    /// An LFO or an ENV of another track, by its slot.
    case remote(Int, track: Int)
    case note(SamplerNoteSource)
    case midi(SamplerMIDISource)
    /// How loud a track or the master is: after its fader, or before its effects.
    case level(strip: Int), amp(strip: Int)
    /// Where a control is on its travel, moved or not. A line: where it is at the note.
    case setting(SamplerTarget)
    case mouseX, mouseY
    /// Always all the way up: the range alone says where the control is.
    case constant

    /// The LFOs then the ENVs have a slot of their own in each track. The others get one of those that are left (`SamplerPatch`).
    static let fixedCount = SamplerLFO.count + SamplerENV.count
    static let slotCount = 64

    var id: Self { self }

    /// Of an LFO or an ENV of the track.
    var slot: Int? {
        switch self {
        case .lfo(let index): index
        case .env(let index): SamplerLFO.count + index
        default: nil
        }
    }

    init(slot: Int) { self = slot < SamplerLFO.count ? .lfo(slot) : .env(slot - SamplerLFO.count) }

    /// Without the name of a track, which depends on where it is in the mixer: see `SamplerModel.title(of:)`.
    var title: String {
        switch self {
        case .lfo(let index): SamplerLFO.title(index)
        case .env(let index): SamplerENV.title(index)
        case .remote(let slot, _): Self(slot: slot).title
        case .note(let source): source.title
        case .midi(let source): source.title
        case .level: "Level"
        case .amp: "Envelope (PRE)"
        case .setting(let target):
            switch target {
            case .parameter(let parameter, _): parameter.title
            case .lfo(let index, let parameter, _): "\(SamplerLFO.title(index)) \(parameter.title)"
            case .plugin: "Plugin"
            case .source(let parameter, _): "Surround \(parameter.title)"
            }
        case .mouseX: "Mouse, Left to Right"
        case .mouseY: "Mouse, Bottom to Top"
        case .constant: "Constant"
        }
    }

    /// Of its line, and of the marks on the controls it moves.
    var color: NSColor {
        switch self {
        case .lfo(let index): SamplerLFO.color(index)
        case .env(let index): Self.envColors[index]
        case .remote(let slot, _): Self(slot: slot).color
        case .note: .systemYellow
        case .midi: .systemPurple
        case .level, .amp: .systemGreen
        case .setting: .systemBlue
        case .mouseX, .mouseY: .systemBrown
        case .constant: .systemGray
        }
    }

    /// How the marks of those that move the same control follow each other.
    var place: Int {
        switch self {
        case .lfo, .env: slot!
        case .remote(let slot, let track): 100 + track * Self.fixedCount + slot
        case .note: 300
        case .midi: 301
        case .level, .amp: 302
        case .setting: 303
        case .mouseX, .mouseY: 304
        case .constant: 305
        }
    }

    private static let envColors: [NSColor] = [
        .systemMint, .systemRed, .systemIndigo, NSColor(red: 0.76, green: 0.88, blue: 0.3, alpha: 1), NSColor(red: 0.95, green: 0.62, blue: 0.75, alpha: 1), .systemTeal,
        NSColor(red: 0.85, green: 0.74, blue: 0.55, alpha: 1), .systemGray,
    ]
}
