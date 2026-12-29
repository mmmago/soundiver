import AppKit

/// Custom hardware-styled vertical fader and horizontal slider with ⌥-click / double-click reset and pass-through key commands while dragging.
/// Its thumb has its line lit in the accent color. It can have two more ways to be dragged, shown while they're held, or
/// while their key is held over it (`HoverKeys`): with ⌘, a second value (`secondValue`), its thumb's line lit in `secondColor`, then a mark
/// in the groove when it isn't at rest; with ⌃, the same value, `fineScale` times slower, from where it is (its look doesn't change).
final class ResettableNSSlider: NSControl, MotionFollower {
    enum Hand { case main, fine, second }

    var isVertical = false {
        didSet {
            guard isVertical != oldValue else { return }
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }
    var minValue = 0.0 {
        didSet { if minValue != oldValue { needsDisplay = true } }
    }
    var maxValue = 1.0 {
        didSet { if maxValue != oldValue { needsDisplay = true } }
    }
    var step = 0.01
    var resetValue = 0.0
    var numberOfTickMarks = 0 {
        didSet { if numberOfTickMarks != oldValue { needsDisplay = true } }
    }
    var neutralValue: Double? {
        didSet { if neutralValue != oldValue { needsDisplay = true } }
    }
    var indicatorColor: NSColor? {
        didSet { if indicatorColor != oldValue { needsDisplay = true } }
    }
    /// What moves it by itself. While it's held, it's shown where it's set.
    var motion: ControlMotion? {
        didSet { if motion != oldValue, held == nil { needsDisplay = true } }
    }
    /// Dragged with ⌘, from `secondRange`, without steps, and sent with `secondAction`. nil: none.
    var secondValue: Double? {
        didSet { if secondValue != oldValue { needsDisplay = true } }
    }
    var secondRange = -1.0...1.0
    var secondReset = 0.0
    var secondColor = NSColor.systemGreen
    var secondAction: Selector?
    /// Dragged with ⌃: the value moves this many times as far as the mouse would move it. nil: none.
    var fineScale: Double?
    /// What it shows: the value being dragged, or the one whose key is held over it, and nil once released or left.
    var shownChanged: ((Hand?) -> Void)?
    /// What is being dragged.
    private(set) var held: Hand? { didSet { showHand() } }
    /// Pressed (true), then released: one step to undo, whatever the values it went through.
    var editing: ((Bool) -> Void)?

    private var storedValue = 0.0
    private var isDragging = false
    private var shown: Hand?
    private lazy var hover: HoverKeys = {
        let hover = HoverKeys(view: self)
        hover.changed = { [weak self] in self?.showHand() }
        return hover
    }()

    private var hasOtherHands: Bool { secondValue != nil || fineScale != nil }

    /// The hand a click with these keys would drag.
    private func hand(for flags: NSEvent.ModifierFlags) -> Hand {
        if flags.contains(.command), secondValue != nil { return .second }
        if flags.contains(.control), fineScale != nil { return .fine }
        return .main
    }

    /// Held, or the key of another hand over it.
    private func showHand() {
        let hovered = isEnabled && hover.isInside ? hand(for: hover.flags) : nil
        let hand = held ?? (hovered == .main ? nil : hovered)
        guard hand != shown else { return }
        shown = hand
        needsDisplay = true
        shownChanged?(hand)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if hasOtherHands { hover.updateTrackingArea() }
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

    override var isFlipped: Bool { true }

    override var intrinsicContentSize: NSSize {
        isVertical
            ? NSSize(width: 54, height: NSView.noIntrinsicMetric)
            : NSSize(width: NSView.noIntrinsicMetric, height: 27)
    }

    var normalizedValue: CGFloat {
        guard maxValue > minValue else { return 0 }
        return CGFloat(min(max((storedValue - minValue) / (maxValue - minValue), 0), 1))
    }

    private var secondNormalized: CGFloat? {
        guard let secondValue, secondRange.upperBound > secondRange.lowerBound else { return nil }
        return CGFloat(min(max((secondValue - secondRange.lowerBound) / (secondRange.upperBound - secondRange.lowerBound), 0), 1))
    }

    private func normalized(of hand: Hand) -> CGFloat { hand == .second ? secondNormalized ?? 0.5 : normalizedValue }

    /// How long the thumb's travel is, in points.
    private var travelLength: CGFloat {
        let travel = isVertical ? FaderDrawing.verticalTravelRange(in: bounds) : FaderDrawing.horizontalTravelRange(in: bounds)
        return travel.upperBound - travel.lowerBound
    }

    /// Where `point` is along the travel, from 0 to 1.
    private func normalized(at point: CGPoint) -> CGFloat? {
        if isVertical {
            let travel = FaderDrawing.verticalTravelRange(in: bounds)
            guard travel.upperBound > travel.lowerBound else { return nil }
            return min(max((travel.upperBound - point.y) / (travel.upperBound - travel.lowerBound), 0), 1)
        } else {
            let travel = FaderDrawing.horizontalTravelRange(in: bounds)
            guard travel.upperBound > travel.lowerBound else { return nil }
            return min(max((point.x - travel.lowerBound) / (travel.upperBound - travel.lowerBound), 0), 1)
        }
    }

    func value(for point: CGPoint) -> Double {
        guard maxValue > minValue, let normalized = normalized(at: point) else { return minValue }
        return minValue + Double(normalized) * (maxValue - minValue)
    }

    /// Moves `hand` to where `point` is.
    private func move(_ hand: Hand, to point: CGPoint) {
        switch hand {
        case .main, .fine:
            doubleValue = value(for: point)
            sendAction(action, to: target)
        case .second:
            guard let normalized = normalized(at: point) else { return }
            secondValue = secondRange.lowerBound + Double(normalized) * (secondRange.upperBound - secondRange.lowerBound)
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
        let hand = hand(for: event.modifierFlags)
        if event.modifierFlags.contains(.option) || event.clickCount == 2 {
            if hand == .second {
                secondValue = secondReset
                sendAction(secondAction, to: target)
            } else {
                doubleValue = resetValue
                sendAction(action, to: target)
            }
            return
        }

        let startPoint = convert(event.locationInWindow, from: nil)
        let startValue = doubleValue
        let thumbRect = isVertical
            ? FaderDrawing.verticalCapRect(in: bounds, normalized: normalized(of: hand))
            : FaderDrawing.horizontalThumbRect(in: bounds, normalized: normalized(of: hand))
        var grabOffset: CGFloat = 0
        // Finely, it moves from where it is, wherever it's clicked.
        if hand != .fine {
            if thumbRect.insetBy(dx: -3, dy: -3).contains(startPoint) {
                grabOffset = isVertical ? (startPoint.y - thumbRect.midY) : (startPoint.x - thumbRect.midX)
            } else {
                move(hand, to: startPoint)
            }
        }

        held = hand
        isDragging = true
        needsDisplay = true
        defer {
            isDragging = false
            held = nil
            needsDisplay = true
        }

        Self.passingKeys {
            while let next = NSApp.nextEvent(matching: [.leftMouseDragged, .leftMouseUp], until: .distantFuture, inMode: .eventTracking, dequeue: true) {
                if next.type == .leftMouseUp { break }
                let point = convert(next.locationInWindow, from: nil)
                if hand == .fine, let fineScale, travelLength > 0 {
                    let moved = isVertical ? startPoint.y - point.y : point.x - startPoint.x
                    doubleValue = min(max(startValue + Double(moved / travelLength) * (maxValue - minValue) * fineScale, minValue), maxValue)
                    sendAction(action, to: target)
                    continue
                }
                let adjusted = isVertical
                    ? CGPoint(x: point.x, y: point.y - grabOffset)
                    : CGPoint(x: point.x - grabOffset, y: point.y)
                move(hand, to: adjusted)
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let accent = indicatorColor ?? .controlAccentColor
        let neutralNormalized: CGFloat? = neutralValue.flatMap { neutral in
            guard maxValue > minValue else { return nil }
            return CGFloat((neutral - minValue) / (maxValue - minValue))
        }

        let thumb = normalized(of: shown ?? .main), motion = shown == nil ? motion : nil
        // The second value, when it isn't at rest, is a mark in the groove while the main one is shown.
        let mark = shown == .second || secondValue == nil || secondValue == secondReset ? nil : secondNormalized.map { ($0, secondColor) }
        if isVertical {
            FaderDrawing.drawVerticalFader(
                in: context,
                bounds: bounds,
                normalized: thumb,
                motion: motion,
                marks: numberOfTickMarks,
                neutralNormalized: neutralNormalized,
                accent: shown == .second ? secondColor : accent,
                isDark: isDark,
                isPressed: isDragging,
                mark: mark
            )
        } else {
            FaderDrawing.drawHorizontalSlider(
                in: context,
                bounds: bounds,
                normalized: thumb,
                motion: motion,
                marks: numberOfTickMarks,
                neutralNormalized: neutralNormalized,
                accent: accent,
                isDark: isDark,
                isPressed: isDragging,
                line: shown == .second ? secondColor : accent,
                mark: mark
            )
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    // MARK: - Accessibility

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .slider }
    override func accessibilityOrientation() -> NSAccessibilityOrientation { isVertical ? .vertical : .horizontal }
    override func accessibilityMinValue() -> Any? { minValue }
    override func accessibilityMaxValue() -> Any? { maxValue }
    override func accessibilityValue() -> Any? { doubleValue }

    override func accessibilityPerformIncrement() -> Bool {
        doubleValue = min(maxValue, doubleValue + step)
        sendAction(action, to: target)
        return true
    }

    override func accessibilityPerformDecrement() -> Bool {
        doubleValue = max(minValue, doubleValue - step)
        sendAction(action, to: target)
        return true
    }

    /// The drag loop only reads the mouse: the keys would wait until it's released. With this, Space plays while the pitch changes.
    static func passingKeys(during drag: () -> Void) {
        let keys = Timer(timeInterval: 0.01, repeats: true) { _ in
            MainActor.assumeIsolated {
                while let key = NSApp.nextEvent(matching: [.keyDown, .keyUp], until: nil, inMode: .eventTracking, dequeue: true) { NSApp.sendEvent(key) }
            }
        }
        RunLoop.main.add(keys, forMode: .common)
        defer { keys.invalidate() }
        drag()
    }
}
