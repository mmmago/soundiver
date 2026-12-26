/// A keyboard, or anything else that sends MIDI to the Mac. Its name may change, not its id.
struct MIDISource: Identifiable, Codable, Hashable, Sendable {
    let id: Int32
    let name: String

    static func == (a: MIDISource, b: MIDISource) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}
