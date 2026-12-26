import Foundation
import SDPlatform

/// A text of the app: `**bold**`, `*italic*`, `[links](…)` and `^[3 sound](inflect: true)` are read in it, not in what it's given.
public struct LocalizedStringKey: Equatable, Sendable, ExpressibleByStringInterpolation {
    var text: String, values: [Text]
    public init(_ value: String) { text = value; values = [] }
    public init(stringLiteral value: String) { self.init(value) }
    public init(stringInterpolation i: StringInterpolation) { text = i.text; values = i.values }
    public struct StringInterpolation: StringInterpolationProtocol, Sendable {
        var text = "", values: [Text] = []
        public init(literalCapacity: Int, interpolationCount: Int) {}
        public mutating func appendLiteral(_ literal: String) { text += literal }
        private mutating func add(_ value: Text) { text.unicodeScalars.append(UnicodeScalar(0xE000 + UInt32(values.count))!); values.append(value) }
        public mutating func appendInterpolation(_ value: String) { add(Text(verbatim: value)) }
        public mutating func appendInterpolation(_ value: Substring) { add(Text(verbatim: String(value))) }
        public mutating func appendInterpolation(_ value: Text) { add(value) }
        public mutating func appendInterpolation<T: BinaryInteger>(_ value: T) { add(Text(verbatim: Int(value).formatted())) }
        public mutating func appendInterpolation(_ value: Double) { add(Text(verbatim: "\(value)")) }
        public mutating func appendInterpolation<F: FormatStyle>(_ value: F.FormatInput, format: F) where F.FormatInput: Equatable, F.FormatOutput == String { add(Text(verbatim: format.format(value))) }
        public mutating func appendInterpolation<T: CVarArg>(_ value: T, specifier: String) { add(Text(verbatim: String(format: specifier, value))) }
        @_disfavoredOverload public mutating func appendInterpolation<T>(_ value: T) { add(Text(verbatim: "\(value)")) }
    }

    /// Its pieces, each with its style.
    var pieces: [Text.Piece] {
        guard text.contains(where: { "*[`_\\".contains($0) }) || !values.isEmpty else { return [Text.Piece(text: text)] }
        var out: [Text.Piece] = [], style = Text.Style(), run = ""
        let characters = Array(text)
        var i = 0
        func flush() { if !run.isEmpty { out.append(Text.Piece(text: run, style: style)); run = "" } }
        func has(_ mark: String) -> Bool { i + mark.count <= characters.count && String(characters[i..<i + mark.count]) == mark }
        func bracket() -> (inside: String, target: String, end: Int)? {
            var j = i + 1, depth = 1
            while j < characters.count { if characters[j] == "[" { depth += 1 } else if characters[j] == "]" { depth -= 1; if depth == 0 { break } }; j += 1 }
            guard j + 1 < characters.count, characters[j + 1] == "(", let close = characters[(j + 1)...].firstIndex(of: ")") else { return nil }
            return (String(characters[(i + 1)..<j]), String(characters[(j + 2)..<close]), close + 1)
        }
        while i < characters.count {
            let c = characters[i]
            if c == "\\", i + 1 < characters.count, "*[]_`\\".contains(characters[i + 1]) { run.append(characters[i + 1]); i += 2; continue }
            if has("**") { flush(); style.changes.weight = style.changes.weight == nil ? .bold : nil; i += 2; continue }
            if c == "*", characters[(i + 1)...].contains("*") || style.changes.isItalic { flush(); style.changes.isItalic.toggle(); i += 1; continue }
            if c == "`" { flush(); style.changes.isMonospaced.toggle(); i += 1; continue }
            if c == "^", i + 1 < characters.count, characters[i + 1] == "[" {
                i += 1
                if let found = bracket() { flush(); let inner = LocalizedStringKey(text: found.inside, values: values).pieces; out += Self.inflected(inner, style); i = found.end; continue }
                run.append("^"); continue
            }
            if c == "[", let found = bracket(), let url = URL(string: resolvedPlain(found.target)) { flush(); var linked = style; linked.link = url; out += LocalizedStringKey(text: found.inside, values: values).pieces.map { Text.Piece(text: $0.text, style: linked) }; i = found.end; continue }
            if let v = c.unicodeScalars.first?.value, v >= 0xE000, Int(v) - 0xE000 < values.count { flush(); out += values[Int(v) - 0xE000].pieces.map { var p = $0; p.style.add(under: style); return p }; i += 1; continue }
            run.append(c); i += 1
        }
        flush()
        return out
    }
    private init(text: String, values: [Text]) { self.text = text; self.values = values }
    private func resolvedPlain(_ text: String) -> String { text.map { c in if let v = c.unicodeScalars.first?.value, v >= 0xE000, Int(v) - 0xE000 < values.count { return values[Int(v) - 0xE000].plain }; return String(c) }.joined() }

