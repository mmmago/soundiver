/// Saved by the name of its case, not by its number: one that is added between two others changes nothing to the files there are.
protocol CodedByName: Codable, CaseIterable, RawRepresentable where RawValue == Int {}

extension CodedByName {
    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer(), name = try container.decode(String.self)
        guard let value = Self.allCases.first(where: { "\($0)" == name }) else { throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unknown: \(name)") }
        self = value
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode("\(self)")
    }
}

extension SamplerParameter: CodedByName {}
extension SamplerNoteSource: CodedByName {}
extension SamplerLFOShape: CodedByName {}
extension SurroundParameter: CodedByName {}
extension SurroundSourceID.Side: CodedByName {}
