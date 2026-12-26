import AppKit

/// A round knob in the style of the faders (`FaderDrawing.drawKnob`): dragged right or up to turn it clockwise, ⌥-click or double-click
/// to reset. With ⌘, the same turn a second value (only with a `secondAction`: otherwise ⌘ changes nothing), shown in its own color while it's held or while ⌘ is held over it, then by a line
/// across the groove. The keys go on working while it's dragged, as with the sliders. Disabled, it's only a trace of itself (alpha 0.3).
final class KnobNSView: NSControl, MotionFollower {
    enum Hand { case main, second }

    var minValue = -1.0
    var maxValue = 1.0
    var step = 0.01
    var resetValue = 0.0
    /// The value the groove is lit from. nil: the one in the middle.
    var restValue: Double?
    /// The drag, in points, from one end to the other.
    var dragLength: CGFloat = 150
    var indicatorColor: NSColor? {
        didSet { if indicatorColor != oldValue { needsDisplay = true } }
    }
    /// What moves it by itself. While it's held, it's shown where it's set.
    var motion: ControlMotion? {
        didSet { if motion != oldValue, held == nil { needsDisplay = true } }
    }
    /// The second value, from `minValue` to `maxValue` and without steps, and what is sent when it's turned.
    var secondValue = 0.0 {
        didSet { if secondValue != oldValue { needsDisplay = true } }
    }
    var secondColor = NSColor.systemGreen
    /// nil: there is no second value.
    var secondAction: Selector?
    /// What it shows: the value held, or the second one while ⌘ is held over it, and nil once released or left. What it says can be shown
    /// elsewhere meanwhile.
    var shownChanged: ((Hand?) -> Void)?
    /// Pressed (true), then released: one step to undo, whatever the values it went through.
    var editing: ((Bool) -> Void)?

    private var storedValue = 0.0
    private var held: Hand? { didSet { showHand() } }
    private lazy var hover: HoverKeys = {
        let hover = HoverKeys(view: self)
        hover.changed = { [weak self] in self?.showHand() }
        return hover
    }()
    private var shown: Hand?

    private var hasSecond: Bool { secondAction != nil }

    /// Held, or ⌘ over it.
    private func showHand() {
        let hand = held ?? (hasSecond && isEnabled && hover.isInside && hover.flags.contains(.command) ? .second : nil)
        guard hand != shown else { return }
        shown = hand
        needsDisplay = true
        shownChanged?(hand)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        hover.updateTrackingArea()
    }

    override var doubleValue: Double {
        get { storedValue }
        set {
            if storedValue != newValue {
                storedValue = newValue
                needsDisplay = true
            }
        }
    }

    override var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            needsDisplay = true
            // Set from SwiftUI's update: what it shows is told once it's done.
            Task { @MainActor [weak self] in self?.showHand() }
        }
    }

    override var isFlipped: Bool { true }

    private func normalized(_ value: Double) -> CGFloat {
        guard maxValue > minValue else { return 0.5 }
        return CGFloat(min(max((value - minValue) / (maxValue - minValue), 0), 1))
    }

    private func value(of hand: Hand) -> Double { hand == .main ? storedValue : secondValue }

    private func turn(_ hand: Hand, to value: Double) {
        switch hand {
        case .main:
            doubleValue = value
            sendAction(action, to: target)
        case .second:
            secondValue = value
            sendAction(secondAction, to: target)
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        // Out of the search field, so that the single-key commands work after a change.
        if window?.firstResponder is NSText { window?.makeFirstResponder(nil) }
        editing?(true)
        defer { editing?(false) }
        let hand: Hand = hasSecond && event.modifierFlags.contains(.command) ? .second : .main
        if event.modifierFlags.contains(.option) || event.clickCount == 2 {
            turn(hand, to: resetValue)
            return
        }
        let start = convert(event.locationInWindow, from: nil)
        let startValue = value(of: hand)
        held = hand
        defer { held = nil }
        ResettableNSSlider.passingKeys {
            while let next = NSApp.nextEvent(matching: [.leftMouseDragged, .leftMouseUp], until: .distantFuture, inMode: .eventTracking, dequeue: true) {
                if next.type == .leftMouseUp { break }
                let point = convert(next.locationInWindow, from: nil)
                // Right and up turn it clockwise.
                let moved = Double((point.x - start.x) - (point.y - start.y))
                let value = startValue + moved / Double(dragLength) * (maxValue - minValue)
                let stepped = hand == .main && step > 0 ? (value / step).rounded() * step : value
                let clamped = min(max(stepped, minValue), maxValue)
                if clamped != self.value(of: hand) { turn(hand, to: clamped) }
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        if !isEnabled {
            context.setAlpha(0.3)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
        }
        let isSecond = shown == .second
        FaderDrawing.drawKnob(in: context, bounds: bounds, normalized: normalized(value(of: shown ?? .main)), motion: shown == nil ? motion : nil, rest: restValue.map(normalized) ?? 0.5,
                              accent: isSecond ? secondColor : indicatorColor ?? .controlAccentColor,
                              mark: !hasSecond || isSecond || secondValue == resetValue ? nil : (normalized(secondValue), secondColor), isDark: isDark, isPressed: held != nil)
        if !isEnabled { context.endTransparencyLayer() }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    // MARK: - Accessibility

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .slider }
    override func accessibilityMinValue() -> Any? { minValue }
    override func accessibilityMaxValue() -> Any? { maxValue }
    override func accessibilityValue() -> Any? { doubleValue }

    override func accessibilityPerformIncrement() -> Bool {
        doubleValue = min(maxValue, doubleValue + step * 10)
        sendAction(action, to: target)
        return true
    }

    override func accessibilityPerformDecrement() -> Bool {
        doubleValue = max(minValue, doubleValue - step * 10)
        sendAction(action, to: target)
        return true
    }
}
