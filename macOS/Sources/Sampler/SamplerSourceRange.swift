import SwiftUI

/// The range of an LFO or an ENV, with its two ends: that of all it moves, in the list of modulations too.
struct SamplerSourceRange: View {
    let sampler: SamplerModel
    let source: SamplerSource

    var body: some View {
        let range = sampler.range(of: source)
        HStack(spacing: 6) {
            Text("Range").foregroundStyle(.secondary)
            Steady(width: 140, height: 27) {
                SamplerRangeSlider(title: "Range", range: range, color: source.color, motion: ends.isEmpty ? nil : sampler.motion, targets: ends) { sampler.setRange($0, of: source) }
            }
            Steady(width: 66, height: 14, alignment: .leading) {
                Text("\(Int((range.low * 100).rounded())) – \(Int((range.high * 100).rounded()))%")
                    .monospacedDigit()
                    .fixedSize()
            }
        }
        .font(.caption)
        .help("Between which places of their travel the controls go: all that \(source.title) moves, also in MOD, where each can then have its own. The two handles move together, around their middle: ⌘-drag moves only one, and ⇧-drag, or dragging between them, slides both. ⌥-click for the whole travel.")
    }

    /// Those of an LFO can be moved.
    private var ends: [SamplerTarget] {
        guard case .lfo(let index) = source else { return [] }
        return [.lfo(index, .lfoLow, strip: sampler.selection), .lfo(index, .lfoHigh, strip: sampler.selection)]
    }
}
