import Foundation
import SDPlatform

public enum CGBlendMode: Int32, Sendable { case normal, multiply, screen, overlay, darken, lighten, copy, sourceIn, sourceOut, sourceAtop, destinationOver, destinationIn, destinationOut, plusLighter, plusDarker, clear
    var sd: Int32 { switch self { case .plusLighter: 1; case .copy: 2; case .destinationOut, .clear: 3; default: 0 } }
}

/// Core Graphics' drawing, on a Direct2D context. Its space is the one the app set up: `SDContext` always has the whole way to the pixels, y down.
public final class CGContext {
    let sd: OpaquePointer
    private let ownsContext: Bool
    private let memory: UnsafeMutableRawPointer?
    private let ownsMemory: Bool
    /// Where y goes up, the pixels' height, else 0.
    let baseHeight: CGFloat
    public let width, height, bytesPerRow: Int
    private let swapsColors: Bool

    private struct State {
        var fill = SDColor(r: 0, g: 0, b: 0, a: 1), stroke = SDColor(r: 0, g: 0, b: 0, a: 1)
        var lineWidth: CGFloat = 1, cap = CGLineCap.butt, join = CGLineJoin.miter
        var dashes: [Double] = [], phase: CGFloat = 0
        var alpha: Double = 1, interpolation = CGInterpolationQuality.default
        var blend: Int32 = 0
        /// What a template is drawn in, whatever the colors it asks for.
        var ink: SDColor?
    }
    private var state = State()
    private var saved: [State] = []
    private var path = PathElements()

    /// Draws in one that is already there, its points y down.
    init(sd: OpaquePointer) {
        self.sd = sd
        ownsContext = false; memory = nil; ownsMemory = false; baseHeight = 0
        width = 0; height = 0; bytesPerRow = 0; swapsColors = false
    }

