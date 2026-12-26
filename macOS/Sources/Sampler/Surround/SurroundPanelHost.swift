import SwiftUI

/// The panel in a view of its own: in SwiftUI alone, the clicks would go through it to the sliders and meters under it.
struct SurroundPanelHost: NSViewRepresentable {
    let model: AppModel

    func makeNSView(context: Context) -> SurroundPanelHostView { SurroundPanelHostView(rootView: AnyView(root)) }
    func updateNSView(_ view: SurroundPanelHostView, context: Context) { view.rootView = AnyView(root) }
    // As large as it's asked to be, whatever is in it.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: SurroundPanelHostView, context: Context) -> CGSize? { proposal.replacingUnspecifiedDimensions() }

    /// What `SamplerView` gives to the rest of the window.
    private var root: some View {
        SurroundPanel(sampler: model.sampler)
            .tint(model.effectiveAccentColor.color)
            .environment(\.editRecorder, model.sampler)
            .environment(\.customAccentColor, model.effectiveAccentColor)
            .environment(\.waveformHighlightColor, RGBColor(nsColor: SurroundColors.panel))
    }
}

final class SurroundPanelHostView: NSHostingView<AnyView> {
    required init(rootView: AnyView) {
        super.init(rootView: rootView)
        sizingOptions = []
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    /// Nothing under it is clicked, even where it has nothing.
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) ?? (superview.map { bounds.contains(convert(point, from: $0)) } == true ? self : nil) }
}
