import AppKit

/// One line of a track (`SamplerLine`) or one of its ENVs, showing the same part of the sound as its waveform. A click on the line adds a point, ⌘-click off the
/// line adds one where the mouse is, points are dragged (⇧ keeps them in time), and ⌥-click or the right-click menu removes one.
/// ⌘-drag bends the line between two points (⌥-click: straight again), ⇧-drag moves that part of it, or the whole line from anywhere else.
final class SamplerLineNSView: NSView, MotionFollower {
    private let sampler: SamplerModel
    private var sample: SampleData?
    private var region = SampleRegion(frames: 0)
    private var envelope = Envelope()
    private var subject = SamplerLineSubject.line(.amp)
    /// What a height means.
    private var text: (Double) -> String = { _ in "" }
    private var color = NSColor.controlAccentColor

    private enum Target: Equatable {
        /// `height`: where a click would add a point, on the line or under the mouse.
        case point(Int), line(frame: Int, height: Double)
        /// The part that starts at this point, to bend or to put back straight.
        case bend(Int), straighten(Int)
        /// These points, to move together. None: the line has no point yet.
        case shift(Range<Int>)
    }
    private var hovered: Target?
    private enum Drag {
        case point(Int)
        /// `grab`: from the mouse to the line, so that it doesn't jump under it.
        case bend(Int, grab: CGFloat)
        case shift(Range<Int>, from: Envelope, at: CGPoint)
    }
    private var dragged: Drag? { didSet { if (dragged == nil) != (oldValue == nil) { if dragged == nil { sampler.endEdit() } else { sampler.beginEdit() } } } }
    private var lit: Target? {
        switch dragged {
        case .point(let index)?: .point(index)
        case .bend(let index, _)?: .bend(index)
        case .shift(let points, _, _)?: .shift(points)
        case nil: hovered
        }
    }
    /// ⌘, ⇧ and ⌥ show what they would do before the click.
    private lazy var hover: HoverKeys = {
        let hover = HoverKeys(view: self)
        hover.changed = { [weak self, weak hover] in
            guard let self, let hover, hover.isInside, let window = self.window else { return }
            self.updateHover(at: self.convert(window.mouseLocationOutsideOfEventStream, from: nil), flags: hover.flags)
        }
        return hover
    }()
    private let playheads = SamplerPlayheadLayers()
    /// An LFO has taken its place: the line is only a trace, and what moves is level, up and down.
    var motion: ControlMotion? { didSet { if motion != oldValue { needsDisplay = true } } }

