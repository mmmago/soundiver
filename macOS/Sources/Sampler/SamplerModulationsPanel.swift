import SwiftUI

/// The modulations of the track as a module of their own, beside the piano rather than in its place.
struct SamplerModulationsPanel: View {
    let sampler: SamplerModel

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 4) {
                Text("MODULATIONS").font(.caption).bold().foregroundStyle(.secondary)
                Spacer(minLength: 0)
                SamplerAddModulationButton(sampler: sampler)
            }
            SamplerModulationList(sampler: sampler)
        }
    }
}
