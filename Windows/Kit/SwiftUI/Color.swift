import Foundation
import SDPlatform

public struct Color: Hashable, Sendable {
    public enum RGBColorSpace: Hashable, Sendable { case sRGB, sRGBLinear, displayP3 }
    let ns: NSColor
    private var alpha = 1.0
    public init(nsColor: NSColor) { ns = nsColor }
    public init(_ color: NSColor) { ns = color }
    public init(cgColor: CGColor) { ns = NSColor(sd: cgColor.sd) }
    public init(_ space: RGBColorSpace = .sRGB, red: Double, green: Double, blue: Double, opacity: Double = 1) { ns = NSColor(red: red, green: green, blue: blue, alpha: opacity) }
    public init(_ space: RGBColorSpace = .sRGB, white: Double, opacity: Double = 1) { ns = NSColor(white: white, alpha: opacity) }
    public init(hue: Double, saturation: Double, brightness: Double, opacity: Double = 1) { ns = NSColor(hue: hue, saturation: saturation, brightness: brightness, alpha: opacity) }
    func resolved(dark: Bool) -> SDColor { let c = ns.resolved(dark ? .dark : .light); return alpha == 1 ? c : c.faded(alpha) }
    public func opacity(_ opacity: Double) -> Color { var new = self; new.alpha *= opacity; return new }
    public func mix(with other: Color, by fraction: Double) -> Color { let a = self; return Color(nsColor: NSColor(name: nil) { NSColor(sd: a.resolved(dark: $0.isDark).mixed(other.resolved(dark: $0.isDark), fraction)) }) }
    public static func == (a: Color, b: Color) -> Bool { a.alpha == b.alpha && (a.ns === b.ns || a.ns.isEqual(b.ns)) }
    public func hash(into hasher: inout Hasher) { hasher.combine(ns.hash); hasher.combine(alpha) }

    public static let accentColor = Color(nsColor: .controlAccentColor), clear = Color(nsColor: .clear), black = Color(nsColor: .black), white = Color(nsColor: .white)
    public static let primary = Color(nsColor: .labelColor), secondary = Color(nsColor: .secondaryLabelColor), gray = Color(nsColor: .systemGray)
    public static let red = Color(nsColor: .systemRed), orange = Color(nsColor: .systemOrange), yellow = Color(nsColor: .systemYellow), green = Color(nsColor: .systemGreen), mint = Color(nsColor: .systemMint)
    public static let teal = Color(nsColor: .systemTeal), cyan = Color(nsColor: .systemCyan), blue = Color(nsColor: .systemBlue), indigo = Color(nsColor: .systemIndigo), purple = Color(nsColor: .systemPurple)
    public static let pink = Color(nsColor: .systemPink), brown = Color(nsColor: .systemBrown)
}
extension Color: LeafView {
    typealias Shown = ShapeBox
    func makeBox(_ host: HostView) -> ShapeBox { ShapeBox(host) }
    func update(_ box: ShapeBox, _ env: EnvironmentValues) { box.path = { var p = PathElements(); p.rect($0); return p }; box.isRect = true; box.fill = Fill(self); box.repaint() }
}

