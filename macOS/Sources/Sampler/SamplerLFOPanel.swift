import SwiftUI

/// An LFO of the track in place of its line: what it does along the sound, and under it how it's set and what it moves. As high as a line.
/// Each part reads only the settings it shows: the others aren't made again while one is changed.
struct SamplerLFOPanel: View {
    let sampler: SamplerModel
    let index: Int

    static let controlsHeight: CGFloat = 28

    var body: some View {
        VStack(spacing: 6) {
            SamplerLFOCurve(sampler: sampler, index: index)
                .clipShape(.rect(cornerRadius: 6))
            HStack(spacing: 10) {
                SamplerLFORate(sampler: sampler, index: index).wireable([.lfoRate], ofLFO: index, in: sampler)
                SamplerLFOShapeMenu(sampler: sampler, index: index).wireable([.lfoShape], ofLFO: index, showsBar: true, in: sampler)
                SamplerSourceRange(sampler: sampler, source: .lfo(index)).wireable([.lfoLow, .lfoHigh], ofLFO: index, in: sampler)
                SamplerTargetsBar(sampler: sampler, source: .lfo(index))
            }
            .frame(height: Self.controlsHeight)
            .disabled(sampler.track.sample == nil)
            .opacity(sampler.track.sample == nil ? 0.4 : 1)
        }
        .frame(minHeight: SamplerLinePanel.least, maxHeight: .infinity)
    }
}
