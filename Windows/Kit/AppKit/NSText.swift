import Foundation
import SDPlatform

extension NSAttributedString.Key {
    public static let font = NSAttributedString.Key(rawValue: "NSFont"), foregroundColor = NSAttributedString.Key(rawValue: "NSColor")
    public static let backgroundColor = NSAttributedString.Key(rawValue: "NSBackgroundColor"), kern = NSAttributedString.Key(rawValue: "NSKern")
    public static let paragraphStyle = NSAttributedString.Key(rawValue: "NSParagraphStyle"), underlineStyle = NSAttributedString.Key(rawValue: "NSUnderline")
    public static let shadow = NSAttributedString.Key(rawValue: "NSShadow"), link = NSAttributedString.Key(rawValue: "NSLink")
}

public enum NSLineBreakMode: UInt, Sendable { case byWordWrapping, byCharWrapping, byClipping, byTruncatingHead, byTruncatingTail, byTruncatingMiddle
    var sd: Int32 { switch self { case .byTruncatingTail: 1; case .byTruncatingMiddle: 2; case .byTruncatingHead: 3; default: 0 } }
}
public enum NSTextAlignment: Int, Sendable { case left, center, right, justified, natural
    var sd: Int32 { switch self { case .center: 1; case .right: 2; default: 0 } }
}

public class NSParagraphStyle: NSObject, @unchecked Sendable {
    public static let `default` = NSParagraphStyle()
    public fileprivate(set) var alignmentValue = NSTextAlignment.natural, lineBreakValue = NSLineBreakMode.byWordWrapping
}
public final class NSMutableParagraphStyle: NSParagraphStyle, @unchecked Sendable {
    public var alignment: NSTextAlignment { get { alignmentValue } set { alignmentValue = newValue } }
    public var lineBreakMode: NSLineBreakMode { get { lineBreakValue } set { lineBreakValue = newValue } }
    public var lineSpacing: CGFloat = 0
}

/// A text laid out by DirectWrite.
final class TextLayout {
    let sd: OpaquePointer
    let size: SDTextSize
    init(_ text: String, font: SDFont, width: CGFloat = .infinity, lines: Int = 0, truncation: Int32 = 0, alignment: Int32 = 0, prepare: ((OpaquePointer) -> Void)? = nil) {
        let units = Array(text.utf16)
        sd = sd_text_create(units, Int32(units.count), font, width.isFinite ? Double(max(0, width)) : 1e6, Int32(lines), width.isFinite ? truncation : 0, width.isFinite ? alignment : 0)
        prepare?(sd)
        size = sd_text_size(sd)
    }
    deinit { sd_text_release(sd) }
}

/// The texts drawn by hand, most of them at each picture: laid out once.
@MainActor enum TextCache {
    private struct Key: Hashable { let text: String, font: SDFont, width: CGFloat, kern: CGFloat, truncation: Int32, alignment: Int32 }
    private static var layouts: [Key: TextLayout] = [:]

    static func layout(_ text: String, font: SDFont, kern: CGFloat = 0, width: CGFloat = .infinity, lines: Int = 0, truncation: Int32 = 0, alignment: Int32 = 0) -> TextLayout {
        let key = Key(text: text, font: font, width: width, kern: kern, truncation: truncation + Int32(lines) * 8, alignment: alignment)
        if let known = layouts[key] { return known }
        if layouts.count > 3000 { layouts.removeAll(keepingCapacity: true) }
        let new = TextLayout(text, font: font, width: width, lines: lines, truncation: truncation, alignment: alignment) {
            if kern != 0 { sd_text_set_kern($0, 0, Int32(text.utf16.count), Double(kern)) }
        }
        layouts[key] = new
        return new
    }
}

