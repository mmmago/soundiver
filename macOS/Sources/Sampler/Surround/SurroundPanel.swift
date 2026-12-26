import SwiftUI

/// The room of the sampler: the speakers, the sources of its tracks at the left, where they are in the middle, and the lines they go along at the right.
struct SurroundPanel: View {
    let sampler: SamplerModel

    private static let padding: CGFloat = 10, header: CGFloat = 22, spacing: CGFloat = 8, gap: CGFloat = 12, list: CGFloat = 132, controls: CGFloat = 296

    /// So that the room is a square.
    nonisolated static func width(height: CGFloat) -> CGFloat { height - 30 - 2 * 10 + 132 + 296 + 2 * 12 + 2 * 10 }

    var body: some View {
        GeometryReader { geometry in
            let whole = Self.width(height: geometry.size.height)
            VStack(alignment: .leading, spacing: Self.spacing) {
                SurroundHeader(sampler: sampler).frame(height: Self.header)
                if geometry.size.width >= whole - 1 { room } else {
                    ScrollView(.horizontal) { room.frame(width: whole - 2 * Self.padding) }
                }
            }
            .padding(Self.padding)
        }
        .background(Color(nsColor: RGBColor.defaultBackground), in: .rect(cornerRadius: 8))
        .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Color(nsColor: SurroundColors.panel).opacity(0.8)) }
        .onChange(of: sampler.selection) { sampler.followSelection() }
    }

    private var room: some View {
        HStack(alignment: .top, spacing: Self.gap) {
            SurroundSourceList(sampler: sampler).frame(width: Self.list)
            SurroundStage(sampler: sampler)
                .overlay(alignment: .bottom) { axis(.x) }
                .overlay(alignment: .leading) { axis(.y).rotationEffect(.degrees(-90)).fixedSize().frame(width: 20) }
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: .infinity)
            SurroundControls(sampler: sampler).frame(width: Self.controls)
        }
    }

    /// Where the sources are has no knob: this takes its place along the walls while something is being wired, then for as long as something moves it.
    @ViewBuilder private func axis(_ parameter: SurroundParameter) -> some View {
        let targets = sampler.selectedTargets(parameter)
        if !targets.isEmpty, sampler.isWiring || targets.contains(where: { !sampler.sources(moving: $0).isEmpty }) {
            Text(parameter.title)
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .frame(height: 14)
                .wireable(targets, in: sampler)
                .padding(.bottom, 3)
                .allowsHitTesting(sampler.isWiring)
        }
    }
}
