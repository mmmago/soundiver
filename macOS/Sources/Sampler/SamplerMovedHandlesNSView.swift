import AppKit

/// Over the waveform of the sampler: the handles that the LFOs move, where they are, and what goes with them (the part that isn't played, the lines of
/// the fades, the loop). The waveform under it doesn't draw those meanwhile, and doesn't have to be drawn again.
final class SamplerMovedHandlesNSView: NSView {
    typealias Handle = SamplerWaveformNSView.Handle
    private unowned let waveform: SamplerWaveformNSView
    private(set) var motions: [Handle: ControlMotion] = [:]

    /// The fades have a line for each place: fewer.
    private static let mostLines = 24
    /// The badges, drawn once in their color, then in many places.
    private var images: [Badge: (CGImage, NSColor)] = [:]
    private struct Badge: Hashable { let handle: Handle, isPlain: Bool }
    /// What is shaded, under the handles: as large as the waveform, it would take most of the time to draw each time.
    let shade = CALayer()
    private static let noActions: [String: any CAAction] = Dictionary(uniqueKeysWithValues: ["position", "bounds", "hidden", "backgroundColor"].map { ($0, NSNull()) })

    init(waveform: SamplerWaveformNSView) {
        self.waveform = waveform
        super.init(frame: waveform.bounds)
        autoresizingMask = [.width, .height]
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        // Over the waveform, which is its view's own picture, and under this one.
        shade.zPosition = -1
        shade.actions = ["sublayers": NSNull()]
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    /// The mouse is the waveform's.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// true when a handle starts to move, or is back.
    func move(_ handle: Handle, _ motion: ControlMotion?) -> Bool {
        let isMoved = motions[handle] != nil
        motions[handle] = motion
        needsDisplay = true
        return isMoved != (motion != nil)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsDisplay = true
    }

    /// The loop goes with S and E, which push it. That of a region doesn't move.
    var movesLoop: Bool { waveform.region.isLooping && !waveform.showsParts && isMoved(.start, .end, .loopStart, .loopEnd) }

    // MARK: Drawing

    /// Where it's set, from 0 to 1: the fades along the part that is played, the others along the sound.
    private func own(_ handle: Handle) -> CGFloat {
        let region = waveform.region
        return switch handle {
        case .fadeIn: CGFloat(region.fadeIn) / CGFloat(max(1, region.length))
        case .fadeOut: CGFloat(region.fadeOut) / CGFloat(max(1, region.length))
        default: CGFloat(waveform.value(of: handle)) / CGFloat(max(1, region.frames))
        }
    }

    /// The region as they make it, in the middle of the way of each, and in the order a note takes them (`SamplerRenderer.edges`, then its loop).
    private var movedRegion: SampleRegion {
        var region = waveform.region
        let frames = Double(region.frames)
        func mean(_ handle: Handle, of length: Double) -> Int? {
            motions[handle].map { Int($0.places(own: own(handle)).reduce(0) { $0 + Double($1.position * $1.weight) } * length) }
        }
        if let frame = mean(.end, of: frames) { region.moveEnd(to: frame) }
        if let frame = mean(.start, of: frames) { region.moveStart(to: frame) }
        if let length = mean(.fadeIn, of: Double(region.length)) { region.setFadeIn(length) }
        if let length = mean(.fadeOut, of: Double(region.length)) { region.setFadeOut(length) }
        if let frame = mean(.loopStart, of: frames) { region.moveLoopStart(to: frame) }
        if let frame = mean(.loopEnd, of: frames) { region.moveLoopEnd(to: frame) }
        return region
    }

    /// Where a handle is, in points, kept where the others let it go. In one place when nothing moves it.
    private func places(_ handle: Handle, in region: SampleRegion) -> [ControlMotion.Place] {
        let frames = Double(region.frames)
        func place(_ frame: Int?) -> CGFloat {
            var moved = region
            switch handle {
            case .start:
                if let frame { moved.moveStart(to: frame) }
                return waveform.x(of: Double(moved.start))
            case .end:
                if let frame { moved.moveEnd(to: frame) }
                return waveform.x(of: Double(moved.end))
            case .loopStart:
                if let frame { moved.moveLoopStart(to: frame) }
                return waveform.x(of: Double(moved.loopStart))
            default:
                if let frame { moved.moveLoopEnd(to: frame) }
                return waveform.x(of: Double(moved.loopEnd))
            }
        }
        guard let motion = motions[handle] else { return [.init(position: place(nil), weight: 1)] }
        return motion.places(own: own(handle)).map { .init(position: place(Int(Double($0.position) * frames)), weight: $0.weight) }
    }

    private func isMoved(_ handles: Handle...) -> Bool { handles.contains { motions[$0] != nil } }
    private func mean(_ places: [ControlMotion.Place]) -> CGFloat { places.reduce(0) { $0 + $1.position * $1.weight } }

    /// The parts to shade: as strong as the time each is between the two ends.
    private func shades(_ region: SampleRegion) -> [(rect: CGRect, color: NSColor)] {
        let lanes = waveform.lanes
        var shades: [(CGRect, NSColor)] = []
        func fill(_ color: NSColor, _ share: (_ x: CGFloat) -> CGFloat, _ edges: [ControlMotion.Place], y: CGFloat, height: CGFloat) {
            let turns = ([0, bounds.width] + edges.map { $0.position.clamped(0, bounds.width) }).sorted()
            for (from, to) in zip(turns, turns.dropFirst()) where to > from {
                let share = share((from + to) / 2)
                if share > 0.004 { shades.append((CGRect(x: from, y: y, width: to - from, height: height), color.withAlphaComponent(color.alphaComponent * share))) }
            }
        }
        func share(from: [ControlMotion.Place], to: [ControlMotion.Place]) -> (CGFloat) -> CGFloat { { ControlMotion.share(from, upTo: $0) * (1 - ControlMotion.share(to, upTo: $0)) } }
        if isMoved(.start, .end) {
            // What isn't played. An end that doesn't move is drawn by the waveform.
            let starts = places(.start, in: region), ends = places(.end, in: region)
            let played = share(from: isMoved(.start) ? starts : [.init(position: -1, weight: 1)], to: isMoved(.end) ? ends : [])
            fill(SamplerWaveformNSView.background.withAlphaComponent(0.45), { 1 - played($0) }, starts + ends, y: lanes.minY, height: lanes.height)
        }
        if movesLoop {
            let from = places(.loopStart, in: region), to = places(.loopEnd, in: region), color = waveform.color(of: .loopStart), looped = share(from: from, to: to)
            fill(color.withAlphaComponent(0.08), looped, from + to, y: lanes.minY, height: lanes.height)
            fill(color, looped, from + to, y: lanes.maxY - 2, height: 2)
        }
        return shades
    }

    override func viewWillDraw() {
        super.viewWillDraw()
        let shades = motions.isEmpty || waveform.region.frames == 0 ? [] : shades(movedRegion)
        while shade.sublayers?.count ?? 0 < shades.count {
            let layer = CALayer()
            layer.actions = Self.noActions
            shade.addSublayer(layer)
        }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            for (index, layer) in (shade.sublayers ?? []).enumerated() {
                layer.isHidden = index >= shades.count
                guard index < shades.count else { continue }
                layer.frame = shades[index].rect
                layer.backgroundColor = shades[index].color.cgColor
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !motions.isEmpty, waveform.region.frames > 0, let context = NSGraphicsContext.current?.cgContext else { return }
        let region = movedRegion, starts = places(.start, in: region), ends = places(.end, in: region)
        if movesLoop {
            drawBadge(.loopStart, places(.loopStart, in: region), context)
            drawBadge(.loopEnd, places(.loopEnd, in: region), context)
        }
        if waveform.showsParts {
            for handle in [Handle.fadeIn, .fadeOut] where isMoved(handle) {
                for (edge, width) in waveform.fadeEdges(handle) ?? [] { drawFade(handle, from: edge, atMost: width, region, context) }
            }
        } else {
            if isMoved(.start, .fadeIn) { drawFade(.fadeIn, from: mean(starts), region, context) }
            if isMoved(.end, .fadeOut) { drawFade(.fadeOut, from: mean(ends), region, context) }
        }
        if isMoved(.start) { drawBadge(.start, starts, context) }
        if isMoved(.end) { drawBadge(.end, ends, context) }
    }

    /// A handle with its line, `places` being where the line is.
    private func drawBadge(_ handle: Handle, _ places: [ControlMotion.Place], _ context: CGContext) {
        let badge = waveform.badge(handle, at: 0), lanes = waveform.lanes, isStart = badge.minX == 0, color = waveform.color(of: handle)
        // On the inside of the part it's an end of.
        FaderDrawing.drawMovingLine(places, thickness: 1, color: color, atLeast: 0.05, in: context) { isStart ? $0 + 0.5 : $0 - 0.5 } rect: {
            CGRect(x: $0, y: lanes.minY, width: $1 - $0, height: lanes.height)
        }
        let bands = ControlMotion.bands(places) { $0 + badge.minX }
        // Far from readable: without its letter.
        let isPlain = places.last!.position - places[0].position > 2 * badge.width
        guard let image = image(of: handle, isPlain: isPlain, color) else { return }
        FaderDrawing.drawMoving(image, bands, every: 4, gain: ControlMotion.gain(bands, width: badge.width), in: context) {
            CGRect(x: $0, y: badge.minY, width: badge.width, height: badge.height)
        }
    }

    private func image(of handle: Handle, isPlain: Bool, _ color: NSColor) -> CGImage? {
        if let (image, known) = images[Badge(handle: handle, isPlain: isPlain)], known == color { return image }
        let size = waveform.badge(handle, at: 0).size
        let image = NSImage(size: size, flipped: true) { [weak waveform] _ in
            waveform?.drawBadge(handle, in: CGRect(origin: .zero, size: size), isPlain: isPlain)
            return true
        }.bitmap
        images[Badge(handle: handle, isPlain: isPlain)] = image.map { ($0, color) }
        return image
    }

    /// Its line and the point at its top, for each of its lengths. `edge`: S or E, or that of a region, as wide as `widest`.
    private func drawFade(_ handle: Handle, from edge: CGFloat, atMost widest: CGFloat = .infinity, _ region: SampleRegion, _ context: CGContext) {
        let isIn = handle == .fadeIn, length = CGFloat(max(1, region.length))
        var places = motions[handle]?.places(own: own(handle)) ?? [.init(position: CGFloat(isIn ? region.fadeIn : region.fadeOut) / length, weight: 1)]
        if places.count > Self.mostLines {
            let size = Int((Double(places.count) / Double(Self.mostLines)).rounded(.up))
            places = stride(from: 0, to: places.count, by: size).map { first in
                let group = places[first..<min(places.count, first + size)], weight = group.reduce(0) { $0 + $1.weight }
                return .init(position: group.reduce(0) { $0 + $1.position * $1.weight } / weight, weight: weight)
            }
        }
        // The fades never overlap.
        let most = CGFloat(region.length - (isIn ? region.fadeOut : region.fadeIn)) / length
        let gain = max(1, 0.2 / places.map(\.weight).max()!)
        let shape = waveform.shape(of: handle)
        for place in places {
            let width = min(widest, min(place.position, most) * length / CGFloat(waveform.framesPerPoint))
            waveform.drawMovedFade(handle, shape, edge: edge, width: width, alpha: place.weight * gain, context)
        }
    }
}
