import Foundation
import SDPlatform

public struct NSEdgeInsets: Sendable, Equatable { public var top, left, bottom, right: CGFloat
    public init(top: CGFloat = 0, left: CGFloat = 0, bottom: CGFloat = 0, right: CGFloat = 0) { (self.top, self.left, self.bottom, self.right) = (top, left, bottom, right) }
}

@MainActor open class NSClipView: NSView {
    public var documentView: NSView? { didSet { oldValue?.removeFromSuperview(); if let documentView { addSubview(documentView) } } }
    public var contentInsets = NSEdgeInsets()
    open override var isFlipped: Bool { documentView?.isFlipped ?? true }
    open override var clipsToBounds: Bool { get { true } set {} }
    open func constrainBoundsRect(_ proposed: NSRect) -> NSRect {
        let whole = documentView?.frame.size ?? .zero
        var place = proposed
        place.origin.x = min(max(proposed.minX, -contentInsets.left), max(-contentInsets.left, whole.width - bounds.width + contentInsets.right))
        place.origin.y = min(max(proposed.minY, -contentInsets.top), max(-contentInsets.top, whole.height - bounds.height + contentInsets.bottom))
        return place
    }
    public func scroll(to point: NSPoint) {
        guard point != bounds.origin else { return }
        setBoundsOrigin(point)
        (superview as? NSScrollView)?.scrolled()
    }
    /// Never past the end of what has just become shorter.
    final func documentResized() { scroll(to: constrainBoundsRect(bounds).origin) }
}

/// Goes to where the wheel asks for over a few frames.
struct SmoothScroll {
    private(set) var target: CGPoint?
    private var last = 0.0
    mutating func add(_ delta: CGPoint, from now: CGPoint, limit: (CGPoint) -> CGPoint) { let start = target ?? now; target = limit(CGPoint(x: start.x + delta.x, y: start.y + delta.y)); if last == 0 { last = sd_time() - 1.0 / 60 } }
    mutating func stop() { target = nil; last = 0 }
    /// The next place on the way there.
    mutating func step(from now: CGPoint) -> CGPoint? {
        guard let target else { return nil }
        let time = sd_time(), part = 1 - exp(-min(0.05, time - last) * 24)
        last = time
        let next = CGPoint(x: now.x + (target.x - now.x) * part, y: now.y + (target.y - now.y) * part)
        if abs(next.x - target.x) < 0.5, abs(next.y - target.y) < 0.5 { stop(); return target }
        return next
    }
}

/// The thumb of a scroll bar laid over the content, in SwiftUI's lists as well.
@MainActor struct ScrollThumb {
    static let thickness: CGFloat = 11
    /// In `area`, y down.
    static func rect(position: CGFloat, visible: CGFloat, whole: CGFloat, in area: CGRect, isVertical: Bool) -> CGRect? {
        guard whole > visible + 0.5, visible > 0 else { return nil }
        let length = isVertical ? area.height : area.width, size = max(28, length * visible / whole), start = (length - size) * min(1, max(0, position / (whole - visible)))
        return isVertical ? CGRect(x: area.maxX - thickness, y: area.minY + start, width: thickness, height: size) : CGRect(x: area.minX + start, y: area.maxY - thickness, width: size, height: thickness)
    }
    static func draw(_ rect: CGRect, isActive: Bool, isVertical: Bool, in context: CGContext) {
        var path = PathElements()
        let inset: CGFloat = isActive ? 2 : 3.5, r = isVertical ? rect.insetBy(dx: inset, dy: 2) : rect.insetBy(dx: 2, dy: inset), radius = min(r.width, r.height) / 2
        path.rounded(r, (radius, radius, radius, radius))
        context.fill(path, evenOdd: false, color: NSColor.labelColor.withAlphaComponent(isActive ? 0.5 : 0.28).resolved())
    }
}

