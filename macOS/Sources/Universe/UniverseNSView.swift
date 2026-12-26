import AppKit
import simd

/// Draws the universe: one dot per sound, in its category's color. The dots are drawn straight into a bitmap, so that
/// a hundred thousand of them still move smoothly. Drag, scroll or the arrows to move around, pinch or ⌘-scroll to zoom,
/// click a dot to select its sound. New sounds fade in.
final class UniverseNSView: NSView {
    var onSelect: (Int64) -> Void = { _ in }
    /// The name shown next to the dot under the mouse.
    var describe: (Int64) -> String? = { _ in nil }
    var background: NSColor = .black { didSet { needsDisplay = true } }

    private var map: UniverseMap?
    private var grid = PointGrid([])
    /// Straight sRGB, 0 to 255, per sound.
    private var colors: [SIMD3<Float>] = []
    /// Shown bright; the others are dimmed.
    private var lit: [Bool] = []
    private var emphasized: Set<Int64>?
    private var highlightedCategory: Int64??
    private var selectedID: Int64?
    private var similarIDs: [Int64] = []
    private var hovered: Int?
    private var hoverLabel: String?
    /// The panels over the universe that the mouse is on: nothing is hovered under them.
    private var coveringPanels: Set<String> = []

    /// The map point at the middle of the view, and how many points one unit of the map takes.
    private var center = SIMD2<Float>.zero
    private var scale: Float = 200
    private var fitScale: Float = 200
    /// Until the user moves or zooms, the whole universe stays in view as it grows.
    private var followsFit = true
    private var lastDrag: NSPoint?
    private var didDrag = false
    private var trackingArea: NSTrackingArea?
    private var bitmap: CGContext?
    /// Reused from one drawing to the next.
    private var dots: [Dot] = []
    /// The dots as last drawn, but those fading in: the mouse moving over them only redraws what is on top.
    private var dotsImage: CGImage?
    private var dotsKey: DotsKey?
    private var litVersion = 0

    /// The sounds that just appeared, one batch per new map, each drawn into its own image and laid over the others,
    /// more opaque each frame. Once in, they're drawn with the others.
    private var fades: [Fade] = []
    /// Per sound: the `Fade.serial` of its batch, 0 when it's in.
    private var fadeOf: [Int] = []
    private var fadesVersion = 0
    private var nextFadeSerial = 1
    private var displayLink: CADisplayLink?
    private static let fadeDuration: CFTimeInterval = 0.8

    private struct Fade {
        var serial: Int
        var start: CFTimeInterval
        var ids: Set<Int64>
        var image: CGImage?
        var key: DotsKey?
    }

    override var isOpaque: Bool { true }
    /// Since macOS 14 a view draws outside its bounds by default: the lines to similar sounds and the glow would
    /// spill over the bar above.
    override var clipsToBounds: Bool {
        get { true }
        set {}
    }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Content

    func show(_ map: UniverseMap?, emphasized: Set<Int64>?, highlightedCategory: Int64??, selectedID: Int64?, similarIDs: [Int64]) {
        let mapChanged = map?.version != self.map?.version || map?.count != self.map?.count || (map == nil) != (self.map == nil)
        let litChanged = mapChanged || emphasized != self.emphasized || highlightedCategory != self.highlightedCategory
        let previous = self.map
        self.map = map
        self.emphasized = emphasized
        self.highlightedCategory = highlightedCategory
        self.selectedID = selectedID
        self.similarIDs = similarIDs
        if mapChanged {
            grid = PointGrid(map?.positions ?? [])
            var palette: [Int64: SIMD3<Float>] = [:]
            colors = (map?.categories ?? []).map { category in
                let key = category ?? -1
                if let color = palette[key] { return color }
                let rgb = CategoryPalette.color(for: category)
                let color = SIMD3(Float(rgb.red), Float(rgb.green), Float(rgb.blue)) * 255
                palette[key] = color
                return color
            }
            hovered = nil
            if followsFit { fit() }
            startFades(from: previous, to: map)
        }
        if litChanged { litVersion += 1 }
        if litChanged, let map {
            lit = map.ids.indices.map { index in
                (emphasized?.contains(map.ids[index]) ?? true)
                    && (highlightedCategory.map { $0 == map.categories[index] } ?? true)
            }
        }
        needsDisplay = true
    }

