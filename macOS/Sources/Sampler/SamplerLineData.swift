/// The lines of a track as the audio thread reads them. It never changes; whoever hands its `reader` over keeps it alive, like the sounds.
final class SamplerLineData: @unchecked Sendable {
    struct Line {
        fileprivate var points: UnsafePointer<Envelope.Point>?
        fileprivate var count = 0

        /// nil without any point.
        @inline(__always)
        func height(at frame: Double) -> Double? {
            guard let points, count > 0 else { return nil }
            if frame <= Double(points[0].frame) { return points[0].height }
            if frame >= Double(points[count - 1].frame) { return points[count - 1].height }
            // The last point at or before the frame, and the one after it.
            var low = 0, high = count - 1
            while high - low > 1 {
                let middle = (low + high) / 2
                if Double(points[middle].frame) <= frame { low = middle } else { high = middle }
            }
            return Envelope.height(at: frame, from: points[low], to: points[high])
        }
    }

    /// Only pointers. By itself, every line is at rest.
    struct Reader {
        fileprivate(set) var amp = Line(), pan = Line(), pitch = Line(), highPass = Line(), lowPass = Line()
        /// `SamplerENV.count` of them, or none.
        fileprivate var envs: UnsafePointer<Line>?

        /// Where the ENVs are at a frame, from 0 to 1.
        func envs(at frame: Double) -> SIMD8<Double> {
            var values = SIMD8<Double>(repeating: 0.5)
            guard let envs else { return values }
            for index in 0..<SamplerENV.count { if let height = envs[index].height(at: frame) { values[index] = SamplerENV.position(ofHeight: height) } }
            return values
        }
    }

    private(set) var reader = Reader()
    private let points: UnsafeMutablePointer<Envelope.Point>, envs: UnsafeMutablePointer<Line>

    init(_ lines: SamplerLines, envs: [Envelope] = []) {
        points = .allocate(capacity: max(1, SamplerLine.allCases.reduce(0) { $0 + lines[$1].points.count } + envs.reduce(0) { $0 + $1.points.count }))
        self.envs = .allocate(capacity: SamplerENV.count)
        self.envs.initialize(repeating: Line(), count: SamplerENV.count)
        var next = points
        func store(_ line: SamplerLine) -> Line { store(lines[line]) }
        func store(_ line: Envelope) -> Line {
            let source = line.points
            for (index, point) in source.enumerated() { (next + index).initialize(to: point) }
            defer { next += source.count }
            return Line(points: UnsafePointer(next), count: source.count)
        }
        reader = Reader(amp: store(.amp), pan: store(.pan), pitch: store(.pitch), highPass: store(.highPass), lowPass: store(.lowPass), envs: self.envs)
        for (index, env) in envs.prefix(SamplerENV.count).enumerated() { self.envs[index] = store(env) }
    }

    // Plain values.
    deinit {
        points.deallocate()
        envs.deallocate()
    }
}
