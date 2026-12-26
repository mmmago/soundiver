import SwiftUI

/// The window of a plug-in: the DAW puts it in its own. Dragged by its corner, it asks the DAW for another size, or takes it.
final class PluginView: NSView {
    private let resize: (CGSize) -> Bool
    private let least: () -> CGSize
    private var start: (mouse: CGPoint, size: CGSize)?
    private static let corner: CGFloat = 16
    private let grip = PluginGrip()

    init(_ content: some View, size: CGSize, isResizable: Bool = true, least: @escaping () -> CGSize, resize: @escaping (CGSize) -> Bool) {
        self.resize = resize
        self.least = least
        super.init(frame: CGRect(origin: .zero, size: size))
        let hosted = NSHostingView(rootView: content)
        // The DAW chooses the size, not the content.
        hosted.sizingOptions = []
        hosted.safeAreaRegions = []
        hosted.frame = bounds
        hosted.autoresizingMask = [.width, .height]
        addSubview(hosted)
        if isResizable {
            grip.dragged = { [weak self] in self?.drag($0) }
            addSubview(grip)
        }
        appearance = UserDefaults.soundiver.string(forKey: "appearanceMode").flatMap(AppearanceMode.init).map(\.appearance) ?? AppearanceMode.dark.appearance
        layoutGrip()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layoutGrip()
    }

    private func layoutGrip() { grip.frame = CGRect(x: bounds.maxX - Self.corner, y: bounds.maxY - Self.corner, width: Self.corner, height: Self.corner) }

    private func drag(_ event: NSEvent) {
        let mouse = NSEvent.mouseLocation
        switch event.type {
        case .leftMouseDown: start = (mouse, bounds.size)
        case .leftMouseDragged:
            guard let start else { return }
            let least = least(), size = CGSize(width: max(least.width, start.size.width + mouse.x - start.mouse.x).rounded(), height: max(least.height, start.size.height - mouse.y + start.mouse.y).rounded())
            if size != bounds.size { ask(for: size) }
        default: start = nil
        }
    }

    /// Never less than what its content needs.
    func grow() {
        let least = least(), size = CGSize(width: max(least.width, bounds.width), height: max(least.height, bounds.height))
        if size != bounds.size { ask(for: size) }
    }

    private func ask(for size: CGSize) { if resize(size), frame.size != size { setFrameSize(size) } }
}

/// The corner that is dragged.
private final class PluginGrip: NSView {
    var dragged: (NSEvent) -> Void = { _ in }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { dragged(event) }
    override func mouseDragged(with event: NSEvent) { dragged(event) }
    override func mouseUp(with event: NSEvent) { dragged(event) }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .frameResize(position: .bottomRight, directions: .all)) }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.tertiaryLabelColor.setStroke()
        let lines = NSBezierPath()
        for inset in [4.0, 8, 12] {
            lines.move(to: CGPoint(x: bounds.maxX - 2, y: bounds.maxY - inset))
            lines.line(to: CGPoint(x: bounds.maxX - inset, y: bounds.maxY - 2))
        }
        lines.stroke()
    }
}
