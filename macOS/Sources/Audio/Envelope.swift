import Foundation

/// A line drawn over the waveform: points in frames of the file, each at a height from -1 (bottom) through 0 (middle) to 1 (top).
/// Straight between two points, unless it was bent there, level before the first and after the last; with no point, in the middle all along.
/// What the height means is the line's own: `ClipGain`, `PitchLine`.
struct Envelope: Equatable, Sendable {
    struct Point: Codable, Equatable, Sendable {
        var frame: Int
        var height: Double
        /// How the line bends from here to the next point: 0 is straight, over it the line waits for the end, under it it goes there at once.
        var bend = 0.0
    }

    static let sharpestBend = 14.0

    /// In order, never two on the same frame.
    private(set) var points: [Point] = []

    init(_ points: [Point] = []) {
        var kept: [Point] = []
        for point in points.sorted(by: { $0.frame < $1.frame }) {
            let point = Point(frame: point.frame, height: point.height.clamped(-1, 1), bend: point.bend)
            if kept.last?.frame == point.frame { kept[kept.count - 1] = point } else { kept.append(point) }
        }
        self.points = kept
    }

    var isEmpty: Bool { points.isEmpty }
    /// In the middle all along.
    var isFlat: Bool { points.allSatisfy { $0.height == 0 } }
    var highest: Double { points.map(\.height).max() ?? 0 }
    var lowest: Double { points.map(\.height).min() ?? 0 }

    /// Where the line is at `frame`.
    func height(at frame: Double) -> Double { heights(from: frame, step: 1, count: 1)[0] }

    /// The line at `count` frames, `step` apart from `start`, going through the points once.
    func heights(from start: Double, step: Double, count: Int) -> [Double] {
        guard let first = points.first, let last = points.last else { return [Double](repeating: 0, count: count) }
        var result = [Double](repeating: 0, count: count)
        // The first point after the frame.
        var next = 0
        for index in 0..<count {
            let frame = start + Double(index) * step
            if frame <= Double(first.frame) {
                result[index] = first.height
            } else if frame >= Double(last.frame) {
                result[index] = last.height
            } else {
                while Double(points[next].frame) <= frame { next += 1 }
                result[index] = Self.height(at: frame, from: points[next - 1], to: points[next])
            }
        }
        return result
    }

    /// Between two points that follow each other. Also read on the audio thread.
    @inline(__always)
    static func height(at frame: Double, from a: Point, to b: Point) -> Double {
        let progress = (frame - Double(a.frame)) / Double(b.frame - a.frame)
        return a.height + (b.height - a.height) * (a.bend == 0 ? progress : level(progress, bend: a.bend))
    }

    /// An exponential: each part of it is one too, so a point added on it changes nothing.
    private static func level(_ progress: Double, bend: Double) -> Double { expm1(bend * progress) / expm1(bend) }

    /// The point that starts the part of the line at `frame`. nil before the first point and after the last.
    func segment(at frame: Double) -> Int? {
        guard let next = points.firstIndex(where: { Double($0.frame) > frame }), next > 0 else { return nil }
        return next - 1
    }

    // MARK: Editing

    /// A point on the line at `frame`, where it already is, so that nothing changes until it's moved. Returns its index.
    mutating func insert(at frame: Int) -> Int {
        if let index = points.firstIndex(where: { $0.frame == frame }) { return index }
        var point = Point(frame: frame, height: height(at: Double(frame)))
        let index = points.firstIndex { $0.frame > frame } ?? points.count
        if index > 0, index < points.count, points[index - 1].bend != 0 {
            let before = points[index - 1], progress = Double(frame - before.frame) / Double(points[index].frame - before.frame)
            points[index - 1].bend = before.bend * progress
            point.bend = before.bend * (1 - progress)
        }
        points.insert(point, at: index)
        return index
    }

