import Foundation
import SDPlatform

public struct Path: Equatable, Sendable {
    var elements = PathElements()
    public init() {}
    public init(_ rect: CGRect) { elements.rect(rect) }
    public init(ellipseIn rect: CGRect) { elements.ellipse(rect) }
    public init(roundedRect rect: CGRect, cornerRadius r: CGFloat) { elements.rounded(rect, (r, r, r, r)) }
    public init(_ path: CGPath) { elements = path.elements }
    public init(_ build: (inout Path) -> Void) { build(&self) }
    init(_ elements: PathElements) { self.elements = elements }
    public var cgPath: CGPath { CGPath(elements: elements) }
    public var isEmpty: Bool { elements.isEmpty }
    public var boundingRect: CGRect { elements.bounds }
    public mutating func move(to p: CGPoint) { elements.move(p) }
    public mutating func addLine(to p: CGPoint) { elements.line(p) }
    public mutating func addLines(_ points: [CGPoint]) { for (i, p) in points.enumerated() { if i == 0 { move(to: p) } else { addLine(to: p) } } }
    public mutating func addCurve(to p: CGPoint, control1: CGPoint, control2: CGPoint) { elements.curve(control1, control2, p) }
    public mutating func addQuadCurve(to p: CGPoint, control: CGPoint) { elements.quad(control, p) }
    public mutating func addRect(_ r: CGRect) { elements.rect(r) }
    public mutating func addEllipse(in r: CGRect) { elements.ellipse(r) }
    public mutating func addArc(center: CGPoint, radius: CGFloat, startAngle: Angle, endAngle: Angle, clockwise: Bool) { elements.arc(center, radius, from: startAngle.radians, to: endAngle.radians, clockwise: clockwise) }
    public mutating func addPath(_ other: Path) { elements.append(other.elements) }
    public mutating func closeSubpath() { elements.close() }
    public func applying(_ t: CGAffineTransform) -> Path { var new = PathElements(); new.append(elements, t); return Path(new) }
    public func contains(_ p: CGPoint) -> Bool { elements.contains(p, evenOdd: false) }
    public static func == (a: Path, b: Path) -> Bool { a.cgPath == b.cgPath }
}

public struct StrokeStyle: Equatable, Sendable { public var lineWidth: CGFloat, lineCap: CGLineCap, lineJoin: CGLineJoin, dash: [CGFloat], dashPhase: CGFloat
    public init(lineWidth: CGFloat = 1, lineCap: CGLineCap = .butt, lineJoin: CGLineJoin = .miter, dash: [CGFloat] = [], dashPhase: CGFloat = 0) { self.lineWidth = lineWidth; self.lineCap = lineCap; self.lineJoin = lineJoin; self.dash = dash; self.dashPhase = dashPhase }
}
public struct FillStyle: Equatable, Sendable { public var isEOFilled: Bool; public init(eoFill: Bool = false, antialiased: Bool = true) { isEOFilled = eoFill } }

@MainActor @preconcurrency public protocol Shape: View, Sendable { nonisolated func path(in rect: CGRect) -> Path }
extension Shape { public var body: some View { ShapeView(shape: self, style: .foreground, stroke: nil, eoFill: false, inset: 0) } }
@MainActor @preconcurrency public protocol InsettableShape: Shape { associatedtype InsetShape: Shape = Self; nonisolated func inset(by amount: CGFloat) -> InsetShape }

