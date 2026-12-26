import AppKit

/// A slider with two hands, in the style of the others: the low end and the high end of a range, from 0 to 1. They're linked: one dragged, the
/// other goes as far the other way, unless ⌘ is held as it's taken. Between them, or with ⇧ anywhere, both are dragged together. ⌥-click or double-click to reset.
final class RangeNSSlider: NSControl {
    private enum Hand { case low, high, both }

    /// In a narrow place: thin hands, dragged further for the same way.
    var isCompact = false { didSet { if isCompact != oldValue { needsDisplay = true } } }
    var range = SamplerLFO.Range() { didSet { if range != oldValue { needsDisplay = true } } }
    /// What moves each hand by itself. While one is held, they're shown where they're set.
    var lowMotion: ControlMotion? { didSet { if lowMotion != oldValue { needsDisplay = true } } }
    var highMotion: ControlMotion? { didSet { if highMotion != oldValue { needsDisplay = true } } }
    var color = NSColor.controlAccentColor { didSet { if color != oldValue { needsDisplay = true } } }
    /// Told where the hands are dragged to. Whoever is told sets `range`.
    var moved: (SamplerLFO.Range) -> Void = { _ in }
    /// Pressed (true), then released: one step to undo.
    var editing: (Bool) -> Void = { _ in }
    private var held: Hand? { didSet { if held != oldValue { needsDisplay = true } } }

    override var isFlipped: Bool { true }
    override var isEnabled: Bool { didSet { if isEnabled != oldValue { needsDisplay = true } } }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private static let thinHand = CGSize(width: 5, height: 14), compactDrag: CGFloat = 90

    private var rects: (low: CGRect, high: CGRect) {
        guard isCompact else { return FaderDrawing.rangeThumbRects(in: bounds, low: range.low, high: range.high) }
        let size = Self.thinHand, travel = max(0, bounds.width - 2 - 2 * size.width), y = bounds.midY - size.height / 2
        return (CGRect(origin: CGPoint(x: 1 + CGFloat(range.low) * travel, y: y), size: size), CGRect(origin: CGPoint(x: 1 + size.width + CGFloat(range.high) * travel, y: y), size: size))
    }

    private func hand(at point: CGPoint) -> Hand {
        let rects = rects
        if point.x <= rects.low.maxX { return .low }
        if point.x >= rects.high.minX { return .high }
        return .both
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        if window?.firstResponder is NSText { window?.makeFirstResponder(nil) }
        editing(true)
        defer { editing(false) }
        if event.modifierFlags.contains(.option) || event.clickCount == 2 { return moved(SamplerLFO.Range()) }
        let start = convert(event.locationInWindow, from: nil), hand = event.modifierFlags.contains(.shift) ? .both : hand(at: start), first = range, isAlone = event.modifierFlags.contains(.command)
        let travel = isCompact ? Self.compactDrag : FaderDrawing.rangeTravel(in: bounds)
        guard travel > 0 else { return }
        held = hand
        defer { held = nil }
        ResettableNSSlider.passingKeys {
            while let next = NSApp.nextEvent(matching: [.leftMouseDragged, .leftMouseUp], until: .distantFuture, inMode: .eventTracking, dequeue: true) {
                if next.type == .leftMouseUp { break }
                // On steps of 1 %.
                let distance = (Double((convert(next.locationInWindow, from: nil).x - start.x) / travel) * 100).rounded() / 100
                var range = first
                switch hand {
                case .low: if isAlone { range.moveLow(to: first.low + distance) } else { range.widen(by: -distance) }
                case .high: if isAlone { range.moveHigh(to: first.high + distance) } else { range.widen(by: distance) }
                case .both: range.shift(by: distance)
                }
                moved(range)
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        if isCompact { return drawCompact() }
        FaderDrawing.drawRangeSlider(in: context, bounds: bounds, low: range.low, high: range.high, lowMotion: held == nil ? lowMotion : nil, highMotion: held == nil ? highMotion : nil, color: color, isDark: effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua,
                                     isLowPressed: held == .low || held == .both, isHighPressed: held == .high || held == .both)
    }

    private func drawCompact() {
        func fill(_ rect: CGRect, _ radius: CGFloat, _ color: NSColor) {
            color.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
        }
        let rects = rects
        fill(CGRect(x: 1, y: bounds.midY - 1.5, width: max(0, bounds.width - 2), height: 3), 1.5, .quaternaryLabelColor)
        fill(CGRect(x: rects.low.midX, y: bounds.midY - 1.5, width: rects.high.midX - rects.low.midX, height: 3), 0, color.withAlphaComponent(0.8))
        for (rect, isHeld) in [(rects.low, held == .low || held == .both), (rects.high, held == .high || held == .both)] {
            fill(rect.insetBy(dx: 0.5, dy: 0), 2, isHeld ? color.blended(withFraction: 0.5, of: .white) ?? color : color)
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .slider }
    override func accessibilityValue() -> Any? { "\(Int((range.low * 100).rounded())) to \(Int((range.high * 100).rounded())) percent" }
}
