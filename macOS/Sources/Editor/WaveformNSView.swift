import AppKit
import SwiftUI

/// The big waveform with its time ruler. Click to place the playhead, drag to select, ⌘-drag to select more, pinch, ⌘-scroll or R and T to zoom, scroll to move.
/// Click a channel's name, on the right, to hear it alone: its words are then at the top (`TranscriptBandView`), and a click on one starts there.
/// The clip gain line (`ClipGain`) runs through the middle: lit with ⌘ held over it, where a click adds a point. The pitch line (`PitchLine`),
/// dotted and under it, shows once it has a point: ⌥ held over the middle lights it, where a click adds one. Points are dragged
/// (⇧ keeps them in time), ⌥-click removes one, ⌘Z undoes. ⌘-drag bends either line between two points, ⇧-drag moves that part of it, or all of it past its ends.
/// With the pencil (V while ⌘ or ⌥ is held over it, again to put it away), ⌘-drag draws the clip gain and ⌥-drag the pitch (`PencilStroke`).
/// The waveform follows the clip gain. Both lines can be hidden (`LinesButton`): the keys then do nothing on them.
final class WaveformNSView: NSView {
    let model: AppModel
    private var url: URL?
    private var waveform: WaveformData?
    private var detail: WaveformDetail?
    private var detailTask: Task<Void, Never>?
    private var portions = Portions()
    /// The playhead while nothing plays.
    private var cursor = 0
    private var gain: Float = 1
    /// Only drawn: what clips is what goes over full scale without it.
    private var heightZoom = WaveformZoom()
    /// Whether the clip gain and pitch lines are there to be seen and changed. Hidden, the waveform still follows the clip gain.
    private var showsLines = true
    /// A mono sound has a badge too, "M": it's how it's transcribed.
    private var showsMonoBadge = false
    private var clipGain = ClipGain()
    /// Only to draw the far side lower: it's set under the gain fader (`PanKnob`).
    private var image = StereoImage()
    private var pitchLine = PitchLine()
    private var waveColor: RGBColor?
    private var highlightColor: RGBColor?
    /// The names the recorder gave the channels, by channel from 0.
    private var channelNames: [Int: String] = [:]
    private var solo: Set<Int> = []
    /// Where the words searched in the transcripts are said, by channel.
    private var passages: [Int: Portions] = [:]
    /// Which lane each channel is in, from the top: the order of film, not the file's.
    private var lanes: [Int] = []

    /// Behind the lanes, shown or hidden with `SpectrogramButton`, fading in and out.
    private let spectrogram = SpectrogramImages()
    private var showsSpectrogram = false
    private var spectrogramOpacity: CGFloat = 0.8
    /// How far it's shown, 0 to 1: faded by the button, and in again when another sound's arrives.
    private var spectrogramShown: CGFloat = 0
    private var spectrogramFade: (from: CGFloat, to: CGFloat, start: CFTimeInterval)?
    private var fadeLink: CADisplayLink?
    private static let spectrogramFadeDuration: CFTimeInterval = 0.2

    /// First visible frame, and how many frames a point covers. nil shows the whole file.
    private var origin = 0.0
    private var zoom: Double?

    private let playhead = CALayer()
    /// Over the transcript, under the playhead: the pitch line, the clip gain line over it, and the label over both.
    private let gainLine = CAShapeLayer()
    private let gainPoints = CAShapeLayer()
    private let pitchStroke = CAShapeLayer()
    private let pitchPoints = CAShapeLayer()
    /// The part that ⌘, ⇧ or ⌥ would change, over its line.
    private let litPart = CAShapeLayer()
    private let litMask = CALayer()
    private let lineLabel = CATextLayer()
    /// What of a line is under the mouse: that line is lit.
    private var lineHover: LineTarget?
    /// What is being dragged of a line.
    private var lineDrag: LineDrag?
    /// Whether ⌘ and ⌥ draw the lines. Until the app is closed, from one sound to the next.
    var hasPencil = false
    /// The lines before the drag.
    private var linesBefore = DrawnLines()
    private var flagsMonitor: Any?

    private enum Line: Equatable {
        case gain, pitch
    }

    private enum LineTarget: Equatable {
        case point(Line, Int)
        /// ⌘ held over a line, or ⌥ over the pitch line: a click adds a point there.
        /// `bends`: the part that a drag bends, which starts at this point. nil: a drag moves the point added.
        case line(Line, frame: Int, bends: Int?)
        /// ⌥ held over a part of the clip gain line that was bent: a click puts it back straight.
        case straighten(Line, Int)
        /// ⇧ held over a line: a drag moves these points together. None: the line has no point yet.
        case shift(Line, Range<Int>)
        /// ⌘ or ⌥ held with the pencil: a drag draws the line from here, a click puts a point here.
        case draw(Line, frame: Int, height: Double)

        var line: Line {
            switch self {
            case .draw(let line, _, _), .point(let line, _), .line(let line, _, _), .straighten(let line, _), .shift(let line, _): line
            }
        }
    }

    private struct LineDrag {
        enum Change {
            case point(Int)
            /// `grab`: from the mouse to the line, so that it doesn't jump under it. Without any drag, it's a click, which adds a point at `frame`.
            case bend(Int, grab: CGFloat, frame: Int)
            /// Without any drag, it's a click, which extends the selection.
            case shift(Range<Int>, from: Envelope)
            case draw(PencilStroke, over: Envelope)
        }
        let line: Line
        var change: Change
        let start: CGPoint
        /// A click until the mouse has moved.
        var hasMoved = false

        var point: Int? { if case .point(let index) = change { index } else { nil } }
    }
    private let band = TranscriptBandView()
    private var link: CADisplayLink?
    private var dragAnchor: Int?
    /// The portions that the drag leaves alone.
    private var others = Portions()
    /// The portion that was made or changed last.
    private var latest: Range<Int>?
    private var dragStart = CGPoint.zero
    private var isDragging = false
    /// When the window last came forward, in the time of the events.
    private var becameKey: TimeInterval = 0
    /// The click also brought the window forward, from Pro Tools for instance: it doesn't clear the selection, about to be spotted.
    private var bringsWindowForward = false
    /// Zoomed in, the view keeps what is playing in sight. Scrolling or zooming by hand away from it stops that, until the
    /// playhead is in view again or playback starts again.
    private var followsPlayhead = true

