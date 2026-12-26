import SwiftUI

/// The room seen from above.
struct SurroundStage: NSViewRepresentable {
    let sampler: SamplerModel

    func makeNSView(context: Context) -> SurroundStageNSView { SurroundStageNSView(sampler: sampler) }

    func updateNSView(_ view: SurroundStageNSView, context: Context) {
        // What it draws is read here, so that it's told when that changes.
        let sources = sampler.shownSources
        view.update(room: sampler.surround.state, sources: sources, titles: sources.map { source in
            "\((sampler.order.firstIndex(of: source.track) ?? 0) + 1)" + sampler.shortTitle(of: source)
        }, selection: sampler.surround.selection, isDrawing: sampler.surround.isDrawing)
    }
}