final class ShapeBox: Box {
    var path: (CGRect) -> PathElements = { _ in PathElements() }, fill = Fill(.clear), stroke: StrokeStyle?, isEvenOdd = false, isRect = false
    override func measure(_ p: Proposal) -> CGSize { CGSize(width: p.width ?? 10, height: p.height ?? 10) }
    override func paint(in context: CGContext) {
        guard size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite else { return }
        if isRect, stroke == nil, case .color = fill.kind { let c = fill.sd; if c.a > 0 { sd_fill_rect(context.sd, bounds.sd, c) }; return }
        let shape = path(bounds)
        if let stroke { sd_stroke_path(context.sd, shape.list, Int32(shape.list.count), Double(stroke.lineWidth), stroke.lineCap.rawValue, stroke.lineJoin.rawValue, stroke.dash.map { Double($0) }, Int32(stroke.dash.count), Double(stroke.dashPhase), fill.sd) } else { fill.fill(shape, evenOdd: isEvenOdd, in: bounds, context) }
    }
    override func shows(_ p: CGPoint) -> Bool {
        guard bounds.contains(p), NSAppearance.current.isDark ? fill.color.resolved(dark: true).a > 0 : fill.color.resolved(dark: false).a > 0 else { return false }
        if isRect, stroke == nil { return true }
        let shape = path(bounds), isInside = shape.contains(p, evenOdd: isEvenOdd)
        guard let stroke else { return isInside }
        // An outline is only there on its line: what is within it takes the clicks.
        let reach = max(1, stroke.lineWidth / 2)
        return [(reach, 0), (-reach, 0), (0, reach), (0, -reach)].contains { shape.contains(CGPoint(x: p.x + $0.0, y: p.y + $0.1), evenOdd: isEvenOdd) != isInside }
    }
    override func menuItems() -> [NSMenuItem] { [] }
}
public struct ShapeView<S: Shape, Style: ShapeStyle>: LeafView {
    let shape: S, style: Style, stroke: StrokeStyle?, eoFill: Bool, inset: CGFloat
    func makeBox(_ host: HostView) -> ShapeBox { ShapeBox(host) }
    func update(_ box: ShapeBox, _ env: EnvironmentValues) {
        let (shape, inset) = (shape, inset)
        box.path = { shape.path(in: inset > 0 ? $0.insetBy(dx: inset, dy: inset) : $0).elements }
        box.isRect = shape is Rectangle && inset == 0
        box.fill = style.resolved(env); box.stroke = stroke; box.isEvenOdd = eoFill
        box.repaint()
    }
    /// A second style over the first.
    public func stroke<T: ShapeStyle>(_ style: T, lineWidth: CGFloat = 1) -> some View { let shape = shape; return overlay { shape.stroke(style, lineWidth: lineWidth) } }
    public func fill<T: ShapeStyle>(_ style: T) -> some View { let shape = shape; return background { shape.fill(style) } }
    public func strokeBorder<T: ShapeStyle>(_ style: T, lineWidth: CGFloat = 1) -> some View { let shape = shape; return overlay { ShapeView<S, T>(shape: shape, style: style, stroke: StrokeStyle(lineWidth: lineWidth), eoFill: false, inset: lineWidth / 2) } }
}
extension Shape {
    public func fill<T: ShapeStyle>(_ style: T, style fillStyle: FillStyle = FillStyle()) -> ShapeView<Self, T> { ShapeView(shape: self, style: style, stroke: nil, eoFill: fillStyle.isEOFilled, inset: 0) }
    public func fill() -> ShapeView<Self, ForegroundStyle> { fill(.foreground) }
    public func stroke<T: ShapeStyle>(_ style: T, lineWidth: CGFloat = 1) -> ShapeView<Self, T> { ShapeView(shape: self, style: style, stroke: StrokeStyle(lineWidth: lineWidth), eoFill: false, inset: 0) }
    public func stroke<T: ShapeStyle>(_ style: T, style stroke: StrokeStyle) -> ShapeView<Self, T> { ShapeView(shape: self, style: style, stroke: stroke, eoFill: false, inset: 0) }
    public func stroke(lineWidth: CGFloat = 1) -> ShapeView<Self, ForegroundStyle> { stroke(.foreground, lineWidth: lineWidth) }
}
extension InsettableShape {
    public func strokeBorder<T: ShapeStyle>(_ style: T, lineWidth: CGFloat = 1) -> ShapeView<Self, T> { ShapeView(shape: self, style: style, stroke: StrokeStyle(lineWidth: lineWidth), eoFill: false, inset: lineWidth / 2) }
    public func strokeBorder<T: ShapeStyle>(_ style: T, style stroke: StrokeStyle) -> ShapeView<Self, T> { ShapeView(shape: self, style: style, stroke: stroke, eoFill: false, inset: stroke.lineWidth / 2) }
    public func strokeBorder(lineWidth: CGFloat = 1) -> ShapeView<Self, ForegroundStyle> { strokeBorder(.foreground, lineWidth: lineWidth) }
}