/// What a shape is filled with, or a text written in.
struct Fill: Sendable, Equatable {
    struct Stop: Sendable, Equatable { let color: Color, place: CGFloat }
    enum Kind: Sendable, Equatable { case color(Color), linear([Stop], UnitPoint, UnitPoint), radial([Stop], UnitPoint, CGFloat) }
    var kind: Kind
    init(_ color: Color) { kind = .color(color) }
    init(kind: Kind) { self.kind = kind }
    func faded(_ alpha: Double) -> Fill {
        switch kind {
        case .color(let c): Fill(c.opacity(alpha))
        case .linear(let stops, let a, let b): Fill(kind: .linear(stops.map { Stop(color: $0.color.opacity(alpha), place: $0.place) }, a, b))
        case .radial(let stops, let c, let r): Fill(kind: .radial(stops.map { Stop(color: $0.color.opacity(alpha), place: $0.place) }, c, r))
        }
    }
    var color: Color { switch kind { case .color(let c): c; case .linear(let s, _, _), .radial(let s, _, _): s.first?.color ?? .clear } }
    @MainActor var sd: SDColor { color.resolved(dark: NSAppearance.current.isDark) }
    @MainActor func fill(_ path: PathElements, evenOdd: Bool = false, in rect: CGRect, _ context: CGContext, alpha: Double = 1) {
        func colors(_ stops: [Stop]) -> [SDStop] { stops.map { SDStop(place: Float($0.place), color: $0.color.resolved(dark: NSAppearance.current.isDark).faded(alpha)) } }
        func point(_ u: UnitPoint) -> SDPoint { SDPoint(x: rect.minX + u.x * rect.width, y: rect.minY + u.y * rect.height) }
        switch kind {
        case .color: let c = sd.faded(alpha); if c.a > 0 { context.fill(path, evenOdd: evenOdd, color: c) }
        case .linear(let stops, let a, let b): let s = colors(stops); sd_fill_linear(context.sd, path.list, Int32(path.list.count), point(a), point(b), s, Int32(s.count))
        case .radial(let stops, let c, let r): let s = colors(stops); sd_fill_radial(context.sd, path.list, Int32(path.list.count), point(c), Double(r), s, Int32(s.count))
        }
    }
}

public protocol ShapeStyle: Sendable { func _fill(_ env: EnvironmentValues) -> _Fill }
/// `Fill`, as the protocol can show it.
public struct _Fill { let fill: Fill, isLevel: Bool; init(_ fill: Fill, isLevel: Bool = false) { self.fill = fill; self.isLevel = isLevel } }
extension Color: ShapeStyle { public func _fill(_ env: EnvironmentValues) -> _Fill { _Fill(Fill(self)) } }

extension ShapeStyle {
    func resolved(_ env: EnvironmentValues) -> Fill { _fill(env).fill }
    public func opacity(_ opacity: Double) -> some ShapeStyle { FadedStyle(base: self, alpha: opacity) }
}
struct FadedStyle<Base: ShapeStyle>: ShapeStyle { let base: Base, alpha: Double; func _fill(_ env: EnvironmentValues) -> _Fill { _Fill(base.resolved(env).faded(alpha)) } }

