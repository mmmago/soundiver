import AppKit

extension SamplerLFO {
    /// Of its line, and of the marks on the controls it moves.
    static func color(_ index: Int) -> NSColor { colors[index] }
    private static let colors: [NSColor] = [.systemPurple, .systemCyan, .systemPink, .systemYellow, .systemGreen, .systemOrange, .systemBlue, .systemBrown]
}

/// An LFO along the sound of the track, showing the same part of it as its waveform, in place of the line: from S to E, between the two ends of its range.
/// At rest, as C3 plays it. While it runs, as it really goes (`SamplerLFOPicture`): the dot is where it is, always on the line, which moves when a loop goes
/// back, when the rate is turned or with another key.
final class SamplerLFONSView: NSView {
    /// What is drawn.
    struct Content: Equatable {
        /// Which one of the track.
        var index = 0
        var sample: SampleData?
        var region = SampleRegion(frames: 0)
        var wave = SamplerLFO.Wave()
        /// How many frames of the sound are played for each second.
        var framesPerSecond = 48000.0
        /// What the top and the bottom mean.
        var top = "", bottom = ""
        var color = NSColor.systemPurple
    }

    private let viewport: SamplerViewport
    private var content = Content()
    private let playhead = CALayer(), dot = CALayer()
    /// Where it is, and as it's drawn. nil: at rest.
    private(set) var picture: SamplerLFOPicture?
    private(set) var drawn: SamplerLFOPicture?
    /// The last note isn't in grains.
    private var isPlaying = false