public enum RoundedCornerStyle: Sendable { case circular, continuous }
public struct RectangleCornerRadii: Equatable, Sendable { public var topLeading, bottomLeading, bottomTrailing, topTrailing: CGFloat
    public init(topLeading: CGFloat = 0, bottomLeading: CGFloat = 0, bottomTrailing: CGFloat = 0, topTrailing: CGFloat = 0) { (self.topLeading, self.bottomLeading, self.bottomTrailing, self.topTrailing) = (topLeading, bottomLeading, bottomTrailing, topTrailing) }
}
public struct Rectangle: InsettableShape { public nonisolated init() {}
    public nonisolated func path(in r: CGRect) -> Path { Path(r) }
    public nonisolated func inset(by amount: CGFloat) -> Inset<Rectangle> { Inset(shape: self, amount: amount) }
}
public struct RoundedRectangle: InsettableShape { public let cornerSize: CGSize
    public nonisolated init(cornerRadius: CGFloat, style: RoundedCornerStyle = .continuous) { cornerSize = CGSize(width: cornerRadius, height: cornerRadius) }
    public nonisolated func path(in r: CGRect) -> Path { Path(roundedRect: r, cornerRadius: cornerSize.width) }
    public nonisolated func inset(by amount: CGFloat) -> Inset<RoundedRectangle> { Inset(shape: self, amount: amount) }
}
public struct UnevenRoundedRectangle: InsettableShape { let radii: RectangleCornerRadii
    public nonisolated init(cornerRadii: RectangleCornerRadii, style: RoundedCornerStyle = .continuous) { radii = cornerRadii }
    public nonisolated init(topLeadingRadius: CGFloat = 0, bottomLeadingRadius: CGFloat = 0, bottomTrailingRadius: CGFloat = 0, topTrailingRadius: CGFloat = 0, style: RoundedCornerStyle = .continuous) { radii = .init(topLeading: topLeadingRadius, bottomLeading: bottomLeadingRadius, bottomTrailing: bottomTrailingRadius, topTrailing: topTrailingRadius) }
    public nonisolated func path(in r: CGRect) -> Path { var p = Path(); p.elements.rounded(r, (radii.topLeading, radii.topTrailing, radii.bottomTrailing, radii.bottomLeading)); return p }
    public nonisolated func inset(by amount: CGFloat) -> Inset<UnevenRoundedRectangle> { Inset(shape: self, amount: amount) }
}
public struct Capsule: InsettableShape { public nonisolated init(style: RoundedCornerStyle = .continuous) {}
    public nonisolated func path(in r: CGRect) -> Path { Path(roundedRect: r, cornerRadius: min(r.width, r.height) / 2) }
    public nonisolated func inset(by amount: CGFloat) -> Inset<Capsule> { Inset(shape: self, amount: amount) }
}
public struct Circle: InsettableShape { public nonisolated init() {}
    public nonisolated func path(in r: CGRect) -> Path { let d = min(r.width, r.height); return Path(ellipseIn: CGRect(x: r.midX - d / 2, y: r.midY - d / 2, width: d, height: d)) }
    public nonisolated func inset(by amount: CGFloat) -> Inset<Circle> { Inset(shape: self, amount: amount) }
}
public struct Ellipse: InsettableShape { public nonisolated init() {}
    public nonisolated func path(in r: CGRect) -> Path { Path(ellipseIn: r) }
    public nonisolated func inset(by amount: CGFloat) -> Inset<Ellipse> { Inset(shape: self, amount: amount) }
}
public struct Inset<S: Shape>: InsettableShape { let shape: S, amount: CGFloat
    public nonisolated func path(in r: CGRect) -> Path { shape.path(in: r.insetBy(dx: amount, dy: amount)) }
    public nonisolated func inset(by more: CGFloat) -> Inset<S> { Inset(shape: shape, amount: amount + more) }
}
extension Path: Shape { public nonisolated func path(in rect: CGRect) -> Path { self } }
extension Shape where Self == Rectangle { public nonisolated static var rect: Rectangle { Rectangle() } }
extension Shape where Self == RoundedRectangle { public nonisolated static func rect(cornerRadius: CGFloat, style: RoundedCornerStyle = .continuous) -> Self { RoundedRectangle(cornerRadius: cornerRadius, style: style) } }
extension Shape where Self == UnevenRoundedRectangle {
    public nonisolated static func rect(cornerRadii: RectangleCornerRadii, style: RoundedCornerStyle = .continuous) -> Self { .init(cornerRadii: cornerRadii, style: style) }
    public nonisolated static func rect(topLeadingRadius: CGFloat = 0, bottomLeadingRadius: CGFloat = 0, bottomTrailingRadius: CGFloat = 0, topTrailingRadius: CGFloat = 0) -> Self { .init(topLeadingRadius: topLeadingRadius, bottomLeadingRadius: bottomLeadingRadius, bottomTrailingRadius: bottomTrailingRadius, topTrailingRadius: topTrailingRadius) }
}
extension Shape where Self == Capsule { public nonisolated static var capsule: Capsule { Capsule() } }
extension Shape where Self == Circle { public nonisolated static var circle: Circle { Circle() } }
