import SwiftUI

/// In place of the small piano and its settings, or as a module of its own: what moves the controls of the track, a row for each, also those that were wired from an LFO or an ENV.
struct SamplerModulationList: View {
    let sampler: SamplerModel
    /// The row under the mouse, whose values are said over the columns.
    @State private var hovered: UUID?

    /// The columns.
    static let spacing: CGFloat = 3, lampWidth: CGFloat = 12, sourceWidth: CGFloat = 44, targetWidth: CGFloat = 50, knobWidth: CGFloat = 20, removeWidth: CGFloat = 10

    var body: some View {
        // As high as the window lets it be: the rows don't count.
        Color.clear
            .frame(minHeight: 28, maxHeight: .infinity)
            .overlay {
                VStack(spacing: 2) {
                    if !rows.isEmpty { SamplerModulationHeader(sampler: sampler, hovered: hovered).frame(height: 11) }
                    if rows.isEmpty { empty } else { list }
                }
            }
    }

    private var rows: [SamplerModulation] { sampler.track.modulations }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(rows) { row in
                        SamplerModulationRow(sampler: sampler, id: row.id)
                            .onHover { isInside in if isInside { hovered = row.id } else if hovered == row.id { hovered = nil } }
                    }
                }
            }
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize)
            // The one just added.
            .onChange(of: rows.map(\.id)) { old, new in if new.count > old.count, let last = new.last { proxy.scrollTo(last) } }
        }
    }

    private var empty: some View {
        Text(sampler.track.isMaster ? "The tracks have modulations, which can also move the master." : sampler.track.sample == nil ? "The track is empty." : "No modulation. Add one with +, or wire an LFO or an ENV.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 4))
    }
}

/// The names of the columns, or how much and how far the row under the mouse goes.
private struct SamplerModulationHeader: View {
    let sampler: SamplerModel
    let hovered: UUID?

    var body: some View {
        let row = hovered.flatMap(sampler.modulation)
        HStack(spacing: SamplerModulationList.spacing) {
            Color.clear.frame(width: SamplerModulationList.lampWidth)
            title("Source").frame(width: SamplerModulationList.sourceWidth)
            title("Dest.").frame(width: SamplerModulationList.targetWidth)
            Steady(width: SamplerModulationList.knobWidth) { title(row.map { SamplerModulation.text(ofAmount: $0.amount) } ?? "Mult", isValue: row != nil) }
            Steady { title(row.map { "\(percent($0.range.low))–\(percent($0.range.high))%" } ?? "Range", isValue: row != nil) }
            Color.clear.frame(width: SamplerModulationList.removeWidth)
        }
        .accessibilityHidden(true)
    }

    private func percent(_ value: Double) -> Int { Int((value * 100).rounded()) }

    private func title(_ text: String, isValue: Bool = false) -> some View {
        Text(text)
            .font(.system(size: 9).monospacedDigit())
            .fontWidth(.condensed)
            .foregroundStyle(isValue ? .primary : .secondary)
            .fixedSize()
    }
}