@MainActor open class NSScrollView: NSView {
    public let contentView = NSClipView(frame: .zero)
    public var hasVerticalScroller = false, hasHorizontalScroller = false, autohidesScrollers = true, drawsBackground = true
    public var borderType = 0
    public var automaticallyAdjustsContentInsets = true
    private var smooth = SmoothScroll(), lastPicture = 0
    private var grabbed: (isVertical: Bool, offset: CGFloat)?
    public override init(frame: NSRect) { super.init(frame: frame); addSubview(contentView) }
    public required init?(coder: NSCoder) { fatalError() }
    open override var isFlipped: Bool { true }
    open override var clipsToBounds: Bool { get { true } set {} }
    public var documentView: NSView? {
        get { contentView.documentView }
        set { contentView.documentView = newValue; if let table = newValue as? NSTableView { contentView.contentInsets.top = table.headerView == nil ? 0 : table.headerView!.frame.height; if let header = table.headerView { addSubview(header) }; contentView.scroll(to: NSPoint(x: 0, y: -contentView.contentInsets.top)) } }
    }
    public var documentVisibleRect: NSRect { contentView.bounds }
    public var contentSize: NSSize { contentView.bounds.size }
    open override func layout() { super.layout(); tile() }
    open override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); tile() }
    public func tile() {
        if contentView.frame != bounds { contentView.frame = bounds }
        if let table = documentView as? NSTableView { table.tile() }
        contentView.scroll(to: contentView.constrainBoundsRect(contentView.bounds).origin)
        placeHeader()
    }
    private func placeHeader() { if let table = documentView as? NSTableView, let header = table.headerView { header.frame = NSRect(x: -contentView.bounds.minX, y: 0, width: max(table.frame.width, bounds.width + contentView.bounds.minX), height: header.frame.height); header.needsLayout = true } }
    func scrolled() { placeHeader(); (documentView as? NSTableView)?.scrolled(); window?.invalidate(self) }
    public func reflectScrolledClipView(_ clip: NSClipView) { window?.invalidate(self) }

    open override func scrollWheel(with event: NSEvent) {
        smooth.add(CGPoint(x: -event.scrollingDeltaX, y: -event.scrollingDeltaY), from: contentView.bounds.origin) { contentView.constrainBoundsRect(NSRect(origin: $0, size: contentView.bounds.size)).origin }
        window?.invalidate(self)
    }
    override func render(in context: CGContext) {
        // Once for each picture, which may be drawn in several parts.
        if NSWindow.picture != lastPicture, let next = smooth.step(from: contentView.bounds.origin) { contentView.scroll(to: contentView.constrainBoundsRect(NSRect(origin: next, size: contentView.bounds.size)).origin); if smooth.target != nil { window?.keepRendering() } }
        lastPicture = NSWindow.picture
        super.render(in: context)
        for isVertical in [true, false] { if let rect = thumb(isVertical) { ScrollThumb.draw(rect, isActive: grabbed?.isVertical == isVertical || hovers(rect), isVertical: isVertical, in: context) } }
    }
    private func hovers(_ rect: CGRect) -> Bool { window.map { rect.insetBy(dx: -2, dy: 0).contains(convert($0.mouseLocationOutsideOfEventStream, from: nil)) } ?? false }
    private func thumb(_ isVertical: Bool) -> CGRect? {
        guard isVertical ? hasVerticalScroller : hasHorizontalScroller, let whole = documentView?.frame.size else { return nil }
        let insets = contentView.contentInsets, area = CGRect(x: 0, y: insets.top, width: bounds.width, height: bounds.height - insets.top)
        return isVertical ? ScrollThumb.rect(position: contentView.bounds.minY + insets.top, visible: area.height, whole: whole.height, in: area, isVertical: true)
            : ScrollThumb.rect(position: contentView.bounds.minX, visible: area.width, whole: whole.width, in: area, isVertical: false)
    }
    open override func hitTest(_ point: NSPoint) -> NSView? {
        let inside = superview.map { convert(point, from: $0) } ?? point
        if bounds.contains(inside), [true, false].contains(where: { thumb($0)?.contains(inside) == true }) { return self }
        return super.hitTest(point)
    }
    open override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        smooth.stop()
        for isVertical in [true, false] { if let rect = thumb(isVertical), rect.contains(p) { grabbed = (isVertical, isVertical ? p.y - rect.minY : p.x - rect.minX) } }
    }
    open override func mouseDragged(with event: NSEvent) {
        guard let grabbed, let rect = thumb(grabbed.isVertical), let whole = documentView?.frame.size else { return }
        let p = convert(event.locationInWindow, from: nil), insets = contentView.contentInsets
        var origin = contentView.bounds.origin
        if grabbed.isVertical { origin.y = (p.y - grabbed.offset - insets.top) / max(1, bounds.height - insets.top - rect.height) * (whole.height - bounds.height + insets.top) - insets.top } else { origin.x = (p.x - grabbed.offset) / max(1, bounds.width - rect.width) * (whole.width - bounds.width) }
        contentView.scroll(to: contentView.constrainBoundsRect(NSRect(origin: origin, size: contentView.bounds.size)).origin)
    }
    open override func mouseUp(with event: NSEvent) { grabbed = nil; window?.invalidate(self) }
}

@MainActor public protocol NSSplitViewDelegate: AnyObject {}

