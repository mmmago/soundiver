import SwiftUI

/// SwiftUI's side of `SamplerModuleGripNSView`.
struct SamplerModuleGrip: NSViewRepresentable {
    let canBeHidden: Bool
    let dragged: (CGPoint) -> Void
    let dropped: () -> Void
    let hide: () -> Void
    let hovered: (Bool) -> Void

    func makeNSView(context: Context) -> SamplerModuleGripNSView { SamplerModuleGripNSView() }

    func updateNSView(_ view: SamplerModuleGripNSView, context: Context) {
        view.canBeHidden = canBeHidden
        (view.dragged, view.dropped, view.hide, view.hovered) = (dragged, dropped, hide, hovered)
    }
}
