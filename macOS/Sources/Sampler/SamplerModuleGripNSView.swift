import AppKit

/// Takes the mouse over a module that is being moved: nothing under it gets it.
final class SamplerModuleGripNSView: NSView {
    var canBeHidden = true
    var dragged: (CGPoint) -> Void = { _ in }
    var dropped: () -> Void = {}
    var hide: () -> Void = {}
    var hovered: (Bool) -> Void = { _ in }
    private var start: CGPoint?
    private var isDragging = false

    override var isFlipped: Bool { true }

    private var cross: CGRect {
        let size = SamplerModuleCover.crossSize
        return canBeHidden ? CGRect(x: bounds.maxX - size, y: 0, width: size, height: size) : .zero
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        start = convert(event.locationInWindow, from: nil)
        isDragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        let place = convert(event.locationInWindow, from: nil)
        // A click that trembles isn't a drag.
        guard isDragging || hypot(place.x - start.x, place.y - start.y) > 3 else { return }
        isDragging = true
        NSCursor.closedHand.set()
        dragged(place)
    }

    override func mouseUp(with event: NSEvent) {
        let isClick = !isDragging, place = convert(event.locationInWindow, from: nil)
        if isDragging { dropped() }
        if isClick, let start, cross.contains(start), cross.contains(place) { hide() }
        start = nil
        isDragging = false
    }

    // Nothing under it is scrolled, zoomed nor cleared.
    override func scrollWheel(with event: NSEvent) {}
    override func magnify(with event: NSEvent) {}
    override func rightMouseDown(with event: NSEvent) {}

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
        if canBeHidden { addCursorRect(cross, cursor: .arrow) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hovered(true) }
    override func mouseExited(with event: NSEvent) { hovered(false) }
}
