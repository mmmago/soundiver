import SwiftUI

/// The space between two modules, dragged to share the room between them. It follows the mouse.
struct SamplerTileHandle: View {
    let layout: SamplerLayout
    let tiling: SamplerTiling
    let bar: SamplerTileBar
    /// As they were when the drag started.
    @State private var start: (tiling: SamplerTiling, bar: SamplerTileBar)?
    @State private var isHovered = false

    var body: some View {
        let isRow = bar.axis == .row, isActive = isHovered || start != nil
        Capsule()
            .fill(isActive ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
            .frame(width: isRow ? 3 : 44, height: isRow ? 44 : 3)
            // Under the mouse, or while everything is being moved: always there, they'd be all over the window.
            .opacity(isActive || layout.isArranging ? 1 : 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(.rect)
            .pointerStyle(isRow ? .columnResize : .rowResize)
            .onHover { isHovered = $0 }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { drag in
                        let first = start ?? (tiling, bar)
                        start = first
                        layout.preview(first.tiling.moving(first.bar, by: isRow ? drag.translation.width : drag.translation.height))
                    }
                    .onEnded { _ in
                        if let start { layout.set(layout.arrangement, from: start.tiling.arrangement) }
                        start = nil
                    }
            )
            .simultaneousGesture(TapGesture(count: 2).onEnded { layout.set(tiling.resetting(bar)) })
            .help("Drag to share the room between these modules. Double-click for their own size.")
            .accessibilityHidden(true)
    }
}
