import SwiftUI

/// What a track of the mixer is selected (⇧-click and ⌘-click: more than one) and dragged by: all that isn't one of its controls. These read the mouse in a loop of their own: a
/// gesture around them would never see it released, and the next click would be lost.
struct SamplerTrackHandle: ViewModifier {
    let sampler: SamplerModel
    let strip: Int
    /// nil for the master, which stays where it is.
    let drag: SamplerTrackDrag?
    /// Back to false when a drag is interrupted, whose end isn't told.
    @GestureState private var isDragging = false

    func body(content: Content) -> some View {
        content
            .contentShape(.rect)
            .onTapGesture(perform: select)
            .gesture(dragging, isEnabled: drag != nil)
            .onChange(of: isDragging) { if !isDragging { drag?.end() } }
    }

    private func select() {
        let flags = NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags
        if flags.contains(.shift) { sampler.extendSelection(to: strip) } else if flags.contains(.command) { sampler.toggleSelection(strip) } else { sampler.selection = strip }
    }

    private var dragging: some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .global)
            .updating($isDragging) { _, isDragging, _ in isDragging = true }
            .onChanged { drag?.move(strip, from: $0.startLocation, by: $0.translation, in: sampler.order) }
            .onEnded { _ in
                guard let drag, let moved = drag.moved, moved.strip == strip else { return }
                // From where it was let go of, to its place.
                withAnimation(.snappy(duration: 0.2)) {
                    sampler.moveTrack(strip, to: moved.end)
                    drag.end()
                }
            }
    }
}
