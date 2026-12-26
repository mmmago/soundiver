import Foundation
import SDPlatform

/// An icon in a square of 24, drawn with lines of 2: Lucide's, under the names of the macOS symbols that the app asks for.
struct Symbol: @unchecked Sendable {
    enum Style { case lines, fill, cut, slash }
    struct Entry {
        let style: Style, paths: [String]
        init(_ style: Style, _ paths: String...) { self.style = style; self.paths = paths }
    }
    let name: String, style: Style, paths: [PathElements]

    nonisolated(unsafe) private static var known: [String: Symbol] = [:]
    private static let lock = NSLock()

    static func named(_ name: String) -> Symbol? {
        lock.withLock {
            if let symbol = known[name] { return symbol }
            guard let entry = table[name] else { return nil }
            let symbol = Symbol(name: name, style: entry.style, paths: entry.paths.map(SVGPath.elements))
            known[name] = symbol
            return symbol
        }
    }

    /// The icons have air around them, macOS's symbols don't: a little larger than the text.
    func size(for pointSize: CGFloat) -> CGSize { CGSize(width: pointSize * 1.25, height: pointSize * 1.25) }

    func draw(in context: CGContext, rect: CGRect, weight: Int32, color: SDColor) {
        let side = min(rect.width, rect.height), scale = side / 24
        context.saveGState()
        context.translateBy(x: rect.midX - side / 2, y: rect.midY - side / 2)
        context.scaleBy(x: scale, y: scale)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        let width: CGFloat = 1.55 + CGFloat(weight - 400) / 300 * 0.9
        switch style {
        case .lines, .slash:
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            for path in paths { context.stroke(path, width: width, color: color) }
            if style == .slash {
                var bar = PathElements()
                bar.move(CGPoint(x: 3, y: 3)); bar.line(CGPoint(x: 21, y: 21))
                context.setBlendMode(.destinationOut)
                context.stroke(bar, width: width * 3, color: SDColor(r: 0, g: 0, b: 0, a: 1))
                context.setBlendMode(.normal)
                context.stroke(bar, width: width, color: color)
            }
            context.endTransparencyLayer()
        case .fill:
            for path in paths { context.fill(path, evenOdd: false, color: color); context.stroke(path, width: width * 0.7, color: color) }
        case .cut:
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            // The outline is not always the first shape.
            let outline = paths.indices.max { paths[$0].bounds.width < paths[$1].bounds.width } ?? 0
            context.fill(paths[outline], evenOdd: false, color: color)
            context.stroke(paths[outline], width: width * 0.7, color: color)
            context.setBlendMode(.destinationOut)
            for (i, path) in paths.enumerated() where i != outline { context.stroke(path, width: width * 1.2, color: SDColor(r: 0, g: 0, b: 0, a: 1)) }
            context.endTransparencyLayer()
        }
        context.restoreGState()
    }
}

/// The path data of an SVG.
enum SVGPath {
    static func elements(_ text: String) -> PathElements {
        var path = PathElements(), scanner = Scanner(bytes: Array(text.utf8)), command = UInt8(0), lastControl: CGPoint?
        while let next = scanner.command(after: command) {
            command = next
            let relative = command >= 97, kind = Character(UnicodeScalar(relative ? command - 32 : command)), from = path.current
            func point() -> CGPoint { let x = scanner.number(), y = scanner.number(); return relative ? CGPoint(x: from.x + x, y: from.y + y) : CGPoint(x: x, y: y) }
            var control: CGPoint?
            switch kind {
            case "M": path.move(point()); command = relative ? 108 : 76
            case "L": path.line(point())
            case "H": let x = scanner.number(); path.line(CGPoint(x: relative ? from.x + x : x, y: from.y))
            case "V": let y = scanner.number(); path.line(CGPoint(x: from.x, y: relative ? from.y + y : y))
            case "C": let a = point(), b = point(), c = point(); path.curve(a, b, c); control = b
            case "S": let b = point(), c = point(); path.curve(lastControl.map { CGPoint(x: 2 * from.x - $0.x, y: 2 * from.y - $0.y) } ?? from, b, c); control = b
            case "Q": let a = point(), b = point(); path.quad(a, b); control = a
            case "A":
                let rx = scanner.number(), ry = scanner.number(), turn = scanner.number() * .pi / 180, large = scanner.flag(), sweep = scanner.flag()
                arc(&path, from, point(), rx, ry, turn, large, sweep)
            case "Z": path.close()
            default: return path
            }
            lastControl = control
        }
        return path
    }

    private struct Scanner {
        let bytes: [UInt8]
        var place = 0
        private mutating func skip() { while place < bytes.count, bytes[place] == 32 || bytes[place] == 44 || bytes[place] == 10 { place += 1 } }
        mutating func command(after last: UInt8) -> UInt8? {
            skip()
            guard place < bytes.count else { return nil }
            let byte = bytes[place]
            if byte >= 65 { place += 1; return byte }
            return last == 0 || last == 90 || last == 122 ? nil : last
        }
        mutating func flag() -> Bool { skip(); defer { place += 1 }; return place < bytes.count && bytes[place] == 49 }
        mutating func number() -> CGFloat {
            skip()
            let start = place
            var hasDot = false
            while place < bytes.count {
                let byte = bytes[place]
                if byte == 45 || byte == 43 { if place != start { break } } else if byte == 46 { if hasDot { break }; hasDot = true } else if byte < 48 || byte > 57 { break }
                place += 1
            }
            return CGFloat(Double(String(decoding: bytes[start..<place], as: UTF8.self)) ?? 0)
        }
    }

    /// From its two ends to its center, as the SVG standard says (F.6.5), then in curves.
    private static func arc(_ path: inout PathElements, _ a: CGPoint, _ b: CGPoint, _ rx: CGFloat, _ ry: CGFloat, _ turn: CGFloat, _ large: Bool, _ sweep: Bool) {
        guard rx > 0, ry > 0, a != b else { return path.line(b) }
        let c = cos(turn), s = sin(turn), dx = (a.x - b.x) / 2, dy = (a.y - b.y) / 2, x = c * dx + s * dy, y = c * dy - s * dx
        let grow = max(1, (x * x / (rx * rx) + y * y / (ry * ry)).squareRoot()), rx = rx * grow, ry = ry * grow
        let part = max(0, (rx * rx * ry * ry - rx * rx * y * y - ry * ry * x * x) / (rx * rx * y * y + ry * ry * x * x)).squareRoot() * (large == sweep ? -1 : 1)
        let cx = part * rx * y / ry, cy = -part * ry * x / rx
        let center = CGPoint(x: c * cx - s * cy + (a.x + b.x) / 2, y: s * cx + c * cy + (a.y + b.y) / 2)
        let start = atan2((y - cy) / ry, (x - cx) / rx)
        var angle = atan2((-y - cy) / ry, (-x - cx) / rx) - start
        if sweep, angle < 0 { angle += 2 * .pi } else if !sweep, angle > 0 { angle -= 2 * .pi }
        var unit = PathElements()
        unit.arc(.zero, 1, from: start, to: start + angle, clockwise: angle < 0)
        let t = CGAffineTransform(a: c * rx, b: s * rx, c: -s * ry, d: c * ry, tx: center.x, ty: center.y)
        for e in unit.list.dropFirst() { let e = e.applying(t); path.curve(CGPoint(e.points.0), CGPoint(e.points.1), CGPoint(e.points.2)) }
    }
}