    /// The last word takes an "s" when the number isn't one.
    private static func inflected(_ pieces: [Text.Piece], _ style: Text.Style) -> [Text.Piece] {
        let whole = pieces.map(\.text).joined(), digits = whole.prefix { $0.isNumber || $0.isWhitespace || ",.'’\u{202F}\u{A0}".contains($0) }.filter(\.isNumber)
        var pieces = pieces.map { var p = $0; p.style.add(under: style); return p }
        guard digits != "1", let last = pieces.indices.last, let end = pieces[last].text.last, end.isLetter else { return pieces }
        let text = pieces[last].text
        pieces[last].text = if text.hasSuffix("y"), let before = text.dropLast().last, !"aeiou".contains(before) { text.dropLast() + "ies" } else if ["s", "x", "ch", "sh"].contains(where: text.hasSuffix) { text + "es" } else { text + "s" }
        return pieces
    }
}

public struct Text: Equatable, Sendable {
    public enum TruncationMode: Hashable, Sendable { case head, tail, middle; var sd: Int32 { switch self { case .tail: 1; case .middle: 2; case .head: 3 } } }
    public enum Case: Sendable { case uppercase, lowercase }
    struct Style: Equatable, Sendable {
        var font: Font?, changes = Font.Changes(), color: AnyShapeStyle?, isUnderlined = false, link: URL?, kern: CGFloat = 0
        static func == (a: Style, b: Style) -> Bool { a.font == b.font && a.changes == b.changes && a.isUnderlined == b.isUnderlined && a.link == b.link && a.kern == b.kern && (a.color == nil) == (b.color == nil) && (a.color == nil || a.color!.isSame(as: b.color!)) }
        /// Its own first, what isn't set as the text it's in.
        mutating func add(under o: Style) { font = font ?? o.font; changes.weight = changes.weight ?? o.changes.weight; if o.changes.isItalic { changes.isItalic = true }; if o.changes.isMonospaced { changes.isMonospaced = true }; if o.changes.hasTabularDigits { changes.hasTabularDigits = true }; color = color ?? o.color; if o.isUnderlined { isUnderlined = true }; link = link ?? o.link }
    }
    struct Piece: Equatable, Sendable { var text: String, style = Style(), symbol: String? = nil }
    var pieces: [Piece]
    init(pieces: [Piece]) { self.pieces = pieces }
    public init(_ key: LocalizedStringKey) { pieces = key.pieces }
    public init(_ key: LocalizedStringKey, tableName: String? = nil, bundle: Bundle?, comment: StaticString? = nil) { pieces = key.pieces }
    @_disfavoredOverload public init<S: StringProtocol>(_ content: S) { pieces = [Piece(text: String(content))] }
    public init(verbatim content: String) { pieces = [Piece(text: content)] }
    public init<F: FormatStyle>(_ value: F.FormatInput, format: F) where F.FormatInput: Equatable, F.FormatOutput == String { self.init(verbatim: format.format(value)) }
    @_disfavoredOverload public init(_ text: AttributedString) {
        pieces = text.runs.map { run in
            var piece = Piece(text: String(text[run.range].characters))
            if let look = run[InlineLook.self] {
                if look.isBold { piece.style.changes.weight = .bold }
                piece.style.changes.isItalic = look.isItalic
                piece.style.changes.isMonospaced = look.isCode
                piece.style.link = look.link
            }
            return piece
        }
    }
    public init(_ image: Image) { pieces = [Piece(text: "\u{FFFC}", symbol: image.symbolName)] }

