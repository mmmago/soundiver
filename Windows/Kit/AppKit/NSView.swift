import Foundation
import SDPlatform

@MainActor open class NSView: NSResponder {
    public enum BackgroundStyle: Int, Sendable { case normal, emphasized, raised, lowered }
    public struct AutoresizingMask: OptionSet, Sendable { public let rawValue: UInt; public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let minXMargin = Self(rawValue: 1), width = Self(rawValue: 2), maxXMargin = Self(rawValue: 4), minYMargin = Self(rawValue: 8), height = Self(rawValue: 16), maxYMargin = Self(rawValue: 32)
    }
    public enum LayerContentsRedrawPolicy: Int, Sendable { case never, onSetNeedsDisplay, duringViewResize, beforeViewResize, crossfade }
    public nonisolated static let frameDidChangeNotification = Notification.Name("NSViewFrameDidChange"), boundsDidChangeNotification = Notification.Name("NSViewBoundsDidChange")
    public static let noIntrinsicMetric: CGFloat = -1

    // MARK: Geometry

    private var storedFrame = CGRect.zero
    private var origin = CGPoint.zero
    public var frame: NSRect {
        get { storedFrame }
        set {
            if newValue.origin != storedFrame.origin { setFrameOrigin(newValue.origin) }
            if newValue.size != storedFrame.size { setFrameSize(newValue.size) }
        }
    }
    /// Before something changes where it is or whether it's seen, then after.
    private func leaves() { if let window, !window.isWhole { window.invalidate(area: shownArea) } }
    open func setFrameOrigin(_ origin: NSPoint) { leaves(); storedFrame.origin = origin; window?.invalidate(self); if postsFrameChangedNotifications { NotificationCenter.default.post(name: Self.frameDidChangeNotification, object: self) } }
    open func setFrameSize(_ newSize: NSSize) {
        let former = storedFrame.size
        guard former != newSize else { return }
        leaves()
        storedFrame.size = newSize
        needsDisplay = true
        needsLayout = true
        if autoresizesSubviews { resizeSubviews(withOldSize: former) }
        (superview as? NSClipView)?.documentResized()
        if window != nil, trackingAreas.contains(where: { !$0.options.contains(.inVisibleRect) }) { updateTrackingAreas() }
        if postsFrameChangedNotifications { NotificationCenter.default.post(name: Self.frameDidChangeNotification, object: self) }
    }
    public var bounds: NSRect {
        get { CGRect(origin: origin, size: storedFrame.size) }
        set { if newValue.origin != origin { setBoundsOrigin(newValue.origin) } }
    }
    open func setBoundsOrigin(_ origin: NSPoint) { self.origin = origin; window?.invalidate(self) }
    public var postsFrameChangedNotifications = false, postsBoundsChangedNotifications = false
    public var autoresizesSubviews = true, autoresizingMask: AutoresizingMask = []
    open var isFlipped: Bool { false }
    open var isOpaque: Bool { false }
    open var clipsToBounds: Bool { get { clips } set { clips = newValue } }
    private var clips = false
    open var intrinsicContentSize: NSSize { NSSize(width: Self.noIntrinsicMetric, height: Self.noIntrinsicMetric) }
    open var fittingSize: NSSize { let own = intrinsicContentSize; return own.width >= 0 ? own : storedFrame.size }
    public func invalidateIntrinsicContentSize() { superview?.contentSizeChanged(of: self) }
    /// A view in it isn't as large as it was.
    func contentSizeChanged(of view: NSView) { needsLayout = true }

    public init(frame: NSRect) { super.init(); storedFrame = frame }
    public convenience override init() { self.init(frame: .zero) }
    public required init?(coder: NSCoder) { fatalError() }

    // MARK: Tree

    public private(set) var subviews: [NSView] = []
    public private(set) weak var superview: NSView?
    public internal(set) weak var window: NSWindow?
    public var identifier: NSUserInterfaceItemIdentifier?
    public var tag = 0
    public var toolTip: String?

