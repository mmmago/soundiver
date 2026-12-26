import Observation
import SwiftUI

/// The track that is dragged in the mixer: it follows the mouse while the others make room for it. Apart from the views of the tracks, which aren't
/// made again at each step.
@MainActor @Observable
final class SamplerTrackDrag {
    struct Moved: Equatable {
        let strip: Int
        /// Where the mouse was pressed: another one is another drag.
        let origin: CGPoint
        /// Where it was among the others, and where it goes.
        let start: Int
        var end: Int
        var offset: CGFloat = 0
        /// The room that it takes, and that the others leave to it.
        var step: CGFloat = 0
    }

    private(set) var moved: Moved?
    /// From each track to the next: those with more channels are wider.
    @ObservationIgnored var steps: [Int: CGFloat] = [:]
    /// The tracks are side by side, or one under the other.
    @ObservationIgnored var axis = Axis.horizontal

    /// `translation`: in the window, since the track itself moves under the mouse.
    func move(_ strip: Int, from origin: CGPoint, by translation: CGSize, in order: [Int]) {
        let steps = order.map { self.steps[$0] ?? 0 }
        guard steps.allSatisfy({ $0 > 0 }), let place = order.firstIndex(of: strip) else { return }
        var moved = moved.flatMap { $0.strip == strip && $0.origin == origin ? $0 : nil } ?? Moved(strip: strip, origin: origin, start: place, end: place, step: steps[place])
        moved.offset = (axis == .horizontal ? translation.width : translation.height).clamped(-steps[..<moved.start].reduce(0, +), steps[(moved.start + 1)...].reduce(0, +))
        // Past the middle of each of the others.
        let others = moved.offset < 0 ? Array(steps[..<moved.start].reversed()) : Array(steps[(moved.start + 1)...])
        var passed = 0, left = abs(moved.offset)
        for other in others where left >= 0 {
            if left >= other / 2 { passed += 1 }
            left -= other
        }
        moved.end = moved.start + (moved.offset < 0 ? -passed : passed)
        self.moved = moved
    }

    func end() { if moved != nil { moved = nil } }

    /// Those between the place it leaves and the one it goes to make room.
    func offset(of strip: Int, at place: Int) -> CGFloat {
        guard let moved else { return 0 }
        if moved.strip == strip { return moved.offset }
        if place > moved.start, place <= moved.end { return -moved.step }
        if place < moved.start, place >= moved.end { return moved.step }
        return 0
    }
}