    // MARK: Fading in

    /// The sounds that weren't in the previous map fade in; those that were stay as they are.
    private func startFades(from previous: UniverseMap?, to map: UniverseMap?) {
        guard let map else {
            fades = []
            fadeOf = []
            fadesVersion += 1
            return
        }
        let new = map.ids.filter { previous?.index[$0] == nil }
        if !new.isEmpty {
            fades.append(Fade(serial: nextFadeSerial, start: CACurrentMediaTime(), ids: Set(new)))
            nextFadeSerial += 1
        }
        for index in fades.indices {
            fades[index].image = nil
            fades[index].key = nil
        }
        updateFadeOf()
    }

    private func updateFadeOf() {
        if let map, !fades.isEmpty {
            fadeOf = map.ids.map { id in fades.first { $0.ids.contains(id) }?.serial ?? 0 }
        } else {
            fadeOf = []
        }
        fadesVersion += 1
    }

    /// 0 to 1, eased out.
    private func opacity(of fade: Fade, at time: CFTimeInterval) -> CGFloat {
        let progress = min(max((time - fade.start) / Self.fadeDuration, 0), 1)
        return CGFloat(1 - pow(1 - progress, 3))
    }

    /// Those that are in join the others; the display link runs only while some are fading.
    private func updateFadeTimer(at time: CFTimeInterval) {
        let count = fades.count
        fades.removeAll { time - $0.start >= Self.fadeDuration }
        // Drawn with the others from now on.
        if fades.count != count { updateFadeOf() }
        if fades.isEmpty {
            displayLink?.invalidate()
            displayLink = nil
        } else if displayLink == nil {
            let link = displayLink(target: self, selector: #selector(fadeFrame))
            link.add(to: .main, forMode: .common)
            displayLink = link
        }
    }

    @objc private func fadeFrame(_ link: CADisplayLink) {
        needsDisplay = true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            displayLink?.invalidate()
            displayLink = nil
        } else if !fades.isEmpty {
            needsDisplay = true
        }
    }

    // MARK: Moving around

    func zoom(by factor: Float, around location: NSPoint? = nil) {
        let anchor = location ?? NSPoint(x: bounds.midX, y: bounds.midY)
        let offset = SIMD2(Float(anchor.x - bounds.midX), Float(anchor.y - bounds.midY))
        let under = center + offset / scale
        scale = min(max(scale * factor, fitScale * 0.4), fitScale * 600)
        center = under - offset / scale
        followsFit = false
        needsDisplay = true
    }

    func fit(animated: Bool = false) {
        guard let map, !map.positions.isEmpty, bounds.width > 0, bounds.height > 0 else { return }
        // Most of the points: a few far away ones don't shrink the rest.
        let xs = map.positions.map(\.x).sorted(), ys = map.positions.map(\.y).sorted()
        let low = SIMD2(xs[xs.count / 200], ys[ys.count / 200])
        let high = SIMD2(xs[xs.count - 1 - xs.count / 200], ys[ys.count - 1 - ys.count / 200])
        let size = simd_max(high - low, SIMD2(repeating: 0.01))
        fitScale = min(Float(bounds.width) / (size.x * 1.1), Float(bounds.height) / (size.y * 1.1))
        scale = fitScale
        center = (low + high) / 2
        followsFit = true
        needsDisplay = true
    }

    /// Brings the sound into view if it isn't.
    func reveal(_ id: Int64) {
        guard let map, let index = map.index[id] else { return }
        let point = viewPoint(map.positions[index])
        guard !bounds.insetBy(dx: 40, dy: 40).contains(point) else { return }
        center = map.positions[index]
        followsFit = false
        needsDisplay = true
    }

    private func viewPoint(_ position: SIMD2<Float>) -> NSPoint {
        let offset = (position - center) * scale
        return NSPoint(x: bounds.midX + CGFloat(offset.x), y: bounds.midY + CGFloat(offset.y))
    }

    private func mapPoint(_ point: NSPoint) -> SIMD2<Float> {
        center + SIMD2(Float(point.x - bounds.midX), Float(point.y - bounds.midY)) / scale
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if followsFit { fit() }
    }

