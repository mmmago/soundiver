/// The selected portions of a file, in frames: in order, and never overlapping.
struct Portions: Codable, Equatable, Sendable {
    let ranges: [Range<Int>]

    /// Portions that overlap or touch become one.
    init(_ ranges: [Range<Int>] = []) {
        var merged: [Range<Int>] = []
        for range in ranges.filter({ !$0.isEmpty }).sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = merged.last, range.lowerBound <= last.upperBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else {
                merged.append(range)
            }
        }
        self.ranges = merged
    }

    var isEmpty: Bool { ranges.isEmpty }
    var count: Int { ranges.count }
    var start: Int? { ranges.first?.lowerBound }
    var end: Int? { ranges.last?.upperBound }
    /// The length of all the portions together, without what is between them.
    var length: Int { ranges.reduce(0) { $0 + $1.count } }

    func adding(_ range: Range<Int>) -> Portions { Portions(ranges + [range]) }
    func removing(_ range: Range<Int>) -> Portions { Portions(ranges.filter { $0 != range }) }
    func portion(at frame: Int) -> Range<Int>? { ranges.first { $0.contains(frame) } }

    /// What is in `span`, counted from its start.
    func relative(to span: Range<Int>) -> Portions {
        Portions(ranges.map { $0.clamped(to: span) }.map { $0.lowerBound - span.lowerBound..<$0.upperBound - span.lowerBound })
    }

    /// The same, on frames `ratio` times as many: a sound rendered longer or shorter.
    func scaled(by ratio: Double) -> Portions {
        guard ratio != 1 else { return self }
        return Portions(ranges.map { Int((Double($0.lowerBound) * ratio).rounded())..<Int((Double($0.upperBound) * ratio).rounded()) })
    }

    /// What is left after hearing `played` frames.
    func dropping(_ played: Int) -> Portions {
        var rest = max(0, played)
        return Portions(ranges.compactMap { range in
            let skipped = min(rest, range.count)
            rest -= skipped
            return skipped < range.count ? range.lowerBound + skipped..<range.upperBound : nil
        })
    }

    /// How many frames of the portions are before `frame` of the file.
    func offset(of frame: Int) -> Int {
        ranges.reduce(0) { $0 + (frame - $1.lowerBound).clamped(0, $1.count) }
    }

    /// The first `frames` frames of the portions, one after the other.
    func prefix(_ frames: Int) -> Portions {
        var rest = max(0, frames)
        return Portions(ranges.compactMap { range in
            let taken = min(rest, range.count)
            rest -= taken
            return taken > 0 ? range.lowerBound..<range.lowerBound + taken : nil
        })
    }

    /// What is at `frame` or after it.
    func from(_ frame: Int) -> Portions {
        Portions(ranges.map { max($0.lowerBound, frame)..<max($0.upperBound, frame) })
    }

    /// Where in the file one is after hearing `played` frames of the portions, one after the other.
    func frame(after played: Int) -> Int {
        var rest = max(0, played)
        for range in ranges {
            if rest < range.count { return range.lowerBound + rest }
            rest -= range.count
        }
        return end ?? 0
    }
}