    open func addSubview(_ view: NSView) { insert(view, at: subviews.count) }
    public func addSubview(_ view: NSView, positioned place: NSWindow.OrderingMode, relativeTo other: NSView?) {
        view.removeFromSuperview()
        let index = other.flatMap { o in subviews.firstIndex { $0 === o } }
        insert(view, at: place == .below ? index ?? 0 : index.map { $0 + 1 } ?? subviews.count)
    }
    private func insert(_ view: NSView, at index: Int) {
        if view.superview === self, let old = subviews.firstIndex(where: { $0 === view }) { subviews.remove(at: old); subviews.insert(view, at: min(index, subviews.count)); window?.invalidate(); return }
        view.removeFromSuperview()
        view.superview = self
        view.nextResponder = self
        subviews.insert(view, at: min(index, subviews.count))
        view.move(to: window)
        view.viewDidMoveToSuperview()
        needsLayout = true
        window?.invalidate()
    }
    open func removeFromSuperview() {
        guard let superview else { return }
        superview.subviews.removeAll { $0 === self }
        superview.window?.invalidate()
        self.superview = nil
        nextResponder = nil
        move(to: nil)
        viewDidMoveToSuperview()
    }
    func move(to new: NSWindow?) {
        guard new !== window else { return }
        viewWillMove(toWindow: new)
        if let window, window.firstResponder === self { window.makeFirstResponder(nil) }
        window?.forget(self)
        window = new
        if !trackingAreas.isEmpty { new?.trackingChanged(of: self) }
        for view in subviews { view.move(to: new) }
        viewDidMoveToWindow()
        if new != nil { updateTrackingAreas() }
        needsDisplay = true
        needsLayout = true
    }
    open func viewWillMove(toWindow newWindow: NSWindow?) {}
    open func viewDidMoveToWindow() {}
    open func viewDidMoveToSuperview() {}
    open func viewDidChangeBackingProperties() {}
    open func viewDidChangeEffectiveAppearance() {}
    func appearanceChanged() { needsDisplay = true; viewDidChangeEffectiveAppearance(); subviews.forEach { $0.appearanceChanged() } }
    public func isDescendant(of view: NSView) -> Bool { sequence(first: self, next: \.superview).contains { $0 === view } }
    public var enclosingScrollView: NSScrollView? { sequence(first: superview, next: { $0?.superview }).lazy.compactMap { $0 as? NSScrollView }.first }
    public func viewWithTag(_ tag: Int) -> NSView? { self.tag == tag ? self : subviews.lazy.compactMap { $0.viewWithTag(tag) }.first }

    public var appearance: NSAppearance?
    public var effectiveAppearance: NSAppearance { appearance ?? superview?.effectiveAppearance ?? window?.effectiveAppearance ?? NSApp.effectiveAppearance }
    public var isHidden = false { willSet { if newValue, !isHidden { leaves() } } didSet { if isHidden != oldValue { window?.invalidate(self) } } }
    public var isHiddenOrHasHiddenAncestor: Bool { sequence(first: self, next: \.superview).contains(where: \.isHidden) }

    // MARK: Points

