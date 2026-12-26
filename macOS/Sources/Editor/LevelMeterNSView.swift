import AppKit

/// A bar per channel of what plays, whose levels are given by `levels`: the sound of the main window, a track of the sampler, what the Host plug-in receives.
/// A click on the lamps on top, once one of them says that a channel clipped, puts them out.
/// Horizontal: the same, lying on its side, the first channel on top and the loudest at the right, without the scale.
/// Classic: plain bars over their zones. Analog: each bar is a column of lamps (`MeterLamps`) that glow and fade like bulbs.
final class LevelMeterNSView: NSView {
    private let isHorizontal: Bool
    /// The loudest sample of each channel since the last time it was asked.
    var levels: () -> [Float] = { [] }
    /// The name of each channel, under its bar. Not when it's horizontal.
    var labels: [String] = [] { didSet { if labels != oldValue { needsDisplay = true } } }
    /// The channels from left to right. Their levels are kept in the order of the file.
    private var order: [Int] = []
    private var isPlaying = false
    private var style = MeterStyle.classic
    private var solo: Set<Int> = []
    private var state = LevelMeterState()
    private var lamps = MeterLamps()

    private var link: CADisplayLink?
    private var lastTime = 0.0

    private static let marks = [0, -3, -6, -12, -24, -36, -48]
    private var scaleWidth: CGFloat { isHorizontal ? 0 : 20 }
    /// Above the bars, the lamps that say that a channel clipped.
    private let lampHeight: CGFloat = 5
    /// The height of a segment with the gap above it, at most.
    private let segmentPitch: CGFloat = 5, segmentGap: CGFloat = 1.5

    init(isHorizontal: Bool = false) {
        self.isHorizontal = isHorizontal
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.levelIndicator)
        setAccessibilityLabel("Level")
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func update(channels: Int, order: [Int], isPlaying: Bool, style: MeterStyle, solo: Set<Int>) {
        if style != self.style {
            self.style = style
            // Drawn again from the levels as they are, without fading.
            lamps = MeterLamps()
            needsDisplay = true
        }
        if solo != self.solo {
            self.solo = solo
            needsDisplay = true
        }
        if order != self.order {
            self.order = order
            needsDisplay = true
        }
        if state.channels.count != channels {
            state.reset(channels: channels)
            lamps = MeterLamps()
            needsDisplay = true
        }
        if isPlaying, !self.isPlaying {
            state.clearClipping()
            // Not what was heard while it wasn't looking.
            _ = levels()
            startLink()
        }
        // Stopped: the lamps go out at once, without the bars' slow fall.
        if !isPlaying, self.isPlaying, style == .analog { state.cut() }
        self.isPlaying = isPlaying
    }