    public init?(data: UnsafeMutableRawPointer?, width: Int, height: Int, bitsPerComponent: Int, bytesPerRow: Int, space: CGColorSpace, bitmapInfo: UInt32) {
        guard width > 0, height > 0, bitsPerComponent == 8 else { return nil }
        let stride = max(bytesPerRow, width * 4)
        let pixels = data ?? {
            let new = UnsafeMutableRawPointer.allocate(byteCount: stride * height, alignment: 64)
            new.initializeMemory(as: UInt8.self, repeating: 0, count: stride * height)
            return new
        }()
        guard let made = sd_bitmap_context_create(pixels, Int32(width), Int32(height), Int32(stride)) else {
            if data == nil { pixels.deallocate() }
            return nil
        }
        sd = made
        ownsContext = true; memory = pixels; ownsMemory = data == nil; baseHeight = CGFloat(height)
        (self.width, self.height, self.bytesPerRow) = (width, height, stride)
        swapsColors = !CGBitmapInfo(rawValue: bitmapInfo).isBGRA
        sd_context_set_transform(sd, SDTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: Double(height)))
    }

    deinit {
        if ownsContext { sd_context_release(sd) }
        if ownsMemory { memory?.deallocate() }
    }

    /// The pixels, as they are now.
    public var data: UnsafeMutableRawPointer? {
        if ownsContext { sd_context_flush(sd) }
        return memory
    }

    public func makeImage() -> CGImage? {
        guard let memory else { return nil }
        sd_context_flush(sd)
        guard swapsColors else { return sd_image_create(memory, Int32(width), Int32(height), Int32(bytesPerRow)).map(CGImage.init(sd:)) }
        // The app writes these pixels itself, red first.
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bytesPerRow, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: [],
                       provider: CGDataProvider(data: NSData(bytes: memory, length: bytesPerRow * height))!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
    public func flush() { if ownsContext { sd_context_flush(sd) } }

    // MARK: State

    public func saveGState() { sd_context_save(sd); saved.append(state) }
    public func restoreGState() { sd_context_restore(sd); if let last = saved.popLast() { state = last } }

    public var ctm: CGAffineTransform {
        let t = CGAffineTransform(sd_context_transform(sd))
        return baseHeight > 0 ? t.concatenating(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: baseHeight)) : t
    }
    public func concatenate(_ t: CGAffineTransform) { sd_context_set_transform(sd, t.concatenating(CGAffineTransform(sd_context_transform(sd))).sd) }
    public func translateBy(x: CGFloat, y: CGFloat) { concatenate(CGAffineTransform(translationX: x, y: y)) }
    public func scaleBy(x: CGFloat, y: CGFloat) { concatenate(CGAffineTransform(scaleX: x, y: y)) }
    public func rotate(by angle: CGFloat) { concatenate(CGAffineTransform(rotationAngle: angle)) }

    public func setFillColor(_ color: CGColor) { state.fill = inked(color.sd) }
    public func setStrokeColor(_ color: CGColor) { state.stroke = inked(color.sd) }
    /// Until the state is restored, only the opacity of the colors that are set counts.
    func setInk(_ color: SDColor) { (state.ink, state.fill, state.stroke) = (color, color, color) }
    private func inked(_ color: SDColor) -> SDColor { state.ink?.faded(Double(color.a)) ?? color }
    public func setFillColor(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) { setFillColor(CGColor(red: red, green: green, blue: blue, alpha: alpha)) }
    public func setStrokeColor(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) { setStrokeColor(CGColor(red: red, green: green, blue: blue, alpha: alpha)) }
    public func setFillColor(gray: CGFloat, alpha: CGFloat) { setFillColor(CGColor(gray: gray, alpha: alpha)) }
    public func setLineWidth(_ width: CGFloat) { state.lineWidth = width }
    public func setLineCap(_ cap: CGLineCap) { state.cap = cap }
    public func setLineJoin(_ join: CGLineJoin) { state.join = join }
    public func setLineDash(phase: CGFloat, lengths: [CGFloat]) { state.phase = phase; state.dashes = lengths.map { Double($0) } }
    public func setAlpha(_ alpha: CGFloat) { state.alpha = alpha }
    public func setBlendMode(_ mode: CGBlendMode) { state.blend = mode.sd; sd_context_set_blend(sd, mode.sd) }
    public func setShouldAntialias(_ on: Bool) { sd_context_set_antialias(sd, on) }
    public func setAllowsAntialiasing(_ on: Bool) { sd_context_set_antialias(sd, on) }
    public var interpolationQuality: CGInterpolationQuality { get { state.interpolation } set { state.interpolation = newValue } }

    /// The offset is where y goes up, whatever the space, as Core Graphics' is.
    public func setShadow(offset: CGSize, blur: CGFloat, color: CGColor?) {
        sd_context_set_shadow(sd, offset.width, -offset.height, blur, color?.sd ?? .clear)
    }
    public func setShadow(offset: CGSize, blur: CGFloat) { setShadow(offset: offset, blur: blur, color: CGColor(gray: 0, alpha: 1 / 3)) }

    // MARK: Path

    public func beginPath() { path = PathElements() }
    public func move(to p: CGPoint) { path.move(p) }
    public func addLine(to p: CGPoint) { path.line(p) }
    public func addLines(between points: [CGPoint]) { for (i, p) in points.enumerated() { if i == 0 { path.move(p) } else { path.line(p) } } }
    public func addCurve(to p: CGPoint, control1: CGPoint, control2: CGPoint) { path.curve(control1, control2, p) }
    public func addQuadCurve(to p: CGPoint, control: CGPoint) { path.quad(control, p) }
    public func addRect(_ r: CGRect) { path.rect(r) }
    public func addRects(_ rects: [CGRect]) { rects.forEach { path.rect($0) } }
    public func addEllipse(in r: CGRect) { path.ellipse(r) }
    public func addArc(center: CGPoint, radius: CGFloat, startAngle: CGFloat, endAngle: CGFloat, clockwise: Bool) { path.arc(center, radius, from: startAngle, to: endAngle, clockwise: clockwise) }
    public func addPath(_ other: CGPath) { path.append(other.elements) }
    public func closePath() { path.close() }

    public func fillPath(using rule: CGPathFillRule = .winding) { fill(path, evenOdd: rule == .evenOdd); beginPath() }
    public func strokePath() { stroke(path); beginPath() }
    public func drawPath(using mode: CGPathDrawingMode) {
        if mode != .stroke { fill(path, evenOdd: mode == .eoFill || mode == .eoFillStroke) }
        if mode != .fill, mode != .eoFill { stroke(path) }
        beginPath()
    }
    func fill(_ path: PathElements, evenOdd: Bool, color: SDColor? = nil) { sd_fill_path(sd, path.list, Int32(path.list.count), evenOdd, (color ?? state.fill).faded(state.alpha)) }
    func stroke(_ path: PathElements, width: CGFloat? = nil, color: SDColor? = nil) {
        sd_stroke_path(sd, path.list, Int32(path.list.count), width ?? state.lineWidth, state.cap.rawValue, state.join.rawValue, state.dashes, Int32(state.dashes.count), state.phase,
                       (color ?? state.stroke).faded(state.alpha))
    }

    public func fill(_ rect: CGRect) { sd_fill_rect(sd, rect.standardized.sd, state.fill.faded(state.alpha)) }
    public func fill(_ rects: [CGRect]) { sd_fill_rects(sd, rects.map(\.sd), Int32(rects.count), state.fill.faded(state.alpha)) }
    public func fillEllipse(in rect: CGRect) { var p = PathElements(); p.ellipse(rect); fill(p, evenOdd: false) }
    public func stroke(_ rect: CGRect) { var p = PathElements(); p.rect(rect); stroke(p) }
    public func stroke(_ rect: CGRect, width: CGFloat) { var p = PathElements(); p.rect(rect); stroke(p, width: width) }
    public func strokeEllipse(in rect: CGRect) { var p = PathElements(); p.ellipse(rect); stroke(p) }
    public func strokeLineSegments(between points: [CGPoint]) {
        var p = PathElements()
        for i in stride(from: 0, to: points.count - 1, by: 2) { p.move(points[i]); p.line(points[i + 1]) }
        stroke(p)
    }
    public func clear(_ rect: CGRect) { sd_context_clear(sd, rect.sd) }

    public func clip(using rule: CGPathFillRule = .winding) { sd_context_clip_path(sd, path.list, Int32(path.list.count), rule == .evenOdd); beginPath() }
    public func clip(to rect: CGRect) { sd_context_clip_rect(sd, rect.sd) }
    public func clip(to rects: [CGRect]) {
        var p = PathElements()
        rects.forEach { p.rect($0) }
        sd_context_clip_path(sd, p.list, Int32(p.list.count), false)
    }

    // MARK: Pictures

    public func draw(_ image: CGImage, in rect: CGRect, byTiling: Bool = false) {
        sd_context_save(sd)
        // Its first row is where y is the highest.
        concatenate(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: rect.minY + rect.maxY))
        draw(upright: image, in: rect)
        sd_context_restore(sd)
    }
    /// Its first row where y is the lowest.
    func draw(upright image: CGImage, in rect: CGRect, alpha: Double = 1) {
        let quality: Int32 = switch state.interpolation { case .none: 0; case .high: 2; default: 1 }
        sd_draw_image(sd, image.sd, SDRect(x: 0, y: 0, width: Double(image.width), height: Double(image.height)), rect.sd, Float(state.alpha * alpha), quality)
    }

    public func drawLinearGradient(_ gradient: CGGradient, start: CGPoint, end: CGPoint, options: CGGradientDrawingOptions) {
        sd_fill_linear(sd, nil, 0, start.sd, end.sd, gradient.stops, Int32(gradient.stops.count))
    }
    public func drawRadialGradient(_ gradient: CGGradient, startCenter: CGPoint, startRadius: CGFloat, endCenter: CGPoint, endRadius: CGFloat, options: CGGradientDrawingOptions) {
        sd_fill_radial(sd, nil, 0, endCenter.sd, endRadius, gradient.stops, Int32(gradient.stops.count))
    }

    public func beginTransparencyLayer(auxiliaryInfo: Any?) { sd_context_save(sd); saved.append(state); sd_context_begin_layer(sd, Float(state.alpha), 0); state.alpha = 1 }
    public func endTransparencyLayer() { sd_context_end_layer(sd); sd_context_restore(sd); if let last = saved.popLast() { state = last } }

    public var textMatrix: CGAffineTransform { get { .identity } set {} }
}

public enum CGPathDrawingMode: Int32, Sendable { case fill, eoFill, stroke, fillStroke, eoFillStroke }
