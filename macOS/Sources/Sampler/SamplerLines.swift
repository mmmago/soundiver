/// The lines of a track, see `SamplerLine`. Without a point, each is at rest.
struct SamplerLines: Equatable, Sendable {
    init() {}

    private var envelopes = [Envelope](repeating: Envelope(), count: SamplerLine.allCases.count)

    subscript(line: SamplerLine) -> Envelope {
        get { envelopes[Self.index(of: line)] }
        set { envelopes[Self.index(of: line)] = newValue }
    }

    private static func index(of line: SamplerLine) -> Int { SamplerLine.allCases.firstIndex(of: line)! }

    var isEmpty: Bool { envelopes.allSatisfy(\.isEmpty) }

    func height(of line: SamplerLine, at frame: Double) -> Double { self[line].isEmpty ? line.rest : self[line].height(at: frame) }
}

extension SamplerLines: Codable {
    init(from decoder: any Decoder) throws {
        let lines = try decoder.singleValueContainer().decode([String: Envelope].self)
        self.init()
        for line in SamplerLine.allCases { self[line] = lines[line.rawValue] ?? Envelope() }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(Dictionary(uniqueKeysWithValues: SamplerLine.allCases.filter { !self[$0].isEmpty }.map { ($0.rawValue, self[$0]) }))
    }
}