    override func scrollWheel(with event: NSEvent) {
        let location = convert(event.locationInWindow, from: nil)
        if event.hasPreciseScrollingDeltas, !event.modifierFlags.contains(.command) {
            center += SIMD2(-Float(event.scrollingDeltaX), Float(event.scrollingDeltaY)) / scale
            followsFit = false
            needsDisplay = true
        } else {
            let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY / 20 : event.scrollingDeltaY
            zoom(by: pow(1.15, Float(delta)), around: location)
        }
        updateHover(at: location)
    }

    /// The arrows move around the universe.
    override func keyDown(with event: NSEvent) {
        let step = Float(60) / scale
        switch event.specialKey {
        case .leftArrow?: center.x -= step
        case .rightArrow?: center.x += step
        case .upArrow?: center.y += step
        case .downArrow?: center.y -= step
        default: return super.keyDown(with: event)
        }
        followsFit = false
        needsDisplay = true
    }

    override func magnify(with event: NSEvent) {
        zoom(by: 1 + Float(event.magnification), around: convert(event.locationInWindow, from: nil))
    }

    override func smartMagnify(with event: NSEvent) {
        if scale > fitScale * 1.5 { fit() } else { zoom(by: 3, around: convert(event.locationInWindow, from: nil)) }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        lastDrag = convert(event.locationInWindow, from: nil)
        didDrag = false
    }

    override func mouseDragged(with event: NSEvent) {
        let location = convert(event.locationInWindow, from: nil)
        guard let last = lastDrag else { return }
        if !didDrag, hypot(location.x - last.x, location.y - last.y) < 3 { return }
        if !didDrag { NSCursor.closedHand.push() }
        didDrag = true
        center -= SIMD2(Float(location.x - last.x), Float(location.y - last.y)) / scale
        lastDrag = location
        followsFit = false
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        if didDrag {
            NSCursor.pop()
        } else if let map, let index = hit(at: convert(event.locationInWindow, from: nil)) {
            onSelect(map.ids[index])
        }
        lastDrag = nil
        didDrag = false
    }

    // MARK: Hovering

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingArea.map(removeTrackingArea)
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        updateHover(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        setHovered(nil)
    }

    private func updateHover(at location: NSPoint) {
        setHovered(bounds.contains(location) && coveringPanels.isEmpty ? hit(at: location) : nil)
    }

    func setCovered(_ panel: String, _ isCovered: Bool) {
        if isCovered { coveringPanels.insert(panel) } else { coveringPanels.remove(panel) }
        if !coveringPanels.isEmpty { setHovered(nil) }
    }

    private func setHovered(_ index: Int?) {
        guard index != hovered else { return }
        hovered = index
        if let index, let map, index < map.count { hoverLabel = describe(map.ids[index]) } else { hoverLabel = nil }
        needsDisplay = true
    }

    /// The dot under the mouse: a lit one first.
    private func hit(at location: NSPoint) -> Int? {
        guard let map else { return nil }
        let target = mapPoint(location)
        let radius = Float(max(7, dotRadius + 4)) / scale
        return grid.nearest(to: target, within: radius, in: map.positions) { self.lit.indices.contains($0) && self.lit[$0] }
            ?? grid.nearest(to: target, within: radius, in: map.positions)
    }

    // MARK: Drawing

    /// In points: smaller when there are many sounds, a little bigger when zoomed in.
    private var dotRadius: CGFloat {
        let count = Float(max(1, map?.count ?? 1))
        let base = 1.6 * min(max((15_000 / count).squareRoot(), 0.5), 1.2)
        return CGFloat(min(max(base * pow(scale / fitScale, 0.3), 0.6), 5))
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        background.setFill()
        bounds.fill()
        guard let map, !map.positions.isEmpty else { return }
        drawDots(map, in: context)
        drawSelection(map, in: context)
        drawHover(map, in: context)
    }

