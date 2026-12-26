import AppKit
import simd

/// The room: a square with its circle and its speakers, lit by what they play, and the sources, dragged, or going along their lines.
/// A click selects a source, ⇧ or ⌘ one more or one less, a drag from the floor all those in a rectangle. ⌥-click puts one back where it was at first.
/// While a line is drawn, the drag is the line.
final class SurroundStageNSView: NSView {
    private let sampler: SamplerModel
    private var room = SurroundState()
    private var sources: [SurroundSourceID] = []
    private var titles: [String] = []
    private var selection: Set<SurroundSourceID> = []
    private var isDrawing = false

    private enum Drag {
        /// The sources selected, from where they were.
        case sources(start: CGPoint, places: [(SurroundSourceID, SIMD2<Double>)])
        case selection(start: CGPoint, end: CGPoint, before: Set<SurroundSourceID>)
        case line([SIMD2<Double>])
    }
    private var drag: Drag?

    private var link: CADisplayLink?
    private var clocks: SurroundClocks { sampler.player.renderer.clocks }
    /// By a modulation, when it was last drawn: it then goes back where it's set.
    private var wasMoved = false
    private var lastTime = 0.0
    private let bitmap = QuickBitmap()
    private let picture = CALayer()
    /// How bright each speaker is, from 0 to 1.
    private var lights = [Double](repeating: 0, count: SurroundLayout.mostChannels)
    /// Of each line, as large as the room. Only for those that are drawn whole.
    private var outlines: [ObjectIdentifier: CGPath] = [:]

    private static let presetTables = Set(SurroundPreset.allCases.map { ObjectIdentifier($0.table) })

    init(sampler: SamplerModel) {
        self.sampler = sampler
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Room")
        toolTip = "Drag a source to move it with those selected. ⇧-click or ⌘-click to select more than one, ⌥-click to put it back."
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func update(room: SurroundState, sources: [SurroundSourceID], titles: [String], selection: Set<SurroundSourceID>, isDrawing: Bool) {
        (self.room, self.sources, self.titles, self.selection) = (room, sources, titles, selection)
        if isDrawing != self.isDrawing {
            self.isDrawing = isDrawing
            window?.invalidateCursorRects(for: self)
        }
        // The presets' are never let go of: a modulation may go from one to another.
        let used = Self.presetTables.union(room.drawnTables.map { ObjectIdentifier($0) })
        outlines = outlines.filter { used.contains($0.key) }
        needsDisplay = true
    }

    // MARK: Time

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        link?.invalidate()
        link = nil
        guard window != nil else { return }
        lastTime = CACurrentMediaTime()
        link = displayLink(target: self, selector: #selector(advance))
        link?.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link?.add(to: .main, forMode: .common)
    }

    @objc private func advance() {
        let now = CACurrentMediaTime(), elapsed = now - lastTime
        lastTime = now
        sampler.player.idleSources(elapsed)
        let peaks = sampler.player.renderer.roomOutput.takeMixPeaks(channels: SurroundLayout.mostChannels)
        var isLit = false
        for channel in lights.indices {
            // From -48 dB.
            let light = peaks[channel] > 0 && peaks[channel].isFinite ? (Double(20 * log10(peaks[channel])) / 48 + 1).clamped(0, 1) : 0
            let new = max(light, lights[channel] - 4 * elapsed)
            if new != lights[channel] { isLit = true }
            lights[channel] = max(0, new)
        }
        // Nothing moves: nothing is drawn.
        let isMoved = sources.contains { clocks.isMoved($0.index) }
        if isLit || isMoved || wasMoved || sources.contains(where: { room[$0].path != nil }) { needsDisplay = true }
        wasMoved = isMoved
    }

    // MARK: Geometry

    /// Around the floor, for the speakers.
    private static let margin: CGFloat = 27
    private static let dot: CGFloat = 10
    private var floor: CGRect {
        let side = max(1, min(bounds.width, bounds.height) - 2 * Self.margin)
        return CGRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2, width: side, height: side)
    }

