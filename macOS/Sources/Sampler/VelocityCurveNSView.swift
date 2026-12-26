import AppKit

/// The velocity curve: how hard a key is hit from left to right, what the sampler plays from bottom to top. Its two ends are dragged up and down, and it
/// bends from anywhere between them. ⌥-click or double-click to put back what is dragged there. A dot shows the last key played.
final class VelocityCurveNSView: NSView {
    enum Part { case low, high, bend }

    var changed: (VelocityCurve) -> Void = { _ in }
    private var curve = VelocityCurve()
    /// How hard the last key was hit.
    private var last: Double?
    private var color = NSColor.controlAccentColor
    private var dragged: Part? { didSet { if dragged != oldValue { needsDisplay = true } } }

    private static let inset: CGFloat = 7, endWidth: CGFloat = 20

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Velocity Curve")
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func update(curve: VelocityCurve, last: Double?, color: NSColor) {
        guard curve != self.curve || last != self.last || color != self.color else { return }
        (self.curve, self.last, self.color) = (curve, last, color)
        needsDisplay = true
    }

    // MARK: Geometry

    private var area: CGRect { bounds.insetBy(dx: Self.inset, dy: Self.inset) }
    private func place(_ velocity: Double, _ output: Double) -> CGPoint { CGPoint(x: area.minX + CGFloat(velocity) * area.width, y: area.maxY - CGFloat(output) * area.height) }

    private func part(at point: CGPoint) -> Part {
        if point.x <= Self.endWidth { return .low }
        return point.x >= bounds.width - Self.endWidth ? .high : .bend
    }

    // MARK: Mouse

    override func mouseDown(with event: NSEvent) {
        if window?.firstResponder is NSText { window?.makeFirstResponder(nil) }
        let part = part(at: convert(event.locationInWindow, from: nil))
        if event.modifierFlags.contains(.option) || event.clickCount == 2 {
            var curve = curve
            switch part {
            case .low: curve.low = 0
            case .high: curve.high = 1
            case .bend: curve.bend = 0
            }
            return changed(curve)
        }
        dragged = part
        drag(event)
    }

    override func mouseDragged(with event: NSEvent) { drag(event) }
    override func mouseUp(with event: NSEvent) { dragged = nil }

    private func drag(_ event: NSEvent) {
        guard let dragged, area.width > 0, area.height > 0 else { return }
        let point = convert(event.locationInWindow, from: nil), output = Double((area.maxY - point.y) / area.height).clamped(0, 1)
        var curve = curve
        switch dragged {
        case .low: curve.low = output
        case .high: curve.high = output
        case .bend: curve.bend(through: output, at: Double((point.x - area.minX) / area.width))
        }
        changed(curve)
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeUpDown) }

    // MARK: Drawing

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        (effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(white: 0.05, alpha: 1) : .textBackgroundColor).setFill()
        bounds.fill()
        NSColor.separatorColor.setFill()
        for part in [0, 0.25, 0.5, 0.75, 1] {
            let point = place(part, part)
            CGRect(x: area.minX, y: point.y - 0.25, width: area.width, height: 0.5).fill(using: .sourceOver)
            CGRect(x: point.x - 0.25, y: area.minY, width: 0.5, height: area.height).fill(using: .sourceOver)
        }
        let line = stride(from: 0, through: 1, by: 0.02).map { place($0, curve.output($0)) }
        context.addLines(between: line + [place(1, 0), place(0, 0)])
        context.closePath()
        context.setFillColor(color.withAlphaComponent(0.15).cgColor)
        context.fillPath()
        context.addLines(between: line)
        context.setStrokeColor(color.cgColor)
        context.setLineWidth(dragged == .bend ? 2.5 : 1.5)
        context.strokePath()
        dot(place(0, curve.low), radius: dragged == .low ? 5 : 4, color)
        dot(place(1, curve.high), radius: dragged == .high ? 5 : 4, color)
        if let last { dot(place(last, curve.output(last)), radius: 3, .labelColor) }
        guard let text else { return }
        let string = NSAttributedString(string: text, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .regular), .foregroundColor: NSColor.secondaryLabelColor])
        string.draw(at: CGPoint(x: area.maxX - string.size().width - 6, y: area.maxY - string.size().height - 2))
    }

    /// The end that is dragged, or what the last key became.
    private var text: String? {
        func midi(_ velocity: Double) -> String { "\(Int((velocity * 127).rounded()))" }
        switch dragged {
        case .low?: return midi(curve.low)
        case .high?: return midi(curve.high)
        default: return last.map { "\(midi($0)) → \(midi(curve.output($0)))" }
        }
    }

    private func dot(_ center: CGPoint, radius: CGFloat, _ color: NSColor) {
        color.setFill()
        NSBezierPath(ovalIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)).fill()
    }
}