    private let rulerHeight: CGFloat = 18
    /// Darker than the panel around it in dark mode.
    private static let background = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(white: 0.05, alpha: 1) : .textBackgroundColor
    }

    init(model: AppModel) {
        self.model = model
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .duringViewResize
        playhead.actions = ["position": NSNull(), "bounds": NSNull(), "hidden": NSNull()]
        playhead.zPosition = 1
        layer?.addSublayer(playhead)
        for (lineLayer, z) in [(pitchStroke, 0.4), (pitchPoints, 0.4), (gainLine, 0.5), (litPart, 0.45), (gainPoints, 0.5), (lineLabel, 0.6)] as [(CALayer, CGFloat)] {
            lineLayer.zPosition = z
            lineLayer.actions = ["path": NSNull(), "position": NSNull(), "bounds": NSNull(), "hidden": NSNull(), "contents": NSNull(),
                                 "strokeColor": NSNull(), "fillColor": NSNull(), "lineWidth": NSNull(), "string": NSNull()]
            layer?.addSublayer(lineLayer)
        }
        gainLine.fillColor = nil
        gainPoints.lineWidth = 1
        pitchStroke.fillColor = nil
        // Dotted.
        pitchStroke.lineDashPattern = [0.1, 4]
        pitchStroke.lineCap = .round
        pitchPoints.lineWidth = 1
        litPart.fillColor = nil
        litMask.backgroundColor = .white
        litPart.mask = litMask
        lineLabel.fontSize = 10
        lineLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        lineLabel.alignmentMode = .center
        lineLabel.cornerRadius = 3
        lineLabel.isHidden = true
        band.isHidden = true
        addSubview(band)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Waveform")
        model.window.waveform = self
        spectrogram.changed = { [weak self] arrived in
            guard let self else { return }
            // Each sound's fades in as the button does.
            if arrived, showsSpectrogram {
                spectrogramFade = (0, 1, CACurrentMediaTime())
                startFadeLink()
            }
            needsDisplay = true
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func update(url: URL?, waveform: WaveformData?, portions: Portions, cursor: Int, gain: Float, clipGain: ClipGain, image: StereoImage = StereoImage(),
                pitchLine: PitchLine, isPlaying: Bool,
                waveColor: RGBColor?, highlightColor: RGBColor?, channelNames: [Int: String], solo: Set<Int>, showsMonoBadge: Bool = false, transcript: Transcript?, passages: [Int: Portions] = [:],
                heightZoom: WaveformZoom = WaveformZoom(), showsLines: Bool = true, showsSpectrogram: Bool = false, spectrogramTint: RGBColor = .defaultSpectrogram, spectrogramOpacity: Double = 0.8) {
        if url != self.url {
            self.url = url
            zoom = nil
            origin = 0
            detail = nil
            detailTask?.cancel()
            dragAnchor = nil
            latest = nil
            lineDrag = nil
            lineHover = nil
        }
        let isConverted = waveform?.conversion != self.waveform?.conversion
        self.waveform = waveform
        if isConverted {
            // The same place, with other channels.
            detailTask?.cancel()
            detail = nil
            loadDetail()
        }
        self.portions = portions
        self.cursor = cursor
        self.gain = gain
        self.heightZoom = heightZoom
        if showsLines != self.showsLines {
            self.showsLines = showsLines
            lineHover = nil
        }
        // While a line is dragged, the view has the newest lines.
        if lineDrag == nil {
            self.clipGain = clipGain
            self.pitchLine = pitchLine
        }
        self.image = image
        self.waveColor = waveColor
        self.highlightColor = highlightColor
        self.channelNames = channelNames
        self.solo = solo
        self.showsMonoBadge = showsMonoBadge
        self.passages = passages
        spectrogram.show(url: url, conversion: waveform?.conversion ?? ChannelConversion())
        spectrogram.setTint(spectrogramTint)
        self.spectrogramOpacity = CGFloat(spectrogramOpacity)
        if showsSpectrogram != self.showsSpectrogram {
            self.showsSpectrogram = showsSpectrogram
            if window == nil {
                // At launch, as it was left.
                spectrogramShown = showsSpectrogram ? 1 : 0
            } else {
                spectrogramFade = (spectrogramShown, showsSpectrogram ? 1 : 0, CACurrentMediaTime())
                startFadeLink()
            }
        }
        let order = waveform?.shownOrder(isNamed: !channelNames.isEmpty) ?? []
        lanes = order.indices.map { order.firstIndex(of: $0) ?? $0 }
        band.transcript = transcript
        band.isHidden = transcript == nil || frames == 0
        band.highlightColor = highlightColor?.nsColor ?? .controlAccentColor
        updateBand()
        if isPlaying, link == nil {
            followsPlayhead = true
            link = displayLink(target: self, selector: #selector(movePlayhead))
            link?.add(to: .main, forMode: .common)
        } else if !isPlaying {
            link?.invalidate()
            link = nil
        }
        needsDisplay = true
        updateLineLayers()
        movePlayhead()
    }

    // MARK: Geometry

    private var frames: Int { waveform?.frames ?? 0 }
    private var fitZoom: Double { Double(max(1, frames)) / Double(max(1, bounds.width)) }
    private var framesPerPoint: Double { zoom ?? fitZoom }
    private var visibleFrames: Range<Int> {
        let start = Int(origin)
        return start..<max(start + 1, min(frames, Int((origin + framesPerPoint * bounds.width).rounded(.up))))
    }

    /// How many seconds are in view.
    var visibleSpan: Double { framesPerPoint * bounds.width / (waveform?.sampleRate ?? 1) }

    private func x(of frame: Int) -> CGFloat { CGFloat((Double(frame) - origin) / framesPerPoint) }
    private func frame(at x: CGFloat) -> Int { Int((origin + Double(x) * framesPerPoint).rounded()).clamped(0, frames) }

    /// Between two frames, and past the ends of the sound.
    private func soundFrame(at x: CGFloat) -> Double { origin + Double(x) * framesPerPoint }

    private func setZoom(_ newZoom: Double, around x: CGFloat) {
        guard frames > 0 else { return }
        let anchor = origin + Double(x) * framesPerPoint
        // As close as 20 points per sample.
        let clamped = newZoom.clamped(min(0.05, fitZoom), fitZoom)
        zoom = clamped >= fitZoom ? nil : clamped
        scroll(to: anchor - Double(x) * framesPerPoint)
    }

    /// Zooms on what matters: the portion that was made last, or else the playhead.
    func zoom(by factor: Double) {
        guard frames > 0 else { return }
        let portion = portions.ranges.first { latest?.overlaps($0) == true } ?? portions.ranges.first
        let target = Double(portion.map { ($0.lowerBound + $0.upperBound) / 2 } ?? model.player.position ?? cursor)
        var x = (target - origin) / framesPerPoint
        if !(0...bounds.width).contains(x) {
            x = bounds.width / 2
            origin = target - x * framesPerPoint
        }
        setZoom(framesPerPoint / factor, around: x)
    }

    /// Zoomed in, brings `frame` in view, with room after it for what follows.
    func reveal(_ frame: Int) {
        guard zoom != nil, !visibleFrames.contains(frame) else { return }
        // Not back to what was playing until now.
        followsPlayhead = false
        scroll(to: Double(frame) - framesPerPoint * bounds.width / 4)
    }

    private func scroll(to frame: Double) {
        origin = frame.clamped(0, max(0, Double(frames) - framesPerPoint * bounds.width))
        updateBand()
        loadDetail()
        needsDisplay = true
        updateLineLayers()
        movePlayhead()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if zoom != nil { setZoom(framesPerPoint, around: 0) }
        updateBand()
        updateLineLayers()
        movePlayhead()
    }

    /// Under the ruler, over the first channel, with the same time scale.
    private func updateBand() {
        band.frame = CGRect(x: 0, y: rulerHeight, width: bounds.width, height: TranscriptBandView.height)
        band.setGeometry(origin: origin, framesPerPoint: framesPerPoint, sampleRate: waveform?.sampleRate ?? 48000)
    }

    /// The word of the transcript at `point`, if one is drawn there.
    private func transcriptWord(at point: CGPoint) -> TranscriptWord? {
        guard !band.isHidden, band.frame.contains(point) else { return nil }
        return band.word(at: point.x)
    }

    /// Zoomed in closer than the overview, the samples of the visible part are read from the file.
    private func loadDetail() {
        guard let waveform, let url, framesPerPoint * 2 < Double(waveform.framesPerBin) else {
            detail = nil
            return
        }
        let visible = visibleFrames
        if let detail, detail.range.lowerBound <= visible.lowerBound, detail.range.upperBound >= visible.upperBound { return }
        let wanted = max(0, visible.lowerBound - visible.count)..<min(frames, visible.upperBound + visible.count)
        detailTask?.cancel()
        detailTask = Task {
            guard let loaded = try? await WaveformDetail.load(url, wanted, converting: waveform.conversion), !Task.isCancelled else { return }
            detail = loaded
            needsDisplay = true
        }
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        Self.background.setFill()
        bounds.fill()
        guard let waveform, frames > 0, !waveform.channels.isEmpty else { return }
        NSColor.quaternarySystemFill.setFill()
        CGRect(x: 0, y: 0, width: bounds.width, height: rulerHeight).fill(using: .sourceOver)

        let wave = waveColor?.nsColor ?? .controlAccentColor
        let highlight = highlightColor?.nsColor ?? .controlAccentColor
        drawSpectrogram(context)

        for portion in portions.ranges {
            let start = x(of: portion.lowerBound), end = x(of: portion.upperBound)
            highlight.withAlphaComponent(0.2).setFill()
            CGRect(x: start, y: 0, width: max(1, end - start), height: bounds.height).fill(using: .sourceOver)
        }

        for channel in waveform.channels.indices {
            let lane = lane(of: channel)
            NSColor.separatorColor.setFill()
            CGRect(x: 0, y: lane.midY - 0.5, width: lane.width, height: 1).fill(using: .sourceOver)
            if lanes[channel] > 0 { CGRect(x: 0, y: lane.minY, width: lane.width, height: 1).fill(using: .sourceOver) }
            // The others, while any are soloed, are only there to be seen.
            let isMuted = !solo.isEmpty && !solo.contains(channel)
            drawChannel(channel, in: lane, color: isMuted ? wave.withAlphaComponent(0.3) : wave, context)
            drawPassages(of: channel, in: lane, color: highlight.withAlphaComponent(isMuted ? 0.4 : 1), context)
            drawName(of: channel, in: lane, isMuted: isMuted)
        }

        highlight.setFill()
        for frame in portions.ranges.flatMap({ [$0.lowerBound, $0.upperBound] }) {
            CGRect(x: x(of: frame) - 0.5, y: 0, width: 1, height: bounds.height).fill()
        }
        drawRuler(sampleRate: waveform.sampleRate)
    }

    /// Behind everything but the background, each channel in its lane.
    private func drawSpectrogram(_ context: CGContext) {
        guard let waveform else { return }
        let framesPerPixel = framesPerPoint / (window?.backingScaleFactor ?? 2)
        if showsSpectrogram { spectrogram.load(visible: visibleFrames, framesPerPixel: framesPerPixel, frames: frames) }
        let alpha = spectrogramOpacity * spectrogramShown
        guard alpha > 0 else { return }
        for channel in waveform.channels.indices {
            let lane = lane(of: channel)
            let isMuted = !solo.isEmpty && !solo.contains(channel)
            spectrogram.draw(channel: channel, in: CGRect(x: 0, y: lane.minY + 1, width: lane.width, height: lane.height - 1), visible: visibleFrames,
                             framesPerPixel: framesPerPixel, alpha: alpha * (isMuted ? 0.3 : 1), x: { CGFloat(($0 - self.origin) / self.framesPerPoint) }, context)
        }
    }

    /// Fast at first, slowing down at the end (a cubic ease out).
    private static func eased(_ progress: Double) -> CGFloat {
        let rest = 1 - CGFloat(progress.clamped(0, 1))
        return 1 - rest * rest * rest
    }

    private func startFadeLink() {
        guard fadeLink == nil else { return }
        fadeLink = displayLink(target: self, selector: #selector(fadeSpectrogram))
        fadeLink?.add(to: .main, forMode: .common)
    }

    @objc private func fadeSpectrogram() {
        let now = CACurrentMediaTime()
        if let fade = spectrogramFade {
            let progress = (now - fade.start) / Self.spectrogramFadeDuration
            spectrogramShown = fade.from + (fade.to - fade.from) * Self.eased(progress)
            if progress >= 1 { spectrogramFade = nil }
        }
        needsDisplay = true
        if spectrogramFade == nil {
            fadeLink?.invalidate()
            fadeLink = nil
        }
    }

    /// The searched words, in the color of the selection, only in the channels where they are said.
    private func drawPassages(of channel: Int, in lane: CGRect, color: NSColor, _ context: CGContext) {
        let visible = visibleFrames
        // Wide enough to be seen in a long sound.
        let rects: [CGRect] = passages[channel]?.ranges.filter { $0.overlaps(visible) }.map { range in
            let start = x(of: range.lowerBound), width = max(4, x(of: range.upperBound) - start)
            return CGRect(x: start, y: lane.minY + 1, width: width, height: lane.height - 1)
        } ?? []
        guard !rects.isEmpty else { return }
        color.withAlphaComponent(color.alphaComponent * 0.4).setFill()
        for rect in rects { rect.fill(using: .sourceOver) }
        context.saveGState()
        context.clip(to: rects)
        drawChannel(channel, in: lane, color: color, context)
        context.restoreGState()
    }

    private func drawChannel(_ channel: Int, in lane: CGRect, color: NSColor, _ context: CGContext) {
        let scale = window?.backingScaleFactor ?? 2
        let framesPerPixel = framesPerPoint / scale
        let half = lane.height / 2 - 2, zoom = Float(heightZoom.amount)
        let sides = image.pan.levels(channels: waveform?.channels.count ?? 0)
        let channelGain = gain * (sides.indices.contains(channel) ? sides[channel] : 1)
        let wave = color.cgColor
        let clipped = NSColor.systemRed.cgColor

        // Closer than one sample per pixel: the curve itself.
        if framesPerPixel < 1, let detail, detail.channels.indices.contains(channel) {
            let samples = detail.samples(of: channel, width: image.width)
            let visible = (visibleFrames.lowerBound - 1..<visibleFrames.upperBound + 2).clamped(to: detail.range)
            guard !visible.isEmpty else { return }
            let line = clipGain.isUnity ? nil : clipGain.heights(from: Double(visible.lowerBound), step: 1, count: visible.count)
            context.setStrokeColor(wave)
            context.setLineWidth(1)
            context.addLines(between: visible.map { frame in
                let gain = line.map { channelGain * ClipGain.level(ofHeight: $0[frame - visible.lowerBound]) } ?? channelGain
                let level = CGFloat((samples[frame - detail.range.lowerBound] * gain * zoom).clamped(-1, 1))
                return CGPoint(x: x(of: frame), y: lane.midY - level * half)
            })
            context.strokePath()
            return
        }

        guard let waveform else { return }
        let bins = waveform.bins(of: channel, width: image.width)
        let samples = detail.flatMap { $0.channels.indices.contains(channel) ? $0.samples(of: channel, width: image.width) : nil }
        var bars: [CGRect] = [], clippedBars: [CGRect] = []
        let columns = Int(lane.width * scale)
        // The line in the middle of each column.
        let line = clipGain.isUnity ? nil : clipGain.heights(from: origin + framesPerPixel / 2, step: framesPerPixel, count: columns)
        for column in 0..<columns {
            let start = origin + Double(column) * framesPerPixel
            guard let range = range(bins, samples, from: start, to: start + framesPerPixel) else { break }
            let gain = line.map { channelGain * ClipGain.level(ofHeight: $0[column]) } ?? channelGain
            let high = CGFloat(min(1, range.high * gain * zoom)) * half, low = CGFloat(max(-1, range.low * gain * zoom)) * half
            let bar = CGRect(x: CGFloat(column) / scale, y: lane.midY - high, width: 1 / scale, height: max(1 / scale, high - low))
            // Red only for what clips with the gain: the zoom changes nothing to the sound.
            if max(range.high, -range.low) * gain > 1 { clippedBars.append(bar) } else { bars.append(bar) }
        }
        context.setFillColor(wave)
        context.fill(bars)
        context.setFillColor(clipped)
        context.fill(clippedBars)
    }

    private func range(_ bins: WidenedBins, _ samples: WidenedSamples?, from start: Double, to end: Double) -> SampleRange? {
        guard start < Double(frames), let waveform else { return nil }
        var result = SampleRange()
        if let detail, let samples, Int(start) >= detail.range.lowerBound, Int(end) < detail.range.upperBound {
            for frame in Int(start)...max(Int(start), Int(end) - 1) {
                let sample = samples[frame - detail.range.lowerBound]
                result.merge(SampleRange(low: min(0, sample), high: max(0, sample)))
            }
            return result
        }
        let first = Int(start) / waveform.framesPerBin
        let last = max(first, (Int(end) - 1) / waveform.framesPerBin)
        guard first < bins.count else { return nil }
        for bin in first...min(last, bins.count - 1) { result.merge(bins[bin]) }
        return result
    }

    private func lane(of channel: Int) -> CGRect {
        let count = max(1, waveform?.channels.count ?? 1)
        let height = (bounds.height - rulerHeight) / CGFloat(count)
        let index = lanes.indices.contains(channel) ? lanes[channel] : channel
        return CGRect(x: 0, y: rulerHeight + CGFloat(index) * height, width: bounds.width, height: height)
    }

    /// What the badge on the right of a channel says: its speaker or its number, and the recorder's name for it, "1 (MixL)".
    /// "M" for a mono sound that can be transcribed. nil for another one, or when the lanes are too low.
    private func title(of channel: Int) -> String? {
        let count = waveform?.channels.count ?? 0
        guard channel < count, lane(of: channel).height >= 14 else { return nil }
        if count == 1 { return showsMonoBadge ? "M" : nil }
        if !channelNames.isEmpty {
            return channelNames[channel].map { "\(channel + 1) (\($0))" } ?? String(channel + 1)
        }
        return waveform?.shownLayout(isNamed: false)?.shortTitle(ofChannel: channel) ?? String(channel + 1)
    }

    private static let badgeFont = NSFont.systemFont(ofSize: 10, weight: .medium)

    private func badge(of channel: Int) -> (rect: CGRect, title: String)? {
        guard let title = title(of: channel) else { return nil }
        let size = (title as NSString).size(withAttributes: [.font: Self.badgeFont])
        let lane = lane(of: channel)
        let rect = CGRect(x: lane.maxX - size.width - 14, y: lane.midY - size.height / 2 - 1, width: size.width + 10, height: size.height + 2)
        return (rect, title)
    }

    private func channel(withBadgeAt point: CGPoint) -> Int? {
        waveform?.channels.indices.first { badge(of: $0)?.rect.insetBy(dx: -3, dy: -3).contains(point) == true }
    }

    /// The channel whose lane the mouse is over, wherever the keyboard is: nil off the lanes, under something laid over the view,
    /// or for a mono sound without its "M".
    var channelUnderMouse: Int? {
        guard frames > 0, let window, let waveform, waveform.channels.count >= 2 || showsMonoBadge, let content = window.contentView else { return nil }
        let location = window.mouseLocationOutsideOfEventStream
        guard let hit = content.hitTest(content.superview?.convert(location, from: nil) ?? location), hit === self || hit.isDescendant(of: self) else { return nil }
        let point = convert(location, from: nil)
        guard point.y >= rulerHeight else { return nil }
        return waveform.channels.indices.first { lane(of: $0).contains(point) }
    }

    private func drawName(of channel: Int, in lane: CGRect, isMuted: Bool) {
        guard let (rect, title) = badge(of: channel) else { return }
        let isSoloed = solo.contains(channel)
        // Soloed, it's lit as a console's solo button.
        let text: NSColor = isSoloed ? .black : isMuted ? .secondaryLabelColor : .labelColor
        (isSoloed ? NSColor.systemYellow : Self.background.withAlphaComponent(0.75)).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3).fill()
        if !isSoloed {
            NSColor.separatorColor.setStroke()
            NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 3, yRadius: 3).stroke()
        }
        (title as NSString).draw(at: CGPoint(x: rect.minX + 5, y: rect.minY + 1), withAttributes: [.font: Self.badgeFont, .foregroundColor: text])
    }

    private func drawRuler(sampleRate: Double) {
        TimeRuler.draw(origin: origin, framesPerPoint: framesPerPoint, sampleRate: sampleRate, width: bounds.width, height: rulerHeight)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
        updateLineLayers()
    }

    // MARK: Clip gain and pitch lines

    /// Where the lines move: the lanes, a little inside, so that the top and bottom can be reached.
    private var lineArea: CGRect {
        CGRect(x: 0, y: rulerHeight + 6, width: bounds.width, height: max(1, bounds.height - rulerHeight - 12))
    }

    private func y(ofHeight height: Double) -> CGFloat { lineArea.midY - CGFloat(height) * lineArea.height / 2 }
    private func height(at y: CGFloat) -> Double { Double((lineArea.midY - y) / (lineArea.height / 2)).clamped(-1, 1) }

    private func envelope(_ line: Line) -> Envelope { line == .gain ? clipGain.envelope : pitchLine.envelope }

    private func text(_ line: Line, ofHeight height: Double) -> String {
        line == .gain ? ClipGain.text(ofHeight: height) : PitchLine.text(ofHeight: height)
    }

    /// The clip gain's points first: they're drawn over the pitch's.
    private func lineTarget(at point: CGPoint, flags: NSEvent.ModifierFlags) -> LineTarget? {
        guard showsLines, frames > 0, point.y > rulerHeight, bounds.contains(point) else { return nil }
        if hasPencil, !flags.isDisjoint(with: [.command, .option]) {
            return .draw(flags.contains(.command) ? .gain : .pitch, frame: frame(at: point.x), height: height(at: point.y))
        }
        for line in [Line.gain, .pitch] {
            let points = envelope(line).points
            if let index = points.indices.last(where: { hypot(x(of: points[$0].frame) - point.x, y(ofHeight: points[$0].height) - point.y) <= 7 }) {
                return .point(line, index)
            }
        }
        let frame = frame(at: point.x)
        func segment(_ line: Line) -> Int? { envelope(line).segment(at: soundFrame(at: point.x)) }
        // Over the clip gain's when they cross. The pitch line isn't there without any point.
        let under = [Line.gain, .pitch].filter { ($0 == .gain || !pitchLine.isEmpty) && isOn($0, point) }
        if flags.contains(.command) {
            guard let line = under.first else { return nil }
            let points = envelope(line).points
            // A level part has nothing to bend.
            return .line(line, frame: frame, bends: segment(line).flatMap { points[$0].height != points[$0 + 1].height ? $0 : nil })
        }
        if flags.contains(.option) {
            if isOn(.pitch, point) { return .line(.pitch, frame: frame, bends: nil) }
            guard under.contains(.gain), let bent = segment(.gain), clipGain.points[bent].bend != 0 else { return nil }
            return .straighten(.gain, bent)
        }
        if flags.contains(.shift), let line = under.first { return .shift(line, segment(line).map { $0..<$0 + 2 } ?? envelope(line).points.indices) }
        return nil
    }

    /// Along a steep part too, not only right over or under it.
    private func isOn(_ line: Line, _ point: CGPoint) -> Bool {
        let envelope = envelope(line), around = [-4.0, 0, 4].map { y(ofHeight: envelope.height(at: soundFrame(at: point.x + $0))) }
        return (around.min()! - 5...around.max()! + 5).contains(point.y)
    }

    private func setLine(_ line: Line, _ envelope: Envelope) {
        if line == .gain { clipGain = ClipGain(envelope) } else { pitchLine = PitchLine(envelope) }
        let lines = DrawnLines(clipGain: clipGain, pitch: pitchLine)
        if lineDrag == nil { model.drawnLines = lines } else { model.draw(lines) }
        // The waveform doesn't follow the pitch.
        if line == .gain { needsDisplay = true }
        updateLineLayers()
    }

    /// The path of a line across the view.
    private func path(of envelope: Envelope) -> CGPath {
        let width = bounds.width, points = envelope.points
        func place(_ x: CGFloat) -> CGPoint { CGPoint(x: x, y: y(ofHeight: envelope.height(at: soundFrame(at: x)))) }
        let path = CGMutablePath()
        path.move(to: place(0))
        for (index, point) in points.enumerated() {
            let x = x(of: point.frame)
            if x > 0, x < width { path.addLine(to: CGPoint(x: x, y: y(ofHeight: point.height))) }
            // Every point of the screen along a curve.
            guard point.bend != 0, index + 1 < points.count else { continue }
            for x in stride(from: max(x, 0) + 1, to: min(self.x(of: points[index + 1].frame), width), by: 1) { path.addLine(to: place(x)) }
        }
        path.addLine(to: place(width))
        return path
    }

    /// The part of a line that is dragged, or that a drag or a click would change. nil when that's only a point.
    private var changedPart: (line: Line, points: Range<Int>, isShifted: Bool)? {
        if let lineDrag {
            switch lineDrag.change {
            case .point, .draw: return nil
            case .bend(let index, _, _): return (lineDrag.line, index..<index + 2, false)
            case .shift(let points, _): return (lineDrag.line, points, true)
            }
        }
        switch lineHover {
        case .line(let line, _, let index?)?, .straighten(let line, let index)?: return (line, index..<index + 2, false)
        case .shift(let line, let points)?: return (line, points, true)
        case .line?, .point?, .draw?, nil: return nil
        }
    }

    private func updateLitPart() {
        litPart.isHidden = true
        guard let (line, points, isShifted) = changedPart else { return }
        let envelope = envelope(line)
        var left: CGFloat = 0, right = bounds.width
        // When all its points move, so does what is before and after them.
        if points.count < envelope.points.count || !isShifted, envelope.points.indices.contains(points.lowerBound + 1) {
            left = max(left, x(of: envelope.points[points.lowerBound].frame))
            right = min(right, x(of: envelope.points[points.lowerBound + 1].frame))
        }
        guard left < right else { return }
        let stroke = line == .gain ? gainLine : pitchStroke
        // All of the line behind a mask, so that the dots of the pitch's stay where they are.
        litPart.path = stroke.path
        litPart.frame = bounds
        litMask.frame = CGRect(x: left, y: 0, width: right - left, height: bounds.height)
        litPart.strokeColor = stroke.strokeColor
        litPart.lineWidth = stroke.lineWidth + 1.5
        litPart.lineDashPattern = stroke.lineDashPattern
        litPart.lineCap = stroke.lineCap
        litPart.isHidden = false
    }

    /// Circles for the clip gain, diamonds for the pitch. `active` is bigger.
    private func handles(of envelope: Envelope, active: Int?, diamonds: Bool) -> CGPath {
        let start = origin - 6 * framesPerPoint, end = origin + framesPerPoint * (bounds.width + 6)
        let path = CGMutablePath()
        for (index, point) in envelope.points.enumerated() where Double(point.frame) >= start && Double(point.frame) <= end {
            let radius: CGFloat = index == active ? 5 : 4
            let center = CGPoint(x: x(of: point.frame), y: y(ofHeight: point.height))
            if diamonds {
                let r = radius + 1
                path.addLines(between: [CGPoint(x: center.x, y: center.y - r), CGPoint(x: center.x + r, y: center.y),
                                        CGPoint(x: center.x, y: center.y + r), CGPoint(x: center.x - r, y: center.y)])
                path.closeSubpath()
            } else {
                path.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
            }
        }
        return path
    }

    /// The lines, quiet until one is under the mouse with its key, or one of its points is; the point's value while it's there.
    /// The pitch line only shows once it has a point, or where ⌥ would add one.
    private func updateLineLayers() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let isShown = showsLines && frames > 0 && waveform?.channels.isEmpty == false
        let active: (line: Line, index: Int)? = if let lineDrag { lineDrag.point.map { (lineDrag.line, $0) } } else if case .point(let line, let index) = lineHover { (line, index) } else { nil }
        let lit = lineDrag?.line ?? lineHover?.line
        let showsPitch = isShown && (!pitchLine.isEmpty || lit == .pitch)
        gainLine.isHidden = !isShown
        gainPoints.isHidden = !isShown
        pitchStroke.isHidden = !showsPitch
        pitchPoints.isHidden = !showsPitch
        lineLabel.isHidden = true
        litPart.isHidden = true
        guard isShown else { return }
        gainLine.path = path(of: clipGain.envelope)
        // Drawn, a line has a point for each place the mouse went through, until it's released.
        let drawn: Line? = if let lineDrag, case .draw = lineDrag.change { lineDrag.line } else { nil }
        gainPoints.path = drawn == .gain ? nil : handles(of: clipGain.envelope, active: active?.line == .gain ? active?.index : nil, diamonds: false)
        if showsPitch {
            pitchStroke.path = path(of: pitchLine.envelope)
            pitchPoints.path = drawn == .pitch ? nil : handles(of: pitchLine.envelope, active: active?.line == .pitch ? active?.index : nil, diamonds: true)
        }

        // What it says: the value of the point, or of the line where a click would add one.
        var label: (text: String, at: CGPoint)?
        if let active, envelope(active.line).points.indices.contains(active.index) {
            let point = envelope(active.line).points[active.index]
            label = (text(active.line, ofHeight: point.height), CGPoint(x: x(of: point.frame), y: y(ofHeight: point.height)))
        } else if let lineDrag, case .draw(let stroke, _) = lineDrag.change {
            label = (text(lineDrag.line, ofHeight: stroke.last.height), CGPoint(x: x(of: stroke.last.frame), y: y(ofHeight: stroke.last.height)))
        } else if lineDrag == nil, case .draw(let line, let frame, let height) = lineHover {
            label = (text(line, ofHeight: height), CGPoint(x: x(of: frame), y: y(ofHeight: height)))
        } else if lineDrag == nil, case .line(let line, let frame, _) = lineHover {
            let height = envelope(line).height(at: Double(frame))
            label = (text(line, ofHeight: height), CGPoint(x: x(of: frame), y: y(ofHeight: height)))
        }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            gainLine.strokeColor = NSColor.labelColor.withAlphaComponent(lit == .gain ? 0.9 : 0.5).cgColor
            gainLine.lineWidth = lit == .gain ? 2.5 : 2
            gainPoints.fillColor = NSColor.labelColor.withAlphaComponent(lit == .gain ? 1 : 0.6).cgColor
            gainPoints.strokeColor = Self.background.cgColor
            pitchStroke.strokeColor = NSColor.systemOrange.withAlphaComponent(lit == .pitch ? 1 : 0.6).cgColor
            pitchStroke.lineWidth = lit == .pitch ? 3 : 2.5
            pitchPoints.fillColor = NSColor.systemOrange.withAlphaComponent(lit == .pitch ? 1 : 0.7).cgColor
            pitchPoints.strokeColor = Self.background.cgColor
            lineLabel.foregroundColor = ((active?.line ?? lit) == .pitch ? NSColor.systemOrange : NSColor.labelColor).cgColor
            lineLabel.backgroundColor = Self.background.withAlphaComponent(0.8).cgColor
        }
        updateLitPart()
        if let label {
            let width = (label.text as NSString).size(withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium)]).width + 10
            // Above the point, or under it near the top.
            let y = label.at.y - 22 < rulerHeight ? label.at.y + 8 : label.at.y - 22
            lineLabel.contentsScale = window?.backingScaleFactor ?? 2
            lineLabel.string = label.text
            lineLabel.frame = CGRect(x: (label.at.x - width / 2).clamped(0, max(0, bounds.width - width)), y: y, width: width, height: 14)
            lineLabel.isHidden = false
        }
    }

    /// ⌘ or ⌥ pressed or released over a line lights it or not, without moving the mouse.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        flagsMonitor.map(NSEvent.removeMonitor)
        flagsMonitor = nil
        NotificationCenter.default.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: nil)
        guard let window else { return }
        NotificationCenter.default.addObserver(self, selector: #selector(windowBecameKey), name: NSWindow.didBecomeKeyNotification, object: window)
        flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            MainActor.assumeIsolated { self?.followMouse(flags: event.modifierFlags) }
            return event
        }
    }

    @objc private func windowBecameKey() { becameKey = ProcessInfo.processInfo.systemUptime }

    private func followMouse(flags: NSEvent.ModifierFlags) {
        guard let window, window.isKeyWindow, lineDrag == nil, dragAnchor == nil else { return }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        guard bounds.contains(point) || lineHover != nil else { return }
        updateHover(at: point, flags: flags)
        if bounds.contains(point) { setCursor(at: point, flags: flags) }
    }

    /// Takes the pencil, or puts it away. false when the mouse is elsewhere: nothing would show it. Hidden, the lines are shown: it's to draw them.
    func togglePencil(flags: NSEvent.ModifierFlags) -> Bool {
        guard frames > 0, lineDrag == nil, dragAnchor == nil, let window, bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil)) else { return false }
        if showsLines {
            hasPencil.toggle()
        } else {
            hasPencil = true
            showsLines = true
            model.showsLines = true
            updateLineLayers()
        }
        followMouse(flags: flags)
        return true
    }

    private func updateHover(at point: CGPoint, flags: NSEvent.ModifierFlags) {
        let target = lineTarget(at: point, flags: flags)
        guard target != lineHover else { return }
        lineHover = target
        updateLineLayers()
    }

    @objc private func movePlayhead() {
        let frame = model.player.position ?? cursor
        effectiveAppearance.performAsCurrentDrawingAppearance { playhead.backgroundColor = NSColor.systemGreen.cgColor }
        playhead.isHidden = frames == 0
        playhead.frame = CGRect(x: x(of: frame), y: 0, width: 1, height: bounds.height)
        if !band.isHidden, let waveform { band.setTime(Double(frame) / waveform.sampleRate, isPlaying: model.player.isPlaying) }
        // Zoomed in, the view follows what is playing, unless the user moved it elsewhere.
        if visibleFrames.contains(frame) {
            followsPlayhead = true
        } else if followsPlayhead, model.player.isPlaying, zoom != nil, dragAnchor == nil, frame < frames {
            // Wound back, what comes next is on the left.
            let goesBack = model.player.isShuttling && frame < visibleFrames.lowerBound
            scroll(to: Double(frame) - (goesBack ? framesPerPoint * (bounds.width - 1) : 0))
        }
    }

    // MARK: Keyboard

    /// Only from the transcript's search (`WindowCommands.focusWaveform`): a click gives the keyboard to the file list, and Tab goes past.
    override var acceptsFirstResponder: Bool { true }
    override var canBecomeKeyView: Bool { false }

    // MARK: Mouse

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func edge(at x: CGFloat) -> (portion: Range<Int>, opposite: Int)? {
        for portion in portions.ranges {
            if abs(self.x(of: portion.lowerBound) - x) < 5 { return (portion, portion.upperBound) }
            if abs(self.x(of: portion.upperBound) - x) < 5 { return (portion, portion.lowerBound) }
        }
        return nil
    }

    override func mouseDown(with event: NSEvent) {
        model.window.focusFileList()
        guard frames > 0 else { return }
        let point = convert(event.locationInWindow, from: nil)
        if let channel = channel(withBadgeAt: point) {
            dragAnchor = nil
            model.toggleSolo(channel, adding: event.modifierFlags.contains(.shift))
            return
        }
        if let target = lineTarget(at: point, flags: event.modifierFlags) {
            dragAnchor = nil
            linesBefore = DrawnLines(clipGain: clipGain, pitch: pitchLine)
            switch target {
            case .point(let line, let index) where event.modifierFlags.contains(.option):
                var edited = envelope(line)
                edited.remove(index)
                lineHover = nil
                setLine(line, edited)
                model.recordLineEdit(from: linesBefore)
            case .point(let line, let index):
                lineDrag = LineDrag(line: line, change: .point(index), start: point)
            case .line(let line, let frame, let index?):
                // A point is only added once it's known to be a click.
                let grab = y(ofHeight: envelope(line).height(at: soundFrame(at: point.x))) - point.y
                lineDrag = LineDrag(line: line, change: .bend(index, grab: grab, frame: frame), start: point)
            case .line(let line, let frame, nil):
                var edited = envelope(line)
                lineDrag = LineDrag(line: line, change: .point(edited.insert(at: frame)), start: point)
                setLine(line, edited)
            case .straighten(let line, let index):
                var edited = envelope(line)
                edited.straighten(index)
                lineHover = nil
                setLine(line, edited)
                model.recordLineEdit(from: linesBefore)
            case .shift(let line, let points):
                var start = envelope(line)
                // Its first point is only there once it's moved.
                if points.isEmpty { _ = start.insert(at: frame(at: point.x)) }
                lineDrag = LineDrag(line: line, change: .shift(points.isEmpty ? 0..<1 : points, from: start), start: point)
            case .draw(let line, let frame, let height):
                lineDrag = LineDrag(line: line, change: .draw(PencilStroke(frame: frame, height: height), over: envelope(line)), start: point)
            }
            if lineDrag != nil {
                updateLineLayers()
                if case .draw = target {} else { NSCursor.closedHand.set() }
            }
            return
        }
        press(at: point, flags: event.modifierFlags, timestamp: event.timestamp)
    }

    /// Not on a line: places the playhead, or starts a selection.
    private func press(at point: CGPoint, flags: NSEvent.ModifierFlags, timestamp: TimeInterval) {
        // A word starts where it's said.
        let clicked = transcriptWord(at: point).map { Int(($0.start * (waveform?.sampleRate ?? 48000)).rounded()).clamped(0, frames) } ?? frame(at: point.x)
        dragStart = point
        isDragging = false
        // The window may already be in front when it gets the click, but the mouse went down before.
        bringsWindowForward = window?.isKeyWindow != true || timestamp <= becameKey
        if let edge = edge(at: point.x) {
            others = portions.removing(edge.portion)
            dragAnchor = edge.opposite
        } else if flags.contains(.shift) {
            // Extends the nearest portion, from its far end.
            let nearest = portions.ranges.min { distance(from: clicked, to: $0) < distance(from: clicked, to: $1) }
            others = nearest.map(portions.removing) ?? Portions()
            let ends = nearest.map { [$0.lowerBound, $0.upperBound] } ?? [cursor]
            dragAnchor = ends.max { abs($0 - clicked) < abs($1 - clicked) }
            isDragging = true
            select(to: clicked)
        } else {
            others = flags.contains(.command) ? portions : Portions()
            dragAnchor = clicked
        }
    }

    private func distance(from frame: Int, to portion: Range<Int>) -> Int {
        portion.contains(frame) ? 0 : min(abs(portion.lowerBound - frame), abs(portion.upperBound - frame))
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let drag = lineDrag, !drag.hasMoved, case .shift = drag.change, envelope(drag.line).isEmpty, abs(point.x - drag.start.x) >= 3, abs(point.x - drag.start.x) > abs(point.y - drag.start.y) {
            // A line without any point has nothing to move sideways: the selection is extended, as anywhere else.
            lineDrag = nil
            lineHover = nil
            updateLineLayers()
            press(at: drag.start, flags: .shift, timestamp: event.timestamp)
        }
        if let lineDrag {
            dragLine(lineDrag, to: point, flags: event.modifierFlags)
            return
        }
        guard dragAnchor != nil else { return }
        if !isDragging, abs(point.x - dragStart.x) < 3 { return }
        isDragging = true
        if zoom != nil, point.x < 0 || point.x > bounds.width {
            followsPlayhead = false
            scroll(to: origin + Double(point.x < 0 ? point.x : point.x - bounds.width) * framesPerPoint)
        }
        select(to: frame(at: point.x.clamped(0, bounds.width)))
    }

    private func dragLine(_ drag: LineDrag, to point: CGPoint, flags: NSEvent.ModifierFlags) {
        var edited = envelope(drag.line)
        if !drag.hasMoved, drag.point == nil {
            guard hypot(point.x - drag.start.x, point.y - drag.start.y) >= 3 else { return }
            lineDrag?.hasMoved = true
        }
        switch drag.change {
        case .point(let index):
            guard edited.points.indices.contains(index) else { return }
            // ⇧ only changes its value.
            let frame = flags.contains(.shift) ? edited.points[index].frame : frame(at: point.x.clamped(0, bounds.width))
            edited.move(index, to: frame, height: height(at: point.y))
        case .bend(let index, let grab, _):
            edited.bend(index, through: height(at: point.y + grab), at: soundFrame(at: point.x))
        case .shift(let points, let start):
            edited = start
            edited.shift(points, by: Int((Double(point.x - drag.start.x) * framesPerPoint).rounded()), height: Double((drag.start.y - point.y) / (lineArea.height / 2)), in: 0...frames)
        case .draw(var stroke, let start):
            stroke.go(to: frame(at: point.x.clamped(0, bounds.width)), height: height(at: point.y))
            lineDrag?.change = .draw(stroke, over: start)
            edited = stroke.applied(to: start, edge: pencilEdge, in: 0...frames)
        }
        if edited != envelope(drag.line) { setLine(drag.line, edited) }
    }

    /// How long the line takes to go from where it was to what is drawn, and back: 5 ms, as the fades of the portions.
    private var pencilEdge: Int { max(1, Int((waveform?.sampleRate ?? 48000) * 0.005)) }

    override func mouseUp(with event: NSEvent) {
        if let drag = lineDrag {
            let point = convert(event.locationInWindow, from: nil)
            lineDrag = nil
            if drag.hasMoved, case .draw(let stroke, let start) = drag.change {
                // Less than a point of the screen from what was drawn.
                setLine(drag.line, stroke.simplified(within: 0.75 / (lineArea.height / 2)).applied(to: start, edge: pencilEdge, in: 0...frames))
            }
            if !drag.hasMoved {
                switch drag.change {
                case .point: break
                case .bend(_, _, let frame):
                    var edited = envelope(drag.line)
                    _ = edited.insert(at: frame)
                    setLine(drag.line, edited)
                case .shift:
                    // The click it would have been anywhere else.
                    press(at: drag.start, flags: .shift, timestamp: event.timestamp)
                    dragAnchor = nil
                case .draw(let stroke, _):
                    var edited = envelope(drag.line)
                    edited.move(edited.insert(at: stroke.last.frame), to: stroke.last.frame, height: stroke.last.height)
                    setLine(drag.line, edited)
                }
            }
            model.endDrawing()
            model.recordLineEdit(from: linesBefore)
            lineHover = lineTarget(at: point, flags: event.modifierFlags)
            updateLineLayers()
            setCursor(at: point, flags: event.modifierFlags)
            return
        }
        guard let anchor = dragAnchor else { return }
        dragAnchor = nil
        if isDragging {
            return
        } else if event.modifierFlags.contains(.command) {
            if let portion = edge(at: dragStart.x)?.portion ?? portions.portion(at: anchor) { model.portions = portions.removing(portion) }
        } else if edge(at: dragStart.x) == nil, !bringsWindowForward || portions.isEmpty {
            model.placePlayhead(at: anchor)
        }
    }

    private func select(to frame: Int) {
        guard let dragAnchor else { return }
        latest = frame == dragAnchor ? nil : min(frame, dragAnchor)..<max(frame, dragAnchor)
        model.portions = latest.map(others.adding) ?? others
    }

    override func magnify(with event: NSEvent) {
        followsPlayhead = false
        setZoom(framesPerPoint / (1 + event.magnification), around: convert(event.locationInWindow, from: nil).x)
    }

    override func scrollWheel(with event: NSEvent) {
        followsPlayhead = false
        if event.modifierFlags.contains(.command) {
            setZoom(framesPerPoint * pow(1.01, -event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 10)), around: convert(event.locationInWindow, from: nil).x)
        } else {
            let delta = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) ? event.scrollingDeltaX : event.scrollingDeltaY
            scroll(to: origin - Double(delta) * framesPerPoint * (event.hasPreciseScrollingDeltas ? 1 : 10))
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect, .cursorUpdate], owner: self))
    }

    override func mouseMoved(with event: NSEvent) {
        updateHover(at: convert(event.locationInWindow, from: nil), flags: event.modifierFlags)
        cursorUpdate(with: event)
    }

    override func mouseExited(with event: NSEvent) {
        guard lineDrag == nil, lineHover != nil else { return }
        lineHover = nil
        updateLineLayers()
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard frames > 0 else { return nil }
        let menu = NSMenu()
        let point = convert(event.locationInWindow, from: nil)
        if case .point(let line, let index) = lineTarget(at: point, flags: []) {
            let item = NSMenuItem(title: line == .gain ? "Remove Clip Gain Point" : "Remove Pitch Point", action: #selector(removeLinePoint(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            item.representedObject = line == .gain
            menu.addItem(item)
        }
        for (line, title) in [(Line.gain, "Straighten Clip Gain Curves"), (.pitch, "Straighten Pitch Curves")] where envelope(line).points.contains(where: { $0.bend != 0 }) {
            let item = NSMenuItem(title: title, action: #selector(straightenLine(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = line == .gain
            menu.addItem(item)
        }
        let clearGain = NSMenuItem(title: "Clear Clip Gain", action: clipGain.isEmpty ? nil : #selector(clearClipGain), keyEquivalent: "")
        let clearPitch = NSMenuItem(title: "Clear Pitch Line", action: pitchLine.isEmpty ? nil : #selector(clearPitchLine), keyEquivalent: "")
        for item in [clearGain, clearPitch] {
            item.target = self
            menu.addItem(item)
        }
        return menu
    }

    @objc private func removeLinePoint(_ sender: NSMenuItem) {
        let line: Line = sender.representedObject as? Bool == true ? .gain : .pitch
        let before = DrawnLines(clipGain: clipGain, pitch: pitchLine)
        var edited = envelope(line)
        edited.remove(sender.tag)
        lineHover = nil
        setLine(line, edited)
        model.recordLineEdit(from: before)
    }

    @objc private func straightenLine(_ sender: NSMenuItem) {
        let line: Line = sender.representedObject as? Bool == true ? .gain : .pitch
        let before = DrawnLines(clipGain: clipGain, pitch: pitchLine)
        var edited = envelope(line)
        edited.points.indices.forEach { edited.straighten($0) }
        lineHover = nil
        setLine(line, edited)
        model.recordLineEdit(from: before)
    }

    @objc private func clearClipGain() {
        lineHover = nil
        model.clearClipGain()
    }

    @objc private func clearPitchLine() {
        lineHover = nil
        model.clearPitchLine()
    }

    override func cursorUpdate(with event: NSEvent) {
        setCursor(at: convert(event.locationInWindow, from: nil), flags: event.modifierFlags)
    }

    /// It draws with its tip, at the bottom left. White over a black edge, to be seen over anything.
    private static let pencil: NSCursor = {
        let size = NSSize(width: 22, height: 22), area = NSRect(x: 3, y: 3, width: 16, height: 16)
        func symbol(_ color: NSColor) -> NSImage? {
            NSImage(systemSymbolName: "pencil", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 16, weight: .semibold).applying(.init(paletteColors: [color])))
        }
        guard let white = symbol(.white), let black = symbol(.black) else { return .crosshair }
        let image = NSImage(size: size, flipped: false) { _ in
            for (x, y) in [(-1, 0), (1, 0), (0, -1), (0, 1), (-1, -1), (1, 1), (-1, 1), (1, -1)] as [(CGFloat, CGFloat)] { black.draw(in: area.offsetBy(dx: x, dy: y)) }
            white.draw(in: area)
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: 3, y: 19))
    }()

    private func setCursor(at point: CGPoint, flags: NSEvent.ModifierFlags) {
        if channel(withBadgeAt: point) != nil {
            NSCursor.pointingHand.set()
            toolTip = waveform?.channels.count == 1 ? "Click to transcribe this sound. Click again to stop." : "Click to hear this channel alone. Click again to hear them all."
            return
        }
        if transcriptWord(at: point) != nil {
            NSCursor.pointingHand.set()
            toolTip = band.phraseText(at: point.x)
            return
        }
        switch lineTarget(at: point, flags: flags) {
        case .point(let line, _):
            NSCursor.openHand.set()
            toolTip = "Drag to change the \(line == .gain ? "clip gain" : "pitch"), ⇧-drag to keep it in place. ⌥-click to remove this point."
            return
        case .line(let line, _, let bends):
            NSCursor.crosshair.set()
            let key = flags.contains(.command) ? "⌘" : "⌥"
            toolTip = "\(key)-click to add a \(line == .gain ? "clip gain" : "pitch") point.\(bends == nil ? "" : " ⌘-drag to bend the line.") \(key)V to draw it with a pencil."
            return
        case .straighten:
            NSCursor.pointingHand.set()
            toolTip = "⌥-click to put this part of the line back straight."
            return
        case .shift(let line, _):
            NSCursor.openHand.set()
            toolTip = "⇧-drag to move the \(line == .gain ? "clip gain" : "pitch") line."
            return
        case .draw(let line, _, _):
            Self.pencil.set()
            toolTip = "Drag to draw the \(line == .gain ? "clip gain" : "pitch"), click to add a point. \(line == .gain ? "⌘" : "⌥")V to put the pencil away."
            return
        case nil: break
        }
        toolTip = nil
        (edge(at: point.x) == nil ? NSCursor.iBeam : .resizeLeftRight).set()
    }
}
