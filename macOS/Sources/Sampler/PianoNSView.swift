import AppKit

/// The keys of a piano, played with the mouse: dragged across, it goes from one key to the next. Each says which key of the computer plays it.
final class PianoNSView: NSView {
    private let sampler: SamplerModel
    private var pressed: Set<Int> = []
    private var first = SamplerRenderer.rootNote
    private var color = NSColor.controlAccentColor
    private var labels: [Int: String] = [:]
    /// The key under the mouse, while it's down.
    private var held: Int?

    init(sampler: SamplerModel) {
        self.sampler = sampler
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Piano")
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func update(pressed: Set<Int>, first: Int, color: NSColor) {
        // The layout of the keyboard may have changed since.
        if labels.isEmpty || first != self.first { labels = ComputerKeys.labels() }
        self.pressed = pressed
        self.first = first
        self.color = color
        needsDisplay = true
    }

    private var layout: PianoLayout { PianoLayout(size: bounds.size, first: first) }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        let layout = layout
        NSColor(white: 0.1, alpha: 1).setFill()
        bounds.fill()
        for note in layout.shownNotes where !PianoLayout.isBlack(note) { drawKey(note, in: layout.rect(of: note).insetBy(dx: 0.5, dy: 0), isBlack: false) }
        for note in layout.shownNotes where PianoLayout.isBlack(note) { drawKey(note, in: layout.rect(of: note), isBlack: true) }
        // Notes played past either end, from a MIDI keyboard.
        color.setFill()
        if pressed.contains(where: { $0 < layout.shownNotes.lowerBound }) { CGRect(x: 0, y: 0, width: 3, height: bounds.height).fill() }
        if pressed.contains(where: { $0 > layout.shownNotes.upperBound }) { CGRect(x: bounds.maxX - 3, y: 0, width: 3, height: bounds.height).fill() }
    }

    private func drawKey(_ note: Int, in rect: CGRect, isBlack: Bool) {
        let isPressed = pressed.contains(note)
        // Only the bottom corners are rounded: the top is under the edge.
        let path = NSBezierPath(roundedRect: CGRect(x: rect.minX, y: rect.minY - 4, width: rect.width, height: rect.height + 4), xRadius: 2.5, yRadius: 2.5)
        (isPressed ? color : NSColor(white: isBlack ? 0.13 : 0.93, alpha: 1)).setFill()
        path.fill()
        if isBlack {
            NSColor(white: 0, alpha: 1).setStroke()
            path.stroke()
        }
        // Low, there's no room for them under the black keys.
        guard bounds.height >= 48 else { return }
        let letter = labels[note - first]
        // The Cs are named, unless a key of the computer plays them.
        guard let text = letter ?? (note % 12 == 0 ? PianoLayout.name(of: note) : nil) else { return }
        let ink = NSColor(white: isBlack && !isPressed ? 0.95 : 0.1, alpha: letter == nil ? 0.55 : 1)
        let string = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: letter == nil || isBlack ? 8 : 10, weight: letter == nil ? .regular : .semibold),
                                                                  .foregroundColor: ink])
        let size = string.size()
        string.draw(at: CGPoint(x: rect.midX - size.width / 2, y: rect.maxY - size.height - 3))
    }

    // MARK: Mouse

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) { play(at: event) }
    override func mouseDragged(with event: NSEvent) { play(at: event) }

    override func mouseUp(with event: NSEvent) {
        held.map(sampler.release)
        held = nil
    }

    private func play(at event: NSEvent) {
        let note = layout.note(at: convert(event.locationInWindow, from: nil))
        guard note != held else { return }
        held.map(sampler.release)
        held = note
        note.map(sampler.pressOwnKey)
    }
}