    private func point(_ place: SIMD2<Double>) -> CGPoint { CGPoint(x: floor.midX + place.x * floor.width / 2, y: floor.midY + place.y * floor.height / 2) }
    private func place(_ point: CGPoint) -> SIMD2<Double> {
        SIMD2(Double((point.x - floor.midX) / (floor.width / 2)), Double((point.y - floor.midY) / (floor.height / 2))).clamped(lowerBound: SIMD2(-1, -1), upperBound: SIMD2(1, 1))
    }

    /// Where a source is now.
    func point(of source: SurroundSourceID) -> CGPoint { point(mover(of: source).place(at: clocks[source.index])) }

    /// With what the modulations make of it.
    private func mover(of source: SurroundSourceID) -> SurroundMover { clocks.mover(of: room[source], at: source.index) }

    /// The one that is seen under the mouse, those selected being over the others. Also by the center of its line, when it's selected: it may be too fast to catch.
    private func source(at point: CGPoint) -> SurroundSourceID? {
        func isNear(_ other: CGPoint, _ distance: CGFloat) -> Bool { hypot(point.x - other.x, point.y - other.y) <= distance }
        let chosen = sources.reversed().filter(selection.contains), others = sources.reversed().filter { !selection.contains($0) }
        return chosen.first { isNear(self.point(of: $0), Self.dot + 3) } ?? others.first { isNear(self.point(of: $0), Self.dot + 3) }
            ?? chosen.first { let mover = mover(of: $0); return mover.isMoving && isNear(self.point(mover.place), 8) }
    }

