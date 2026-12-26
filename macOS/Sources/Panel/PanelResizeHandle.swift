import SwiftUI

/// The line between the file list and the panel: dragged, it changes the panel's width.
struct PanelResizeHandle: View {
    @Binding var width: Double
    let range: ClosedRange<Double>
    @State private var startWidth: Double?

    var body: some View {
        Rectangle()
            .fill(.separator)
            .frame(width: 1)
            .overlay {
                // Wider than the line, so that it's easy to catch.
                Color.clear
                    .frame(width: 7)
                    .contentShape(.rect)
                    .pointerStyle(.frameResize(position: .leading))
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .onChanged { drag in
                                let start = startWidth ?? width
                                startWidth = start
                                width = min(max(start - drag.translation.width, range.lowerBound), range.upperBound).rounded()
                            }
                            .onEnded { _ in startWidth = nil }
                    )
            }
            .accessibilityHidden(true)
    }
}