    /// From its own space to a distance from its top left corner, y down, and back.
    private func fromTop(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x - origin.x, y: isFlipped ? p.y - origin.y : origin.y + storedFrame.height - p.y) }
    private func own(fromTop p: CGPoint) -> CGPoint { CGPoint(x: p.x + origin.x, y: isFlipped ? p.y + origin.y : origin.y + storedFrame.height - p.y) }
    /// Its top left corner in its superview, from the top left corner of that one.
    var topLeft: CGPoint {
        guard let superview else { return window?.contentView === self ? .zero : CGPoint(x: storedFrame.minX, y: storedFrame.minY) }
        return CGPoint(x: storedFrame.minX - superview.origin.x, y: superview.isFlipped ? storedFrame.minY - superview.origin.y : superview.origin.y + superview.storedFrame.height - storedFrame.maxY)
    }
    /// From the top left corner of the window's content, or of the last view above it, y down.
    func toRoot(_ p: CGPoint) -> CGPoint {
        var place = fromTop(p), view: NSView = self
        while let above = view.superview { let t = view.topLeft; place.x += t.x; place.y += t.y; view = above }
        return place
    }
    func fromRoot(_ p: CGPoint) -> CGPoint {
        var place = p, view: NSView = self
        while let above = view.superview { let t = view.topLeft; place.x -= t.x; place.y -= t.y; view = above }
        return own(fromTop: place)
    }
    private var rootHeight: CGFloat { sequence(first: self, next: \.superview).reduce(self) { $1 }.storedFrame.height }
    public func convert(_ point: NSPoint, from view: NSView?) -> NSPoint { view === self ? point : fromRoot(view?.toRoot(point) ?? CGPoint(x: point.x, y: rootHeight - point.y)) }
    public func convert(_ point: NSPoint, to view: NSView?) -> NSPoint {
        if let view { return view === self ? point : view.fromRoot(toRoot(point)) }
        let p = toRoot(point)
        return CGPoint(x: p.x, y: rootHeight - p.y)
    }
    private static func rect(_ a: CGPoint, _ b: CGPoint) -> CGRect { CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y)) }
    public func convert(_ rect: NSRect, from view: NSView?) -> NSRect { Self.rect(convert(rect.origin, from: view), convert(CGPoint(x: rect.maxX, y: rect.maxY), from: view)) }
    public func convert(_ rect: NSRect, to view: NSView?) -> NSRect { Self.rect(convert(rect.origin, to: view), convert(CGPoint(x: rect.maxX, y: rect.maxY), to: view)) }
    public func convert(_ size: NSSize, from view: NSView?) -> NSSize { size }
    public func convertToBacking(_ size: NSSize) -> NSSize { let s = window?.backingScaleFactor ?? 1; return NSSize(width: size.width * s, height: size.height * s) }
    public func convertToBacking(_ rect: NSRect) -> NSRect { let s = window?.backingScaleFactor ?? 1; return NSRect(x: rect.minX * s, y: rect.minY * s, width: rect.width * s, height: rect.height * s) }
    public struct AlignmentOptions: OptionSet, Sendable { public let rawValue: UInt64; public init(rawValue: UInt64) { self.rawValue = rawValue }
        public static let alignAllEdgesNearest = Self(rawValue: 1), alignAllEdgesOutward = Self(rawValue: 2)
    }
    /// Its edges on those of the pixels.
    public func backingAlignedRect(_ rect: NSRect, options: AlignmentOptions = .alignAllEdgesOutward) -> NSRect {
        let s = window?.backingScaleFactor ?? 1, isNearest = options.contains(.alignAllEdgesNearest)
        let left = (rect.minX * s).rounded(isNearest ? .toNearestOrAwayFromZero : .down) / s, bottom = (rect.minY * s).rounded(isNearest ? .toNearestOrAwayFromZero : .down) / s
        let right = (rect.maxX * s).rounded(isNearest ? .toNearestOrAwayFromZero : .up) / s, top = (rect.maxY * s).rounded(isNearest ? .toNearestOrAwayFromZero : .up) / s
        return NSRect(x: left, y: bottom, width: right - left, height: top - bottom)
    }
    /// What its superviews let be seen.
    open var visibleRect: NSRect {
        var area = CGRect(origin: toRoot(own(fromTop: .zero)), size: storedFrame.size)
        var view = superview
        while let current = view {
            if current.clipsToBounds || current.superview == nil { area = area.intersection(CGRect(origin: current.toRoot(current.own(fromTop: .zero)), size: current.storedFrame.size)) }
            view = current.superview
        }
        guard !area.isNull, !area.isEmpty else { return .zero }
        return Self.rect(fromRoot(area.origin), fromRoot(CGPoint(x: area.maxX, y: area.maxY)))
    }
    /// `point` is in its superview.
    open func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, alphaValue > 0 || true else { return nil }
        let inside = superview.map { convert(point, from: $0) } ?? point
        guard bounds.contains(inside) || !clipsToBounds else { return nil }
        for view in subviews.reversed() { if let found = view.hitTest(inside) { return found } }
        return bounds.contains(inside) ? self : nil
    }
    public func mouse(_ point: NSPoint, in rect: NSRect) -> Bool { rect.contains(point) }
    open func acceptsFirstMouse(for event: NSEvent?) -> Bool { false }
    open var canBecomeKeyView: Bool { acceptsFirstResponder && !isHiddenOrHasHiddenAncestor }
    open var mouseDownCanMoveWindow: Bool { false }
    public var nextKeyView: NSView?
    open override func rightMouseDown(with event: NSEvent) {
        if let menu = menu(for: event) { NSMenu.popUpContextMenu(menu, with: event, for: self) } else { super.rightMouseDown(with: event) }
    }
    open func menu(for event: NSEvent) -> NSMenu? { menu }

    open override func performKeyEquivalent(with event: NSEvent) -> Bool { subviews.contains { !$0.isHidden && $0.performKeyEquivalent(with: event) } }

    // MARK: Layout

    public var needsLayout = true { didSet { if needsLayout, !oldValue { var view = superview; while let current = view, !current.hasLayoutBelow { current.hasLayoutBelow = true; view = current.superview }; window?.wake() } } }
    private var hasLayoutBelow = false
    open func layout() { needsLayout = false; Constraints.apply(in: self) }
    public func layoutSubtreeIfNeeded() {
        if needsLayout { layout() }
        hasLayoutBelow = false
        for view in subviews where view.needsLayout || view.hasLayoutBelow { view.layoutSubtreeIfNeeded() }
    }
    open func resizeSubviews(withOldSize oldSize: NSSize) {
        for view in subviews where !view.autoresizingMask.isEmpty {
            let mask = view.autoresizingMask, dx = storedFrame.width - oldSize.width, dy = storedFrame.height - oldSize.height
            var f = view.frame
            let across = [mask.contains(.minXMargin), mask.contains(.width), mask.contains(.maxXMargin)].filter { $0 }.count, down = [mask.contains(.minYMargin), mask.contains(.height), mask.contains(.maxYMargin)].filter { $0 }.count
            if across > 0 { if mask.contains(.minXMargin) { f.origin.x += dx / CGFloat(across) }; if mask.contains(.width) { f.size.width += dx / CGFloat(across) } }
            if down > 0 { if mask.contains(.minYMargin) { f.origin.y += dy / CGFloat(down) }; if mask.contains(.height) { f.size.height += dy / CGFloat(down) } }
            view.frame = f
        }
    }
    public var translatesAutoresizingMaskIntoConstraints = true
    var constraintsOnIt: [NSLayoutConstraint] = []
    public func setContentHuggingPriority(_ priority: NSLayoutConstraint.Priority, for orientation: NSLayoutConstraint.Orientation) { hugging[orientation] = priority }
    public func setContentCompressionResistancePriority(_ priority: NSLayoutConstraint.Priority, for orientation: NSLayoutConstraint.Orientation) { resistance[orientation] = priority }
    var hugging: [NSLayoutConstraint.Orientation: NSLayoutConstraint.Priority] = [:], resistance: [NSLayoutConstraint.Orientation: NSLayoutConstraint.Priority] = [:]
    public var leadingAnchor: NSLayoutXAxisAnchor { .init(self, .left) }
    public var trailingAnchor: NSLayoutXAxisAnchor { .init(self, .right) }
    public var leftAnchor: NSLayoutXAxisAnchor { .init(self, .left) }
    public var rightAnchor: NSLayoutXAxisAnchor { .init(self, .right) }
    public var centerXAnchor: NSLayoutXAxisAnchor { .init(self, .centerX) }
    public var topAnchor: NSLayoutYAxisAnchor { .init(self, .top) }
    public var bottomAnchor: NSLayoutYAxisAnchor { .init(self, .bottom) }
    public var centerYAnchor: NSLayoutYAxisAnchor { .init(self, .centerY) }
    public var widthAnchor: NSLayoutDimension { .init(self, .width) }
    public var heightAnchor: NSLayoutDimension { .init(self, .height) }

    // MARK: Drawing

    public var needsDisplay = true { didSet { if needsDisplay { window?.invalidate(self) } } }
    public func setNeedsDisplay(_ rect: NSRect) { needsDisplay = true }
    public func display() { needsDisplay = true }
    public func displayIfNeeded() {}
    open func draw(_ dirtyRect: NSRect) {}
    open func viewWillDraw() {}
    open func updateLayer() {}
    open var wantsUpdateLayer: Bool { false }
    public var layerContentsRedrawPolicy = LayerContentsRedrawPolicy.onSetNeedsDisplay
    public var canDrawConcurrently = false
    public var wantsLayer = false { didSet { if wantsLayer, layer == nil { layer = makeBackingLayer() } } }
    /// As in AppKit, one that updates its layer has one without asking.
    public var layer: CALayer? { get { if madeLayer == nil, wantsUpdateLayer { madeLayer = makeBackingLayer() }; return madeLayer } set { madeLayer = newValue } }
    private var madeLayer: CALayer? { didSet { madeLayer?.view = self } }
    open func makeBackingLayer() -> CALayer { CALayer() }
    public var alphaValue: CGFloat {
        get { fade.map { $0.value(at: sd_time()) } ?? alpha }
        set { fade = nil; alpha = newValue; window?.invalidate(self) }
    }
    private var alpha: CGFloat = 1
    private struct Fade { let from, to: CGFloat, start, duration: Double, curve: UnitCurve
        func value(at now: Double) -> CGFloat { from + (to - from) * CGFloat(curve.value(at: (now - start) / max(0.001, duration))) }
    }
    private var fade: Fade?
    func stopFade() { fade = nil }
    fileprivate func fade(to target: CGFloat) {
        guard let context = NSAnimationContext.running else { alphaValue = target; return }
        fade = Fade(from: alphaValue, to: target, start: sd_time(), duration: context.duration, curve: context.timingFunction?.curve ?? UnitCurve(CAMediaTimingFunctionName.easeInEaseOut.points))
        alpha = target
        window?.invalidate(self)
    }
    /// What is set on it moves there, in an `NSAnimationContext`.
    @MainActor public struct Animator { let view: NSView
        public var alphaValue: CGFloat { get { view.alphaValue } nonmutating set { view.fade(to: newValue) } }
        public var frame: NSRect { get { view.frame } nonmutating set { view.frame = newValue } }
        public var isHidden: Bool { get { view.isHidden } nonmutating set { view.isHidden = newValue } }
    }
    public func animator() -> Animator { Animator(view: self) }
    public func displayLink(target: Any, selector: Selector) -> CADisplayLink { CADisplayLink(target: target as AnyObject, selector: selector, view: self) }

    /// What `draw` drew last.
    private var picture: OpaquePointer?
    isolated deinit { if let picture { sd_picture_release(picture) } }

    /// Where it draws in the window, from the top left corner of its content, y down. Its lines and its layers may go past its edges a little. Nil when it isn't seen.
    final var shownArea: CGRect? {
        let more = subviews.isEmpty ? Self.overflow : 24
        return shownArea(of: CGRect(origin: .zero, size: storedFrame.size).insetBy(dx: -more, dy: -more))
    }
    /// That of a part of it, from its own top left corner, y down.
    final func shownArea(of part: CGRect) -> CGRect? {
        guard !isHiddenOrHasHiddenAncestor else { return nil }
        let corner = toRoot(own(fromTop: .zero))
        var area = part.offsetBy(dx: corner.x, dy: corner.y)
        var view = clipsToBounds ? self : superview
        while let current = view {
            if current.clipsToBounds { area = area.intersection(CGRect(origin: current.toRoot(current.own(fromTop: .zero)), size: current.storedFrame.size)) }
            view = current.superview
        }
        return area.isNull || area.isEmpty ? nil : area
    }
    private static let overflow: CGFloat = 4
    /// Whether it has something in the part of the window that is being drawn. Those that others are in may have some that go further than they do.
    final func isInPart(_ context: CGContext) -> Bool {
        guard let part = NSWindow.part else { return true }
        let more = subviews.isEmpty ? Self.overflow : 48
        return CGRect(origin: .zero, size: storedFrame.size).insetBy(dx: -more, dy: -more).applying(CGAffineTransform(sd_context_transform(context.sd))).intersects(part)
    }

    /// The part of it to draw, for `draw`: what the user can see, for those that are far larger than the window.
    var rectToDraw: CGRect { bounds }

    /// With its top left corner at zero, y down.
    func render(in context: CGContext) {
        if fade != nil, let fade {
            if sd_time() - fade.start >= fade.duration { self.fade = nil } else { window?.keepRendering(); window?.invalidate(self) }
        }
        let opacity = alphaValue * CGFloat(layer?.opacity ?? 1)
        guard !isHidden, layer?.isHidden != true, opacity > 0.001, isInPart(context) else { return }
        sd_context_save(context.sd)
        if clipsToBounds || layer?.masksToBounds == true { sd_context_clip_rect(context.sd, SDRect(x: 0, y: 0, width: storedFrame.width, height: storedFrame.height)) }
        if opacity < 0.999 { sd_context_begin_layer(context.sd, Float(opacity), 0) }
        renderContent(in: context)
        if opacity < 0.999 { sd_context_end_layer(context.sd) }
        sd_context_restore(context.sd)
    }

    func renderContent(in context: CGContext) {
        drawIfNeeded()
        if let layer { sd_context_save(context.sd); layer.bounds.size = storedFrame.size; layer.drawContent(in: context); sd_context_restore(context.sd) }
        if let picture { sd_draw_picture(context.sd, picture) }
        if let layer, layer.sublayers?.isEmpty == false {
            sd_context_save(context.sd)
            layer.renderSublayers(in: context)
            sd_context_restore(context.sd)
        }
        renderSubviews(in: context)
    }

    func renderSubviews(in context: CGContext) {
        for view in subviews where !view.isHidden { view.renderPlaced(in: context) }
    }
    func renderPlaced(in context: CGContext) {
        let corner = topLeft
        sd_context_save(context.sd)
        context.translateBy(x: corner.x, y: corner.y)
        render(in: context)
        sd_context_restore(context.sd)
    }

    func drawIfNeeded() {
        guard needsDisplay || picture == nil && !wantsUpdateLayer else { return }
        viewWillDraw()
        needsDisplay = false
        if let picture { sd_picture_release(picture) }
        picture = nil
        effectiveAppearance.performAsCurrentDrawingAppearance {
            if wantsUpdateLayer { updateLayer(); return }
            guard let recorder = sd_picture_begin() else { return }
            draw(into: CGContext(sd: recorder))
            picture = sd_picture_end(recorder)
        }
        // `draw` may have asked for more.
        needsDisplay = false
    }
    /// `draw`, in a context with the view's top left corner at zero, y down.
    private func draw(into context: CGContext) {
        context.saveGState()
        if isFlipped { context.translateBy(x: -origin.x, y: -origin.y) } else { context.concatenate(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: -origin.x, ty: storedFrame.height + origin.y)) }
        NSGraphicsContext.with(context, flipped: isFlipped) { draw(rectToDraw) }
        context.restoreGState()
    }

    public func bitmapImageRepForCachingDisplay(in rect: NSRect) -> NSBitmapImageRep? { NSBitmapImageRep(size: rect.size, scale: window?.backingScaleFactor ?? 2) }
    public func cacheDisplay(in rect: NSRect, to rep: NSBitmapImageRep) {
        guard let context = rep.context else { return }
        // The bitmap's y goes up.
        context.saveGState()
        context.concatenate(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: rect.height))
        effectiveAppearance.performAsCurrentDrawingAppearance { drawAll(into: context) }
        context.restoreGState()
    }
    /// All that is in it, for a picture of it.
    func drawAll(into context: CGContext) {
        viewWillDraw()
        if !wantsUpdateLayer { draw(into: context) }
        for view in subviews where !view.isHidden { context.saveGState(); context.translateBy(x: view.topLeft.x, y: view.topLeft.y); view.drawAll(into: context); context.restoreGState() }
    }

    // MARK: Mouse

    public private(set) var trackingAreas: [NSTrackingArea] = []
    /// Asked for once it's in a window. Again only for those that don't follow its size: the others are looked for where it is when the mouse moves.
    open func updateTrackingAreas() {}
    public func addTrackingArea(_ area: NSTrackingArea) { trackingAreas.append(area); window?.trackingChanged(of: self) }
    public func removeTrackingArea(_ area: NSTrackingArea) { trackingAreas.removeAll { $0 === area }; window?.trackingChanged(of: self) }
    var cursorRects: [(NSRect, NSCursor)] = []
    open func resetCursorRects() {}
    public func addCursorRect(_ rect: NSRect, cursor: NSCursor) { cursorRects.append((rect, cursor)) }
    public func discardCursorRects() { cursorRects = [] }
    /// The one to show at this place of it, nil to leave it to the view it's in.
    func cursor(at point: CGPoint) -> NSCursor? {
        discardCursorRects()
        resetCursorRects()
        return cursorRects.last { $0.0.contains(point) }?.1
    }
    /// What to say when the mouse stays there, and the place it's about, in its own space.
    func tooltip(at point: CGPoint) -> (text: String, area: CGRect)? { toolTip.flatMap { $0.isEmpty ? nil : ($0, bounds) } }

    /// Scrolls the nearest scroll view so that it's seen.
    @discardableResult public func scrollToVisible(_ rect: NSRect) -> Bool {
        guard let clip = enclosingScrollView?.contentView else { return false }
        let target = convert(rect, to: clip)
        var place = clip.bounds
        if target.minX < place.minX { place.origin.x = target.minX } else if target.maxX > place.maxX { place.origin.x = target.maxX - place.width }
        let top = place.minY + clip.contentInsets.top
        if target.minY < top { place.origin.y = target.minY - clip.contentInsets.top } else if target.maxY > place.maxY { place.origin.y = target.maxY - place.height }
        clip.scroll(to: clip.constrainBoundsRect(place).origin)
        return true
    }
    public func scroll(_ point: NSPoint) { enclosingScrollView?.contentView.scroll(to: point) }

    // MARK: Dropped files

    var draggedTypes: [NSPasteboard.PasteboardType] = []
    public func registerForDraggedTypes(_ types: [NSPasteboard.PasteboardType]) { draggedTypes = types }
    public func unregisterDraggedTypes() { draggedTypes = [] }
    /// The one that takes files there, from the top left corner of the window's content: the one in front, also when the clicks go through it.
    func dropView(at root: CGPoint) -> NSView? {
        let isInside = bounds.contains(fromRoot(root))
        guard !isHidden, isInside || !clipsToBounds else { return nil }
        for view in subviews.reversed() { if let found = view.dropView(at: root) { return found } }
        return isInside && !draggedTypes.isEmpty ? self : nil
    }
    open func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation { [] }
    open func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation { draggingEntered(sender) }
    open func draggingExited(_ sender: (any NSDraggingInfo)?) {}
    open func draggingEnded(_ sender: any NSDraggingInfo) {}
    open func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool { true }
    open func performDragOperation(_ sender: any NSDraggingInfo) -> Bool { false }
    open func concludeDragOperation(_ sender: (any NSDraggingInfo)?) {}

    // MARK: Assistive apps

    open func isAccessibilityElement() -> Bool { false }
    open func accessibilityRole() -> NSAccessibility.Role? { nil }
    open func accessibilityLabel() -> String? { label }
    open func accessibilityValue() -> Any? { nil }
    open func accessibilityMinValue() -> Any? { nil }
    open func accessibilityMaxValue() -> Any? { nil }
    open func accessibilityOrientation() -> NSAccessibilityOrientation { .unknown }
    open func accessibilityPerformIncrement() -> Bool { false }
    open func accessibilityPerformDecrement() -> Bool { false }
    open func accessibilityPerformPress() -> Bool { false }
    private var label: String?
    public func setAccessibilityLabel(_ label: String?) { self.label = label }
    public func setAccessibilityElement(_ on: Bool) {}
    public func setAccessibilityRole(_ role: NSAccessibility.Role?) {}
    public func setAccessibilityValue(_ value: Any?) {}
    public func setAccessibilityValueDescription(_ text: String?) {}
    public func setAccessibilityHelp(_ text: String?) {}
}

