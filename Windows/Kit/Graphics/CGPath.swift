import Foundation
import SDPlatform

public enum CGPathFillRule: Int, Sendable { case winding, evenOdd }
public enum CGLineCap: Int32, Sendable { case butt, round, square }
public enum CGLineJoin: Int32, Sendable { case miter, round, bevel }

public enum CGPathElementType: Int32, Sendable { case moveToPoint, addLineToPoint, addQuadCurveToPoint, addCurveToPoint, closeSubpath }

extension SDPathElement {
    static func move(_ p: CGPoint) -> SDPathElement { SDPathElement(verb: 0, points: (p.sd, SDPoint(), SDPoint())) }
    static func line(_ p: CGPoint) -> SDPathElement { SDPathElement(verb: 1, points: (p.sd, SDPoint(), SDPoint())) }
    static func curve(_ c1: CGPoint, _ c2: CGPoint, _ p: CGPoint) -> SDPathElement { SDPathElement(verb: 2, points: (c1.sd, c2.sd, p.sd)) }
    static let close = SDPathElement(verb: 3, points: (SDPoint(), SDPoint(), SDPoint()))
    var end: CGPoint { CGPoint(verb == 2 ? points.2 : points.0) }
    func applying(_ t: CGAffineTransform) -> SDPathElement {
        SDPathElement(verb: verb, points: (CGPoint(points.0).applying(t).sd, CGPoint(points.1).applying(t).sd, CGPoint(points.2).applying(t).sd))
    }
}

/// The elements of a path, for `CGPath`, `NSBezierPath` and SwiftUI's `Path`.
struct PathElements {
    var list: [SDPathElement] = []
    var start = CGPoint.zero
    var current = CGPoint.zero

    var isEmpty: Bool { list.isEmpty }

    mutating func move(_ p: CGPoint) { list.append(.move(p)); start = p; current = p }
    mutating func line(_ p: CGPoint) {
        guard !list.isEmpty else { return move(p) }
        if list.last!.verb == 3 { list.append(.move(start)) }
        list.append(.line(p)); current = p
    }
    mutating func curve(_ c1: CGPoint, _ c2: CGPoint, _ p: CGPoint) {
        if list.isEmpty { move(c1) } else if list.last!.verb == 3 { list.append(.move(start)) }
        list.append(.curve(c1, c2, p)); current = p
    }
    mutating func quad(_ c: CGPoint, _ p: CGPoint) {
        let a = current
        curve(CGPoint(x: a.x + (c.x - a.x) * 2 / 3, y: a.y + (c.y - a.y) * 2 / 3), CGPoint(x: p.x + (c.x - p.x) * 2 / 3, y: p.y + (c.y - p.y) * 2 / 3), p)
    }
    mutating func close() { if let last = list.last, last.verb != 3 { list.append(.close); current = start } }
    mutating func rect(_ r: CGRect) {
        move(CGPoint(x: r.minX, y: r.minY)); line(CGPoint(x: r.maxX, y: r.minY)); line(CGPoint(x: r.maxX, y: r.maxY)); line(CGPoint(x: r.minX, y: r.maxY)); close()
    }
    /// Each corner's radius: at minX minY, maxX minY, maxX maxY, minX maxY.
    mutating func rounded(_ r: CGRect, _ radii: (CGFloat, CGFloat, CGFloat, CGFloat), ratio: CGFloat = 1) {
        let k: CGFloat = 0.5522847498, limit = min(r.width, r.height) / 2
        let (a, b, c, d) = (min(radii.0, limit), min(radii.1, limit), min(radii.2, limit), min(radii.3, limit))
        guard a > 0 || b > 0 || c > 0 || d > 0 else { return rect(r) }
        func h(_ v: CGFloat) -> CGFloat { min(v * ratio, r.height / 2) }
        move(CGPoint(x: r.minX + a, y: r.minY))
        line(CGPoint(x: r.maxX - b, y: r.minY))
        curve(CGPoint(x: r.maxX - b + b * k, y: r.minY), CGPoint(x: r.maxX, y: r.minY + h(b) * (1 - k)), CGPoint(x: r.maxX, y: r.minY + h(b)))
        line(CGPoint(x: r.maxX, y: r.maxY - h(c)))
        curve(CGPoint(x: r.maxX, y: r.maxY - h(c) * (1 - k)), CGPoint(x: r.maxX - c * (1 - k), y: r.maxY), CGPoint(x: r.maxX - c, y: r.maxY))
        line(CGPoint(x: r.minX + d, y: r.maxY))
        curve(CGPoint(x: r.minX + d * (1 - k), y: r.maxY), CGPoint(x: r.minX, y: r.maxY - h(d) * (1 - k)), CGPoint(x: r.minX, y: r.maxY - h(d)))
        line(CGPoint(x: r.minX, y: r.minY + h(a)))
        curve(CGPoint(x: r.minX, y: r.minY + h(a) * (1 - k)), CGPoint(x: r.minX + a * (1 - k), y: r.minY), CGPoint(x: r.minX + a, y: r.minY))
        close()
    }
    mutating func ellipse(_ r: CGRect) {
        let k: CGFloat = 0.5522847498, dx = r.width / 2 * k, dy = r.height / 2 * k
        move(CGPoint(x: r.maxX, y: r.midY))
        curve(CGPoint(x: r.maxX, y: r.midY + dy), CGPoint(x: r.midX + dx, y: r.maxY), CGPoint(x: r.midX, y: r.maxY))
        curve(CGPoint(x: r.midX - dx, y: r.maxY), CGPoint(x: r.minX, y: r.midY + dy), CGPoint(x: r.minX, y: r.midY))
        curve(CGPoint(x: r.minX, y: r.midY - dy), CGPoint(x: r.midX - dx, y: r.minY), CGPoint(x: r.midX, y: r.minY))
        curve(CGPoint(x: r.midX + dx, y: r.minY), CGPoint(x: r.maxX, y: r.midY - dy), CGPoint(x: r.maxX, y: r.midY))
        close()
    }
    /// Angles in radians; `clockwise` as Core Graphics means it, where y goes up.
    mutating func arc(_ center: CGPoint, _ radius: CGFloat, from start: CGFloat, to end: CGFloat, clockwise: Bool) {
        var sweep = end - start
        if clockwise { while sweep > 0 { sweep -= 2 * .pi }; if sweep < -2 * .pi { sweep = -2 * .pi } } else {
            while sweep < 0 { sweep += 2 * .pi }; if sweep > 2 * .pi { sweep = 2 * .pi }
        }
        let first = CGPoint(x: center.x + radius * cos(start), y: center.y + radius * sin(start))
        if list.isEmpty || list.last!.verb == 3 { move(first) } else { line(first) }
        let count = max(1, Int((abs(sweep) / (.pi / 2)).rounded(.up))), step = sweep / CGFloat(count), k = 4 / 3 * tan(step / 4)
        for i in 0..<count {
            let a = start + step * CGFloat(i), b = a + step
            curve(CGPoint(x: center.x + radius * (cos(a) - k * sin(a)), y: center.y + radius * (sin(a) + k * cos(a))),
                  CGPoint(x: center.x + radius * (cos(b) + k * sin(b)), y: center.y + radius * (sin(b) - k * cos(b))),
                  CGPoint(x: center.x + radius * cos(b), y: center.y + radius * sin(b)))
        }
    }
    mutating func append(_ other: PathElements, _ t: CGAffineTransform = .identity) {
        if t.isIdentity { list += other.list } else { list += other.list.map { $0.applying(t) } }
        start = other.start.applying(t); current = other.current.applying(t)
    }