    private static let inset: CGFloat = 8
    private static let background = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(white: 0.05, alpha: 1) : .textBackgroundColor
    }

    init(sampler: SamplerModel) {
        self.sampler = sampler
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .duringViewResize
        layer?.addSublayer(playheads.layer)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Envelope line")
        sampler.viewport.line = self
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func update(sample: SampleData?, region: SampleRegion, envelope: Envelope, subject: SamplerLineSubject, color: NSColor, text: @escaping (Double) -> String) {
        if sample != self.sample || subject != self.subject {
            dragged = nil
            hovered = nil
        }
        self.sample = sample
        self.region = region
        self.envelope = envelope
        self.subject = subject
        self.color = color
        self.text = text
        if let motionTarget {
            MotionSource(motion: sampler.motion, target: motionTarget).move(self)
        } else {
            sampler.motion.unfollow(self)
            motion = nil
        }
        viewportMoved()
    }

    /// Nothing moves an ENV.
    private var motionTarget: SamplerTarget? {
        guard case .line(let line) = subject else { return nil }
        return .parameter(SamplerParameter(line), strip: sampler.selection)
    }

    /// Its width isn't the waveform's.
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        viewportMoved()
    }

    func viewportMoved() {
        playheadMoved()
        needsDisplay = true
    }

    func playheadMoved() {
        playheads.show(sampler.viewport.playheads.map { x(of: $0) }, height: bounds.height, in: effectiveAppearance)
    }

    // MARK: Geometry

    private var frames: Int { sample?.frames ?? 0 }
    private var area: CGRect { bounds.insetBy(dx: 0, dy: Self.inset) }
    private func x(of frame: Int) -> CGFloat { sampler.viewport.x(of: Double(frame), across: bounds.width) }
    private func frame(at x: CGFloat) -> Int { Int(soundFrame(at: x).rounded().clamped(0, Double(frames))) }
    private func soundFrame(at x: CGFloat) -> Double { sampler.viewport.frame(at: x, across: bounds.width) }
    private func y(ofHeight height: Double) -> CGFloat { area.midY - CGFloat(height) * area.height / 2 }
    private func height(at y: CGFloat) -> Double { Double((area.midY - y) / (area.height / 2)).clamped(-1, 1) }
    private func lineHeight(at frame: Double) -> Double { envelope.isEmpty ? subject.rest : envelope.height(at: frame) }

    private func target(at location: CGPoint, flags: NSEvent.ModifierFlags) -> Target? {
        guard frames > 0, bounds.contains(location) else { return nil }
        let points = envelope.points
        func distance(_ index: Int) -> CGFloat { hypot(x(of: points[index].frame) - location.x, y(ofHeight: points[index].height) - location.y) }
        if let nearest = points.indices.min(by: { distance($0) < distance($1) }), distance(nearest) <= 8 { return .point(nearest) }
        let frame = frame(at: location.x)
        // Along a steep part too, not only right over or under it.
        let top = [-5.0, 0, 5].map { y(ofHeight: lineHeight(at: soundFrame(at: location.x + $0))) }
        let isOnLine = (top.min()! - 6...top.max()! + 6).contains(location.y), segment = envelope.segment(at: soundFrame(at: location.x))
        if flags.contains(.option) {
            guard isOnLine, let segment, points[segment].bend != 0 else { return nil }
            return .straighten(segment)
        }
        if flags.contains(.shift) {
            if isOnLine, let segment { return .shift(segment..<segment + 2) }
            return .shift(points.indices)
        }
        if flags.contains(.command) {
            // A level part has nothing to bend.
            if isOnLine, let segment, points[segment].height != points[segment + 1].height { return .bend(segment) }
            return .line(frame: frame, height: height(at: location.y))
        }
        return isOnLine ? .line(frame: frame, height: lineHeight(at: Double(frame))) : nil
    }

    // MARK: Editing

    private func set(_ envelope: Envelope) {
        self.envelope = envelope
        subject.set(envelope, of: &sampler.track)
        needsDisplay = true
    }

    private func remove(_ index: Int) {
        var edited = envelope
        edited.remove(index)
        hovered = nil
        set(edited)
    }

    override func mouseDown(with event: NSEvent) {
        if window?.firstResponder is NSText { window?.makeFirstResponder(nil) }
        let location = convert(event.locationInWindow, from: nil)
        switch target(at: location, flags: event.modifierFlags) {
        case .point(let index)?:
            if event.modifierFlags.contains(.option) { return remove(index) }
            dragged = .point(index)
        case .straighten(let index)?:
            var edited = envelope
            edited.straighten(index)
            hovered = nil
            return set(edited)
        case .bend(let index)?: dragged = .bend(index, grab: y(ofHeight: lineHeight(at: soundFrame(at: location.x))) - location.y)
        case .shift(let points)?:
            var start = envelope
            // Its first point is only there once it's moved.
            if points.isEmpty { start.move(start.insert(at: frame(at: location.x)), to: frame(at: location.x), height: subject.rest) }
            dragged = .shift(points.isEmpty ? 0..<1 : points, from: start, at: location)
        case .line(let frame, let height)?:
            var edited = envelope
            let index = edited.insert(at: frame)
            edited.move(index, to: frame, height: height)
            dragged = .point(index)
            set(edited)
        case nil: return
        }
        hovered = nil
        NSCursor.closedHand.set()
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        let location = convert(event.locationInWindow, from: nil)
        var edited = envelope
        switch dragged {
        case .point(let index)?:
            guard edited.points.indices.contains(index) else { return }
            // ⇧ only changes its value.
            let frame = event.modifierFlags.contains(.shift) ? edited.points[index].frame : frame(at: location.x)
            edited.move(index, to: frame, height: height(at: location.y))
        case .bend(let index, let grab)?:
            // Past an end of the view, as far as the mouse goes.
            edited.bend(index, through: height(at: location.y + grab), at: soundFrame(at: location.x))
        case .shift(let points, let start, let first)?:
            edited = start
            edited.shift(points, by: Int((Double(location.x - first.x) * sampler.viewport.framesPerPoint(across: bounds.width)).rounded()), height: Double((first.y - location.y) / (area.height / 2)), in: 0...frames)
            if edited == start { edited = envelope }
        case nil: return
        }
        if edited != envelope { set(edited) }
    }

    override func mouseUp(with event: NSEvent) {
        dragged = nil
        updateHover(at: convert(event.locationInWindow, from: nil), flags: event.modifierFlags)
        needsDisplay = true
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard frames > 0 else { return nil }
        let menu = NSMenu()
        if case .point(let index) = target(at: convert(event.locationInWindow, from: nil), flags: []) {
            let item = NSMenuItem(title: "Remove Point", action: #selector(removePoint(_:)), keyEquivalent: "")
            item.tag = index
            item.target = self
            menu.addItem(item)
        }
        if envelope.points.contains(where: { $0.bend != 0 }) {
            let item = NSMenuItem(title: "Straighten Curves", action: #selector(straightenLine), keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        let clear = NSMenuItem(title: "Clear \(subject.title) Line", action: envelope.isEmpty ? nil : #selector(clearLine), keyEquivalent: "")
        clear.target = self
        menu.addItem(clear)
        return menu
    }

    @objc private func removePoint(_ sender: NSMenuItem) { remove(sender.tag) }
    @objc private func clearLine() { set(Envelope()) }
    @objc private func straightenLine() {
        var edited = envelope
        edited.points.indices.forEach { edited.straighten($0) }
        set(edited)
    }

    override func magnify(with event: NSEvent) { sampler.viewport.magnify(by: event.magnification, at: convert(event.locationInWindow, from: nil).x, across: bounds.width) }

    override func scrollWheel(with event: NSEvent) {
        sampler.viewport.scroll(by: CGSize(width: event.scrollingDeltaX, height: event.scrollingDeltaY), isPrecise: event.hasPreciseScrollingDeltas,
                                zooms: event.modifierFlags.contains(.command), at: convert(event.locationInWindow, from: nil).x, across: bounds.width)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect, .cursorUpdate], owner: self))
        hover.updateTrackingArea()
    }

    override func mouseMoved(with event: NSEvent) { updateHover(at: convert(event.locationInWindow, from: nil), flags: event.modifierFlags) }
    override func cursorUpdate(with event: NSEvent) { updateHover(at: convert(event.locationInWindow, from: nil), flags: event.modifierFlags) }

    override func mouseExited(with event: NSEvent) {
        guard dragged == nil else { return }
        hovered = nil
        needsDisplay = true
    }

    private func updateHover(at location: CGPoint, flags: NSEvent.ModifierFlags) {
        guard dragged == nil else { return }
        let target = target(at: location, flags: flags)
        if target != hovered {
            hovered = target
            needsDisplay = true
        }
        switch target {
        case .point?, .shift?: NSCursor.openHand.set()
        case .line?: NSCursor.crosshair.set()
        case .bend?: NSCursor.resizeUpDown.set()
        case .straighten?: NSCursor.pointingHand.set()
        case nil: NSCursor.arrow.set()
        }
    }

    // MARK: Drawing

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        Self.background.setFill()
        bounds.fill()
        guard frames > 0 else { return }
        NSColor.separatorColor.setFill()
        for height in [-1.0, -0.5, 0, 0.5, 1] { CGRect(x: 0, y: y(ofHeight: height) - 0.5, width: bounds.width, height: height == subject.rest ? 1 : 0.5).fill(using: .sourceOver) }

        let isAtRest = envelope.isEmpty, path = path(from: 0, to: bounds.width)
        if motion != nil { context.setAlpha(0.35) }
        if !isAtRest {
            // What it changes: from the line to where it would be at rest.
            let rest = y(ofHeight: subject.ground)
            context.addLines(between: path + [CGPoint(x: bounds.width, y: rest), CGPoint(x: 0, y: rest)])
            context.closePath()
            context.setFillColor(color.withAlphaComponent(0.15).cgColor)
            context.fillPath()
        }
        context.addLines(between: path)
        context.setStrokeColor(color.withAlphaComponent(isAtRest ? 0.6 : 1).cgColor)
        context.setLineWidth(1.5)
        context.strokePath()
        // What ⌘, ⌥ or ⇧ would change of it.
        if let part = litPart {
            context.addLines(between: self.path(from: part.lowerBound, to: part.upperBound))
            context.setLineWidth(3)
            context.strokePath()
        }

        var active: Int?
        if case .point(let index) = lit { active = index }
        for (index, point) in envelope.points.enumerated() { drawPoint(CGPoint(x: x(of: point.frame), y: y(ofHeight: point.height)), radius: index == active ? 5 : 4) }
        context.setAlpha(1)
        if let motion { drawMotion(motion, context) }
        // What isn't played.
        Self.background.withAlphaComponent(0.6).setFill()
        CGRect(x: 0, y: 0, width: max(0, x(of: region.start)), height: bounds.height).fill(using: .sourceOver)
        CGRect(x: x(of: region.end), y: 0, width: max(0, bounds.width - x(of: region.end)), height: bounds.height).fill(using: .sourceOver)

        drawText(text(1), at: CGPoint(x: 5, y: 2), .tertiaryLabelColor)
        drawText(text(-1), at: CGPoint(x: 5, y: bounds.height - 14), .tertiaryLabelColor)
        if let active, envelope.points.indices.contains(active) {
            let point = envelope.points[active]
            drawLabel(point.height, over: CGPoint(x: x(of: point.frame), y: y(ofHeight: point.height)))
        } else if case .line(let frame, let height) = lit {
            let place = CGPoint(x: x(of: frame), y: y(ofHeight: height))
            context.setAlpha(0.5)
            drawPoint(place, radius: 4)
            context.setAlpha(1)
            drawLabel(height, over: place)
        }
    }

    /// The line between two places of the view.
    private func path(from start: CGFloat, to end: CGFloat) -> [CGPoint] {
        func place(_ x: CGFloat) -> CGPoint { CGPoint(x: x, y: y(ofHeight: lineHeight(at: soundFrame(at: x)))) }
        var path = [place(start)]
        for (index, point) in envelope.points.enumerated() {
            let x = x(of: point.frame)
            if x > start, x < end { path.append(CGPoint(x: x, y: y(ofHeight: point.height))) }
            // Every point of the screen along a curve.
            guard point.bend != 0, index + 1 < envelope.points.count else { continue }
            path += stride(from: max(x, start) + 1, to: min(self.x(of: envelope.points[index + 1].frame), end), by: 1).map(place)
        }
        return path + [place(end)]
    }

    private var litPart: ClosedRange<CGFloat>? {
        let points: Range<Int>
        switch lit {
        case .bend(let index)?, .straighten(let index)?: points = index..<index + 2
        case .shift(let shifted)?: points = shifted
        default: return nil
        }
        // The whole line, or its only point: also what is before and after.
        guard points.count == 2, envelope.points.count > 2 || !isShift(lit), envelope.points.indices.contains(points.lowerBound + 1) else { return 0...bounds.width }
        let start = max(0, x(of: envelope.points[points.lowerBound].frame)), end = min(bounds.width, x(of: envelope.points[points.lowerBound + 1].frame))
        return start < end ? start...end : nil
    }

    private func isShift(_ target: Target?) -> Bool { if case .shift? = target { true } else { false } }

    private func drawMotion(_ motion: ControlMotion, _ context: CGContext) {
        let color = motionTarget.flatMap { sampler.sources(moving: $0).first?.color } ?? color
        FaderDrawing.drawMovingLine(motion.places, thickness: 2, color: color.withAlphaComponent(1 - motion.rest), in: context) { y(ofHeight: 2 * Double($0) - 1) } rect: {
            CGRect(x: 0, y: $0, width: bounds.width, height: $1 - $0)
        }
    }

    private func drawPoint(_ center: CGPoint, radius: CGFloat) {
        let circle = NSBezierPath(ovalIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        color.setFill()
        circle.fill()
        Self.background.setStroke()
        circle.stroke()
    }

    private func drawText(_ text: String, at place: CGPoint, _ color: NSColor) {
        (text as NSString).draw(at: place, withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .regular), .foregroundColor: color])
    }

    private func drawLabel(_ height: Double, over place: CGPoint) {
        let string = NSAttributedString(string: text(height), attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium), .foregroundColor: NSColor.labelColor])
        let width = string.size().width + 8
        // Under the point when there's no room over it.
        let y = place.y < 24 ? place.y + 8 : place.y - 23
        let box = CGRect(x: (place.x - width / 2).clamped(0, max(0, bounds.width - width)), y: y, width: width, height: 15)
        Self.background.withAlphaComponent(0.85).setFill()
        NSBezierPath(roundedRect: box, xRadius: 3, yRadius: 3).fill()
        string.draw(at: CGPoint(x: box.minX + 4, y: box.minY + 1))
    }
}
