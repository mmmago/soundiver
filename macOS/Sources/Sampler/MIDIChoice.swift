/// Which devices play the sampler. One that isn't connected stays chosen until it's back.
enum MIDIChoice: Codable, Hashable, Sendable {
    case all, none, source(MIDISource)
}
