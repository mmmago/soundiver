import Foundation
import SDPlatform

public protocol CAAction {}
extension NSNull: CAAction {}

public func CACurrentMediaTime() -> CFTimeInterval { sd_time() }
public typealias CFTimeInterval = Double

@MainActor public enum CATransaction {
    public static func begin() {}
    public static func commit() {}
    public static func flush() {}
    public static func setDisableActions(_ on: Bool) {}
    public static func setAnimationDuration(_ seconds: CFTimeInterval) {}
    public static func setCompletionBlock(_ block: (() -> Void)?) { block?() }
}

public struct CAMediaTimingFunctionName: Sendable { let points: (Double, Double, Double, Double)
    public static let linear = Self(points: (0, 0, 1, 1)), easeIn = Self(points: (0.42, 0, 1, 1)), easeOut = Self(points: (0, 0, 0.58, 1)), easeInEaseOut = Self(points: (0.42, 0, 0.58, 1)), `default` = Self(points: (0.25, 0.1, 0.25, 1))
}
public final class CAMediaTimingFunction: Sendable {
    let curve: UnitCurve
    public init(name: CAMediaTimingFunctionName) { curve = UnitCurve(name.points) }
}

/// A Bézier curve from 0 to 1, as those of the animations.
public struct UnitCurve: Sendable, Hashable {
    public static let linear = Self((0, 0, 1, 1)), easeIn = Self((0.42, 0, 1, 1)), easeOut = Self((0, 0, 0.58, 1)), easeInOut = Self((0.42, 0, 0.58, 1))
    let x1, y1, x2, y2: Double
    init(_ p: (Double, Double, Double, Double)) { (x1, y1, x2, y2) = p }
    public func value(at x: Double) -> Double {
        guard x > 0 else { return 0 }
        guard x < 1 else { return 1 }
        func bezier(_ t: Double, _ a: Double, _ b: Double) -> Double { let u = 1 - t; return 3 * u * u * t * a + 3 * u * t * t * b + t * t * t }
        var low = 0.0, high = 1.0
        for _ in 0..<24 { let t = (low + high) / 2; if bezier(t, x1, x2) < x { low = t } else { high = t } }
        return bezier((low + high) / 2, y1, y2)
    }
}

public struct CAFrameRateRange: Sendable { public init(minimum: Float, maximum: Float, preferred: Float? = nil) { self.maximum = Double(maximum) }; let maximum: Double }

/// Called with each frame of the screen, as long as it isn't paused and its view is in a window that can be seen.
@MainActor public final class CADisplayLink: NSObject {
    private let selector: Selector
    private var target: AnyObject?
    weak var view: NSView?
    public private(set) var timestamp: CFTimeInterval = 0, targetTimestamp: CFTimeInterval = 0, duration: CFTimeInterval = 1.0 / 60
    public var isPaused = false { didSet { if !isPaused { NSApp.wake() } } }
    public var preferredFrameRateRange = CAFrameRateRange(minimum: 0, maximum: 0)
    static var all: [CADisplayLink] = []

    init(target: AnyObject, selector: Selector, view: NSView?) { self.target = target; self.selector = selector; self.view = view }
    public func add(to loop: RunLoop, forMode mode: RunLoop.Mode) { if !Self.all.contains(where: { $0 === self }) { Self.all.append(self); NSApp.wake() } }
    public func invalidate() { target = nil; Self.all.removeAll { $0 === self } }

    var isRunning: Bool { !isPaused && target != nil && view?.window?.isShown == true }
    static var isAnyRunning: Bool { all.contains(where: \.isRunning) }
    static func fire(at now: Double) {
        for link in all where link.isRunning {
            if link.preferredFrameRateRange.maximum > 0, now - link.timestamp < 1 / link.preferredFrameRateRange.maximum - 0.004 { continue }
            link.timestamp = now
            link.targetTimestamp = now + link.duration
            link.selector.call(link.target, link)
        }
    }
}

