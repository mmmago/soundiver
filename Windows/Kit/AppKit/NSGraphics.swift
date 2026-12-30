import Foundation
import SDPlatform

@MainActor public final class NSGraphicsContext {
    public static var current: NSGraphicsContext?
    private static var saved: [NSGraphicsContext?] = []
    public let cgContext: CGContext
    public let isFlipped: Bool

    public init(cgContext: CGContext, flipped: Bool) { self.cgContext = cgContext; isFlipped = flipped }
    public convenience init?(bitmapImageRep rep: NSBitmapImageRep) {
        guard let context = rep.context else { return nil }
        self.init(cgContext: context, flipped: false)
    }
    public var shouldAntialias: Bool { get { true } set { cgContext.setShouldAntialias(newValue) } }
    public var imageInterpolation: CGInterpolationQuality { get { cgContext.interpolationQuality } set { cgContext.interpolationQuality = newValue } }
    public func saveGraphicsState() { cgContext.saveGState() }
    public func restoreGraphicsState() { cgContext.restoreGState() }
    public func flushGraphics() { cgContext.flush() }

    /// Also brings back the context itself, as AppKit does.
    public static func saveGraphicsState() { current?.cgContext.saveGState(); saved.append(current) }
    public static func restoreGraphicsState() { if let last = saved.popLast() { current = last; last?.cgContext.restoreGState() } }

    static func with(_ context: CGContext, flipped: Bool, _ body: () -> Void) {
        let former = current
        current = NSGraphicsContext(cgContext: context, flipped: flipped)
        body()
        current = former
    }
}

@MainActor public final class NSBezierPath: NSObject {
    var elements = PathElements()
    public var lineWidth: CGFloat = 1
    public var lineCapStyle = CGLineCap.butt, lineJoinStyle = CGLineJoin.miter
    public var windingRule = CGPathFillRule.winding
    private var dashes: [CGFloat] = [], dashPhase: CGFloat = 0

    public override nonisolated init() { super.init() }
    public convenience init(rect: NSRect) { self.init(); elements.rect(rect) }
    public convenience init(ovalIn rect: NSRect) { self.init(); elements.ellipse(rect) }
    public convenience init(roundedRect rect: NSRect, xRadius: CGFloat, yRadius: CGFloat) { self.init(); elements.rounded(rect, (xRadius, xRadius, xRadius, xRadius), ratio: xRadius > 0 ? yRadius / xRadius : 1) }
    public convenience init(cgPath: CGPath) { self.init(); elements = cgPath.elements }

    public var cgPath: CGPath { CGPath(elements: elements) }
    public var isEmpty: Bool { elements.isEmpty }
    public var bounds: NSRect { elements.bounds }
    public var currentPoint: NSPoint { elements.current }
    public func contains(_ point: NSPoint) -> Bool { elements.contains(point, evenOdd: windingRule == .evenOdd) }
    public func move(to p: NSPoint) { elements.move(p) }
    public func line(to p: NSPoint) { elements.line(p) }
    public func relativeLine(to p: NSPoint) { elements.line(elements.current + p) }
    public func curve(to p: NSPoint, controlPoint1: NSPoint, controlPoint2: NSPoint) { elements.curve(controlPoint1, controlPoint2, p) }
    public func curve(to p: NSPoint, controlPoint: NSPoint) { elements.quad(controlPoint, p) }
    public func close() { elements.close() }
    public func append(_ path: NSBezierPath) { elements.append(path.elements) }
    public func appendRect(_ rect: NSRect) { elements.rect(rect) }
    public func appendOval(in rect: NSRect) { elements.ellipse(rect) }
    public func appendRoundedRect(_ rect: NSRect, xRadius: CGFloat, yRadius: CGFloat) { elements.rounded(rect, (xRadius, xRadius, xRadius, xRadius)) }
    /// In degrees.
    public func appendArc(withCenter center: NSPoint, radius: CGFloat, startAngle: CGFloat, endAngle: CGFloat, clockwise: Bool = false) {
        elements.arc(center, radius, from: startAngle * .pi / 180, to: endAngle * .pi / 180, clockwise: clockwise)
    }
    public func setLineDash(_ pattern: UnsafePointer<CGFloat>?, count: Int, phase: CGFloat) {
        dashes = pattern.map { Array(UnsafeBufferPointer(start: $0, count: count)) } ?? []
        dashPhase = phase
    }
    public func removeAllPoints() { elements = PathElements() }
    public func transform(using t: AffineTransform) {
        var moved = PathElements()
        moved.append(elements, CGAffineTransform(a: t.m11, b: t.m12, c: t.m21, d: t.m22, tx: t.tX, ty: t.tY))
        elements = moved
    }
    public func fill() { NSGraphicsContext.current?.cgContext.fill(elements, evenOdd: windingRule == .evenOdd) }
    public func stroke() {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.setLineWidth(lineWidth); context.setLineCap(lineCapStyle); context.setLineJoin(lineJoinStyle)
        context.setLineDash(phase: dashPhase, lengths: dashes)
        context.stroke(elements)
        context.restoreGState()
    }
    public func addClip() { NSGraphicsContext.current.map { sd_context_clip_path($0.cgContext.sd, elements.list, Int32(elements.list.count), windingRule == .evenOdd) } }
    public func setClip() { addClip() }
    public static func fill(_ rect: NSRect) { NSGraphicsContext.current?.cgContext.fill(rect) }
    public static func stroke(_ rect: NSRect) { NSBezierPath(rect: rect).stroke() }
    public static func strokeLine(from a: NSPoint, to b: NSPoint) { let path = NSBezierPath(); path.move(to: a); path.line(to: b); path.stroke() }
    public static func clip(_ rect: NSRect) { NSGraphicsContext.current?.cgContext.clip(to: rect) }
}