    private func drawDots(_ map: UniverseMap, in context: CGContext) {
        let time = CACurrentMediaTime()
        updateFadeTimer(at: time)
        let backing = Float(window?.backingScaleFactor ?? 2)
        let width = Int(Float(bounds.width) * backing), height = Int(Float(bounds.height) * backing)
        guard width > 0, height > 0 else { return }
        if bitmap?.width != width || bitmap?.height != height {
            bitmap = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                               space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        }
        let key = DotsKey(center: center, scale: scale, width: width, height: height, map: map.version, count: map.count,
                          lit: litVersion, fades: fadesVersion)
        if key != dotsKey || dotsImage == nil {
            dotsImage = renderDots(map, batch: 0, width: width, height: height, backing: backing)
            dotsKey = key
        }
        if let dotsImage { context.draw(dotsImage, in: bounds) }
        for index in fades.indices {
            if fades[index].key != key || fades[index].image == nil {
                fades[index].image = renderDots(map, batch: fades[index].serial, width: width, height: height, backing: backing)
                fades[index].key = key
            }
            guard let image = fades[index].image else { continue }
            context.saveGState()
            context.setAlpha(opacity(of: fades[index], at: time))
            context.draw(image, in: bounds)
            context.restoreGState()
        }
    }

    /// The dots of one batch (0: those that are in), into the bitmap, as an image.
    private func renderDots(_ map: UniverseMap, batch: Int, width: Int, height: Int, backing: Float) -> CGImage? {
        guard let bitmap, let data = bitmap.data else { return nil }
        memset(data, 0, width * height * 4)
        let radius = Float(dotRadius) * backing
        let pixelScale = scale * backing
        let middle = SIMD2(Float(width) / 2, Float(height) / 2)
        let anyDimmed = lit.count == map.positions.count && lit.contains(false)
        let batches = fadeOf.count == map.positions.count ? fadeOf : nil
        guard batch == 0 || batches != nil else { return nil }

        // The dots in view, in the order they're drawn: the dimmed ones first, under the others.
        dots.removeAll(keepingCapacity: true)
        map.positions.withUnsafeBufferPointer { positions in
            for pass in anyDimmed ? [false, true] : [true] {
                let alpha: Float = pass ? 0.9 : 0.12
                let passRadius = pass ? radius : radius * 0.85
                let margin = passRadius + 1
                for index in 0..<positions.count where (!anyDimmed || lit[index] == pass) && (batches?[index] ?? 0) == batch {
                    let offset = (positions[index] - center) * pixelScale
                    // Row 0 is the top of the bitmap.
                    let x = middle.x + offset.x, y = middle.y - offset.y
                    guard x > -margin, y > -margin, x < Float(width) + margin, y < Float(height) + margin else { continue }
                    dots.append(Dot(x: x, y: y, radius: passRadius, alpha: alpha, color: colors[index]))
                }
            }
        }
        // Bands of rows drawn at the same time: each row is in one band only, so the order stays.
        nonisolated(unsafe) let pixels = data.bindMemory(to: UInt8.self, capacity: width * height * 4)
        let bands = min(16, max(1, height / 32))
        dots.withUnsafeBufferPointer { buffer in
            nonisolated(unsafe) let dots = buffer
            DispatchQueue.concurrentPerform(iterations: bands) { band in
                let rows = band * height / bands..<(band + 1) * height / bands
                for dot in dots where dot.y + dot.radius + 1 >= Float(rows.lowerBound) && dot.y - dot.radius - 1 < Float(rows.upperBound) {
                    Self.plot(dot, rows: rows, pixels: pixels, width: width)
                }
            }
        }
        return bitmap.makeImage()
    }

    private struct DotsKey: Equatable {
        var center: SIMD2<Float>
        var scale: Float
        var width: Int
        var height: Int
        var map: Int
        var count: Int
        var lit: Int
        var fades: Int
    }

    private struct Dot {
        var x: Float
        var y: Float
        var radius: Float
        var alpha: Float
        var color: SIMD3<Float>
    }

