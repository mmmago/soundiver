import AppKit

/// The window can't be moved while the mouse is over this view. Where the title bar would be, macOS moves the window with any drag, whatever is under the mouse,
/// also a field being typed in, and before the app hears of it: only a window that can't be moved is left alone.
final class WindowDragBlockerNSView: NSView {
    /// Those under the mouse: going from one to another, it may come into the second before it leaves the first.
    private static let hovered = NSHashTable<WindowDragBlockerNSView>.weakObjects()
    private var area: NSTrackingArea?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if area == nil {
            // Also behind another app: its first drag may be in the field.
            let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
            addTrackingArea(area)
            self.area = area
        }
        // It may have come under a mouse that doesn't move.
        guard let window else { return }
        setHovered(visibleRect.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil)))
    }

    override func mouseEntered(with event: NSEvent) { setHovered(true) }
    override func mouseExited(with event: NSEvent) { setHovered(false) }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow !== window { setHovered(false) }
    }

    private func setHovered(_ isHovered: Bool) {
        guard isHovered != Self.hovered.contains(self) else { return }
        if isHovered { Self.hovered.add(self) } else { Self.hovered.remove(self) }
        window?.isMovable = !Self.hovered.allObjects.contains { $0.window === window }
    }
}
