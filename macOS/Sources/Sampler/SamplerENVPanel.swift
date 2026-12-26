import SwiftUI

/// An ENV of the track in place of its lines: its own line along the sound, and under it its range and what it moves. As high as a line.
struct SamplerENVPanel: View {
    let sampler: SamplerModel
    let index: Int

    var body: some View {
        VStack(spacing: 6) {
            SamplerLineEditor(sampler: sampler, subject: .env(index), color: SamplerSource.env(index).color)
                .clipShape(.rect(cornerRadius: 6))
            HStack(spacing: 10) {
                SamplerSourceRange(sampler: sampler, source: .env(index))
                SamplerTargetsBar(sampler: sampler, source: .env(index))
            }
            .frame(height: SamplerLFOPanel.controlsHeight)
            .disabled(sampler.track.sample == nil)
            .opacity(sampler.track.sample == nil ? 0.4 : 1)
        }
        .frame(minHeight: SamplerLinePanel.least, maxHeight: .infinity)
    }
}