    var plain: String { pieces.map(\.text).joined() }
    private func styled(_ change: (inout Style) -> Void) -> Text { Text(pieces: pieces.map { var p = $0; change(&p.style); return p }) }
    public func font(_ font: Font?) -> Text { styled { $0.font = $0.font ?? font } }
    public func bold(_ isActive: Bool = true) -> Text { styled { if isActive { $0.changes.weight = .bold } } }
    public func fontWeight(_ weight: Font.Weight?) -> Text { styled { $0.changes.weight = weight } }
    public func italic(_ isActive: Bool = true) -> Text { styled { if isActive { $0.changes.isItalic = true } } }
    public func monospaced(_ isActive: Bool = true) -> Text { styled { if isActive { $0.changes.isMonospaced = true } } }
    public func monospacedDigit() -> Text { styled { $0.changes.hasTabularDigits = true } }
    public func underline(_ isActive: Bool = true) -> Text { styled { $0.isUnderlined = isActive } }
    public func kerning(_ kern: CGFloat) -> Text { styled { $0.kern = kern } }
    public func tracking(_ kern: CGFloat) -> Text { styled { $0.kern = kern } }
    public func foregroundStyle<S: ShapeStyle>(_ style: S) -> Text { styled { $0.color = $0.color ?? AnyShapeStyle(style) } }
    public func foregroundColor(_ color: Color?) -> Text { styled { $0.color = $0.color ?? color.map { AnyShapeStyle($0) } } }
    public static func + (a: Text, b: Text) -> Text { Text(pieces: a.pieces + b.pieces) }
}
extension Text: LeafView {
    typealias Shown = TextBox
    func makeBox(_ host: HostView) -> TextBox { TextBox(host) }
    func update(_ box: TextBox, _ env: EnvironmentValues) { box.set(self, env) }
}

final class TextBox: Box {
    private var text = "", runs: [(start: Int32, count: Int32, style: Text.Style)] = []
    private var font = NSFont.systemFont(ofSize: 13).sd, fill = Fill(.primary), env = EnvironmentValues()
    private var lines: Int?, truncation: Text.TruncationMode = .tail, alignment = TextAlignment.leading, isStyled = false, scale: CGFloat = 1
    private var laidOut: [(width: CGFloat, layout: TextLayout)] = []
    private var shown: TextLayout?
    override var words: String { text }
    /// Smaller and paler, under the first text of a label in a form.
    private var isSubtitle = false, source: Text?
    override func subtitle(_ on: Bool) { guard on != isSubtitle else { return }; isSubtitle = on; if let source { set(source, env) } }

    func set(_ new: Text, _ env: EnvironmentValues) {
        source = new
        let translated = new.pieces.map { KeyNames.translated($0.text) }, plain = translated.joined()
        var font = env.sdFont
        if isSubtitle, env.font == nil { font.size = 11 }
        let new = Text(pieces: zip(new.pieces, translated).map { var p = $0; p.text = $1; return p })
        var place: Int32 = 0
        let runs = new.pieces.map { piece in defer { place += Int32(piece.text.utf16.count) }; return (start: place, count: Int32(piece.text.utf16.count), style: piece.style) }
        let isStyled = runs.contains { $0.style != Text.Style() }
        let changed = plain != text || font != self.font || env.lineLimit != lines || env.truncationMode != truncation || env.multilineTextAlignment != alignment || isStyled || self.isStyled || env.minimumScaleFactor != scale
        self.env = env
        fill = env.foreground ?? env.foregroundBase ?? Fill(isSubtitle ? .secondary : .primary)
        if changed {
            (text, self.runs, self.font, lines, truncation, alignment, self.isStyled, scale) = (plain, runs, font, env.lineLimit, env.truncationMode, env.multilineTextAlignment, isStyled, env.minimumScaleFactor)
            laidOut = []; shown = nil
            invalidate()
        }
        repaint()
    }