    var bounds: CGRect {
        var low = CGPoint(x: CGFloat.infinity, y: .infinity), high = CGPoint(x: -CGFloat.infinity, y: -.infinity)
        func add(_ p: SDPoint) { low.x = min(low.x, p.x); low.y = min(low.y, p.y); high.x = max(high.x, p.x); high.y = max(high.y, p.y) }
        for e in list where e.verb != 3 { add(e.points.0); if e.verb == 2 { add(e.points.1); add(e.points.2) } }
        return low.x.isFinite ? CGRect(x: low.x, y: low.y, width: high.x - low.x, height: high.y - low.y) : .null
    }

    /// Straight pieces, for hit tests.
    func pieces() -> [[CGPoint]] {
        var all: [[CGPoint]] = [], piece: [CGPoint] = []
        for e in list {
            switch e.verb {
            case 0: if piece.count > 1 { all.append(piece) }; piece = [e.end]
            case 1: piece.append(e.end)
            case 2:
                guard let a = piece.last else { continue }
                let c1 = CGPoint(e.points.0), c2 = CGPoint(e.points.1), b = CGPoint(e.points.2)
                for i in 1...8 {
                    let t = CGFloat(i) / 8, u = 1 - t
                    piece.append(CGPoint(x: u * u * u * a.x + 3 * u * u * t * c1.x + 3 * u * t * t * c2.x + t * t * t * b.x,
                                         y: u * u * u * a.y + 3 * u * u * t * c1.y + 3 * u * t * t * c2.y + t * t * t * b.y))
                }
            default: if let first = piece.first { piece.append(first) }
            }
        }
        if piece.count > 1 { all.append(piece) }
        return all
    }