    /// Never past the points on either side.
    mutating func move(_ index: Int, to frame: Int, height: Double) {
        guard points.indices.contains(index) else { return }
        let low = index > 0 ? points[index - 1].frame + 1 : Int.min
        let high = index < points.count - 1 ? points[index + 1].frame - 1 : Int.max
        points[index] = Point(frame: max(low, min(high, frame)), height: height.clamped(-1, 1), bend: points[index].bend)
    }

    mutating func remove(_ index: Int) {
        guard points.indices.contains(index) else { return }
        // One that was added on a bent part leaves it as it was.
        if index > 0, index < points.count - 1 { points[index - 1].bend = (points[index - 1].bend + points[index].bend).clamped(-Self.sharpestBend, Self.sharpestBend) }
        points.remove(at: index)
    }

    /// The part after a point goes through `height` at `frame`. A level part can't be bent.
    mutating func bend(_ index: Int, through height: Double, at frame: Double) {
        guard index >= 0, index + 1 < points.count, points[index].height != points[index + 1].height else { return }
        let a = points[index], b = points[index + 1]
        // Neither end can be moved.
        let progress = ((frame - Double(a.frame)) / Double(b.frame - a.frame)).clamped(0.02, 0.98)
        let level = ((height - a.height) / (b.height - a.height)).clamped(0, 1)
        // The higher the bend, the lower the line.
        var low = -Self.sharpestBend, high = Self.sharpestBend
        for _ in 0..<40 {
            let middle = (low + high) / 2
            if (middle == 0 ? progress : Self.level(progress, bend: middle)) > level { low = middle } else { high = middle }
        }
        let bend = (low + high) / 2
        // Straight is easy to find again.
        points[index].bend = abs(bend) < 0.1 ? 0 : bend
    }

    mutating func straighten(_ index: Int) {
        if points.indices.contains(index) { points[index].bend = 0 }
    }

    /// Moves these points together, as they are to each other: never past those on either side, `frames` nor the top and the bottom.
    mutating func shift(_ moved: Range<Int>, by distance: Int, height: Double, in frames: ClosedRange<Int>) {
        guard !moved.isEmpty, points.indices.contains(moved.lowerBound), points.indices.contains(moved.upperBound - 1) else { return }
        let first = moved.lowerBound, last = moved.upperBound - 1
        let low = (first > 0 ? points[first - 1].frame + 1 : frames.lowerBound) - points[first].frame
        let high = (last < points.count - 1 ? points[last + 1].frame - 1 : frames.upperBound) - points[last].frame
        let distance = max(min(low, 0), min(max(high, 0), distance)), heights = points[moved].map(\.height)
        let height = max(-1 - heights.min()!, min(1 - heights.max()!, height))
        for index in moved {
            points[index].frame += distance
            points[index].height = (points[index].height + height).clamped(-1, 1)
        }
    }

    /// Without the points in `portions`.
    func removing(in portions: Portions) -> Envelope {
        var result = self
        for index in points.indices.reversed() where portions.portion(at: points[index].frame) != nil { result.remove(index) }
        return result
    }

    /// For the same sound counted from `frames` later: a part of it rendered on its own.
    func shifted(by frames: Int) -> Envelope {
        Envelope(points.map { Point(frame: $0.frame + frames, height: $0.height, bend: $0.bend) })
    }

    /// For the same sound at another sample rate.
    func scaled(by ratio: Double) -> Envelope {
        Envelope(points.map { Point(frame: Int((Double($0.frame) * ratio).rounded()), height: $0.height, bend: $0.bend) })
    }
}

extension Envelope: Codable {
    /// Only the points, within the limits and in order whatever is read.
    init(from decoder: any Decoder) throws {
        self.init(try decoder.singleValueContainer().decode([Point].self).map { Point(frame: $0.frame.clamped(-(1 << 40), 1 << 40), height: $0.height, bend: $0.bend.clamped(-Self.sharpestBend, Self.sharpestBend)) })
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(points)
    }
}
