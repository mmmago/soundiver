import Foundation

/// What an LFO is wired to: a control of the sampler, or a parameter of one of its plugins. `strip` is a track, or the master.
enum SamplerTarget: Codable, Hashable, Sendable {
    case parameter(SamplerParameter, strip: Int)
    /// `lfo`: the number of another one of the same track.
    case lfo(Int, SamplerParameter, strip: Int)
    case plugin(slot: UUID, strip: Int, parameter: UInt64)
    /// A source in the room. `.mono`: the whole track, all the channels of its sound alike (`SamplerPatch`).
    case source(SurroundParameter, SurroundSourceID)

    var strip: Int {
        switch self {
        case .parameter(_, let strip), .lfo(_, _, let strip), .plugin(_, let strip, _): strip
        case .source(_, let source): source.track
        }
    }
}
