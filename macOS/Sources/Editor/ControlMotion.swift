import CoreGraphics

/// Where a control that moves by itself is drawn: in one place while it's slow, and as a blur when it's too fast to be followed, over all the
/// places it went through lately, each as strong as the time spent there.
struct ControlMotion: Equatable, Sendable {
    /// `position`: from 0 to 1 along the travel of the control. The weights add up to 1.
    struct Place: Equatable, Sendable {
        var position: CGFloat
        var weight: CGFloat
    }

    /// In order.
    var places: [Place]
    /// From 0 to 1: how far it is on its way back to the control's own setting, once nothing moves it any more.
    var rest: CGFloat = 0

    /// `own`: where the control is set.
    func places(own: CGFloat) -> [Place] {
        rest == 0 ? places : places.map { Place(position: $0.position + (own - $0.position) * rest, weight: $0.weight) }
    }

    var mean: CGFloat { places.reduce(0) { $0 + $1.position * $1.weight } }

    /// How many places a blur is made of, at most.
    static let most = 48

    /// Each place as wide as the room around it, so that nothing shows between those that follow each other: a blur without stripes.
    struct Band {
        var from: CGFloat
        var to: CGFloat
        var weight: CGFloat
    }

    /// `turn`: as below. A place far from the others, as those of a square, stays as thin as it is.
    static func bands(_ places: [Place], turn: (CGFloat) -> CGFloat) -> [Band] {
        let turned = places.map { turn($0.position) }
        // Two that follow each other can't be farther.
        let farthest = abs((turned.last ?? 0) - (turned.first ?? 0)) / CGFloat(most) * 2.1
        return places.indices.map { index in
            func edge(_ other: Int) -> CGFloat {
                guard places.indices.contains(other), abs(turned[other] - turned[index]) <= farthest else { return turned[index] }
                return (turned[other] + turned[index]) / 2
            }
            let one = edge(index - 1), other = edge(index + 1)
            return Band(from: min(one, other), to: max(one, other), weight: places[index].weight)
        }
    }

    /// A blur spread over a long way would hardly be seen: its strongest place is at least this strong. `width`: that of what moves.
    static func gain(_ bands: [Band], width: CGFloat, atLeast strongest: CGFloat = 0.45) -> CGFloat {
        guard bands.count > 1 else { return 1 }
        var most: CGFloat = 0
        for band in bands {
            // What there is of it at the middle of this one.
            let middle = (band.from + band.to) / 2
            most = max(most, bands.reduce(0) { sum, other in
                let extent = max(other.to - other.from, 0.001), shared = min(other.to, middle + width / 2) - max(other.from, middle - width / 2)
                return sum + other.weight * (shared / extent).clamped(0, 1)
            })
        }
        return most > 0 ? max(1, strongest / most) : 1
    }

    /// How much of the time it's at a place of the same line, or before it.
    static func share(_ places: [Place], upTo position: CGFloat) -> CGFloat { min(1, places.reduce(0) { $1.position <= position ? $0 + $1.weight : $0 }) }

    /// Along a line that goes through the places, how much of the time each part of it is before the control. `turn` gives a place on the line, in the
    /// same order as the positions.
    static func parts(_ places: [Place], turn: (CGFloat) -> CGFloat, from start: CGFloat, to end: CGFloat, draw: (_ from: CGFloat, _ to: CGFloat, _ share: CGFloat) -> Void) {
        var last = start, left: CGFloat = 1
        for place in places {
            let next = min(max(turn(place.position), start), end)
            if next > last { draw(last, next, left) }
            last = max(last, next)
            left = max(0, left - place.weight)
        }
    }
}
