import AppKit

/// Decides what a drag on the control over it does. Where the title bar would be, macOS may move the window with any drag, also in a field being typed in,
/// and before the app hears of it: the window can't be moved while the mouse is over this view, which then moves it by itself when it's wanted.
final class WindowDragHandleNSView: NSView {
    /// Those under the mouse: going from one to another, it may come into the second before it leaves the first.
    private static let hovered = NSHashTable<WindowDragHandleNSView>.weakObjects()
    /// As far as the mouse goes in a click.
    static let slack = 4.0

    var movesWindow = true
    /// Moves the window with the mouse, from where it was pressed. The tests have their own.
    var drag: (NSWindow, NSEvent) -> Void = { $0.performDrag(with: $1) }
    private var area: NSTrackingArea?
    private var monitor: Any?
    private var release: Task<Void, Never>?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if area == nil {
            // Also behind another app: its first drag may be here.
            let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
            addTrackingArea(area)
            self.area = area
        }
        // It may have come under a mouse that doesn't move.
        guard let window else { return }
        setHovered(contains(window.mouseLocationOutsideOfEventStream))
    }

    override func mouseEntered(with event: NSEvent) { setHovered(true) }
    override func mouseExited(with event: NSEvent) { setHovered(false) }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        guard newWindow !== window else { return }
        setHovered(false)
        if let monitor { NSEvent.removeMonitor(monitor) }
        // The control is what is clicked: the mouse is only seen before it gets there.
        monitor = newWindow == nil ? nil : NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            MainActor.assumeIsolated { self?.takes(event) == true } ? nil : event
        }
    }

    private func setHovered(_ isHovered: Bool) {
        guard isHovered != Self.hovered.contains(self) else { return }
        if isHovered { Self.hovered.add(self) } else { Self.hovered.remove(self) }
        if let window { Self.holdOrLetGo(window) }
    }

    /// `visibleRect` alone goes past a view that doesn't clip.
    private func contains(_ location: NSPoint) -> Bool { bounds.intersection(visibleRect).contains(convert(location, from: nil)) }

    private static func holdOrLetGo(_ window: NSWindow) {
        window.isMovable = !hovered.allObjects.contains { $0.window === window }
    }

    /// Follows the mouse until it's released, a click, or has moved, a drag of the window. false leaves the event to the control.
    private func takes(_ event: NSEvent) -> Bool {
        guard movesWindow, let window, event.window === window, window.attachedSheet == nil, !isHiddenOrHasHiddenAncestor,
              event.modifierFlags.isDisjoint(with: [.control, .command]), contains(event.locationInWindow) else { return false }
        // AppKit's controls keep the mouse from the moment they're pressed: they only hear of a click once it's one. SwiftUI's are shown pressed at once.
        let frame = window.contentView?.superview ?? window.contentView
        let target = frame?.hitTest(event.locationInWindow)
        // What is hit may be a part of it.
        let segments = sequence(first: target, next: { $0?.superview }).lazy.compactMap { $0 as? NSSegmentedControl }.first { _ in true }
        let keepsMouse = segments != nil || target is NSControl || target is NSText
        if !keepsMouse { window.sendEvent(event) }
        while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if next.type == .leftMouseUp {
                if let segments {
                    Self.click(segments, at: event.locationInWindow)
                } else if keepsMouse {
                    NSApp.postEvent(next, atStart: true)
                    window.sendEvent(event)
                } else {
                    window.sendEvent(next)
                }
                return true
            }
            let (start, point) = (event.locationInWindow, next.locationInWindow)
            guard hypot(point.x - start.x, point.y - start.y) >= Self.slack else { continue }
            // Released far from it, so that it isn't clicked.
            if !keepsMouse, let away = NSEvent.mouseEvent(with: .leftMouseUp, location: NSPoint(x: -10_000, y: -10_000), modifierFlags: [], timestamp: next.timestamp,
                                                         windowNumber: window.windowNumber, context: nil, eventNumber: next.eventNumber, clickCount: 1, pressure: 0) {
                window.sendEvent(away)
            }
            move(window, from: event)
            return true
        }
        return true
    }

    /// Chosen by hand: on macOS 27, segments follow the mouse with gestures of their own, which miss a press that they're only given once it's released.
    private static func click(_ control: NSSegmentedControl, at location: NSPoint) {
        guard control.isEnabled, control.segmentCount > 0, control.bounds.width > 0 else { return }
        // All as wide (`SidebarSegmentedControl`).
        let place = control.convert(location, from: nil).x / control.bounds.width
        let segment = min(max(Int(place * CGFloat(control.segmentCount)), 0), control.segmentCount - 1)
        guard control.isEnabled(forSegment: segment), control.selectedSegment != segment else { return }
        control.selectedSegment = segment
        control.sendAction(control.action, to: control.target)
    }

    private func move(_ window: NSWindow, from event: NSEvent) {
        window.isMovable = true
        drag(window, event)
        // macOS moves it on its own from there, and doesn't say when it's over.
        release?.cancel()
        release = Task { [weak window] in
            while NSEvent.pressedMouseButtons & 1 != 0 { try? await Task.sleep(for: .milliseconds(50)) }
            if let window { Self.holdOrLetGo(window) }
        }
    }
}
