import Foundation

/// A row of the list of modulations of a track: what moves a control, how much, and how far. Wiring an LFO or an ENV to a control makes one.
struct SamplerModulation: Codable, Identifiable, Equatable, Sendable {
    private enum CodingKeys: CodingKey { case isOn, source, target, amount, range }

    let id: UUID
    var isOn = true
    /// nil: to be chosen. It does nothing until both are.
    var source: SamplerSource?
    var target: SamplerTarget?
    /// How far from its own setting the control is brought: 0 leaves it there, 1 all the way to where the source is, more goes further.
    var amount = 1.0
    /// Between which places of its travel the control goes. At first, that of the LFO or the ENV that moves it (`SamplerModel.setRange`).
    var range = SamplerLFO.Range()

    static let amounts = 0.0...6.0
    /// The most in a track that can be added from the list.
    static let most = 48

    init(source: SamplerSource? = nil, target: SamplerTarget? = nil, range: SamplerLFO.Range = .init()) {
        id = UUID()
        self.source = source
        self.target = target
        self.range = range
    }

    /// The same for another control.
    func copy(moving target: SamplerTarget) -> SamplerModulation {
        var row = SamplerModulation(source: source, target: target, range: range)
        (row.isOn, row.amount) = (isOn, amount)
        return row
    }

    /// It only says where a control goes, whatever the source.
    var isPlain: Bool { amount == 1 && range == SamplerLFO.Range() }

    static func text(ofAmount amount: Double) -> String { "×" + amount.formatted(.number.precision(.fractionLength(2))) }

    /// What is about an LFO of the track, which is taken out.
    func isAbout(lfo: Int) -> Bool {
        if source == .lfo(lfo) { return true }
        if case .lfo(lfo, _, _)? = target { return true }
        if case .setting(.lfo(lfo, _, _))? = source { return true }
        return false
    }
}

extension SamplerModulation {
    /// Another one each time. What it moves or what moves it may be unknown here, made with a later version: it's then to be chosen.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(source: try? container.decode(SamplerSource.self, forKey: .source), target: try? container.decode(SamplerTarget.self, forKey: .target), range: try container.decode(SamplerLFO.Range.self, forKey: .range))
        (isOn, amount) = (try container.decode(Bool.self, forKey: .isOn), try container.decode(Double.self, forKey: .amount))
    }
}
