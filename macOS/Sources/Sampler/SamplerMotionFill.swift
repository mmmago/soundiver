import SwiftUI

/// Behind a button or a menu that the LFOs move, which has no thumb nor pointer: what they do of it.
struct SamplerMotionFill: NSViewRepresentable {
    enum Style: Equatable {
        /// On or off, lit as strong as the time it's on.
        case lamp(on: NSColor, off: NSColor, isOn: Bool)
        /// Filled from the left to where it is.
        case bar(NSColor)
    }

    let source: MotionSource
    let style: Style
    let cornerRadius: CGFloat

    func makeNSView(context: Context) -> SamplerMotionFillNSView { SamplerMotionFillNSView() }

    func updateNSView(_ view: SamplerMotionFillNSView, context: Context) {
        view.style = style
        view.cornerRadius = cornerRadius
        source.move(view)
    }
}

final class SamplerMotionFillNSView: NSView, MotionFollower {
    var style = SamplerMotionFill.Style.bar(.clear) { didSet { if style != oldValue { needsDisplay = true } } }
    var cornerRadius: CGFloat = 0 { didSet { if cornerRadius != oldValue { needsDisplay = true } } }
    var motion: ControlMotion? { didSet { if motion != oldValue { needsDisplay = true } } }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        NSBezierPath(roundedRect: bounds, xRadius: cornerRadius, yRadius: cornerRadius).addClip()
        switch style {
        case .lamp(let on, let off, let isOn):
            off.setFill()
            bounds.fill(using: .sourceOver)
            on.withAlphaComponent(motion.map { $0.places(own: isOn ? 1 : 0).reduce(0) { $0 + $1.position * $1.weight } } ?? (isOn ? 1 : 0)).setFill()
            bounds.fill(using: .sourceOver)
        case .bar(let color):
            // It has no place of its own to go back to: it fades.
            guard let motion else { return }
            ControlMotion.parts(motion.places, turn: { $0 * bounds.width }, from: 0, to: bounds.width) { from, to, share in
                color.withAlphaComponent(0.45 * share * (1 - motion.rest)).setFill()
                CGRect(x: from, y: 0, width: to - from, height: bounds.height).fill(using: .sourceOver)
            }
        }
    }
}
