/// A modulation as it's worked out, on the audio thread too: which slot of which track moves a control, and how.
struct SamplerRoute: Hashable, Sendable {
    var track = 0
    var slot = 0
    var amount = 1.0
    var low = 0.0, high = 1.0
    /// How much further it brings the control than one that it moves too: the channels of a sound keep the distance between them along their line. It goes around.
    var shift = 0.0

    /// Where the control goes, on its travel. `own`: where it's set. Past where the source is, it stops at the ends of the range, or where it's set if
    /// that's further.
    @inline(__always)
    func value(_ source: Double, own: Double) -> Double {
        guard shift != 0 else { return unshifted(source, own: own) }
        let value = unshifted(source, own: own - shift) + shift
        return value > 1 ? value - 1 : value < 0 ? value + 1 : value
    }

    @inline(__always)
    private func unshifted(_ source: Double, own: Double) -> Double {
        let aim = low + (high - low) * source
        guard amount != 1 else { return aim }
        return min(max(own + (aim - own) * amount, min(low, own)), max(high, own))
    }
}