@MainActor public class CALayer {
    public var frame: CGRect {
        get { CGRect(x: position.x - bounds.width * anchorPoint.x, y: position.y - bounds.height * anchorPoint.y, width: bounds.width, height: bounds.height) }
        set { bounds.size = newValue.size; position = CGPoint(x: newValue.minX + newValue.width * anchorPoint.x, y: newValue.minY + newValue.height * anchorPoint.y) }
    }
    public var bounds = CGRect.zero { didSet { if bounds != oldValue { changed() } } }
    public var position = CGPoint.zero { didSet { if position != oldValue { changed() } } }
    public var anchorPoint = CGPoint(x: 0.5, y: 0.5) { didSet { changed() } }
    public var zPosition: CGFloat = 0 { didSet { changed() } }
    public var opacity: Float = 1 { didSet { if opacity != oldValue { changed() } } }
    public var isHidden = false { didSet { if isHidden != oldValue { changed() } } }
    public var backgroundColor: CGColor? { didSet { changed() } }
    public var borderColor: CGColor? { didSet { changed() } }
    public var borderWidth: CGFloat = 0 { didSet { changed() } }
    public var cornerRadius: CGFloat = 0 { didSet { changed() } }
    public var masksToBounds = false { didSet { changed() } }
    public var contents: Any? { didSet { changed() } }
    public var contentsScale: CGFloat = 1, contentsGravity = "resize", contentsFormat = "RGBA8"
    public var mask: CALayer? { didSet { mask?.superlayer = self; changed() } }
    public var actions: [String: any CAAction]?
    public var name: String?
    public private(set) var sublayers: [CALayer]?
    public internal(set) weak var superlayer: CALayer?
    weak var view: NSView?

    public init() {}
    /// What it shows isn't what it was: its view's window has to be drawn again.
    func changed() {
        // A mask only shows through the one it's of.
        if let superlayer, superlayer.mask === self { return superlayer.changed() }
        if let view { view.window?.invalidate(view); return }
        if let view = viewAbove { view.window?.invalidate(self, in: view) }
    }
    private var viewAbove: NSView? { var layer = superlayer; while let current = layer { if let view = current.view { return view }; layer = current.superlayer }; return nil }
    public func addSublayer(_ layer: CALayer) { insertSublayer(layer, at: .max) }
    public func insertSublayer(_ layer: CALayer, at index: UInt32) { layer.removeFromSuperlayer(); layer.superlayer = self; var all = sublayers ?? []; all.insert(layer, at: min(Int(index), all.count)); sublayers = all; layer.changed() }
    public func removeFromSuperlayer() { guard let superlayer else { return }; changed(); superlayer.sublayers?.removeAll { $0 === self }; self.superlayer = nil }

    /// Where it was drawn in the window, in pixels, the last time.
    fileprivate(set) var drawn: CGRect?
    /// What it draws, in its own space.
    var content: CGRect { bounds }
    /// With what is in it.
    private var extent: CGRect {
        if masksToBounds { return bounds }
        var area = content.insetBy(dx: -2, dy: -2)
        for layer in sublayers ?? [] where !layer.isHidden { area = area.union(layer.extentOutside) }
        return area
    }
    /// In the space of the one it's in.
    private var extentOutside: CGRect { extent.offsetBy(dx: frame.minX - bounds.minX, dy: frame.minY - bounds.minY) }
    /// From the top left corner of its view, nil when it isn't in one any more.
    var extentInView: CGRect? {
        guard viewAbove != nil, !isHidden else { return nil }
        var area = extentOutside, layer = superlayer
        while let current = layer, current.view == nil { area = area.offsetBy(dx: current.frame.minX - current.bounds.minX, dy: current.frame.minY - current.bounds.minY); layer = current.superlayer }
        return area
    }
    public func setNeedsDisplay() { changed() }
    public func removeAllAnimations() { view?.stopFade() }
    public func contains(_ point: CGPoint) -> Bool { bounds.contains(point) }

    func drawContent(in context: CGContext) {
        if let color = backgroundColor {
            if cornerRadius > 0 { var path = PathElements(); path.rounded(bounds, (cornerRadius, cornerRadius, cornerRadius, cornerRadius)); context.fill(path, evenOdd: false, color: color.sd) } else { sd_fill_rect(context.sd, bounds.sd, color.sd) }
        }
        if let contents, let image = (contents as? CGImage) ?? (contents as? NSImage)?.representations.last?.image { context.draw(upright: image, in: bounds) }
        if borderWidth > 0, let color = borderColor {
            var path = PathElements()
            path.rounded(bounds.insetBy(dx: borderWidth / 2, dy: borderWidth / 2), (cornerRadius, cornerRadius, cornerRadius, cornerRadius))
            context.stroke(path, width: borderWidth, color: color.sd)
        }
    }
    /// In the space of the layer it's in, where y goes down.
    public func render(in context: CGContext) {
        guard !isHidden, opacity > 0 else { return }
        sd_context_save(context.sd)
        context.translateBy(x: frame.minX - bounds.minX, y: frame.minY - bounds.minY)
        if NSWindow.part != nil { drawn = extent.applying(CGAffineTransform(sd_context_transform(context.sd))) }
        if masksToBounds { sd_context_clip_rect(context.sd, bounds.sd) }
        if let mask, let color = mask.backgroundColor, color.alpha > 0 { sd_context_clip_rect(context.sd, mask.frame.sd) }
        let fades = opacity < 1
        if fades { sd_context_begin_layer(context.sd, opacity, 0) }
        drawContent(in: context)
        renderSublayers(in: context)
        if fades { sd_context_end_layer(context.sd) }
        sd_context_restore(context.sd)
    }
    func renderSublayers(in context: CGContext) {
        guard let sublayers, !sublayers.isEmpty else { return }
        for layer in sublayers.enumerated().sorted(by: { ($0.element.zPosition, $0.offset) < ($1.element.zPosition, $1.offset) }) { layer.element.render(in: context) }
    }
}