    func contains(_ p: CGPoint, evenOdd: Bool) -> Bool {
        var winding = 0, crossings = 0
        for piece in pieces() {
            for i in piece.indices {
                let a = piece[i], b = piece[(i + 1) % piece.count]
                guard (a.y <= p.y) != (b.y <= p.y), a.x + (p.y - a.y) / (b.y - a.y) * (b.x - a.x) > p.x else { continue }
                crossings += 1
                winding += a.y < b.y ? 1 : -1
            }
        }
        return evenOdd ? crossings % 2 == 1 : winding != 0
    }
}

public class CGPath: @unchecked Sendable, Equatable {
    var elements = PathElements()

    init(elements: PathElements) { self.elements = elements }
    public init(rect: CGRect, transform: UnsafePointer<CGAffineTransform>?) { elements.rect(rect); apply(transform) }
    public init(ellipseIn rect: CGRect, transform: UnsafePointer<CGAffineTransform>?) { elements.ellipse(rect); apply(transform) }
    public init(roundedRect rect: CGRect, cornerWidth: CGFloat, cornerHeight: CGFloat, transform: UnsafePointer<CGAffineTransform>?) {
        elements.rounded(rect, (cornerWidth, cornerWidth, cornerWidth, cornerWidth), ratio: cornerWidth > 0 ? cornerHeight / cornerWidth : 1)
        apply(transform)
    }
    private func apply(_ transform: UnsafePointer<CGAffineTransform>?) {
        guard let transform else { return }
        var moved = PathElements()
        moved.append(elements, transform.pointee)
        elements = moved
    }

    public var isEmpty: Bool { elements.isEmpty }
    public var boundingBox: CGRect { elements.bounds }
    public var boundingBoxOfPath: CGRect { elements.bounds }
    public var currentPoint: CGPoint { elements.current }
    public func contains(_ point: CGPoint, using rule: CGPathFillRule = .winding, transform: CGAffineTransform = .identity) -> Bool {
        elements.contains(point.applying(transform), evenOdd: rule == .evenOdd)
    }
    public func copy() -> CGPath? { CGPath(elements: elements) }
    public func mutableCopy() -> CGMutablePath? { let copy = CGMutablePath(); copy.elements = elements; return copy }
    public func copy(using transform: UnsafePointer<CGAffineTransform>?) -> CGPath? { let copy = CGPath(elements: elements); copy.apply(transform); return copy }
    public static func == (a: CGPath, b: CGPath) -> Bool {
        guard a !== b else { return true }
        guard a.elements.list.count == b.elements.list.count else { return false }
        return a.elements.list.withUnsafeBytes { x in b.elements.list.withUnsafeBytes { y in x.elementsEqual(y) } }
    }
}

public final class CGMutablePath: CGPath, @unchecked Sendable {
    public init() { super.init(elements: PathElements()) }
    public func move(to p: CGPoint, transform: CGAffineTransform = .identity) { elements.move(p.applying(transform)) }
    public func addLine(to p: CGPoint, transform: CGAffineTransform = .identity) { elements.line(p.applying(transform)) }
    public func addLines(between points: [CGPoint], transform: CGAffineTransform = .identity) {
        for (i, p) in points.enumerated() { if i == 0 { move(to: p, transform: transform) } else { addLine(to: p, transform: transform) } }
    }
    public func addCurve(to p: CGPoint, control1: CGPoint, control2: CGPoint, transform: CGAffineTransform = .identity) {
        elements.curve(control1.applying(transform), control2.applying(transform), p.applying(transform))
    }
    public func addQuadCurve(to p: CGPoint, control: CGPoint, transform: CGAffineTransform = .identity) { elements.quad(control.applying(transform), p.applying(transform)) }
    public func closeSubpath() { elements.close() }
    public func addRect(_ r: CGRect, transform: CGAffineTransform = .identity) { var path = PathElements(); path.rect(r); elements.append(path, transform) }
    public func addRects(_ rects: [CGRect], transform: CGAffineTransform = .identity) { rects.forEach { addRect($0, transform: transform) } }
    public func addEllipse(in r: CGRect, transform: CGAffineTransform = .identity) { var path = PathElements(); path.ellipse(r); elements.append(path, transform) }
    public func addRoundedRect(in r: CGRect, cornerWidth: CGFloat, cornerHeight: CGFloat, transform: CGAffineTransform = .identity) {
        var path = PathElements()
        path.rounded(r, (cornerWidth, cornerWidth, cornerWidth, cornerWidth), ratio: cornerWidth > 0 ? cornerHeight / cornerWidth : 1)
        elements.append(path, transform)
    }
    public func addArc(center: CGPoint, radius: CGFloat, startAngle: CGFloat, endAngle: CGFloat, clockwise: Bool, transform: CGAffineTransform = .identity) {
        elements.arc(center, radius, from: startAngle, to: endAngle, clockwise: clockwise)
    }
    public func addPath(_ path: CGPath, transform: CGAffineTransform = .identity) { elements.append(path.elements, transform) }
}