    // MARK: Mouse

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { if isDrawing { addCursorRect(bounds, cursor: .crosshair) } }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil), flags = event.modifierFlags
        if isDrawing {
            drag = .line([place(point)])
            return
        }
        guard let source = source(at: point) else {
            drag = .selection(start: point, end: point, before: flags.isDisjoint(with: [.shift, .command]) ? [] : selection)
            return
        }
        if flags.contains(.option) { return sampler.resetSources([source]) }
        if !flags.isDisjoint(with: [.shift, .command]) { return sampler.toggleSources([source]) }
        if !selection.contains(source) { sampler.selectSources([source]) }
        sampler.beginEdit()
        drag = .sources(start: point, places: sampler.selectedSources.map { ($0, sampler.surround.state[$0].anchor) })
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        switch drag {
        case .line(var line):
            let new = place(point)
            if distance(new, line[line.count - 1]) > 0.005 { line.append(new) }
            drag = .line(line)
        case .selection(let start, _, let before):
            drag = .selection(start: start, end: point, before: before)
            let area = CGRect(x: min(start.x, point.x), y: min(start.y, point.y), width: abs(point.x - start.x), height: abs(point.y - start.y))
            sampler.surround.selection = before.union(sources.filter { area.contains(self.point(of: $0)) })
        case .sources(let start, let places):
            let way = SIMD2(Double((point.x - start.x) / (floor.width / 2)), Double((point.y - start.y) / (floor.height / 2)))
            sampler.editRoom { room in for (source, place) in places { room[source].anchor = place + way } }
        case nil: break
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        switch drag {
        case .line(let line):
            sampler.followLine(line)
            // One, then it ends. A mere click doesn't count.
            if line.count > 2 { sampler.surround.isDrawing = false }
        case .selection(_, _, let before): sampler.selectSources(sampler.surround.selection.union(before))
        case .sources: sampler.endEdit()
        case nil: break
        }
        // A click on the floor: none.
        if case .selection(let start, let end, let before) = drag, hypot(end.x - start.x, end.y - start.y) < 3 { sampler.surround.selection = before }
        drag = nil
        needsDisplay = true
    }

    // MARK: Drawing

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        let scale = window?.backingScaleFactor ?? 2
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if picture.superlayer == nil { layer?.addSublayer(picture) }
        picture.frame = bounds
        picture.contentsScale = scale
        picture.contents = bitmap.image(bounds.size, scale: scale, isFlipped: false, space: window?.colorSpace?.cgColorSpace) { drawRoom($0) }
        CATransaction.commit()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    private func drawRoom(_ context: CGContext) {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            drawFloor(context)
            drawSpeakers(context)
            let movers = sources.map { (source: $0, mover: mover(of: $0), clock: clocks[$0.index]) }
            context.saveGState()
            context.clip(to: floor.insetBy(dx: -1, dy: -1))
            for (source, mover, clock) in movers where mover.isMoving { drawLine(source, mover, clock, context) }
            context.restoreGState()
            drawPairs(movers.map { ($0.source, point($0.mover.place(at: $0.clock))) }, context)
            // Those selected over the others.
            for isSelected in [false, true] {
                for (index, (source, mover, clock)) in movers.enumerated() where selection.contains(source) == isSelected {
                    drawSource(titles.indices.contains(index) ? titles[index] : "", source, at: point(mover.place(at: clock)), isSelected: isSelected, context)
                }
            }
            drawDrag(context)
        }
    }

    private func drawFloor(_ context: CGContext) {
        let floor = floor
        NSColor.quaternaryLabelColor.withAlphaComponent(0.08).setFill()
        NSBezierPath(roundedRect: floor, xRadius: 4, yRadius: 4).fill()
        NSColor.tertiaryLabelColor.setStroke()
        let wall = NSBezierPath(roundedRect: floor, xRadius: 4, yRadius: 4)
        wall.lineWidth = 1
        wall.stroke()
        SurroundColors.panel.withAlphaComponent(0.55).setStroke()
        let circle = NSBezierPath(ovalIn: floor.insetBy(dx: 1, dy: 1))
        circle.lineWidth = 1.2
        circle.stroke()
        NSColor.quaternaryLabelColor.setStroke()
        let inner = NSBezierPath(ovalIn: floor.insetBy(dx: floor.width / 4, dy: floor.height / 4))
        inner.lineWidth = 0.75
        inner.setLineDash([2, 3], count: 2, phase: 0)
        inner.stroke()
        for (from, to) in [(SIMD2(-1.0, 0.0), SIMD2(1.0, 0.0)), (SIMD2(0, -1), SIMD2(0, 1))] {
            let axis = NSBezierPath()
            axis.move(to: point(from))
            axis.line(to: point(to))
            axis.lineWidth = 0.5
            axis.stroke()
        }
        // Whoever listens, facing the front.
        NSColor.tertiaryLabelColor.setFill()
        let center = point(.zero), nose = NSBezierPath()
        NSBezierPath(ovalIn: CGRect(x: center.x - 6, y: center.y - 6, width: 12, height: 12)).fill()
        nose.move(to: CGPoint(x: center.x - 3, y: center.y + 5))
        nose.line(to: CGPoint(x: center.x, y: center.y + 9))
        nose.line(to: CGPoint(x: center.x + 3, y: center.y + 5))
        nose.fill()
    }

    private func drawSpeakers(_ context: CGContext) {
        for (channel, speaker) in room.format.speakers.enumerated() {
            let light = lights.indices.contains(channel) ? lights[channel] : 0
            let color = NSColor.secondaryLabelColor.blended(withFraction: light, of: SurroundColors.panel) ?? SurroundColors.panel
            guard let place = SurroundLayout.place(of: speaker) else {
                // The LFE, between the center and the right.
                let middle = point(SIMD2(0.5, 1)), box = CGRect(x: middle.x - 12, y: middle.y + 7, width: 24, height: 13)
                color.withAlphaComponent(0.25 + 0.75 * light).setFill()
                NSBezierPath(roundedRect: box, xRadius: 3, yRadius: 3).fill()
                draw("LFE", at: CGPoint(x: box.midX, y: box.midY), size: 8, color: .labelColor)
                continue
            }
            // Outside of the walls, facing the middle of the room.
            let corner = point(place), out = simd_normalize(place), center = CGPoint(x: corner.x + out.x * 13, y: corner.y + out.y * 13)
            context.saveGState()
            context.translateBy(x: center.x, y: center.y)
            context.rotate(by: atan2(-out.y, -out.x))
            color.withAlphaComponent(0.55 + 0.45 * light).setFill()
            let body = NSBezierPath()
            body.move(to: CGPoint(x: -5, y: -4))
            body.line(to: CGPoint(x: 0, y: -4))
            body.line(to: CGPoint(x: 6, y: -8))
            body.line(to: CGPoint(x: 6, y: 8))
            body.line(to: CGPoint(x: 0, y: 4))
            body.line(to: CGPoint(x: -5, y: 4))
            body.close()
            body.fill()
            if light > 0.02 {
                color.withAlphaComponent(light * 0.8).setStroke()
                for ring in 1...2 {
                    let wave = NSBezierPath()
                    wave.appendArc(withCenter: CGPoint(x: 4, y: 0), radius: CGFloat(ring) * 5 + 2, startAngle: -40, endAngle: 40)
                    wave.lineWidth = 1.4
                    wave.stroke()
                }
            }
            context.restoreGState()
            // Its name inside, away from the sources in the corners.
            draw(speaker.shortTitle, at: CGPoint(x: corner.x - out.x * 24, y: corner.y - out.y * 24), size: 10, color: light > 0.02 ? color : .tertiaryLabelColor)
        }
    }

    private func draw(_ text: String, at center: CGPoint, size: CGFloat, color: NSColor) {
        let text = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: size, weight: .bold), .foregroundColor: color]), room = text.size()
        text.draw(at: CGPoint(x: center.x - room.width / 2, y: center.y - room.height / 2))
    }

    /// The line itself, then where the source has just been.
    private func drawLine(_ source: SurroundSourceID, _ mover: SurroundMover, _ clock: SurroundMover.Clock, _ context: CGContext) {
        guard let table = clocks.table(of: room[source], at: source.index) else { return }
        let color = SurroundColors.color(ofTrack: source.track), isSelected = selection.contains(source)
        if !table.isTangled {
            let outline = outlines[ObjectIdentifier(table)] ?? {
                let path = CGMutablePath(), step = max(1, (table.count - 1) / 512)
                path.addLines(between: stride(from: 0, to: table.count, by: step).map { CGPoint(x: CGFloat(table.points[$0].x), y: CGFloat(table.points[$0].y)) })
                outlines[ObjectIdentifier(table)] = path
                return path
            }()
            // From the line to the view.
            let origin = point(mover.place(of: .zero, at: clock)), right = point(mover.place(of: SIMD2(1, 0), at: clock)), up = point(mover.place(of: SIMD2(0, 1), at: clock))
            var transform = CGAffineTransform(a: right.x - origin.x, b: right.y - origin.y, c: up.x - origin.x, d: up.y - origin.y, tx: origin.x, ty: origin.y)
            if let path = outline.copy(using: &transform) {
                context.addPath(path)
                context.setLineWidth(isSelected ? 1.5 : 1)
                context.setStrokeColor(color.withAlphaComponent(isSelected ? 0.55 : 0.22).cgColor)
                context.strokePath()
            }
            if isSelected, !table.isClosed {
                // Its beginning, then its end.
                for (index, isFull) in [(0, true), (table.count - 1, false)] {
                    let end = point(mover.place(of: SIMD2<Double>(table.points[index]), at: clock)), mark = NSBezierPath(ovalIn: CGRect(x: end.x - 3, y: end.y - 3, width: 6, height: 6))
                    color.set()
                    if isFull { mark.fill() } else { mark.stroke() }
                }
            }
        }
        if !mover.isOver(clock) { drawTrail(mover, clock, mover.trail(along: table), bands: table.isTangled ? 30 : 16, color, isSelected: isSelected, context) }
        if !table.joints.isEmpty { drawRods(table, mover, clock, color.withAlphaComponent(isSelected ? 0.95 : 0.5), context) }
        if isSelected {
            // What it turns around, dragged to move the line.
            let center = point(mover.place), cross = NSBezierPath()
            for (x, y) in [(5.0, 0.0), (0, 5)] {
                cross.move(to: CGPoint(x: center.x - x, y: center.y - y))
                cross.line(to: CGPoint(x: center.x + x, y: center.y + y))
            }
            cross.lineWidth = 1.5
            color.setStroke()
            cross.stroke()
        }
    }

    /// Where it was lately, thinner and paler the longer ago. In bands, each one a single line: with a line for each step, their ends showed as dots.
    private func drawTrail(_ mover: SurroundMover, _ clock: SurroundMover.Clock, _ trail: (seconds: Double, steps: Int), bands: Int, _ color: NSColor, isSelected: Bool, _ context: CGContext) {
        let steps = (trail.steps + bands - 1) / bands
        context.saveGState()
        context.setLineCap(.butt)
        context.setLineJoin(.round)
        var last = point(mover.place(at: clock))
        for band in 0..<bands {
            let part = 1 - (Double(band) + 0.5) / Double(bands), path = CGMutablePath()
            var isOver = false
            path.move(to: last)
            for step in 1...steps {
                let back = trail.seconds * (Double(band) + Double(step) / Double(steps)) / Double(bands)
                let before = mover.clock(back, before: clock)
                guard before.cycles >= 0 else {
                    isOver = true
                    break
                }
                let next = point(mover.place(at: before))
                // Not across the room when it begins again, or jumps.
                if hypot(next.x - last.x, next.y - last.y) < floor.width * 0.2 { path.addLine(to: next) } else { path.move(to: next) }
                last = next
            }
            context.addPath(path)
            context.setStrokeColor(color.withAlphaComponent(part * part * (isSelected ? 0.9 : 0.5)).cgColor)
            context.setLineWidth(1 + 4 * part)
            context.strokePath()
            if isOver { break }
        }
        context.restoreGState()
    }

    private func drawRods(_ table: SurroundTable, _ mover: SurroundMover, _ clock: SurroundMover.Clock, _ color: NSColor, _ context: CGContext) {
        let index = min(table.count - 1, max(0, Int((mover.progress(at: clock) * Double(table.count - 1)).rounded())))
        let joints = [point(mover.place(of: .zero, at: clock))] + table.joints.map { point(mover.place(of: SIMD2<Double>($0[index]), at: clock)) }
        context.setStrokeColor(color.cgColor)
        context.setLineWidth(2)
        context.addLines(between: joints)
        context.strokePath()
        context.setFillColor(color.cgColor)
        for joint in joints.dropLast() { context.fillEllipse(in: CGRect(x: joint.x - 3, y: joint.y - 3, width: 6, height: 6)) }
    }

    /// The channels of a sound are held by a thread, from each to the next around the room.
    private func drawPairs(_ places: [(SurroundSourceID, CGPoint)], _ context: CGContext) {
        for (track, sources) in Dictionary(grouping: places, by: \.0.track) where sources.count > 1 {
            context.saveGState()
            context.setLineDash(phase: 0, lengths: [2, 3])
            context.setLineWidth(1)
            context.setStrokeColor(SurroundColors.color(ofTrack: track).withAlphaComponent(0.45).cgColor)
            context.addLines(between: sources.sorted { $0.0.side.turn < $1.0.side.turn }.map(\.1))
            if sources.count > 2 { context.closePath() }
            context.strokePath()
            context.restoreGState()
        }
    }

    private func drawSource(_ title: String, _ source: SurroundSourceID, at center: CGPoint, isSelected: Bool, _ context: CGContext) {
        let color = SurroundColors.color(ofTrack: source.track), circle = CGRect(x: center.x - Self.dot, y: center.y - Self.dot, width: 2 * Self.dot, height: 2 * Self.dot)
        context.setFillColor(color.withAlphaComponent(isSelected ? 1 : 0.75).cgColor)
        context.fillEllipse(in: circle)
        if isSelected {
            context.setStrokeColor(NSColor.labelColor.cgColor)
            context.setLineWidth(2)
            context.strokeEllipse(in: circle.insetBy(dx: -1.5, dy: -1.5))
        }
        draw(title, at: center, size: title.count > 3 ? 7.5 : 9, color: .black)
    }

    private func drawDrag(_ context: CGContext) {
        switch drag {
        case .line(let line):
            context.addLines(between: line.map(point))
            context.setLineWidth(2)
            context.setLineJoin(.round)
            context.setStrokeColor(SurroundColors.panel.cgColor)
            context.strokePath()
        case .selection(let start, let end, _):
            let area = NSBezierPath(rect: CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y)))
            NSColor.labelColor.withAlphaComponent(0.08).setFill()
            NSColor.secondaryLabelColor.setStroke()
            area.fill()
            area.stroke()
        case .sources, nil: break
        }
    }
}