public struct HierarchicalShapeStyle: ShapeStyle, Equatable {
    let level: Int
    public static let primary = Self(level: 0), secondary = Self(level: 1), tertiary = Self(level: 2), quaternary = Self(level: 3), quinary = Self(level: 4)
    private static let colors: [Color] = [Color(nsColor: .labelColor), Color(nsColor: .secondaryLabelColor), Color(nsColor: .tertiaryLabelColor), Color(nsColor: .quaternaryLabelColor), Color(nsColor: .quinaryLabelColor)]
    public func _fill(_ env: EnvironmentValues) -> _Fill { _Fill(env.foregroundBase.map { $0.faded([1, 0.6, 0.35, 0.18, 0.09][level]) } ?? Fill(Self.colors[level]), isLevel: true) }
}
public struct TintShapeStyle: ShapeStyle { public init() {}; public func _fill(_ env: EnvironmentValues) -> _Fill { _Fill(env.tint ?? Fill(.accentColor)) } }
public struct SeparatorShapeStyle: ShapeStyle { public init() {}; public func _fill(_ env: EnvironmentValues) -> _Fill { _Fill(Fill(Color(nsColor: .separatorColor))) } }
public struct BackgroundStyle: ShapeStyle { public init() {}; public func _fill(_ env: EnvironmentValues) -> _Fill { _Fill(Fill(Color(nsColor: .windowBackgroundColor))) } }
public struct ForegroundStyle: ShapeStyle { public init() {}; public func _fill(_ env: EnvironmentValues) -> _Fill { _Fill(env.foreground ?? Fill(.primary)) } }
public struct SelectionShapeStyle: ShapeStyle { public init() {}; public func _fill(_ env: EnvironmentValues) -> _Fill { _Fill(env.tint ?? Fill(Color(nsColor: .selectedContentBackgroundColor))) } }
public struct FillShapeStyle: ShapeStyle { public init() {}; public func _fill(_ env: EnvironmentValues) -> _Fill { _Fill(Fill(Color(nsColor: .systemFill))) } }
/// Without what is behind it: nearly plain.
public struct Material: ShapeStyle {
    let light: Double, dark: Double
    public static let regular = Self(light: 0.95, dark: 0.17), thick = Self(light: 0.95, dark: 0.16), thin = Self(light: 0.95, dark: 0.2), ultraThin = Self(light: 0.96, dark: 0.22), ultraThick = Self(light: 0.95, dark: 0.15), bar = Self(light: 0.96, dark: 0.15)
    public func _fill(_ env: EnvironmentValues) -> _Fill { let (l, d) = (light, dark); return _Fill(Fill(Color(nsColor: NSColor(name: nil) { NSColor(white: $0.isDark ? d : l, alpha: 0.96) }))) }
}
public struct AnyShapeStyle: ShapeStyle { let base: any ShapeStyle; public init<S: ShapeStyle>(_ style: S) { base = style }; public func _fill(_ env: EnvironmentValues) -> _Fill { base._fill(env) } }
extension AnyShapeStyle: Comparing { func isSame(as other: Self) -> Bool { func check<S: ShapeStyle>(_ a: S) -> Bool { (other.base as? S).map { Same.of(a, $0) } ?? false }; return check(base) } }

public struct Gradient: Equatable, Sendable {
    public struct Stop: Equatable, Sendable { public var color: Color, location: CGFloat; public init(color: Color, location: CGFloat) { self.color = color; self.location = location } }
    public var stops: [Stop]
    public init(colors: [Color]) { stops = colors.enumerated().map { Stop(color: $1, location: colors.count > 1 ? CGFloat($0) / CGFloat(colors.count - 1) : 0) } }
    public init(stops: [Stop]) { self.stops = stops }
    var fills: [Fill.Stop] { stops.map { Fill.Stop(color: $0.color, place: $0.location) } }
}
public struct LinearGradient: ShapeStyle, View { let gradient: Gradient, start, end: UnitPoint
    public nonisolated init(gradient: Gradient, startPoint: UnitPoint, endPoint: UnitPoint) { self.gradient = gradient; start = startPoint; end = endPoint }
    public nonisolated init(colors: [Color], startPoint: UnitPoint, endPoint: UnitPoint) { self.init(gradient: Gradient(colors: colors), startPoint: startPoint, endPoint: endPoint) }
    public nonisolated init(stops: [Gradient.Stop], startPoint: UnitPoint, endPoint: UnitPoint) { self.init(gradient: Gradient(stops: stops), startPoint: startPoint, endPoint: endPoint) }
    public nonisolated func _fill(_ env: EnvironmentValues) -> _Fill { _Fill(Fill(kind: .linear(gradient.fills, start, end))) }
    public var body: some View { Rectangle().fill(self) }
}
public struct RadialGradient: ShapeStyle, View { let gradient: Gradient, center: UnitPoint, radius: CGFloat
    public nonisolated init(gradient: Gradient, center: UnitPoint, startRadius: CGFloat, endRadius: CGFloat) { self.gradient = gradient; self.center = center; radius = endRadius }
    public nonisolated init(colors: [Color], center: UnitPoint, startRadius: CGFloat, endRadius: CGFloat) { self.init(gradient: Gradient(colors: colors), center: center, startRadius: startRadius, endRadius: endRadius) }
    public nonisolated func _fill(_ env: EnvironmentValues) -> _Fill { _Fill(Fill(kind: .radial(gradient.fills, center, radius))) }
    public var body: some View { Rectangle().fill(self) }
}

