/// What the pencil draws of a line, from the press of the mouse to its release: a point for each place the mouse went through.
/// Going back over a part draws it again.
struct PencilStroke: Equatable {
    /// In order, never two on the same frame.
    private(set) var points: [Envelope.Point]
    /// Where the mouse is.
    private(set) var last: Envelope.Point

    init(frame: Int, height: Double) {
        last = .init(frame: frame, height: height)
        points = [last]
    }

    private init(points: [Envelope.Point], last: Envelope.Point) {
        self.points = points
        self.last = last
    }

    mutating func go(to frame: Int, height: Double) {
        let passed = min(last.frame, frame)...max(last.frame, frame), start = last.frame
        points.removeAll { passed.contains($0.frame) && ($0.frame != start || frame == start) }
        last = .init(frame: frame, height: height)
        points.insert(last, at: points.firstIndex { $0.frame > frame } ?? points.count)
    }

    /// Only the points that matter: straight between them, the line is never further than `tolerance` (in height) from what was drawn.
    func simplified(within tolerance: Double) -> PencilStroke {
        guard points.count > 2 else { return self }
        var keeps = [Bool](repeating: false, count: points.count), parts = [(0, points.count - 1)]
        keeps[0] = true
        keeps[points.count - 1] = true
        while let (from, to) = parts.popLast() {
            var farthest = 0.0, index = from
            for middle in from + 1..<max(to, from + 1) {
                let distance = abs(points[middle].height - Envelope.height(at: Double(points[middle].frame), from: points[from], to: points[to]))
                if distance > farthest { (farthest, index) = (distance, middle) }
            }
            guard farthest > tolerance else { continue }
            keeps[index] = true
            parts += [(from, index), (index, to)]
        }
        return PencilStroke(points: zip(points, keeps).filter(\.1).map(\.0), last: last)
    }

    /// `envelope` with this in place of what it was there. What is before and after stays as it was, reached over `edge` frames on each side: a gain
    /// that jumped would click.
    func applied(to envelope: Envelope, edge: Int, in frames: ClosedRange<Int>) -> Envelope {
        guard let first = points.first, let end = points.last else { return envelope }
        let before = first.frame - edge, after = end.frame + edge
        var kept = envelope
        if before > frames.lowerBound { _ = kept.insert(at: before) }
        if after < frames.upperBound { _ = kept.insert(at: after) }
        let start = kept.points.filter { before > frames.lowerBound && $0.frame <= before }.map { Envelope.Point(frame: $0.frame, height: $0.height, bend: $0.frame == before ? 0 : $0.bend) }
        return Envelope(start + points + kept.points.filter { after < frames.upperBound && $0.frame >= after })
    }
}
