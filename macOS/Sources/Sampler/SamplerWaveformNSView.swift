import AppKit
import UniformTypeIdentifiers

/// The waveform of a track of the sampler, zoomed and scrolled like the main one. What is played of it is between two lines, dragged by their
/// badges halfway up: S (start) and E (end). The two points at the top, or the lines under them, are the fades: dragged sideways they are
/// longer or shorter, and with ⌘, the line bends to the mouse (⌥-click: straight again). The waveform follows the fades and the AMP line. While the track loops,
/// the loop is between two more lines, dragged by their badges at the bottom. With "REGION", the portions that the notes play are drawn as those of the main window:
/// a drag selects one more, or moves an end of one, ⌘-click or ⌥-click removes one. The fades are then those of each, and each loops as a whole. Each note has its playhead, or in grains, only its grains.
final class SamplerWaveformNSView: NSView {
    private let model: AppModel
    private var sample: SampleData?
    private(set) var region = SampleRegion(frames: 0)
    /// The regions. nil when they aren't played: they aren't shown.
    private var portions: Portions?
    private var output: SamplerTrackOutput?
    private var waveColor = NSColor.controlAccentColor
    private var highlightColor = NSColor.controlAccentColor

    private var lines = SamplerLines()
    /// The AMP block's, as a level: the waveform follows it, as that of the main window follows its gain.
    private var ampGain: Float = 1
    private var viewport: SamplerViewport { model.sampler.viewport }

    private let playheads = SamplerPlayheadLayers()
    private let grains = SamplerGrainLayers()
    private var link: CADisplayLink?
    /// What moves is being followed.
    var isFollowing: Bool { link != nil }
    private var isSounding = false
    private var lastMotion = 0.0
    /// The handles that the LFOs move, while they do.
    private lazy var movedHandles = SamplerMovedHandlesNSView(waveform: self)

    enum Handle: Equatable {
        case start, end, fadeIn, fadeOut, fadeInLine, fadeOutLine, loopStart, loopEnd
    }
    private var hovered: Handle?
    private var dragged: Handle?
    /// The region whose fade is under the mouse, or dragged: its place among `parts`.
    private var hoveredPart: Int?, draggedPart: Int?
    /// The region that the mouse is drawing, from `anchor`, and those that it leaves alone.
    private var drawing: (anchor: Int, others: Portions, start: CGPoint, isDragging: Bool)?
    /// From the mouse to the line that is dragged, so that it doesn't jump under it.
    private var grab: CGFloat = 0
    /// A step to undo is being recorded.
    private var isRecording = false { didSet { if isRecording != oldValue { if isRecording { model.sampler.beginEdit() } else { model.sampler.endEdit() } } } }