    /// An antialiased disc, blended over what is there, in these rows only.
    private nonisolated static func plot(_ dot: Dot, rows: Range<Int>, pixels: UnsafeMutablePointer<UInt8>, width: Int) {
        let reach = dot.radius + 0.5
        let firstX = max(0, Int(dot.x - reach)), lastX = min(width - 1, Int(dot.x + reach))
        let firstY = max(rows.lowerBound, Int(dot.y - reach)), lastY = min(rows.upperBound - 1, Int(dot.y + reach))
        guard firstX <= lastX, firstY <= lastY else { return }
        for row in firstY...lastY {
            let dy = Float(row) + 0.5 - dot.y
            for column in firstX...lastX {
                let dx = Float(column) + 0.5 - dot.x
                let coverage = min(1, reach - (dx * dx + dy * dy).squareRoot())
                guard coverage > 0 else { continue }
                let a = dot.alpha * coverage
                let pixel = pixels + (row * width + column) * 4
                let keep = 1 - a
                pixel[0] = UInt8(min(255, Float(pixel[0]) * keep + dot.color.x * a))
                pixel[1] = UInt8(min(255, Float(pixel[1]) * keep + dot.color.y * a))
                pixel[2] = UInt8(min(255, Float(pixel[2]) * keep + dot.color.z * a))
                pixel[3] = UInt8(min(255, Float(pixel[3]) * keep + 255 * a))
            }
        }
    }

    private func drawSelection(_ map: UniverseMap, in context: CGContext) {
        guard let selectedID, let selected = map.index[selectedID] else { return }
        let origin = viewPoint(map.positions[selected])
        let ink = NSColor.labelColor
        let neighbors = similarIDs.compactMap { map.index[$0] }.map { viewPoint(map.positions[$0]) }

        context.saveGState()
        context.setLineWidth(1)
        context.setStrokeColor(ink.withAlphaComponent(0.28).cgColor)
        for point in neighbors {
            context.move(to: origin)
            context.addLine(to: point)
        }
        context.strokePath()
        context.setLineWidth(1.2)
        context.setStrokeColor(ink.withAlphaComponent(0.85).cgColor)
        let ring = dotRadius + 3
        for point in neighbors {
            context.strokeEllipse(in: CGRect(x: point.x - ring, y: point.y - ring, width: ring * 2, height: ring * 2))
        }

        // The selected sound glows in its color.
        let color = CategoryPalette.color(for: map.categories[selected]).nsColor
        let glow = 26.0
        if let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [color.withAlphaComponent(0.6).cgColor, color.withAlphaComponent(0).cgColor] as CFArray, locations: [0, 1]) {
            context.drawRadialGradient(gradient, startCenter: origin, startRadius: 0, endCenter: origin, endRadius: glow, options: [])
        }
        let dot = max(dotRadius * 2, 4.5)
        context.setFillColor(color.cgColor)
        context.fillEllipse(in: CGRect(x: origin.x - dot, y: origin.y - dot, width: dot * 2, height: dot * 2))
        context.setLineWidth(1.5)
        context.setStrokeColor(ink.cgColor)
        context.strokeEllipse(in: CGRect(x: origin.x - dot - 2, y: origin.y - dot - 2, width: dot * 2 + 4, height: dot * 2 + 4))
        context.restoreGState()
    }

    private func drawHover(_ map: UniverseMap, in context: CGContext) {
        guard let hovered, hovered < map.count else { return }
        let point = viewPoint(map.positions[hovered])
        let ring = dotRadius + 3.5
        context.saveGState()
        context.setLineWidth(1.5)
        context.setStrokeColor(NSColor.labelColor.cgColor)
        context.strokeEllipse(in: CGRect(x: point.x - ring, y: point.y - ring, width: ring * 2, height: ring * 2))
        context.restoreGState()
        guard let hoverLabel else { return }
        let text = NSAttributedString(string: hoverLabel, attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.labelColor])
        let size = text.size()
        var box = CGRect(x: point.x + 10, y: point.y + 8, width: min(size.width, 360) + 14, height: size.height + 6)
        if box.maxX > bounds.maxX - 4 { box.origin.x = point.x - 10 - box.width }
        if box.maxY > bounds.maxY - 4 { box.origin.y = point.y - 8 - box.height }
        let path = NSBezierPath(roundedRect: box, xRadius: 5, yRadius: 5)
        NSColor.windowBackgroundColor.withAlphaComponent(0.92).setFill()
        path.fill()
        NSColor.separatorColor.setStroke()
        path.stroke()
        text.draw(with: box.insetBy(dx: 7, dy: 3), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}
