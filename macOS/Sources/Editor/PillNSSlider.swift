import AppKit

/// A small slider that is its own value: a pill lit from its left end, with what it says inside. Its value goes from 0 to 1. Dragged sideways from where it is, twice as far as it's wide so
/// that it's precise; ⌥-click or double-click to reset. The keys go on working while it's dragged, as with the other sliders.
final class PillNSSlider: NSControl, MotionFollower {
    var resetValue = 0.0
    var text = "" { didSet { if text != oldValue { needsDisplay = true } } }
    var color = NSColor.controlAccentColor { didSet { if color != oldValue { needsDisplay = true } } }
    /// What moves it by itself. While it's held, it's shown where it's set.
    var motion: ControlMotion? { didSet { if motion != oldValue, !isHeld { needsDisplay = true } } }
    /// Told where it's dragged to. Whoever is told sets `doubleValue`.
    var moved: (Double) -> Void = { _ in }
    /// Pressed (true), then released: one step to undo.
    var editing: (Bool) -> Void = { _ in }
    private var storedValue = 0.0
    private var isHeld = false { didSet { if isHeld != oldValue { needsDisplay = true } } }

    override var doubleValue: Double {
        get { storedValue }
        set {
            guard newValue != storedValue else { return }
            storedValue = newValue
            needsDisplay = true
        }
    }

    override var isFlipped: Bool { true }
    override var isEnabled: Bool { didSet { if isEnabled != oldValue { needsDisplay = true } } }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled, bounds.width > 0 else { return }
        // Out of the search field, so that the single-key commands work after a change.
        if window?.firstResponder is NSText { window?.makeFirstResponder(nil) }
        editing(true)
        defer { editing(false) }
        if event.modifierFlags.contains(.option) || event.clickCount == 2 { return moved(resetValue) }
        let start = event.locationInWindow.x, first = doubleValue
        isHeld = true
        defer { isHeld = false }
        ResettableNSSlider.passingKeys {
            while let next = NSApp.nextEvent(matching: [.leftMouseDragged, .leftMouseUp], until: .distantFuture, inMode: .eventTracking, dequeue: true) {
                if next.type == .leftMouseUp { break }
                moved((first + Double((next.locationInWindow.x - start) / (2 * bounds.width))).clamped(0, 1))
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let pill = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: bounds.height / 2 - 0.5, yRadius: bounds.height / 2 - 0.5), width = bounds.width
        NSColor.quaternaryLabelColor.setFill()
        pill.fill()
        NSGraphicsContext.saveGraphicsState()
        pill.addClip()
        func light(_ from: CGFloat, _ to: CGFloat, _ share: CGFloat) {
            guard to > from, share > 0.004 else { return }
            color.withAlphaComponent((isHeld ? 0.8 : 0.6) * share).setFill()
            CGRect(x: from, y: 0, width: to - from, height: bounds.height).fill()
        }
        let places = (isHeld ? nil : motion)?.places(own: storedValue) ?? [.init(position: storedValue, weight: 1)]
        if places.count > 1 {
            // Each part, as strong as the time it's lit.
            ControlMotion.parts(places, turn: { $0 * width }, from: 0, to: width, draw: light)
        } else {
            light(0, places[0].position * width, 1)
        }
        NSGraphicsContext.restoreGraphicsState()
        let label = NSAttributedString(string: text, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .semibold), .foregroundColor: NSColor.labelColor]), size = label.size()
        label.draw(at: CGPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2))
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    // MARK: - Accessibility

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .slider }
    override func accessibilityMinValue() -> Any? { 0 }
    override func accessibilityMaxValue() -> Any? { 1 }
    override func accessibilityValue() -> Any? { doubleValue }
    override func accessibilityPerformIncrement() -> Bool { step(by: 0.05) }
    override func accessibilityPerformDecrement() -> Bool { step(by: -0.05) }

    private func step(by distance: Double) -> Bool {
        guard isEnabled else { return false }
        moved((doubleValue + distance).clamped(0, 1))
        return true
    }
}