public enum NSCompositingOperation: UInt, Sendable { case clear, copy, sourceOver, sourceIn, sourceOut, sourceAtop, destinationOver, destinationIn, destinationOut, destinationAtop, xor, plusDarker, plusLighter
    var blend: CGBlendMode { switch self { case .copy: .copy; case .clear, .destinationOut: .destinationOut; case .plusLighter: .plusLighter; default: .normal } }
}

extension CGRect {
    public func fill(using operation: NSCompositingOperation = .copy) { MainActor.assumeIsolated { NSGraphicsContext.current?.cgContext.fill(self) } }
    public func clip() { MainActor.assumeIsolated { NSGraphicsContext.current?.cgContext.clip(to: self) } }
    @MainActor public func frame(withWidth width: CGFloat = 1) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        var ring = PathElements()
        ring.rect(self); ring.rect(insetBy(dx: width, dy: width))
        context.fill(ring, evenOdd: true)
    }
}
@MainActor public func NSRectFill(_ rect: NSRect) { rect.fill() }

@MainActor public final class NSShadow {
    public var shadowOffset = CGSize.zero, shadowBlurRadius: CGFloat = 0, shadowColor: NSColor? = .black
    public init() {}
    public func set() { NSGraphicsContext.current?.cgContext.setShadow(offset: shadowOffset, blur: shadowBlurRadius, color: shadowColor?.cgColor) }
}

@MainActor public final class NSCursor {
    let index: Int32
    /// Windows' own, made from a picture: never let go of, as there are few of them.
    private var made: UnsafeMutableRawPointer?
    private static var stack: [NSCursor] = []
    static var shown = arrow
    init(_ index: Int32) { self.index = index }
    /// The hot spot is from its top left corner.
    public init(image: NSImage, hotSpot: NSPoint) {
        index = 0
        let scale = CGFloat(sd_system_scale())
        guard let picture = image.cgImage(forProposedRect: nil, context: nil, hints: [.ctm: NSAffineTransform(transform: AffineTransform(scale: scale))]) else { return }
        made = sd_cursor_create(picture.sd, Int32((hotSpot.x * scale).rounded()), Int32((hotSpot.y * scale).rounded()))
    }
    public static let arrow = NSCursor(0), iBeam = NSCursor(1), pointingHand = NSCursor(2), resizeLeftRight = NSCursor(3), resizeUpDown = NSCursor(4), crosshair = NSCursor(5)
    public static let openHand = NSCursor(6), closedHand = NSCursor(7), operationNotAllowed = NSCursor(8), columnResize = NSCursor(3), rowResize = NSCursor(4)
    public static let resizeLeft = NSCursor(3), resizeRight = NSCursor(3), resizeUp = NSCursor(4), resizeDown = NSCursor(4)
    public enum FrameResizePosition: Sendable { case top, left, bottom, right, topLeft, topRight, bottomLeft, bottomRight }
    public enum FrameResizeDirection: Sendable { case inward, outward
        public struct Set: OptionSet, Sendable { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }; public static let inward = Self(rawValue: 1), outward = Self(rawValue: 2), all: Self = [.inward, .outward] }
    }
    /// The corners are those of the plug-ins' windows, at their bottom right.
    public static func frameResize(position: FrameResizePosition, directions: FrameResizeDirection.Set) -> NSCursor {
        switch position { case .left, .right: resizeLeftRight; case .top, .bottom: resizeUpDown; default: diagonal }
    }
    private static let diagonal = NSCursor(9)
    public static var current: NSCursor { shown }
    public func set() { Self.shown = self; if let made { sd_cursor_show(made) } else { sd_cursor_set(index) } }
    public func push() { Self.stack.append(Self.shown); set() }
    public func pop() { Self.pop() }
    public static func pop() { (stack.popLast() ?? .arrow).set() }
    public static func hide() {}
    public static func unhide() {}
}
