/// A source in the room: a track whose sound has one channel, or one of the channels of a track that has more. Each track has all of them, and keeps where they are when another
/// sound takes its place, as it does its fader.
struct SurroundSourceID: Codable, Hashable, Sendable {
    /// The speaker that the channel is for. The LFE isn't in the room. New ones go at the end: the presets have them in this order.
    enum Side: Int, CaseIterable, Sendable { case mono, left, right, center, leftSide, rightSide, leftSurround, rightSurround, centerSurround }

    let track: Int
    let side: Side

    static let count = SamplerRenderer.trackCount * Side.count
    static let all = (0..<SamplerRenderer.trackCount).flatMap { track in Side.allCases.map { SurroundSourceID(track: track, side: $0) } }

    /// Its place among all of them.
    var index: Int { track * Side.count + side.rawValue }
}

extension SurroundSourceID.Side {
    static let count = allCases.count

    /// nil for the LFE, and for the speakers that 7.1 doesn't have. The surrounds of 5.1 are in the corners, as the rear ones of 7.1.
    init?(_ speaker: Speaker) {
        switch speaker {
        case .mono: self = .mono
        case .left: self = .left
        case .right: self = .right
        case .center: self = .center
        case .leftSideSurround: self = .leftSide
        case .rightSideSurround: self = .rightSide
        case .leftSurround, .leftRearSurround: self = .leftSurround
        case .rightSurround, .rightRearSurround: self = .rightSurround
        case .centerSurround: self = .centerSurround
        default: return nil
        }
    }

    /// The usual one there. A sound says which it has, see `SampleData.speaker(of:)`.
    var speaker: Speaker {
        switch self {
        case .mono: .mono
        case .left: .left
        case .right: .right
        case .center: .center
        case .leftSide: .leftSideSurround
        case .rightSide: .rightSideSurround
        case .leftSurround: .leftSurround
        case .rightSurround: .rightSurround
        case .centerSurround: .centerSurround
        }
    }

    /// On its speaker.
    var home: SIMD2<Double> { SurroundLayout.place(of: speaker) ?? SIMD2(0, 1) }

    /// Its place around the room, clockwise from behind, so that the front is in the middle.
    var turn: Int {
        switch self {
        case .leftSurround: 0
        case .leftSide: 1
        case .left: 2
        case .mono, .center: 3
        case .right: 4
        case .rightSide: 5
        case .rightSurround: 6
        case .centerSurround: 7
        }
    }
}
