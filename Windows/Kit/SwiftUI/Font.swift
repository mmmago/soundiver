import Foundation
import SDPlatform

public struct Font: Hashable, Sendable {
    public enum TextStyle: Hashable, CaseIterable, Sendable { case largeTitle, title, title2, title3, headline, subheadline, body, callout, footnote, caption, caption2 }
    public enum Design: Hashable, Sendable { case `default`, monospaced, rounded, serif }
    public struct Weight: Hashable, Sendable { let css: Int32
        public static let ultraLight = Self(css: 100), thin = Self(css: 200), light = Self(css: 300), regular = Self(css: 400), medium = Self(css: 500), semibold = Self(css: 600), bold = Self(css: 700), heavy = Self(css: 800), black = Self(css: 900)
    }
    public struct Width: Hashable, Sendable { let percent: Int32; public static let compressed = Self(percent: 75), condensed = Self(percent: 87), standard = Self(percent: 100), expanded = Self(percent: 120)
        public init(_ value: CGFloat) { percent = Int32(100 + value * 60) }; init(percent: Int32) { self.percent = percent }
    }
    /// What is changed of a font, whichever it is.
    struct Changes: Hashable, Sendable {
        var weight: Weight?, isItalic = false, isMonospaced = false, hasTabularDigits = false, width: Width?
        func apply(to f: inout SDFont) {
            if let weight { f.weight = weight.css }
            if isItalic { f.italic = true }
            if isMonospaced { f.monospaced = true }
            if hasTabularDigits { f.tabularDigits = true }
            if let width { f.width = width.percent }
        }
    }
    private let size: Double, baseWeight: Int32, isMonospaced: Bool, digits: Bool
    private var changes = Changes()
    private init(size: Double, weight: Int32, isMonospaced: Bool, digits: Bool = false) { self.size = size; baseWeight = weight; self.isMonospaced = isMonospaced; self.digits = digits }
    public init(_ font: NSFont) { self.init(size: font.sd.size, weight: font.sd.weight, isMonospaced: font.sd.monospaced, digits: font.sd.tabularDigits) }
    public static func system(size: CGFloat, weight: Weight? = nil, design: Design? = nil) -> Font { Font(size: size, weight: weight?.css ?? 400, isMonospaced: design == .monospaced) }
    public static func system(_ style: TextStyle, design: Design? = nil, weight: Weight? = nil) -> Font {
        let (size, own): (Double, Int32) = switch style { case .largeTitle: (26, 400); case .title: (22, 400); case .title2: (17, 400); case .title3: (15, 400); case .headline: (13, 700); case .subheadline: (11, 400); case .body: (13, 400); case .callout: (12, 400); case .footnote, .caption: (10, 400); case .caption2: (10, 500) }
        return Font(size: size, weight: weight?.css ?? own, isMonospaced: design == .monospaced)
    }
    public static let largeTitle = system(.largeTitle), title = system(.title), title2 = system(.title2), title3 = system(.title3), headline = system(.headline), subheadline = system(.subheadline)
    public static let body = system(.body), callout = system(.callout), footnote = system(.footnote), caption = system(.caption), caption2 = system(.caption2)
    private func changed(_ change: (inout Changes) -> Void) -> Font { var new = self; change(&new.changes); return new }
    public func weight(_ weight: Weight) -> Font { changed { $0.weight = weight } }
    public func bold() -> Font { changed { $0.weight = .bold } }
    public func italic() -> Font { changed { $0.isItalic = true } }
    public func monospaced() -> Font { changed { $0.isMonospaced = true } }
    public func monospacedDigit() -> Font { changed { $0.hasTabularDigits = true } }
    public func width(_ width: Width) -> Font { changed { $0.width = width } }
    var sd: SDFont { var f = SDFont(size: size, weight: baseWeight, italic: false, monospaced: isMonospaced, tabularDigits: digits, width: 100); changes.apply(to: &f); return f }
}
extension EnvironmentValues {
    /// The font of the texts there, which depends on the size of the controls when none was chosen.
    var sdFont: SDFont { var f = (font ?? (controlSize == .small ? .system(size: 11) : controlSize == .mini ? .system(size: 9) : .body)).sd; fontChanges.apply(to: &f); return f }
}
struct FontChange: EnvironmentChange { let change: @Sendable (inout Font.Changes) -> Void, key: Int
    func change(_ env: inout EnvironmentValues) { change(&env.fontChanges) }
}
extension FontChange: Comparing { nonisolated func isSame(as other: Self) -> Bool { key == other.key } }
extension View {
    public func font(_ font: Font?) -> some View { environment(\.font, font) }
    public func bold(_ isActive: Bool = true) -> some View { fontWeight(isActive ? .bold : nil) }
    public func fontWeight(_ weight: Font.Weight?) -> some View { surrounded(FontChange(change: { $0.weight = weight }, key: Int(weight?.css ?? 0))) }
    public func italic(_ isActive: Bool = true) -> some View { surrounded(FontChange(change: { $0.isItalic = isActive }, key: isActive ? 1 : 2)) }
    public func monospaced(_ isActive: Bool = true) -> some View { surrounded(FontChange(change: { $0.isMonospaced = isActive }, key: isActive ? 3 : 4)) }
    public func monospacedDigit() -> some View { surrounded(FontChange(change: { $0.hasTabularDigits = true }, key: 5)) }
    public func fontWidth(_ width: Font.Width?) -> some View { surrounded(FontChange(change: { $0.width = width }, key: 1000 + Int(width?.percent ?? 0))) }
}
