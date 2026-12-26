/// One of the ENVs of a track: a line drawn along the sound, as those of `SamplerLine`, that moves the controls it's wired to (`SamplerModulation`) as an LFO does,
/// from 0 (its bottom, or its left) to 1, in place of their own settings. It follows the last note pressed, whichever others are playing.
struct SamplerENV: Codable, Equatable, Sendable {
    /// The most in a track. As with the LFOs, those that weren't added aren't shown, and each keeps its number and its color.
    static let count = 8
    /// Those that are always there.
    static let firstCount = 2

    var isAdded = false
    /// In frames of the sound. Without a point, it's halfway all along.
    var line = Envelope()
    /// As that of an LFO.
    var range = SamplerLFO.Range()

    static let atFirst = (0..<count).map { index in
        var env = SamplerENV()
        env.isAdded = index < firstCount
        return env
    }

    /// Once it's added: "Clear" would change nothing.
    var isAsAtFirst: Bool { self == Self.atFirst[0] }

    static func title(_ index: Int) -> String { "ENV\(index + 1)" }

    /// Where the controls are for a height of the line, from -1 to 1.
    static func position(ofHeight height: Double) -> Double { (height + 1) / 2 }
}