    private static let rulerHeight: CGFloat = 18
    private static let badgeSize = CGSize(width: 16, height: 18)
    static let background = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(white: 0.05, alpha: 1) : .textBackgroundColor
    }

    init(model: AppModel) {
        self.model = model
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .duringViewResize
        addSubview(movedHandles)
        layer?.addSublayer(movedHandles.shade)
        layer?.addSublayer(grains.layer)
        // Over the handles.
        playheads.layer.zPosition = 1
        layer?.addSublayer(playheads.layer)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Waveform of the track")
        model.sampler.viewport.waveform = self
        if model.sampler.takesFiles != nil { registerForDraggedTypes([.fileURL] + NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }) }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window {
            model.window.sampler = window
            startLink()
        } else {
            link?.invalidate()
            link = nil
        }
    }

    func update(sample: SampleData?, region: SampleRegion, portions: Portions?, lines: SamplerLines, gain: Double, output: SamplerTrackOutput, isSounding: Bool, waveColor: NSColor, highlightColor: NSColor) {
        if sample != self.sample {
            self.sample = sample
            dragged = nil
            isRecording = false
            (hovered, hoveredPart, draggedPart, drawing) = (nil, nil, nil, nil)
            viewport.show(sample)
        }
        if portions == nil { (hoveredPart, draggedPart, drawing) = (nil, nil, nil) }
        self.portions = portions
        self.lines = lines
        ampGain = Float(pow(10, gain / 20))
        self.region = region
        self.output = output
        self.waveColor = waveColor
        self.highlightColor = highlightColor
        self.isSounding = isSounding
        startLink()
        for handle in [Handle.start, .end, .fadeIn, .fadeOut, .loopStart, .loopEnd] {
            let parameter = Self.parameter(handle)
            model.sampler.motion.follow(.parameter(parameter, strip: model.sampler.selection), by: self, part: parameter.rawValue) { [weak self] in self?.move(handle, $0) }
        }
        movedHandles.needsDisplay = true
        movePlayhead()
        needsDisplay = true
    }

    /// For the playhead, and for all that moves in the window: while something is heard, and for as long as an LFO moves something.
    private var isMoving: Bool { isSounding || model.sampler.motion.movesWithoutNotes }

    /// Told by the model when something is wired: SwiftUI doesn't update a view for what isn't given to it. It stops by itself, once everything
    /// is back in its place.
    func startLink() {
        guard isMoving, link == nil, window != nil else { return }
        link = displayLink(target: self, selector: #selector(advance))
        link?.add(to: .main, forMode: .common)
    }

    // MARK: Files dropped

    private var isDropTarget = false { didSet { if isDropTarget != oldValue { needsDisplay = true } } }

    private static func files(_ info: any NSDraggingInfo) -> [URL] {
        info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true, .urlReadingContentsConformToTypes: [UTType.audio.identifier]]) as? [URL] ?? []
    }

    /// Files that the other app only writes once they're dropped, as a DAW does for a clip.
    private static func promises(_ info: any NSDraggingInfo) -> [NSFilePromiseReceiver] {
        info.draggingPasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver] ?? []
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        isDropTarget = !Self.files(sender).isEmpty || !Self.promises(sender).isEmpty
        return isDropTarget ? .copy : []
    }
    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation { isDropTarget ? .copy : [] }
    override func draggingExited(_ sender: (any NSDraggingInfo)?) { isDropTarget = false }
    override func draggingEnded(_ sender: any NSDraggingInfo) { isDropTarget = false }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        isDropTarget = false
        let files = Self.files(sender)
        if !files.isEmpty {
            model.sampler.takesFiles?(files)
            return true
        }
        let promises = Self.promises(sender)
        guard !promises.isEmpty else { return false }
        let folder = URL.temporaryDirectory.appending(path: "SoundiverDrop-\(UUID().uuidString)", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for promise in promises {
            promise.receivePromisedFiles(atDestination: folder, options: [:], operationQueue: .main) { [weak self] file, error in
                MainActor.assumeIsolated { if error == nil { self?.model.sampler.takesFiles?([file]) } }
            }
        }
        return true
    }

    // MARK: Geometry

    private var frames: Int { sample?.frames ?? 0 }
    private var origin: Double { viewport.origin }
    var framesPerPoint: Double { viewport.framesPerPoint }
    var lanes: CGRect { CGRect(x: 0, y: Self.rulerHeight, width: bounds.width, height: max(1, bounds.height - Self.rulerHeight)) }

    func x(of frame: Double) -> CGFloat { viewport.x(of: frame) }
    private func frame(at x: CGFloat) -> Double { viewport.frame(at: x) }

    /// Zoomed or scrolled, here or over the line.
    func viewportMoved() {
        movePlayhead()
        movedHandles.needsDisplay = true
        needsDisplay = true
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        viewport.resize(to: newSize.width)
        movePlayhead()
    }

    // MARK: Regions

    /// The notes play them.
    var showsParts: Bool { portions?.isEmpty == false }

    /// What a note can play of them, each with its fades. Without any, all from S to E.
    private func parts(of region: SampleRegion) -> [SampleRegion] {
        let parts = (portions?.ranges ?? []).compactMap { region.played($0).map(region.part) }
        return parts.isEmpty ? [region] : parts
    }

    /// Where their fades are, for the LFOs that move them: from `edge`, and at most as wide as each. nil: they're those of S and E.
    func fadeEdges(_ handle: Handle) -> [(edge: CGFloat, width: CGFloat)]? {
        guard showsParts else { return nil }
        return parts(of: region).map { part in
            let start = x(of: Double(part.start)), end = x(of: Double(part.end))
            return (handle == .fadeIn ? start : end, end - start)
        }
    }

    /// The end of a region under the mouse, and its other end.
    private func portionEdge(at x: CGFloat) -> (portion: Range<Int>, opposite: Int)? {
        for portion in portions?.ranges ?? [] {
            if abs(self.x(of: Double(portion.lowerBound)) - x) < 5 { return (portion, portion.upperBound) }
            if abs(self.x(of: Double(portion.upperBound)) - x) < 5 { return (portion, portion.lowerBound) }
        }
        return nil
    }

    private func portion(at x: CGFloat) -> Range<Int>? { portionEdge(at: x)?.portion ?? portions?.portion(at: Int(frame(at: x))) }

    private func setPortions(_ new: Portions) {
        portions = new
        model.sampler.track.portions = new
        needsDisplay = true
    }

    private func draw(to location: CGPoint) {
        guard var drawing else { return }
        if !drawing.isDragging {
            guard abs(location.x - drawing.start.x) >= 3 else { return }
            drawing.isDragging = true
            self.drawing = drawing
            isRecording = true
        }
        let frame = Int(self.frame(at: location.x.clamped(0, bounds.width)).rounded()).clamped(0, frames)
        let range = min(frame, drawing.anchor)..<max(frame, drawing.anchor)
        setPortions(range.count < SampleRegion.shortest ? drawing.others : drawing.others.adding(range))
    }

    private func remove(_ portion: Range<Int>) { if let portions { setPortions(portions.removing(portion)) } }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard showsParts, let portions else { return nil }
        let menu = NSMenu()
        if let portion = portion(at: convert(event.locationInWindow, from: nil).x) { menu.addItem(PortionItem("Remove Region") { [weak self] in self?.remove(portion) }) }
        if portions.count > 1 || menu.items.isEmpty { menu.addItem(PortionItem("Remove All Regions") { [weak self] in self?.setPortions(Portions()) }) }
        return menu
    }

    private final class PortionItem: NSMenuItem {
        private let run: () -> Void

        init(_ title: String, _ run: @escaping () -> Void) {
            self.run = run
            super.init(title: title, action: #selector(choose), keyEquivalent: "")
            target = self
        }

        @available(*, unavailable) required init(coder: NSCoder) { fatalError() }

        @objc private func choose() { run() }
    }

    // MARK: Handles

    /// Inside of the region, so that they're in view when it's the whole sound.
    func badge(_ handle: Handle, at place: CGFloat? = nil) -> CGRect {
        let size = Self.badgeSize, x = place ?? x(of: Double(value(of: handle))), isLoop = handle == .loopStart || handle == .loopEnd
        return CGRect(x: handle == .start || handle == .loopStart ? x : x - size.width, y: isLoop ? lanes.maxY - size.height : lanes.midY - size.height / 2,
                      width: size.width, height: size.height)
    }

    /// The top of a fade's line.
    private func point(_ handle: Handle, of region: SampleRegion) -> CGPoint {
        let isIn = handle == .fadeIn
        let x = x(of: Double(isIn ? region.start + region.fadeIn : region.end - region.fadeOut))
        // Without a fade, not on the edge of the view.
        return CGPoint(x: isIn ? max(x, 6) : min(x, bounds.width - 6), y: lanes.minY + 7)
    }

    /// How high the lines of the fades are, for a level from 0 to 1.
    private func y(ofLevel level: Double) -> CGFloat { lanes.maxY - 2 - CGFloat(level) * (lanes.height - 9) }
    private func level(atY y: CGFloat) -> Double { Double((lanes.maxY - 2 - y) / (lanes.height - 9)) }

    /// ⌘ and ⌥ are for the lines, the rest of the mouse for the points and the badges.
    func handle(at location: CGPoint, flags: NSEvent.ModifierFlags) -> Handle? { target(at: location, flags: flags)?.handle }

    /// With the place of the region whose fade it is.
    private func target(at location: CGPoint, flags: NSEvent.ModifierFlags) -> (handle: Handle, part: Int?)? {
        guard frames > 0, bounds.contains(location) else { return nil }
        let parts = parts(of: region)
        if !flags.isDisjoint(with: [.command, .option]) {
            let frame = frame(at: location.x)
            // Anywhere under or over the line: there's nothing else to take there with these keys.
            for (index, part) in parts.enumerated() {
                if part.fadeIn > 0, (Double(part.start)...Double(part.start + part.fadeIn)).contains(frame) { return (.fadeInLine, index) }
                if part.fadeOut > 0, (Double(part.end - part.fadeOut)...Double(part.end)).contains(frame) { return (.fadeOutLine, index) }
            }
        }
        let points = parts.enumerated().flatMap { index, part in
            [Handle.fadeIn, .fadeOut].map { (handle: $0, part: index, distance: hypot(point($0, of: part).x - location.x, point($0, of: part).y - location.y)) }
        }
        if let nearest = points.min(by: { $0.distance < $1.distance }), nearest.distance <= 9 { return (nearest.handle, nearest.part) }
        for handle in [Handle.start, .end] where badge(handle).insetBy(dx: -4, dy: -4).contains(location) { return (handle, nil) }
        if region.isLooping, !showsParts {
            for handle in [Handle.loopStart, .loopEnd] where badge(handle).insetBy(dx: -4, dy: -2).contains(location) { return (handle, nil) }
        }
        // Their lines too, all the way down.
        for (handle, frame) in [(Handle.start, region.start), (.end, region.end)] where location.y > lanes.minY + 16 && abs(x(of: Double(frame)) - location.x) <= 4 {
            return (handle, nil)
        }
        return nil
    }

    private static func parameter(_ handle: Handle) -> SamplerParameter {
        switch handle {
        case .start: .start
        case .end: .end
        case .fadeIn, .fadeInLine: .fadeIn
        case .fadeOut, .fadeOutLine: .fadeOut
        case .loopStart: .loopStart
        case .loopEnd: .loopEnd
        }
    }

    func value(of handle: Handle) -> Int { value(of: handle, in: region) }

    private func value(of handle: Handle, in region: SampleRegion) -> Int {
        switch handle {
        case .start: region.start
        case .end: region.end
        case .fadeIn, .fadeInLine: region.start + region.fadeIn
        case .fadeOut, .fadeOutLine: region.end - region.fadeOut
        case .loopStart: region.loopStart
        case .loopEnd: region.loopEnd
        }
    }

    override func mouseDown(with event: NSEvent) {
        if window?.firstResponder is NSText { window?.makeFirstResponder(nil) }
        let location = convert(event.locationInWindow, from: nil)
        guard let (handle, part) = target(at: location, flags: event.modifierFlags) else {
            guard let portions, frames > 0, !model.sampler.isWiring else { return }
            if let edge = portionEdge(at: location.x) {
                drawing = (edge.opposite, portions.removing(edge.portion), location, false)
            } else {
                drawing = (Int(frame(at: location.x).rounded()).clamped(0, frames), portions, location, false)
            }
            return
        }
        // The one that is being wired.
        if model.sampler.isWiring { return model.sampler.wire(.parameter(Self.parameter(handle), strip: model.sampler.selection)) }
        switch handle {
        case .fadeInLine, .fadeOutLine:
            guard event.modifierFlags.contains(.option) else { break }
            change { if handle == .fadeInLine { $0.straightenFadeIn() } else { $0.straightenFadeOut() } }
            return
        case .fadeIn, .fadeOut, .start, .end, .loopStart, .loopEnd:
            // ⌥-click or a double-click: back to the end of the sound, or no fade.
            guard event.modifierFlags.contains(.option) || event.clickCount == 2 else { break }
            change {
                switch handle {
                case .start: $0.moveStart(to: 0)
                case .end: $0.moveEnd(to: $0.frames)
                case .fadeIn: $0.setFadeIn(0)
                case .loopStart: $0.moveLoopStart(to: $0.start)
                case .loopEnd: $0.moveLoopEnd(to: $0.end)
                default: $0.setFadeOut(0)
                }
            }
            return
        }
        dragged = handle
        draggedPart = part
        isRecording = true
        grab = x(of: Double(value(of: handle, in: part.map { parts(of: region)[$0] } ?? region))) - location.x
        if handle == .fadeInLine || handle == .fadeOutLine { drag(to: location) }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        let location = convert(event.locationInWindow, from: nil)
        if dragged != nil { drag(to: location) } else { draw(to: location) }
    }

    override func mouseUp(with event: NSEvent) {
        // A click.
        if let drawing, !drawing.isDragging, !event.modifierFlags.isDisjoint(with: [.command, .option]), let portion = portion(at: drawing.start.x) { remove(portion) }
        (dragged, draggedPart, drawing) = (nil, nil, nil)
        isRecording = false
        updateHover(at: convert(event.locationInWindow, from: nil), flags: event.modifierFlags)
        needsDisplay = true
    }

    private func drag(to location: CGPoint) {
        guard let dragged else { return }
        // Out of the sound on either side, it's its end.
        let frame = Int(self.frame(at: location.x + grab).rounded().clamped(0, Double(frames)))
        // `region` can't be read while it's changed.
        let whole = region, parts = parts(of: whole), part = draggedPart.flatMap { parts.indices.contains($0) ? parts[$0] : nil } ?? whole
        // As far along the fade of the whole.
        func along(_ x: CGFloat) -> Double {
            let place = self.frame(at: x)
            guard showsParts else { return place }
            return dragged == .fadeInLine ? Double(whole.start) + (place - Double(part.start)) * Double(whole.fadeIn) / Double(max(1, part.fadeIn))
                : Double(whole.end) - (Double(part.end) - place) * Double(whole.fadeOut) / Double(max(1, part.fadeOut))
        }
        change {
            switch dragged {
            case .start: $0.moveStart(to: frame)
            case .end: $0.moveEnd(to: frame)
            case .fadeIn: $0.setFadeIn(frame - part.start)
            case .fadeOut: $0.setFadeOut(part.end - frame)
            case .fadeInLine: $0.bendFadeIn(through: level(atY: location.y), at: along(location.x))
            case .fadeOutLine: $0.bendFadeOut(through: level(atY: location.y), at: along(location.x))
            case .loopStart: $0.moveLoopStart(to: frame)
            case .loopEnd: $0.moveLoopEnd(to: frame)
            }
        }
    }

    private func change(_ edit: (inout SampleRegion) -> Void) {
        edit(&region)
        model.sampler.track.region = region
        needsDisplay = true
    }

    override func magnify(with event: NSEvent) {
        viewport.magnify(by: event.magnification, at: convert(event.locationInWindow, from: nil).x)
    }

    override func scrollWheel(with event: NSEvent) {
        viewport.scroll(by: CGSize(width: event.scrollingDeltaX, height: event.scrollingDeltaY), isPrecise: event.hasPreciseScrollingDeltas,
                        zooms: event.modifierFlags.contains(.command), at: convert(event.locationInWindow, from: nil).x)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect, .cursorUpdate], owner: self))
    }

    override func mouseMoved(with event: NSEvent) { updateHover(at: convert(event.locationInWindow, from: nil), flags: event.modifierFlags) }
    override func cursorUpdate(with event: NSEvent) { updateHover(at: convert(event.locationInWindow, from: nil), flags: event.modifierFlags) }

    override func mouseExited(with event: NSEvent) {
        guard dragged == nil, drawing == nil else { return }
        (hovered, hoveredPart) = (nil, nil)
        needsDisplay = true
    }

    private func updateHover(at location: CGPoint, flags: NSEvent.ModifierFlags) {
        guard dragged == nil, drawing == nil else { return }
        let target = target(at: location, flags: flags), handle = target?.handle
        // Over a region, the points of its fades are seen.
        let frame = Int(frame(at: location.x)), part = target?.part ?? (showsParts ? parts(of: region).firstIndex { ($0.start..<$0.end).contains(frame) } : nil)
        if handle != hovered || part != hoveredPart {
            (hovered, hoveredPart) = (handle, part)
            needsDisplay = true
        }
        switch handle {
        case .start?, .end?:
            NSCursor.resizeLeftRight.set()
            toolTip = handle == .start ? "Start: drag to choose where the sound starts. ⌥-click to reset." : "End: drag to choose where the sound ends. ⌥-click to reset."
        case .fadeIn?, .fadeOut?:
            NSCursor.resizeLeftRight.set()
            toolTip = "\(handle == .fadeIn ? "Fade in" : "Fade out"): drag for its length, ⌘-drag its line to bend it. ⌥-click to remove."
        case .loopStart?, .loopEnd?:
            NSCursor.resizeLeftRight.set()
            toolTip = "\(handle == .loopStart ? "Start" : "End") of the loop: drag to move it. ⌥-click to reset."
        case .fadeInLine?, .fadeOutLine?:
            NSCursor.crosshair.set()
            toolTip = "⌘-drag to bend the fade. ⌥-click to straighten it."
        case nil:
            (portionEdge(at: location.x) != nil ? NSCursor.resizeLeftRight : .arrow).set()
            toolTip = nil
        }
    }

    // MARK: Drawing

    @objc private func advance(_ link: CADisplayLink) {
        movePlayhead()
        // Sixty times a second is enough, also on a faster display.
        guard link.timestamp - lastMotion > 1 / 70.0 else { return }
        if isMoving { model.sampler.player.idle(link.timestamp - lastMotion) }
        lastMotion = link.timestamp
        model.sampler.motion.tick(at: link.timestamp, isMoving: isMoving)
        guard !isMoving, model.sampler.motion.isSettled else { return }
        link.invalidate()
        self.link = nil
    }

    private func move(_ handle: Handle, _ motion: ControlMotion?) {
        // While it's dragged, it's where the mouse puts it.
        if movedHandles.move(handle, dragged == handle ? nil : motion) { needsDisplay = true }
    }

    private func isMoved(_ handle: Handle) -> Bool { movedHandles.motions[handle] != nil }

    /// What of the region is drawn here: without what the LFOs move.
    private var stillRegion: SampleRegion {
        var still = region
        // A fade goes with its end.
        if isMoved(.start) && !showsParts || isMoved(.fadeIn) { still.setFadeIn(0) }
        if isMoved(.end) && !showsParts || isMoved(.fadeOut) { still.setFadeOut(0) }
        if isMoved(.start) { still.moveStart(to: 0) }
        if isMoved(.end) { still.moveEnd(to: still.frames) }
        return still
    }

    private func movePlayhead() {
        viewport.follow(output, isSounding: isSounding, isMoving: isMoving)
        grains.show(isSounding ? output?.shownGrains ?? [] : [], in: lanes) { self.x(of: $0) }
        effectiveAppearance.performAsCurrentDrawingAppearance { grains.color() }
        playheads.show(viewport.playheads.map { x(of: Double($0)) }, height: bounds.height, in: effectiveAppearance)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        Self.background.setFill()
        bounds.fill()
        defer {
            if isDropTarget {
                highlightColor.setStroke()
                let edge = NSBezierPath(roundedRect: bounds.insetBy(dx: 1.5, dy: 1.5), xRadius: 5, yRadius: 5)
                edge.lineWidth = 3
                edge.stroke()
            }
        }
        guard let sample, frames > 0 else { return }
        NSColor.quaternarySystemFill.setFill()
        CGRect(x: 0, y: 0, width: bounds.width, height: Self.rulerHeight).fill(using: .sourceOver)
        let height = lanes.height / CGFloat(sample.channelCount), selected = portions?.ranges ?? []
        // As the selected portions of the main window.
        highlightColor.withAlphaComponent(0.2).setFill()
        for portion in selected {
            let start = x(of: Double(portion.lowerBound))
            CGRect(x: start, y: 0, width: max(1, x(of: Double(portion.upperBound)) - start), height: bounds.height).fill(using: .sourceOver)
        }
        for (place, channel) in sample.shownOrder.enumerated() {
            let lane = CGRect(x: 0, y: lanes.minY + CGFloat(place) * height, width: lanes.width, height: height)
            NSColor.separatorColor.setFill()
            CGRect(x: 0, y: lane.midY - 0.5, width: lane.width, height: 1).fill(using: .sourceOver)
            if place > 0 { CGRect(x: 0, y: lane.minY, width: lane.width, height: 1).fill(using: .sourceOver) }
            drawChannel(channel, of: sample, in: lane, context)
        }
        highlightColor.setFill()
        for frame in selected.flatMap({ [$0.lowerBound, $0.upperBound] }) { CGRect(x: x(of: Double(frame)) - 0.5, y: 0, width: 1, height: bounds.height).fill() }
        // What isn't played.
        let still = stillRegion, start = x(of: Double(still.start)), end = x(of: Double(still.end))
        Self.background.withAlphaComponent(0.45).setFill()
        CGRect(x: 0, y: lanes.minY, width: max(0, start), height: lanes.height).fill(using: .sourceOver)
        CGRect(x: end, y: lanes.minY, width: max(0, bounds.width - end), height: lanes.height).fill(using: .sourceOver)
        if region.isLooping, !movedHandles.movesLoop { if showsParts { drawPartLoops(context) } else { drawLoop(context) } }
        drawFades(context)
        drawEdges()
        drawRuler(sample.sampleRate)
        drawLabel(sample.sampleRate)
    }

    private func drawChannel(_ channel: Int, of sample: SampleData, in lane: CGRect, _ context: CGContext) {
        let scale = window?.backingScaleFactor ?? 2, half = lane.height / 2 - 2
        let framesPerPixel = framesPerPoint / scale
        let amp = lines[.amp], parts = parts(of: stillRegion)
        /// The AMP gain, the fades and the AMP line. Outside of what is played, only the gain.
        func gain(at frame: Double) -> Float {
            guard let region = parts.first(where: { frame >= Double($0.start) && frame < Double($0.end) }) else { return ampGain }
            return ampGain * Float(region.level(at: frame)) * (amp.isEmpty ? 1 : ClipGain.level(ofHeight: amp.height(at: frame)))
        }
        // Closer than one sample per pixel: the curve itself.
        if framesPerPixel < 1 {
            let samples = sample.samples(of: channel)
            let first = max(0, Int(origin) - 1), last = min(frames - 1, Int(frame(at: bounds.width)) + 1)
            guard first <= last else { return }
            context.setStrokeColor(waveColor.cgColor)
            context.setLineWidth(1)
            context.addLines(between: (first...last).map { frame in
                CGPoint(x: x(of: Double(frame)), y: lane.midY - CGFloat((samples[frame] * gain(at: Double(frame))).clamped(-1, 1)) * half)
            })
            context.strokePath()
            return
        }
        var bars: [CGRect] = [], clipped: [CGRect] = []
        for column in 0..<Int(lane.width * scale) {
            let start = origin + Double(column) * framesPerPixel
            guard start < Double(frames) else { break }
            let range = sample.range(of: channel, from: start, to: start + framesPerPixel), gain = gain(at: start + framesPerPixel / 2)
            let high = CGFloat(min(1, range.high * gain)) * half, low = CGFloat(max(-1, range.low * gain)) * half
            let bar = CGRect(x: CGFloat(column) / scale, y: lane.midY - high, width: 1 / scale, height: max(1 / scale, high - low))
            if max(range.high, -range.low) * gain > 1 { clipped.append(bar) } else { bars.append(bar) }
        }
        context.setFillColor(waveColor.cgColor)
        context.fill(bars)
        context.setFillColor(NSColor.systemRed.cgColor)
        context.fill(clipped)
    }

    private func drawFades(_ context: CGContext) {
        for (index, part) in parts(of: region).enumerated() { drawFades(of: part, isActive: !showsParts || index == draggedPart ?? hoveredPart, context) }
    }

    /// `isActive`: the mouse is over it, or it's the only one.
    private func drawFades(of region: SampleRegion, isActive: Bool, _ context: CGContext) {
        for handle in [Handle.fadeIn, .fadeOut] where !isMoved(handle) && (showsParts || !isMoved(handle == .fadeIn ? .start : .end)) {
            let isIn = handle == .fadeIn, length = isIn ? region.fadeIn : region.fadeOut
            let isLit = isActive && [handle, isIn ? .fadeInLine : .fadeOutLine].contains(dragged ?? hovered)
            if length > 0 {
                let first = Double(isIn ? region.start : region.end - region.fadeOut)
                let from = x(of: first), to = x(of: first + Double(length))
                let steps = max(2, min(400, Int(to - from)))
                let line: [CGPoint] = (0...steps).map { step in
                    let progress = Double(step) / Double(steps)
                    // At its very ends, E included, the level is 0 or 1 whatever the frame says.
                    let level = step == 0 ? (isIn ? 0 : 1) : step == steps ? (isIn ? 1 : 0) : fadeLevel(isIn, of: region, at: first + progress * Double(length))
                    return CGPoint(x: from + (to - from) * CGFloat(progress), y: y(ofLevel: level))
                }
                // Over the line, what the fade takes away.
                context.addLines(between: line + [CGPoint(x: isIn ? from : to, y: y(ofLevel: 1))])
                context.closePath()
                context.setFillColor(highlightColor.withAlphaComponent(0.12).cgColor)
                context.fillPath()
                context.addLines(between: line)
                context.setStrokeColor(highlightColor.withAlphaComponent(isLit ? 1 : 0.8).cgColor)
                context.setLineWidth(isLit ? 2 : 1.5)
                context.strokePath()
            }
            // Without a fade, only under the mouse: there may be many regions.
            if isActive || length > 0 { drawPoint(at: point(handle, of: region), radius: isLit ? 6 : 5) }
        }
    }

    private func drawPoint(at center: CGPoint, radius: CGFloat, alpha: CGFloat = 1) {
        let square = NSBezierPath(rect: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        highlightColor.withAlphaComponent(alpha).setFill()
        square.fill()
        Self.background.withAlphaComponent(alpha).setStroke()
        square.stroke()
    }

    /// The levels of a fade from its end of the region on, whatever its length.
    func shape(of handle: Handle) -> [Double] {
        let isIn = handle == .fadeIn
        // Straight.
        if (isIn ? region.fadeInCurve : region.fadeOutCurve) == 0 { return [0, 1] }
        var alone = region
        if isIn { alone.setFadeOut(0) } else { alone.setFadeIn(0) }
        if isIn { alone.setFadeIn(alone.length) } else { alone.setFadeOut(alone.length) }
        return (0...40).map { step in
            let way = Double(step) / 40 * Double(alone.length)
            return step == 0 ? 0 : step == 40 ? 1 : alone.level(at: isIn ? Double(alone.start) + way : Double(alone.end) - way)
        }
    }

    /// A fade as an LFO makes it, from S or E at `edge`.
    func drawMovedFade(_ handle: Handle, _ shape: [Double], edge: CGFloat, width: CGFloat, alpha: CGFloat, _ context: CGContext) {
        let isIn = handle == .fadeIn, end = isIn ? edge + width : edge - width
        if width > 0.5 {
            context.addLines(between: shape.enumerated().map { CGPoint(x: edge + (end - edge) * CGFloat($0.offset) / CGFloat(shape.count - 1), y: y(ofLevel: $0.element)) })
            context.setStrokeColor(highlightColor.withAlphaComponent(0.8 * alpha).cgColor)
            context.setLineWidth(1.5)
            context.strokePath()
        }
        drawPoint(at: CGPoint(x: end.clamped(6, max(6, bounds.width - 6)), y: lanes.minY + 7), radius: 5, alpha: alpha)
    }

    /// Of one fade alone.
    private func fadeLevel(_ isIn: Bool, of region: SampleRegion, at frame: Double) -> Double {
        var alone = region
        if isIn { alone.setFadeOut(0) } else { alone.setFadeIn(0) }
        return alone.level(at: frame)
    }

    private func drawEdges() {
        for handle in [Handle.start, .end] where !isMoved(handle) { drawBadge(handle, at: x(of: Double(value(of: handle))), isLit: (dragged ?? hovered) == handle) }
    }

    func color(of handle: Handle) -> NSColor { handle == .loopStart || handle == .loopEnd ? .systemTeal : highlightColor }

    /// S, E or an end of the loop, with its line.
    private func drawBadge(_ handle: Handle, at x: CGFloat, isLit: Bool = false) {
        let badge = badge(handle, at: x), isStart = handle == .start || handle == .loopStart
        color(of: handle).setFill()
        let width: CGFloat = isLit ? 2 : 1
        CGRect(x: isStart ? badge.minX : badge.maxX - width, y: lanes.minY, width: width, height: lanes.height).fill()
        drawBadge(handle, in: badge)
    }

    /// Without its line. `isPlain`: nor its letter.
    func drawBadge(_ handle: Handle, in badge: CGRect, isPlain: Bool = false) {
        let isStart = handle == .start || handle == .loopStart, isLoop = handle == .loopStart || handle == .loopEnd
        color(of: handle).setFill()
        NSBezierPath(roundedRect: badge, xRadius: 3, yRadius: 3).fill()
        if isPlain { return }
        if isLoop {
            // A bracket that opens to the inside of the loop.
            let x = isStart ? badge.minX + 5 : badge.maxX - 5, inside: CGFloat = isStart ? 5 : -5
            let bracket = NSBezierPath()
            bracket.move(to: CGPoint(x: x + inside, y: badge.minY + 5))
            bracket.line(to: CGPoint(x: x, y: badge.minY + 5))
            bracket.line(to: CGPoint(x: x, y: badge.maxY - 5))
            bracket.line(to: CGPoint(x: x + inside, y: badge.maxY - 5))
            bracket.lineWidth = 1.5
            NSColor.black.setStroke()
            bracket.stroke()
        } else {
            let text = NSAttributedString(string: isStart ? "S" : "E", attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .bold), .foregroundColor: NSColor.black])
            let size = text.size()
            text.draw(at: CGPoint(x: badge.midX - size.width / 2, y: badge.midY - size.height / 2))
        }
    }

    /// Its two lines with their badges, the crossfade before its end, and a line between them at the bottom.
    private func drawLoop(_ context: CGContext) {
        let color = NSColor.systemTeal, start = x(of: Double(region.loopStart)), end = x(of: Double(region.loopEnd))
        color.withAlphaComponent(0.08).setFill()
        CGRect(x: start, y: lanes.minY, width: end - start, height: lanes.height).fill(using: .sourceOver)
        let fade = x(of: Double(region.loopEnd - region.crossfade))
        if end - fade > 1 {
            // What comes in: the start of the loop.
            context.addLines(between: [CGPoint(x: fade, y: lanes.maxY), CGPoint(x: end, y: lanes.minY), CGPoint(x: end, y: lanes.maxY)])
            context.closePath()
            context.setFillColor(color.withAlphaComponent(0.18).cgColor)
            context.fillPath()
        }
        color.setFill()
        CGRect(x: start, y: lanes.maxY - 2, width: end - start, height: 2).fill()
        drawBadge(.loopStart, at: start, isLit: (dragged ?? hovered) == .loopStart)
        drawBadge(.loopEnd, at: end, isLit: (dragged ?? hovered) == .loopEnd)
    }

    /// Each region loops as a whole: the same line under it, and its crossfade.
    private func drawPartLoops(_ context: CGContext) {
        let color = NSColor.systemTeal
        for part in parts(of: region) {
            let start = x(of: Double(part.start)), end = x(of: Double(part.end)), fade = x(of: Double(part.loopEnd - part.crossfade))
            if end - fade > 1 {
                context.addLines(between: [CGPoint(x: fade, y: lanes.maxY), CGPoint(x: end, y: lanes.minY), CGPoint(x: end, y: lanes.maxY)])
                context.closePath()
                context.setFillColor(color.withAlphaComponent(0.18).cgColor)
                context.fillPath()
            }
            color.setFill()
            CGRect(x: start, y: lanes.maxY - 2, width: end - start, height: 2).fill()
        }
    }

    /// What the handle dragged, or under the mouse, says.
    private func drawLabel(_ sampleRate: Double) {
        guard let handle = dragged ?? hovered else { return }
        let text: String, anchor: CGPoint, parts = parts(of: region), part = (draggedPart ?? hoveredPart).flatMap { parts.indices.contains($0) ? parts[$0] : nil } ?? region
        switch handle {
        case .start, .end, .loopStart, .loopEnd:
            text = TimeText.string(Double(value(of: handle)) / sampleRate, decimals: 3)
            anchor = CGPoint(x: badge(handle).midX, y: badge(handle).minY - 18)
        case .fadeIn, .fadeInLine:
            text = SamplerAmpBlock.duration(Double(region.fadeIn) / sampleRate)
            anchor = CGPoint(x: point(.fadeIn, of: part).x, y: lanes.minY + 16)
        case .fadeOut, .fadeOutLine:
            text = SamplerAmpBlock.duration(Double(region.fadeOut) / sampleRate)
            anchor = CGPoint(x: point(.fadeOut, of: part).x, y: lanes.minY + 16)
        }
        let string = NSAttributedString(string: text, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium), .foregroundColor: NSColor.labelColor])
        let width = string.size().width + 8
        let box = CGRect(x: (anchor.x - width / 2).clamped(0, max(0, bounds.width - width)), y: anchor.y, width: width, height: 15)
        Self.background.withAlphaComponent(0.85).setFill()
        NSBezierPath(roundedRect: box, xRadius: 3, yRadius: 3).fill()
        string.draw(at: CGPoint(x: box.minX + 4, y: box.minY + 1))
    }

    private func drawRuler(_ sampleRate: Double) { TimeRuler.draw(origin: origin, framesPerPoint: framesPerPoint, sampleRate: sampleRate, width: bounds.width, height: Self.rulerHeight) }
}