@MainActor public final class NSAnimationContext {
    static var running: NSAnimationContext?
    public var duration: TimeInterval = 0.25
    public var timingFunction: CAMediaTimingFunction?
    public var allowsImplicitAnimation = false
    public static func runAnimationGroup(_ changes: (NSAnimationContext) -> Void, completionHandler: (@MainActor () -> Void)? = nil) {
        let context = NSAnimationContext(), former = running
        running = context
        changes(context)
        running = former
        if let completionHandler { Task { try? await Task.sleep(for: .seconds(context.duration)); completionHandler() } }
    }
}

// MARK: Constraints: only between a view and the one it's in, as the app uses them.

@MainActor public class NSLayoutAnchor { let view: NSView, side: Side
    enum Side { case left, right, centerX, top, bottom, centerY, width, height }
    init(_ view: NSView, _ side: Side) { self.view = view; self.side = side }
}
@MainActor public final class NSLayoutXAxisAnchor: NSLayoutAnchor {
    public func constraint(equalTo other: NSLayoutXAxisAnchor, constant: CGFloat = 0) -> NSLayoutConstraint { .init(self, other, constant) }
}
@MainActor public final class NSLayoutYAxisAnchor: NSLayoutAnchor {
    public func constraint(equalTo other: NSLayoutYAxisAnchor, constant: CGFloat = 0) -> NSLayoutConstraint { .init(self, other, constant) }
}
@MainActor public final class NSLayoutDimension: NSLayoutAnchor {
    public func constraint(equalToConstant constant: CGFloat) -> NSLayoutConstraint { .init(self, nil, constant) }
    public func constraint(equalTo other: NSLayoutDimension, constant: CGFloat = 0) -> NSLayoutConstraint { .init(self, other, constant) }
}
@MainActor public final class NSLayoutConstraint {
    public enum Orientation: Int, Sendable { case horizontal, vertical }
    public struct Priority: RawRepresentable, Sendable { public let rawValue: Float; public init(rawValue: Float) { self.rawValue = rawValue }; public init(_ value: Float) { rawValue = value }
        public static let required = Self(1000), defaultHigh = Self(750), defaultLow = Self(250)
    }
    let first: NSLayoutAnchor, second: NSLayoutAnchor?
    public var constant: CGFloat { didSet { first.view.superview?.needsLayout = true } }
    public var priority = Priority.required
    init(_ first: NSLayoutAnchor, _ second: NSLayoutAnchor?, _ constant: CGFloat) { self.first = first; self.second = second; self.constant = constant }
    public var isActive: Bool {
        get { first.view.constraintsOnIt.contains { $0 === self } }
        set { first.view.constraintsOnIt.removeAll { $0 === self }; if newValue { first.view.constraintsOnIt.append(self) }; first.view.superview?.needsLayout = true }
    }
    public static func activate(_ constraints: [NSLayoutConstraint]) { constraints.forEach { $0.isActive = true } }
    public static func deactivate(_ constraints: [NSLayoutConstraint]) { constraints.forEach { $0.isActive = false } }
}