extension ShapeStyle where Self == HierarchicalShapeStyle {
    public static var primary: Self { .init(level: 0) }
    public static var secondary: Self { .init(level: 1) }
    public static var tertiary: Self { .init(level: 2) }
    public static var quaternary: Self { .init(level: 3) }
    public static var quinary: Self { .init(level: 4) }
}
extension ShapeStyle where Self == TintShapeStyle { public static var tint: Self { .init() } }
extension ShapeStyle where Self == SeparatorShapeStyle { public static var separator: Self { .init() } }
extension ShapeStyle where Self == BackgroundStyle { public static var background: Self { .init() } }
extension ShapeStyle where Self == ForegroundStyle { public static var foreground: Self { .init() } }
extension ShapeStyle where Self == SelectionShapeStyle { public static var selection: Self { .init() } }
extension ShapeStyle where Self == FillShapeStyle { public static var fill: Self { .init() } }
extension ShapeStyle where Self == Material {
    public static var regularMaterial: Self { .regular }
    public static var thickMaterial: Self { .thick }
    public static var thinMaterial: Self { .thin }
    public static var ultraThinMaterial: Self { .ultraThin }
    public static var bar: Self { .init(light: 0.96, dark: 0.15) }
}
extension ShapeStyle where Self == Color {
    public static var accentColor: Color { Color.accentColor }
    public static var clear: Color { Color(nsColor: .clear) }
    public static var black: Color { Color(nsColor: .black) }
    public static var white: Color { Color(nsColor: .white) }
    public static var gray: Color { Color(nsColor: .systemGray) }
    public static var red: Color { Color(nsColor: .systemRed) }
    public static var orange: Color { Color(nsColor: .systemOrange) }
    public static var yellow: Color { Color(nsColor: .systemYellow) }
    public static var green: Color { Color(nsColor: .systemGreen) }
    public static var mint: Color { Color(nsColor: .systemMint) }
    public static var teal: Color { Color(nsColor: .systemTeal) }
    public static var cyan: Color { Color(nsColor: .systemCyan) }
    public static var blue: Color { Color(nsColor: .systemBlue) }
    public static var indigo: Color { Color(nsColor: .systemIndigo) }
    public static var purple: Color { Color(nsColor: .systemPurple) }
    public static var pink: Color { Color(nsColor: .systemPink) }
    public static var brown: Color { Color(nsColor: .systemBrown) }
}

extension EnvironmentKeys { struct Base: EnvironmentKey { static var defaultValue: Fill? { nil } } }
extension EnvironmentValues {
    /// The color that `.secondary` and the like are paler ones of, when it isn't the usual one.
    var foregroundBase: Fill? { get { self[EnvironmentKeys.Base.self] } set { self[EnvironmentKeys.Base.self] = newValue } }
}
struct ForegroundChange<S: ShapeStyle>: EnvironmentChange {
    let style: S
    func change(_ env: inout EnvironmentValues) {
        let new = style._fill(env)
        env.foreground = new.fill
        if !new.isLevel { env.foregroundBase = new.fill }
    }
}
struct TintChange: EnvironmentChange { let fill: Fill?; func change(_ env: inout EnvironmentValues) { env.tint = fill } }
struct StyledTintChange<S: ShapeStyle>: EnvironmentChange { let style: S; func change(_ env: inout EnvironmentValues) { env.tint = style.resolved(env) } }
extension View {
    public func foregroundStyle<S: ShapeStyle>(_ style: S) -> some View { surrounded(ForegroundChange(style: style)) }
    public func foregroundColor(_ color: Color?) -> some View { surrounded(ForegroundChange(style: color ?? .primary)) }
    public func tint(_ color: Color?) -> some View { surrounded(TintChange(fill: color.map { Fill($0) })) }
    @_disfavoredOverload public func tint<S: ShapeStyle>(_ style: S) -> some View { surrounded(StyledTintChange(style: style)) }
}
