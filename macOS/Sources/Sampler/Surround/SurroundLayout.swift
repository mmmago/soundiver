import Foundation
import simd

/// The speakers of the sampler's output in the room seen from above, a square: the front ones along its top, the side ones in the middle of its sides, the rear ones along
/// its bottom. From -1 to 1, right and front being positive, as in Pro Tools' panner. Plain values: the audio thread works with it.
struct SurroundLayout: Equatable, Sendable {
    static let mostChannels = 8
    /// Those that can be chosen.
    static let formats: [ChannelFormat] = [.stereo, .lcr, .lcrs, .quad, .surround50, .surround51, .surround61, .surround70, .surround71]

    /// The channels of the speakers of a wall, -1 for one that isn't there.
    private struct Row: Equatable {
        var left = -1, center = -1, right = -1
        var isEmpty: Bool { left < 0 && center < 0 }
    }

    let count: Int
    /// The channel of the LFE, which isn't in the room: each source is sent to it apart. -1 without any.
    let lfe: Int
    private let front: Row, side: Row, rear: Row
    /// How loud each channel is on the left and the right once in stereo.
    let foldLeft: SIMD8<Float>, foldRight: SIMD8<Float>

    init(_ format: ChannelFormat) {
        let speakers = format.speakers
        func channel(_ speakers: Speaker...) -> Int { speakers.lazy.compactMap { format.speakers.firstIndex(of: $0) }.first ?? -1 }
        count = min(speakers.count, Self.mostChannels)
        lfe = channel(.lfe)
        front = Row(left: channel(.left), center: channel(.center), right: channel(.right))
        side = Row(left: channel(.leftSideSurround), right: channel(.rightSideSurround))
        rear = Row(left: channel(.leftSurround, .leftRearSurround), center: channel(.centerSurround), right: channel(.rightSurround, .rightRearSurround))
        let fold = ChannelMap.converting(format, to: .stereo).gains
        var left = SIMD8<Float>.zero, right = left
        for channel in 0..<count { (left[channel], right[channel]) = (fold[0][channel], fold[1][channel]) }
        (foldLeft, foldRight) = (left, right)
    }

    /// Where a speaker is. nil for the LFE.
    static func place(of speaker: Speaker) -> SIMD2<Double>? {
        switch speaker {
        case .left: SIMD2(-1, 1)
        case .center, .mono: SIMD2(0, 1)
        case .right: SIMD2(1, 1)
        case .leftSideSurround: SIMD2(-1, 0)
        case .rightSideSurround: SIMD2(1, 0)
        case .leftSurround, .leftRearSurround: SIMD2(-1, -1)
        case .centerSurround: SIMD2(0, -1)
        case .rightSurround, .rightRearSurround: SIMD2(1, -1)
        default: nil
        }
    }

    // MARK: Levels

    /// From one to the other, as loud all along.
    private static func shares(_ part: Double) -> (Float, Float) {
        if part <= 0 { return (1, 0) }
        if part >= 1 { return (0, 1) }
        return (Float(cos(part * .pi / 2)), Float(sin(part * .pi / 2)))
    }

    private static func add(_ row: Row, _ level: Float, _ x: Double, to levels: inout SIMD8<Float>) {
        guard level > 0 else { return }
        if row.center < 0 {
            let (left, right) = shares((x + 1) / 2)
            levels[row.left] = level * left
            levels[row.right] = level * right
        } else if row.left < 0 {
            levels[row.center] = level
        } else if x < 0 {
            let (left, center) = shares(x + 1)
            levels[row.left] = level * left
            levels[row.center] = level * center
        } else {
            let (center, right) = shares(x)
            levels[row.center] = level * center
            levels[row.right] = level * right
        }
    }

    /// How loud each speaker plays a source. On a speaker, only that one does; anywhere, their powers add up to the same. In stereo, only left and right count.
    func levels(at place: SIMD2<Double>) -> SIMD8<Float> {
        var levels = SIMD8<Float>.zero
        guard !rear.isEmpty else {
            Self.add(front, 1, place.x, to: &levels)
            return levels
        }
        let (near, far, part) = side.isEmpty ? (front, rear, (1 - place.y) / 2) : place.y >= 0 ? (front, side, 1 - place.y) : (side, rear, -place.y)
        let (first, second) = Self.shares(part)
        Self.add(near, first, place.x, to: &levels)
        Self.add(far, second, place.x, to: &levels)
        return levels
    }

    /// The same for a sound with one channel. In stereo, it's as loud on both sides in the middle as the sound itself, and goes with the balance of `StereoPan`, as anywhere in the app.
    func levels(ofMonoAt place: SIMD2<Double>) -> SIMD8<Float> {
        guard count == 2 else { return levels(at: place) }
        let far = abs(place.x) >= 1 ? 0 : Float(cos(abs(place.x) * .pi / 2))
        return SIMD8(place.x > 0 ? far : 1, place.x > 0 ? 1 : far, 0, 0, 0, 0, 0, 0)
    }

    /// The master's fader and pan: the speakers of the left have the level of the left side, those in the middle aren't panned.
    func balance(_ level: Float, _ sides: (Float, Float)) -> SIMD8<Float> {
        var levels = SIMD8(repeating: level)
        balance(front, level, sides, &levels)
        balance(side, level, sides, &levels)
        balance(rear, level, sides, &levels)
        return levels
    }

    private func balance(_ row: Row, _ level: Float, _ sides: (Float, Float), _ levels: inout SIMD8<Float>) {
        guard row.left >= 0 else { return }
        levels[row.left] = level * sides.0
        levels[row.right] = level * sides.1
    }
}
