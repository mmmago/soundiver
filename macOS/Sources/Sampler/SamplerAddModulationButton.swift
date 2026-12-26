import SwiftUI

/// "+" of the list of modulations.
struct SamplerAddModulationButton: View {
    let sampler: SamplerModel

    var body: some View {
        Button { sampler.addModulation() } label: {
            SamplerPill { Image(systemName: "plus").font(.system(size: 9, weight: .bold)) }
        }
        .buttonStyle(.plain)
        .disabled(!sampler.canAddModulation)
        .opacity(sampler.canAddModulation ? 1 : 0.4)
        .help(sampler.canAddModulation || sampler.track.sample == nil ? "Add a modulation, then choose what moves what" : "A track has \(SamplerModulation.most) modulations at most")
        .accessibilityLabel("Add Modulation")
    }
}