    private func layout(_ width: CGFloat?) -> TextLayout {
        let width = width ?? .infinity
        if let known = laidOut.first(where: { $0.width == width }) { return known.layout }
        let align: Int32 = switch alignment { case .leading: 0; case .center: 1; case .trailing: 2 }
        let new: TextLayout = if isStyled {
            TextLayout(text, font: font, width: width, lines: lines ?? 0, truncation: lines == nil ? 0 : truncation.sd, alignment: align) { sd in
                for run in self.runs where run.style != Text.Style() {
                    var f = run.style.font?.sd ?? self.font
                    if run.style.font != nil { self.env.fontChanges.apply(to: &f) }
                    run.style.changes.apply(to: &f)
                    sd_text_set_font(sd, run.start, run.count, f)
                    if run.style.isUnderlined { sd_text_set_underline(sd, run.start, run.count) }
                    if run.style.kern != 0 { sd_text_set_kern(sd, run.start, run.count, Double(run.style.kern)) }
                }
            }
        } else { TextCache.layout(text, font: font, width: width, lines: lines ?? 0, truncation: lines == nil ? 0 : truncation.sd, alignment: align) }
        if laidOut.count > 5 { laidOut.removeFirst() }
        laidOut.append((width, new))
        return new
    }
    private func size(_ layout: TextLayout) -> CGSize { CGSize(width: layout.size.width.rounded(.up), height: layout.size.height.rounded(.up)) }
    /// As wide as it needs, when there's that much.
    private func layout(for p: Proposal) -> TextLayout {
        let ideal = layout(nil)
        guard let width = p.width, width < size(ideal).width else { return ideal }
        return layout(max(0, width))
    }
    override func measure(_ p: Proposal) -> CGSize {
        let new = size(layout(for: p))
        return CGSize(width: p.width.map { min(new.width, max($0, 0)) } ?? new.width, height: new.height)
    }
    override func arrange(_ p: Proposal) { shown = layout(for: p) }
    override func baseline(last: Bool) -> CGFloat? { (shown ?? layout(nil)).size.baselineOf(last) }
    override func baseline(last: Bool, at p: Proposal) -> CGFloat? { layout(for: p).size.baselineOf(last) }

    override func paint(in context: CGContext) {
        guard let shown else { return }
        if isStyled {
            for run in runs { if let color = run.style.link != nil ? Fill(Color(nsColor: .linkColor)) : run.style.color?.resolved(env) { sd_text_set_color(shown.sd, run.start, run.count, color.sd) } }
        }
        // A text of several lines laid out wider than it is keeps its alignment.
        let slack = shown.size.width < Double(size.width) && alignment != .leading ? (Double(size.width) - shown.size.width) * (alignment == .center ? 0.5 : 1) : 0
        sd_text_draw(context.sd, shown.sd, laidOut.first { $0.layout === shown }?.width.isFinite == true ? 0 : slack, 0, fill.sd)
    }
    override func shows(_ p: CGPoint) -> Bool { bounds.contains(p) }
    private func link(at p: CGPoint) -> URL? { guard isStyled, let shown else { return nil }; let i = sd_text_index(shown.sd, p.x, p.y); return runs.first { $0.style.link != nil && i >= $0.start && i < $0.start + $0.count }?.style.link }
    override func recognizers(at p: CGPoint) -> [Recognizer] { link(at: p).map { url in [TapRecognizer(self, count: 1) { _ in NSWorkspace.shared.open(url) }] } ?? [] }
    override func cursor(at p: CGPoint) -> NSCursor? { isLink(at: p) ? .pointingHand : nil }
    var hasLink: Bool { runs.contains { $0.style.link != nil } }
    func isLink(at p: CGPoint) -> Bool { link(at: p) != nil }
    override func menuItems() -> [NSMenuItem] { let item = NSMenuItem(title: text, action: nil, keyEquivalent: ""); item.isEnabled = false; return [item] }
}
extension SDTextSize { func baselineOf(_ last: Bool) -> CGFloat { CGFloat(last ? lastBaseline : baseline) } }

extension View {
    public func lineLimit(_ number: Int?) -> some View { environment(\.lineLimit, number) }
    public func lineLimit(_ limit: ClosedRange<Int>) -> some View { environment(\.lineLimit, limit.upperBound) }
    public func lineLimit(_ limit: Int, reservesSpace: Bool) -> some View { environment(\.lineLimit, limit) }
    public func truncationMode(_ mode: Text.TruncationMode) -> some View { environment(\.truncationMode, mode) }
    public func multilineTextAlignment(_ alignment: TextAlignment) -> some View { environment(\.multilineTextAlignment, alignment) }
    public func minimumScaleFactor(_ factor: CGFloat) -> some View { environment(\.minimumScaleFactor, factor) }
    public func lineSpacing(_ spacing: CGFloat) -> some View { environment(\.lineSpacing, spacing) }
    public func textSelection<S>(_ selectability: S) -> some View where S: TextSelectability { self }
}
public protocol TextSelectability { static var allowsSelection: Bool { get } }
public struct EnabledTextSelectability: TextSelectability { public static let allowsSelection = true }
public struct DisabledTextSelectability: TextSelectability { public static let allowsSelection = false }
extension TextSelectability where Self == EnabledTextSelectability { public static var enabled: Self { .init() } }
extension TextSelectability where Self == DisabledTextSelectability { public static var disabled: Self { .init() } }