@MainActor enum Constraints {
    static func apply(in parent: NSView) {
        let whole = parent.bounds
        for view in parent.subviews where !view.constraintsOnIt.isEmpty {
            var at: [NSLayoutAnchor.Side: CGFloat] = [:]
            for c in view.constraintsOnIt {
                // From the top left corner.
                let base: CGFloat = switch c.second?.side { case .left: 0; case .right: whole.width; case .centerX: whole.width / 2; case .top: 0; case .bottom: whole.height; case .centerY: whole.height / 2; case .width: whole.width; case .height: whole.height; case nil: 0 }
                at[c.first.side] = base + c.constant
            }
            let own = view.fittingSize
            let (x, width) = span(at[.left], at[.right], at[.centerX], at[.width], own.width), (y, height) = span(at[.top], at[.bottom], at[.centerY], at[.height], own.height)
            view.frame = CGRect(x: whole.minX + x, y: parent.isFlipped ? whole.minY + y : whole.maxY - y - height, width: width, height: height)
        }
    }
    private static func span(_ low: CGFloat?, _ high: CGFloat?, _ middle: CGFloat?, _ length: CGFloat?, _ own: CGFloat) -> (CGFloat, CGFloat) {
        if let low, let high { return (low, max(0, high - low)) }
        let length = length ?? max(0, own)
        if let middle { return (middle - length / 2, length) }
        if let high { return (high - length, length) }
        return (low ?? 0, length)
    }
}
