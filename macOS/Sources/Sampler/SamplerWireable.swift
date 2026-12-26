import SwiftUI

extension View {
    /// A control that the modulations can move: marked in the color of what does, moving with it, and clicked to wire it while that's asked for.
    /// `showsBar`: it has nothing that moves by itself.
    func wireable(_ parameter: SamplerParameter, strip: Int? = nil, showsBar: Bool = false, in sampler: SamplerModel) -> some View {
        modifier(SamplerWireable(sampler: sampler, targets: [.parameter(parameter, strip: strip ?? sampler.selection)], showsBar: showsBar))
    }

    /// The same for a control of the LFO shown, which only the others can move: `parameters` are all in it. `isWired`: a click wires it to the LFO shown.
    func wireable(_ parameters: [SamplerParameter], ofLFO lfo: Int, isWired: Bool = false, showsBar: Bool = false, in sampler: SamplerModel) -> some View {
        modifier(SamplerWireable(sampler: sampler, targets: parameters.map { .lfo(lfo, $0, strip: sampler.selection) }, isWired: isWired, showsBar: showsBar))
    }

    /// The same for what the surround panel shows, that of all the sources selected: `targets` are theirs, and a click wires them all.
    func wireable(_ targets: [SamplerTarget], showsBar: Bool = false, in sampler: SamplerModel) -> some View {
        modifier(SamplerWireable(sampler: sampler, targets: targets, showsBar: showsBar, wiresAll: true))
    }
}

extension View {
    /// The tab of an ENV, clicked while a modulation of the list asks for its source.
    func wireable(as source: SamplerSource, in sampler: SamplerModel) -> some View {
        overlay { if case .source? = sampler.wiring { SamplerWireSpot(color: source.color) { sampler.wire(source) }.padding(-3) } }
    }
}

struct SamplerWireable: ViewModifier {
    let sampler: SamplerModel
    let targets: [SamplerTarget]
    var isWired = true
    var showsBar = false
    var wiresAll = false

    func body(content: Content) -> some View {
        let sources = Set(targets.flatMap(sampler.sources(moving:))).sorted { $0.place < $1.place }, motion = targets.first.map { MotionSource(motion: sampler.motion, target: $0) }
        content
            .environment(\.motionSource, motion)
            .background {
                if showsBar, let motion, let source = sources.first { SamplerMotionFill(source: motion, style: .bar(source.color), cornerRadius: 10) }
            }
            .overlay(alignment: .topLeading) {
                if !sources.isEmpty {
                    HStack(spacing: 2) {
                        ForEach(sources) { Circle().fill(Color(nsColor: $0.color)).frame(width: 6, height: 6) }
                    }
                    .offset(x: -2, y: -2)
                    .allowsHitTesting(false)
                    .accessibilityLabel("Moved by \(sources.map(sampler.title(of:)).formatted())")
                }
            }
            .overlay {
                if sampler.isWiring, isWired || sampler.wiring != .shown { SamplerWireSpot(color: sampler.wiringColor) { if wiresAll { sampler.wire(targets) } else { sampler.wire(targets[0]) } }.padding(-3) }
            }
    }
}

/// Over a control, a view of its own: the clicks don't go through to the control.
private struct SamplerWireSpot: NSViewRepresentable {
    let color: NSColor
    let clicked: () -> Void

    func makeNSView(context: Context) -> SamplerWireSpotNSView { SamplerWireSpotNSView() }
    func updateNSView(_ view: SamplerWireSpotNSView, context: Context) {
        view.color = color
        view.clicked = clicked
    }
}

final class SamplerWireSpotNSView: NSView {
    var color = NSColor.controlAccentColor { didSet { needsDisplay = true } }
    var clicked: () -> Void = {}
    private var isHovered = false { didSet { if isHovered != oldValue { needsDisplay = true } } }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { clicked() }
    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.75, dy: 0.75), xRadius: 5, yRadius: 5)
        color.withAlphaComponent(isHovered ? 0.4 : 0.15).setFill()
        path.fill()
        path.lineWidth = 1.5
        color.withAlphaComponent(isHovered ? 1 : 0.7).setStroke()
        path.stroke()
    }
}
