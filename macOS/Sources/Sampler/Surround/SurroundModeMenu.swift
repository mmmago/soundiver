import SwiftUI

/// What the sources selected do at the end of their line.
struct SurroundModeMenu: View {
    let sampler: SamplerModel
    let mode: SurroundMode

    var body: some View {
        Menu {
            Picker("At the End", selection: Binding { mode } set: { sampler.setSources(\.mode, to: $0) }) {
                ForEach(SurroundMode.allCases) { Label($0.title, systemImage: $0.symbol) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            SamplerPill {
                HStack(spacing: 4) {
                    Text(mode.title).frame(width: 74, alignment: .leading)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .bold))
                }
            }
        }
        .buttonStyle(.plain)
        .tint(Color?.none)  // As in `SamplerLFOShapeMenu`.
        .fixedSize()
        .help("At the end of the line: stop there, begin again, or come back")
        .accessibilityLabel("At the End")
        .accessibilityValue(mode.title)
    }
}