/// Panes side by side, or one above the other, that keep to the sizes that they allow.
@MainActor open class NSSplitView: NSView {
    public var isVertical = false { didSet { needsLayout = true } }
    public var dividerThickness: CGFloat { 1 }
    public weak var delegate: (any NSSplitViewDelegate)?
    public private(set) var arrangedSubviews: [NSView] = []
    /// What a pane can be and would like to be, along the split.
    struct Limits { var least: CGFloat = 0, most = CGFloat.infinity, ideal: CGFloat?, priority = 0.0 }
    var limits: (NSView) -> Limits = { _ in Limits() }
    private var sizes: [CGFloat] = []
    private var dragged: (index: Int, offset: CGFloat)?
    open override var isFlipped: Bool { true }
    public func addArrangedSubview(_ view: NSView) { arrangedSubviews.append(view); addSubview(view); sizes = []; needsLayout = true }
    func setArranged(_ views: [NSView]) {
        guard !views.elementsEqual(arrangedSubviews, by: ===) else { return }
        for view in arrangedSubviews where !views.contains(where: { $0 === view }) { view.removeFromSuperview() }
        arrangedSubviews = views
        for view in views where view.superview !== self { addSubview(view) }
        sizes = []
        needsLayout = true
    }
    private var length: CGFloat { (isVertical ? bounds.width : bounds.height) - dividerThickness * CGFloat(max(0, arrangedSubviews.count - 1)) }
    open override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); adjust() }
    open override func layout() { super.layout(); adjust() }

    private func adjust() {
        guard !arrangedSubviews.isEmpty, length > 0 else { return }
        let limits = arrangedSubviews.map(limits)
        if sizes.count != arrangedSubviews.count {
            // The first time: what they'd like, the rest to those that come first.
            sizes = limits.map { $0.ideal ?? $0.least }
        }
        for i in sizes.indices { sizes[i] = min(max(sizes[i], limits[i].least), limits[i].most) }
        spread(length - sizes.reduce(0, +), limits)
        place()
    }
    /// Gives or takes the room that is left, from the panes with the highest priority first.
    private func spread(_ rest: CGFloat, _ limits: [Limits]) {
        var rest = rest
        for priority in Set(limits.map(\.priority)).sorted(by: >) {
            var open = sizes.indices.filter { limits[$0].priority == priority }
            while abs(rest) > 0.01, !open.isEmpty {
                let share = rest / CGFloat(open.count)
                var next: [Int] = []
                for i in open { let wanted = sizes[i] + share, got = min(max(wanted, limits[i].least), limits[i].most); rest -= got - sizes[i]; sizes[i] = got; if abs(got - wanted) < 0.01 { next.append(i) } }
                if next.count == open.count { break }
                open = next
            }
        }
        // Nothing gives way: the last one goes over.
        if rest > 0.01, let last = sizes.indices.last { sizes[last] += rest }
    }
    private func place() {
        var at: CGFloat = 0
        for (view, size) in zip(arrangedSubviews, sizes) {
            view.frame = isVertical ? NSRect(x: at.rounded(), y: 0, width: (at + size).rounded() - at.rounded(), height: bounds.height) : NSRect(x: 0, y: at.rounded(), width: bounds.width, height: (at + size).rounded() - at.rounded())
            at += size + dividerThickness
        }
        window?.invalidate(self)
    }
    public func setPosition(_ position: CGFloat, ofDividerAt index: Int) {
        guard sizes.indices.contains(index + 1) else { return }
        let limits = arrangedSubviews.map(limits), before = sizes[..<index].reduce(0, +) + CGFloat(index) * dividerThickness, both = sizes[index] + sizes[index + 1]
        var first = min(max(position - before, limits[index].least), limits[index].most)
        first = min(max(first, both - limits[index + 1].most), both - limits[index + 1].least)
        sizes[index] = first; sizes[index + 1] = both - first
        place()
    }
    private func divider(at p: CGPoint) -> Int? {
        arrangedSubviews.indices.dropLast().first { let f = arrangedSubviews[$0].frame; return abs((isVertical ? p.x - f.maxX : p.y - f.maxY) - 0.5) < 4 }
    }
    open override func hitTest(_ point: NSPoint) -> NSView? { let p = superview.map { convert(point, from: $0) } ?? point; return bounds.contains(p) && divider(at: p) != nil ? self : super.hitTest(point) }
    open override func mouseDown(with event: NSEvent) { let p = convert(event.locationInWindow, from: nil); dragged = divider(at: p).map { ($0, isVertical ? p.x - arrangedSubviews[$0].frame.maxX : p.y - arrangedSubviews[$0].frame.maxY) } }
    open override func mouseDragged(with event: NSEvent) { guard let dragged else { return }; let p = convert(event.locationInWindow, from: nil); setPosition((isVertical ? p.x : p.y) - dragged.offset, ofDividerAt: dragged.index) }
    open override func mouseUp(with event: NSEvent) { dragged = nil }
    override func cursor(at point: CGPoint) -> NSCursor? { divider(at: point) != nil ? (isVertical ? .resizeLeftRight : .resizeUpDown) : nil }
    override func renderContent(in context: CGContext) {
        super.renderContent(in: context)
        for view in arrangedSubviews.dropLast() { sd_fill_rect(context.sd, (isVertical ? CGRect(x: view.frame.maxX, y: 0, width: 1, height: bounds.height) : CGRect(x: 0, y: view.frame.maxY, width: bounds.width, height: 1)).sd, NSColor.separatorColor.resolved()) }
    }
}