@MainActor private func draw(_ text: String, _ attributes: [NSAttributedString.Key: Any], in rect: CGRect, isPoint: Bool) {
    guard let graphics = NSGraphicsContext.current else { return }
    let font = (attributes[.font] as? NSFont ?? .systemFont(ofSize: 12)).sd, color = (attributes[.foregroundColor] as? NSColor ?? .black).resolved()
    let style = attributes[.paragraphStyle] as? NSParagraphStyle
    let layout = TextCache.layout(text, font: font, kern: attributes[.kern] as? CGFloat ?? 0, width: isPoint ? .infinity : rect.width, lines: style.map { $0.lineBreakValue.sd > 0 ? 1 : 0 } ?? 0,
                                  truncation: style?.lineBreakValue.sd ?? 0, alignment: style?.alignmentValue.sd ?? 0)
    let context = graphics.cgContext
    // The layout is as wide as its longest line: it's placed in the rectangle here.
    var rect = rect
    if !isPoint, let side = style?.alignmentValue.sd, side > 0 { rect.origin.x += max(0, rect.width - CGFloat(layout.size.width).rounded(.up)) / (side == 1 ? 2 : 1) }
    if graphics.isFlipped {
        sd_text_draw(context.sd, layout.sd, rect.minX, rect.minY, color)
    } else {
        // The point is the bottom of the text, a rectangle is filled from its top.
        context.saveGState()
        context.concatenate(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: rect.minX, ty: isPoint ? rect.minY + CGFloat(layout.size.height) : rect.maxY))
        sd_text_draw(context.sd, layout.sd, 0, 0, color)
        context.restoreGState()
    }
}

@MainActor private func measure(_ text: String, _ attributes: [NSAttributedString.Key: Any]) -> CGSize {
    let layout = TextCache.layout(text, font: (attributes[.font] as? NSFont ?? .systemFont(ofSize: 12)).sd, kern: attributes[.kern] as? CGFloat ?? 0)
    return CGSize(width: layout.size.width, height: layout.size.height)
}

extension NSAttributedString {
    private var all: [Key: Any] { length > 0 ? attributes(at: 0, effectiveRange: nil) : [:] }
    public func size() -> CGSize { measured(string, all) }
    public func draw(at point: CGPoint) { Kit_draw(string, all, CGRect(origin: point, size: .zero), true) }
    public func draw(in rect: CGRect) { Kit_draw(string, all, rect, false) }
    public func draw(with rect: CGRect, options: NSString.DrawingOptions = []) {
        var all = all
        if options.contains(.truncatesLastVisibleLine) { let style = NSMutableParagraphStyle(); style.lineBreakMode = .byTruncatingTail; all[.paragraphStyle] = style }
        Kit_draw(string, all, rect, false)
    }
}
extension NSString {
    public struct DrawingOptions: OptionSet, Sendable { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }
        public static let usesLineFragmentOrigin = Self(rawValue: 1), usesFontLeading = Self(rawValue: 2), truncatesLastVisibleLine = Self(rawValue: 32)
    }
    public func size(withAttributes attributes: [NSAttributedString.Key: Any]? = nil) -> CGSize { measured(self as String, attributes ?? [:]) }
    public func draw(at point: CGPoint, withAttributes attributes: [NSAttributedString.Key: Any]? = nil) { Kit_draw(self as String, attributes ?? [:], CGRect(origin: point, size: .zero), true) }
    public func draw(in rect: CGRect, withAttributes attributes: [NSAttributedString.Key: Any]? = nil) { Kit_draw(self as String, attributes ?? [:], rect, false) }
}
extension String {
    public func size(withAttributes attributes: [NSAttributedString.Key: Any]? = nil) -> CGSize { measured(self, attributes ?? [:]) }
    public func draw(at point: CGPoint, withAttributes attributes: [NSAttributedString.Key: Any]? = nil) { Kit_draw(self, attributes ?? [:], CGRect(origin: point, size: .zero), true) }
    public func draw(in rect: CGRect, withAttributes attributes: [NSAttributedString.Key: Any]? = nil) { Kit_draw(self, attributes ?? [:], rect, false) }
}
/// As with AppKit, called from code that says nothing of its actor: always on the main thread.
private func measured(_ text: String, _ attributes: [NSAttributedString.Key: Any]) -> CGSize {
    nonisolated(unsafe) let attributes = attributes
    return MainActor.assumeIsolated { measure(text, attributes) }
}
/// `draw` has another meaning in the extensions above.
private func Kit_draw(_ text: String, _ attributes: [NSAttributedString.Key: Any], _ rect: CGRect, _ isPoint: Bool) {
    nonisolated(unsafe) let attributes = attributes
    MainActor.assumeIsolated { draw(text, attributes, in: rect, isPoint: isPoint) }
}