public struct CAShapeLayerLineCap: Sendable { let cap: CGLineCap; public static let butt = Self(cap: .butt), round = Self(cap: .round), square = Self(cap: .square) }
public struct CAShapeLayerLineJoin: Sendable { let join: CGLineJoin; public static let miter = Self(join: .miter), round = Self(join: .round), bevel = Self(join: .bevel) }
public struct CAShapeLayerFillRule: Sendable { let isEvenOdd: Bool; public static let nonZero = Self(isEvenOdd: false), evenOdd = Self(isEvenOdd: true) }

public final class CAShapeLayer: CALayer {
    public var path: CGPath? { didSet { if path != oldValue { pathBounds = nil; changed() } } }
    private var pathBounds: CGRect?
    override var content: CGRect {
        guard let path, !path.elements.list.isEmpty else { return bounds }
        let known = pathBounds ?? path.boundingBox
        pathBounds = known
        return bounds.union(known.insetBy(dx: -lineWidth, dy: -lineWidth))
    }
    public var fillColor: CGColor? = .black { didSet { changed() } }
    public var strokeColor: CGColor? { didSet { changed() } }
    public var lineWidth: CGFloat = 1 { didSet { changed() } }
    public var lineCap = CAShapeLayerLineCap.butt, lineJoin = CAShapeLayerLineJoin.miter, fillRule = CAShapeLayerFillRule.nonZero
    public var lineDashPattern: [NSNumber]? { didSet { changed() } }
    public var lineDashPhase: CGFloat = 0 { didSet { changed() } }
    override func drawContent(in context: CGContext) {
        super.drawContent(in: context)
        guard let list = path?.elements.list, !list.isEmpty else { return }
        if let fillColor, fillColor.alpha > 0 { sd_fill_path(context.sd, list, Int32(list.count), fillRule.isEvenOdd, fillColor.sd) }
        if let strokeColor, strokeColor.alpha > 0, lineWidth > 0 {
            let dashes = lineDashPattern?.map(\.doubleValue) ?? []
            sd_stroke_path(context.sd, list, Int32(list.count), lineWidth, lineCap.cap.rawValue, lineJoin.join.rawValue, dashes, Int32(dashes.count), lineDashPhase, strokeColor.sd)
        }
    }
}

public enum CATextLayerAlignmentMode: Sendable { case natural, left, center, right }

public final class CATextLayer: CALayer {
    public var string: Any? { didSet { changed() } }
    public var font: Any? { didSet { changed() } }
    public var fontSize: CGFloat = 36 { didSet { changed() } }
    public var foregroundColor: CGColor? = .white { didSet { changed() } }
    public var alignmentMode = CATextLayerAlignmentMode.natural { didSet { changed() } }
    public var isWrapped = false
    public var truncationMode = "none"
    /// Its text may be longer than it is.
    override var content: CGRect { bounds.insetBy(dx: -max(0, (width ?? 0) - bounds.width), dy: -fontSize / 2) }
    private var width: CGFloat?
    override func drawContent(in context: CGContext) {
        super.drawContent(in: context)
        let attributed = string as? NSAttributedString
        guard let text = attributed?.string ?? string as? String, !text.isEmpty else { return }
        let attributes = attributed.map { $0.attributes(at: 0, effectiveRange: nil) } ?? [:]
        var font = (attributes[.font] as? NSFont ?? font as? NSFont ?? .systemFont(ofSize: fontSize)).sd
        if attributed == nil { font.size = Double(fontSize) }
        let layout = TextCache.layout(text, font: font), width = CGFloat(layout.size.width)
        self.width = width
        let x = switch alignmentMode { case .center: (bounds.width - width) / 2; case .right: bounds.width - width; default: CGFloat(0) }
        sd_text_draw(context.sd, layout.sd, x, 0, (attributes[.foregroundColor] as? NSColor)?.resolved() ?? foregroundColor?.sd ?? .clear)
    }
}
