import Foundation
import SDPlatform

public final class NSFont: NSObject, @unchecked Sendable {
    public struct Weight: RawRepresentable, Hashable, Sendable {
        public let rawValue: CGFloat
        public init(rawValue: CGFloat) { self.rawValue = rawValue }
        public init(_ value: CGFloat) { rawValue = value }
        public static let ultraLight = Weight(-0.8), thin = Weight(-0.6), light = Weight(-0.4), regular = Weight(0), medium = Weight(0.23), semibold = Weight(0.3), bold = Weight(0.4), heavy = Weight(0.56), black = Weight(0.62)
        var css: Int32 { switch rawValue { case ..<(-0.7): 100; case ..<(-0.5): 200; case ..<(-0.2): 300; case ..<0.1: 400; case ..<0.27: 500; case ..<0.35: 600; case ..<0.5: 700; case ..<0.6: 800; default: 900 } }
    }
    let sd: SDFont
    private lazy var metrics = sd_font_metrics(sd)

    init(sd: SDFont) { self.sd = sd }
    convenience init(size: CGFloat, weight: Weight, monospaced: Bool = false, digits: Bool = false) {
        self.init(sd: SDFont(size: Double(size), weight: weight.css, italic: false, monospaced: monospaced, tabularDigits: digits, width: 100))
    }

    public static var systemFontSize: CGFloat { 13 }
    public static var smallSystemFontSize: CGFloat { 11 }
    public static func systemFontSize(for size: NSControl.ControlSize) -> CGFloat { switch size { case .mini: 9; case .small: 11; default: 13 } }
    public static func systemFont(ofSize size: CGFloat, weight: Weight = .regular) -> NSFont { NSFont(size: size, weight: weight) }
    public static func boldSystemFont(ofSize size: CGFloat) -> NSFont { NSFont(size: size, weight: .bold) }
    public static func monospacedDigitSystemFont(ofSize size: CGFloat, weight: Weight) -> NSFont { NSFont(size: size, weight: weight, digits: true) }
    public static func monospacedSystemFont(ofSize size: CGFloat, weight: Weight) -> NSFont { NSFont(size: size, weight: weight, monospaced: true) }
    public static func menuFont(ofSize size: CGFloat) -> NSFont { NSFont(size: size > 0 ? size : 13, weight: .regular) }

    public enum TextStyle: Sendable { case largeTitle, title1, title2, title3, headline, subheadline, body, callout, footnote, caption1, caption2 }
    public static func preferredFont(forTextStyle style: TextStyle) -> NSFont {
        switch style {
        case .largeTitle: systemFont(ofSize: 26); case .title1: systemFont(ofSize: 22); case .title2: systemFont(ofSize: 17); case .title3: systemFont(ofSize: 15)
        case .headline: systemFont(ofSize: 13, weight: .bold); case .subheadline: systemFont(ofSize: 11); case .body: systemFont(ofSize: 13); case .callout: systemFont(ofSize: 12)
        case .footnote, .caption1: systemFont(ofSize: 10); case .caption2: systemFont(ofSize: 10, weight: .medium)
        }
    }

    public var pointSize: CGFloat { CGFloat(sd.size) }
    public var ascender: CGFloat { CGFloat(metrics.ascent) }
    public var descender: CGFloat { -CGFloat(metrics.descent) }
    public var capHeight: CGFloat { CGFloat(metrics.capHeight) }
    public var xHeight: CGFloat { CGFloat(metrics.xHeight) }
    public var leading: CGFloat { 0 }
    /// As high as a line: texts are laid out in that much.
    public var boundingRectForFont: CGRect { CGRect(x: 0, y: descender, width: pointSize, height: lineHeight) }
    var lineHeight: CGFloat { CGFloat(metrics.lineHeight) }
}

extension SDFont: @retroactive Hashable {
    public static func == (a: SDFont, b: SDFont) -> Bool {
        a.size == b.size && a.weight == b.weight && a.italic == b.italic && a.monospaced == b.monospaced && a.tabularDigits == b.tabularDigits && a.width == b.width
    }
    public func hash(into hasher: inout Hasher) { hasher.combine(size); hasher.combine(weight); hasher.combine(italic); hasher.combine(monospaced); hasher.combine(tabularDigits); hasher.combine(width) }
}