    private static let dotSize: CGFloat = 8
    private static let inset: CGFloat = 6
    private static let background = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(white: 0.05, alpha: 1) : .textBackgroundColor
    }

    init(viewport: SamplerViewport) {
        self.viewport = viewport
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .duringViewResize
        dot.cornerRadius = Self.dotSize / 2
        dot.borderWidth = 1.5
        for mark in [playhead, dot] {
            mark.actions = Dictionary(uniqueKeysWithValues: ["position", "bounds", "hidden", "backgroundColor", "borderColor"].map { ($0, NSNull()) })
            mark.isHidden = true
            layer?.addSublayer(mark)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("LFO")
        viewport.lfo = self
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func update(_ content: Content) {
        guard content != self.content else { return }
        // Another one: the next picture tells where it is.
        if content.index != self.content.index || content.sample != self.content.sample { (picture, drawn) = (nil, nil) }
        self.content = content
        viewportMoved()
    }

    /// Its width isn't the waveform's.
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        viewportMoved()
    }

    func viewportMoved() {
        placeMarks()
        needsDisplay = true
    }

    /// With each picture of the display. `isPlaying`: the playheads are shown.
    func follow(_ output: SamplerTrackOutput?, isPlaying: Bool) {
        let new = content.sample == nil ? nil : output?.lfo(content.index)
        guard new != picture || isPlaying != self.isPlaying || new == nil && isPlaying else { return }
        (picture, self.isPlaying) = (new, isPlaying)
        placeMarks()
        // The line only moves when it isn't where it is any more, by half a point.
        if !isDrawn(new) {
            drawn = new
            needsDisplay = true
        }
    }

    /// The line drawn is the right one, to the eye.
    private func isDrawn(_ new: SamplerLFOPicture?) -> Bool {
        guard let new, let drawn else { return new == nil && drawn == nil }
        guard new.shape == drawn.shape, abs(new.low - drawn.low) < 0.004, abs(new.high - drawn.high) < 0.004 else { return false }
        let shape = new.shape, perPoint = new.pace * viewport.framesPerPoint(across: bounds.width)
        /// How far the line has gone at a frame, in points. One that repeats itself is the same a cycle further.
        func distance(at frame: Int) -> Double {
            let cycles = new.origin - drawn.origin + Double(frame) * (new.pace - drawn.pace)
            return abs(shape.isRandom ? cycles : cycles - cycles.rounded()) / perPoint
        }
        return distance(at: content.region.start) < 0.5 && distance(at: content.region.end) < 0.5
    }

    private func placeMarks() {
        // Without the LFO, which moves nothing, the last note's.
        let frame = picture?.position ?? viewport.playhead.map(Double.init)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            playhead.backgroundColor = NSColor.systemGreen.cgColor
            dot.backgroundColor = content.color.cgColor
            dot.borderColor = NSColor.labelColor.cgColor
        }
        playhead.isHidden = !isPlaying || frame == nil
        dot.isHidden = picture == nil
        guard let frame else { return }
        let x = viewport.x(of: frame, across: bounds.width)
        playhead.frame = CGRect(x: x, y: 0, width: 1, height: bounds.height)
        if let picture { dot.frame = CGRect(x: x + 0.5 - Self.dotSize / 2, y: y(ofLevel: picture.value) - Self.dotSize / 2, width: Self.dotSize, height: Self.dotSize) }
    }

    override func magnify(with event: NSEvent) { viewport.magnify(by: event.magnification, at: convert(event.locationInWindow, from: nil).x, across: bounds.width) }

    override func scrollWheel(with event: NSEvent) {
        viewport.scroll(by: CGSize(width: event.scrollingDeltaX, height: event.scrollingDeltaY), isPrecise: event.hasPreciseScrollingDeltas,
                        zooms: event.modifierFlags.contains(.command), at: convert(event.locationInWindow, from: nil).x, across: bounds.width)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    // MARK: Drawing

    private func y(ofLevel level: Double) -> CGFloat { bounds.height - Self.inset - CGFloat(level) * (bounds.height - 2 * Self.inset) }

    /// In cycles since its start.
    private func phase(at frame: Double) -> Double {
        if let drawn { return drawn.origin + frame * drawn.pace }
        let played = frame - Double(content.region.start)
        return content.wave.rate > 0 ? played / content.framesPerSecond * content.wave.rate : played / Double(max(1, content.region.length))
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        Self.background.setFill()
        bounds.fill()
        guard content.sample != nil else { return }
        NSColor.separatorColor.setFill()
        for level in [0, 0.5, 1] { CGRect(x: 0, y: y(ofLevel: level) - 0.5, width: bounds.width, height: 0.5).fill(using: .sourceOver) }
        var wave = content.wave
        if let drawn { (wave.shape, wave.low, wave.high) = (drawn.shape, drawn.low, drawn.high) }
        let color = content.color
        let start = max(0, viewport.x(of: Double(content.region.start), across: bounds.width)), end = min(bounds.width, viewport.x(of: Double(content.region.end), across: bounds.width))
        // The ends of the range.
        let range = CGRect(x: 0, y: y(ofLevel: wave.high), width: bounds.width, height: y(ofLevel: wave.low) - y(ofLevel: wave.high))
        color.withAlphaComponent(0.07).setFill()
        range.fill(using: .sourceOver)
        if start < end {
            let column: CGFloat = 0.5, cyclesPerColumn = phase(at: viewport.frame(at: column, across: bounds.width)) - phase(at: viewport.frame(at: 0, across: bounds.width))
            if cyclesPerColumn > 0.25 {
                // Too many cycles to tell one from the next.
                color.withAlphaComponent(0.45).setFill()
                CGRect(x: start, y: range.minY, width: end - start, height: max(1, range.height)).fill(using: .sourceOver)
            } else {
                let parts = max(1, Int((cyclesPerColumn * 64).rounded(.up))), count = max(1, Int((end - start) / column)) * parts
                let line = (0...count).map { index in
                    let x = start + (end - start) * CGFloat(index) / CGFloat(count)
                    // The end of a cycle isn't the start of the next one.
                    let phase = phase(at: viewport.frame(at: x, across: bounds.width))
                    return CGPoint(x: x, y: y(ofLevel: wave.level(at: index == count ? phase - 1e-6 : phase)))
                }
                context.addLines(between: line + [CGPoint(x: end, y: range.maxY), CGPoint(x: start, y: range.maxY)])
                context.closePath()
                context.setFillColor(color.withAlphaComponent(0.15).cgColor)
                context.fillPath()
                context.addLines(between: line)
                context.setStrokeColor(color.cgColor)
                context.setLineWidth(1.5)
                context.setLineJoin(.round)
                context.strokePath()
            }
        }
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .regular), .foregroundColor: NSColor.tertiaryLabelColor]
        (content.top as NSString).draw(at: CGPoint(x: 5, y: Self.inset + 1), withAttributes: attributes)
        (content.bottom as NSString).draw(at: CGPoint(x: 5, y: bounds.height - Self.inset - 13), withAttributes: attributes)
    }
}