    private func startLink() {
        guard link == nil else { return }
        lastTime = CACurrentMediaTime()
        link = displayLink(target: self, selector: #selector(advance))
        // Enough for lamps, also on a faster display.
        link?.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link?.add(to: .main, forMode: .common)
    }

    @objc private func advance() {
        let now = CACurrentMediaTime()
        state.update(peaks: isPlaying ? levels() : [], elapsed: now - lastTime)
        let segments = segmentCount(in: meterArea)
        lamps.update(lit: state.channels.map { MeterLamps.lit($0, segments: segments) }, elapsed: now - lastTime)
        lastTime = now
        needsDisplay = true
        // After the end, the bars fall to the bottom and the lamps die out first.
        if !isPlaying, state.isSilent, style == .classic || lamps.areSettled {
            link?.invalidate()
            link = nil
        }
    }

    // MARK: Mouse

    var hasClipped: Bool { state.hasClipped }

    /// The lamps that say that a channel clipped, and a little around them. Only while one of them is lit: otherwise, the clicks are for what is behind.
    private func isOnClipLamps(_ location: CGPoint) -> Bool {
        bounds.contains(location) && (isHorizontal ? location.x : location.y) >= meterArea.maxY - 2 && state.hasClipped
    }

    override func hitTest(_ point: NSPoint) -> NSView? { isOnClipLamps(convert(point, from: superview)) ? super.hitTest(point) : nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Puts them all out, without waiting for the next playback.
    override func mouseDown(with event: NSEvent) {
        guard isOnClipLamps(convert(event.locationInWindow, from: nil)) else { return super.mouseDown(with: event) }
        state.clearClipping()
        startLink()
        needsDisplay = true
    }

    // MARK: Drawing

    /// All that is drawn is worked out for a meter that stands: across the bars, then along them.
    private var standing: CGSize { isHorizontal ? CGSize(width: bounds.height, height: bounds.width) : bounds.size }

    /// Lays down what is drawn of a meter that stands.
    private func turned(_ context: CGContext, _ draw: () -> Void) {
        guard isHorizontal else { return draw() }
        context.saveGState()
        // What was at the left is on top, what was at the top is at the right.
        context.concatenate(CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: bounds.height))
        draw()
        context.restoreGState()
    }

    private var labelHeight: CGFloat { labels.isEmpty || isHorizontal ? 0 : 13 }
    private var meterArea: CGRect { CGRect(x: 0, y: 4 + labelHeight, width: standing.width - scaleWidth, height: standing.height - lampHeight - 7 - labelHeight) }

    private func segmentCount(in area: CGRect) -> Int { max(8, Int((area.height + segmentGap) / segmentPitch)) }

    private func y(of level: Double, in area: CGRect) -> CGFloat {
        area.minY + area.height * CGFloat((level - LevelMeterState.silence) / -LevelMeterState.silence).clamped(0, 1)
    }

    private static let colors: [NSColor] = [.systemGreen, .systemOrange, .systemRed]

    private static func zone(of level: Double) -> Int { level >= LevelMeterState.red ? 2 : level >= LevelMeterState.orange ? 1 : 0 }

    private let bitmap = QuickBitmap()
    /// The light around the lamps, hardly changing from one place to the next: drawn small, then enlarged.
    private let halos = QuickBitmap()
    private static let haloScale: CGFloat = 0.5
    /// What doesn't move, drawn once: the scale, and the glass of the unlit lamps.
    private var still: (key: StillKey, image: CGImage)?

    private struct StillKey: Equatable {
        let size: CGSize, scale: CGFloat, space: CGColorSpace?, appearance: NSAppearance.Name, style: MeterStyle, muted: [Bool], order: [Int], labels: [String]
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        let scale = window?.backingScaleFactor ?? 2
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if picture.superlayer == nil { layer?.addSublayer(picture) }
        picture.frame = pictureFrame
        picture.contentsScale = scale
        picture.contents = bitmap.image(pictureFrame.size, scale: scale, isFlipped: isFlipped, space: window?.colorSpace?.cgColorSpace) { inPicture($0) { drawAll($0, scale: scale) } }
        CATransaction.commit()
    }

    /// The halos go past the edges of the view.
    private static let margin: CGFloat = 12
    private let picture = CALayer()
    private var pictureFrame: CGRect { bounds.insetBy(dx: -Self.margin, dy: -Self.margin) }

    /// In the coordinates of the view.
    private func inPicture(_ context: CGContext, _ draw: (CGContext) -> Void) {
        context.translateBy(x: Self.margin, y: Self.margin)
        draw(context)
    }

    /// One made as large as the picture.
    private func draw(_ image: CGImage, scale: CGFloat, quality: CGInterpolationQuality, in context: CGContext) {
        context.saveGState()
        context.interpolationQuality = quality
        context.draw(image, in: CGRect(x: -Self.margin, y: -Self.margin, width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale))
        context.restoreGState()
    }

    override func setFrameSize(_ newSize: NSSize) {
        let isResized = newSize != frame.size
        super.setFrameSize(newSize)
        // Once it has it: drawn as high as it is now, also while nothing plays.
        if isResized { needsDisplay = true }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsDisplay = true
    }

    private func drawAll(_ context: CGContext, scale: CGFloat) {
        let area = meterArea, count = CGFloat(state.channels.count), gap: CGFloat = count > 4 ? 1 : 2
        let width = count > 0 ? min(24, (area.width - gap * (count - 1)) / count) : 0
        let left = area.midX - (width * count + gap * (count - 1)) / 2
        let lamps = style == .analog && count > 0 ? self.lamps(in: area, left: left, width: width, gap: gap) : []
        let radius = min(1.5, width / 4), space = window?.colorSpace?.cgColorSpace
        let key = StillKey(size: bounds.size, scale: scale, space: space, appearance: effectiveAppearance.name, style: style, muted: state.channels.indices.map(isMuted), order: order, labels: labels)
        if still?.key != key {
            still = QuickBitmap().image(pictureFrame.size, scale: scale, isFlipped: isFlipped, space: space) { inPicture($0) { context in
                if !isHorizontal {
                    drawScale(beside: area)
                    drawLabels(left: left, pitch: width + gap, width: width)
                }
                // Off: the glass of an unlit lamp.
                turned(context) {
                    for lamp in lamps {
                        Self.colors[lamp.zone].withAlphaComponent(lamp.isMuted ? 0.04 : 0.14).setFill()
                        NSBezierPath(roundedRect: lamp.rect, xRadius: radius, yRadius: radius).fill()
                    }
                }
            } }.map { (key, $0) }
        }
        if let still { draw(still.image, scale: scale, quality: .none, in: context) }
        guard count > 0 else { return }
        switch style {
        case .classic: turned(context) { drawBars(in: area, left: left, width: width, gap: gap) }
        case .analog: drawLit(lamps.filter { $0.brightness > 0 }, radius: radius, space: space, in: context)
        }
    }

    /// Which bar a channel is, from the left.
    private func column(of channel: Int) -> Int { order.count == state.channels.count ? order.firstIndex(of: channel) ?? channel : channel }

    /// Channels not soloed while at least one channel is soloed have their meter light tamed.
    private func isMuted(_ channel: Int) -> Bool { !solo.isEmpty && !solo.contains(channel) }

    private static let mutedAlpha: CGFloat = 0.1

    private func drawBars(in area: CGRect, left: CGFloat, width: CGFloat, gap: CGFloat) {
        for (index, channel) in state.channels.enumerated() {
            let x = left + CGFloat(column(of: index)) * (width + gap)
            let muted = isMuted(index)
            let alpha: CGFloat = muted ? Self.mutedAlpha : 1
            for (zone, color) in Self.colors.enumerated() {
                let low = zone == 0 ? LevelMeterState.silence : zone == 1 ? LevelMeterState.orange : LevelMeterState.red
                let high = zone == 0 ? LevelMeterState.orange : zone == 1 ? LevelMeterState.red : 0
                let bottom = y(of: low, in: area), top = y(of: high, in: area), level = y(of: channel.level, in: area).clamped(bottom, top)
                color.withAlphaComponent(muted ? 0.04 : 0.16).setFill()
                CGRect(x: x, y: bottom, width: width, height: top - bottom).fill(using: .sourceOver)
                color.withAlphaComponent(alpha).setFill()
                CGRect(x: x, y: bottom, width: width, height: level - bottom).fill(using: .sourceOver)
            }
            if channel.held > LevelMeterState.silence {
                Self.colors[Self.zone(of: channel.held)].withAlphaComponent(alpha).setFill()
                CGRect(x: x, y: min(y(of: channel.held, in: area), area.maxY - 1.5), width: width, height: 1.5).fill(using: .sourceOver)
            }
            if channel.hasClipped {
                NSColor.systemRed.withAlphaComponent(alpha).setFill()
            } else {
                (muted ? NSColor.labelColor.withAlphaComponent(0.03) : .quaternaryLabelColor).setFill()
            }
            CGRect(x: x, y: area.maxY + 3, width: width, height: lampHeight).fill(using: .sourceOver)
        }
    }

    /// A lamp: its rectangle, its color, how bright it is, and whether its channel is muted by solo.
    private struct Lamp {
        let rect: CGRect, zone: Int, brightness: Double, isMuted: Bool
    }

    private func lamps(in area: CGRect, left: CGFloat, width: CGFloat, gap: CGFloat) -> [Lamp] {
        let segments = segmentCount(in: area), step = -LevelMeterState.silence / Double(segments)
        // Resized while nothing moves: the lamps as they are now, without fading.
        if lamps.brightness.map(\.count) != Array(repeating: segments + 1, count: state.channels.count) {
            lamps.update(lit: state.channels.map { MeterLamps.lit($0, segments: segments) }, elapsed: 1)
        }
        // The same for every channel.
        let rows = (0..<segments).map { row in
            let low = LevelMeterState.silence + Double(row) * step, bottom = y(of: low, in: area), top = y(of: low + step, in: area) - segmentGap
            return (rect: backingAlignedRect(CGRect(x: left, y: bottom, width: width, height: top - bottom), options: .alignAllEdgesNearest), zone: Self.zone(of: low + step / 2))
        }
        var all: [Lamp] = []
        for channel in state.channels.indices {
            let x = left + CGFloat(column(of: channel)) * (width + gap), muted = isMuted(channel)
            let across = backingAlignedRect(CGRect(x: x, y: 0, width: width, height: 1), options: .alignAllEdgesNearest)
            let brightness = lamps.brightness.indices.contains(channel) ? lamps.brightness[channel] : []
            func glow(_ row: Int) -> Double { brightness.indices.contains(row) ? brightness[row] : 0 }
            for (row, lamp) in rows.enumerated() {
                all.append(Lamp(rect: CGRect(x: across.minX, y: lamp.rect.minY, width: across.width, height: lamp.rect.height), zone: lamp.zone, brightness: glow(row), isMuted: muted))
            }
            all.append(Lamp(rect: CGRect(x: x, y: area.maxY + 3, width: width, height: lampHeight), zone: 2, brightness: glow(segments), isMuted: muted))
        }
        return all
    }

    /// On: a halo of their color under a hotter core (tamed for muted channels).
    private func drawLit(_ lamps: [Lamp], radius: CGFloat, space: CGColorSpace?, in context: CGContext) {
        guard !lamps.isEmpty else { return }
        let scale = Self.haloScale, away = standing.width + 100
        // A shadow isn't turned with the rest.
        let back = isHorizontal ? CGSize(width: 0, height: -away * scale) : CGSize(width: away * scale, height: 0)
        let light = halos.image(pictureFrame.size, scale: scale, isFlipped: isFlipped, space: space) { inPicture($0) { context in
            // One shadow per color. The lamps themselves are out of the picture.
            for muted in [false, true] {
                for (zone, color) in Self.colors.enumerated() {
                    let lit = lamps.filter { $0.isMuted == muted && $0.zone == zone }
                    guard !lit.isEmpty else { continue }
                    let alpha: CGFloat = muted ? Self.mutedAlpha : 1
                    context.saveGState()
                    context.setShadow(offset: back, blur: 7.2 * scale, color: color.withAlphaComponent(0.9 * alpha).cgColor)
                    context.beginTransparencyLayer(auxiliaryInfo: nil)
                    turned(context) {
                        for lamp in lit {
                            context.setFillColor(gray: 1, alpha: lamp.brightness * alpha)
                            context.fill(lamp.rect.offsetBy(dx: -away, dy: 0))
                        }
                    }
                    context.endTransparencyLayer()
                    context.restoreGState()
                }
            }
        } }
        if let light { draw(light, scale: scale, quality: .low, in: context) }
        turned(context) {
            for lamp in lamps {
                let color = Self.colors[lamp.zone]
                (color.blended(withFraction: 0.12 * lamp.brightness, of: .white) ?? color).withAlphaComponent(lamp.brightness * (lamp.isMuted ? Self.mutedAlpha : 1)).setFill()
                NSBezierPath(roundedRect: lamp.rect, xRadius: radius, yRadius: radius).fill()
            }
        }
    }

    private func drawScale(beside area: CGRect) {
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .regular), .foregroundColor: NSColor.secondaryLabelColor]
        var lowest = CGFloat.infinity
        for mark in Self.marks {
            let text = NSAttributedString(string: String(abs(mark)), attributes: attributes), size = text.size()
            let y = (y(of: Double(mark), in: area) - size.height / 2).clamped(0, bounds.height - size.height)
            // In a low window, only those that have room.
            guard y + size.height <= lowest + 1 else { continue }
            text.draw(at: CGPoint(x: bounds.width - size.width, y: y))
            lowest = y
        }
    }

    private func drawLabels(left: CGFloat, pitch: CGFloat, width: CGFloat) {
        for channel in state.channels.indices where labels.indices.contains(channel) {
            let text = NSAttributedString(string: labels[channel], attributes: [.font: NSFont.systemFont(ofSize: 9), .foregroundColor: NSColor.secondaryLabelColor])
            text.draw(at: CGPoint(x: left + CGFloat(column(of: channel)) * pitch + (width - text.size().width) / 2, y: 0))
        }
    }

    override func accessibilityValue() -> Any? { "\(Int(state.loudest.rounded())) decibels" }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}
