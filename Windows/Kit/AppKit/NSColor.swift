import Foundation
import SDPlatform

public final class NSColorSpace: @unchecked Sendable {
    public static let sRGB = NSColorSpace(), deviceRGB = NSColorSpace(), genericRGB = NSColorSpace(), displayP3 = NSColorSpace(), extendedSRGB = NSColorSpace()
    public var cgColorSpace: CGColorSpace? { CGColorSpace(name: CGColorSpace.sRGB) }
}

public final class NSAppearance: @unchecked Sendable, Equatable {
    public struct Name: RawRepresentable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public static let aqua = Name(rawValue: "aqua"), darkAqua = Name(rawValue: "darkAqua")
    }
    public let name: Name
    var isDark: Bool { name == .darkAqua }
    static let light = NSAppearance(name: .aqua), dark = NSAppearance(name: .darkAqua)

    private init(name: Name) { self.name = name }
    public convenience init?(named name: Name) { self.init(name: name) }
    public func bestMatch(from names: [Name]) -> Name? { names.contains(name) ? name : names.first }
    public static func == (a: NSAppearance, b: NSAppearance) -> Bool { a.name == b.name }

    /// What colors are read with; each thread has its own.
    static var current: NSAppearance {
        get { Thread.current.threadDictionary["SDAppearance"] as? NSAppearance ?? .dark }
        set { Thread.current.threadDictionary["SDAppearance"] = newValue }
    }
    public static func currentDrawing() -> NSAppearance { current }
    public func performAsCurrentDrawingAppearance(_ body: () -> Void) {
        let former = Self.current
        Self.current = self
        body()
        Self.current = former
    }
}

public final class NSColor: NSObject, @unchecked Sendable {
    private enum Value { case fixed(SDColor), dynamic(@Sendable (NSAppearance) -> NSColor) }
    private let value: Value

    init(sd: SDColor) { value = .fixed(sd) }
    public init(name: String?, dynamicProvider: @escaping @Sendable (NSAppearance) -> NSColor) { value = .dynamic(dynamicProvider) }
    public convenience init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) { self.init(sd: SDColor(r: Float(red), g: Float(green), b: Float(blue), a: Float(alpha))) }
    public convenience init(srgbRed red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) { self.init(red: red, green: green, blue: blue, alpha: alpha) }
    public convenience init(white: CGFloat, alpha: CGFloat) { self.init(red: white, green: white, blue: white, alpha: alpha) }
    public convenience init?(cgColor: CGColor) { self.init(sd: cgColor.sd) }
    public convenience init(_ color: Color) { self.init(name: nil) { appearance in NSColor(sd: color.resolved(dark: appearance.isDark)) } }
    public convenience init(hue: CGFloat, saturation: CGFloat, brightness: CGFloat, alpha: CGFloat) {
        let h = (hue - hue.rounded(.down)) * 6, i = Int(h), f = h - CGFloat(i)
        let p = brightness * (1 - saturation), q = brightness * (1 - saturation * f), t = brightness * (1 - saturation * (1 - f))
        let (r, g, b) = switch i { case 0: (brightness, t, p); case 1: (q, brightness, p); case 2: (p, brightness, t); case 3: (p, q, brightness); case 4: (t, p, brightness); default: (brightness, p, q) }
        self.init(red: r, green: g, blue: b, alpha: alpha)
    }

    /// `depth` is only there for a color that would give itself.
    func resolved(_ appearance: NSAppearance = .current) -> SDColor {
        switch value {
        case .fixed(let color): color
        case .dynamic(let provider): provider(appearance).resolved(appearance)
        }
    }

    public var cgColor: CGColor { let c = resolved(); return CGColor(red: CGFloat(c.r), green: CGFloat(c.g), blue: CGFloat(c.b), alpha: CGFloat(c.a)) }
    public func usingColorSpace(_ space: NSColorSpace) -> NSColor? { NSColor(sd: resolved()) }
    public var redComponent: CGFloat { CGFloat(resolved().r) }
    public var greenComponent: CGFloat { CGFloat(resolved().g) }
    public var blueComponent: CGFloat { CGFloat(resolved().b) }
    public var alphaComponent: CGFloat { CGFloat(resolved().a) }
    public var hueComponent: CGFloat { hsb.0 }
    public var saturationComponent: CGFloat { hsb.1 }
    public var brightnessComponent: CGFloat { hsb.2 }
    private var hsb: (CGFloat, CGFloat, CGFloat) {
        let c = resolved(), (r, g, b) = (CGFloat(c.r), CGFloat(c.g), CGFloat(c.b))
        let high = max(r, g, b), low = min(r, g, b), d = high - low
        guard d > 0 else { return (0, 0, high) }
        var h = high == r ? (g - b) / d : high == g ? (b - r) / d + 2 : (r - g) / d + 4
        if h < 0 { h += 6 }
        return (h / 6, d / high, high)
    }
    public func getRed(_ r: UnsafeMutablePointer<CGFloat>?, green: UnsafeMutablePointer<CGFloat>?, blue: UnsafeMutablePointer<CGFloat>?, alpha: UnsafeMutablePointer<CGFloat>?) {
        r?.pointee = redComponent; green?.pointee = greenComponent; blue?.pointee = blueComponent; alpha?.pointee = alphaComponent
    }
    public func getHue(_ h: UnsafeMutablePointer<CGFloat>?, saturation: UnsafeMutablePointer<CGFloat>?, brightness: UnsafeMutablePointer<CGFloat>?, alpha: UnsafeMutablePointer<CGFloat>?) {
        h?.pointee = hsb.0; saturation?.pointee = hsb.1; brightness?.pointee = hsb.2; alpha?.pointee = alphaComponent
    }

    private func map(_ change: @escaping @Sendable (SDColor, NSAppearance) -> SDColor) -> NSColor {
        if case .fixed(let color) = value { return NSColor(sd: change(color, .current)) }
        return NSColor(name: nil) { NSColor(sd: change(self.resolved($0), $0)) }
    }
    public func withAlphaComponent(_ alpha: CGFloat) -> NSColor { map { c, _ in SDColor(r: c.r, g: c.g, b: c.b, a: Float(alpha)) } }
    public func blended(withFraction fraction: CGFloat, of other: NSColor) -> NSColor? { map { c, appearance in c.mixed(other.resolved(appearance), Double(fraction)) } }

    // As with AppKit, called from code that says nothing of its actor: always on the main thread.
    public func set() { setFill(); setStroke() }
    public func setFill() { MainActor.assumeIsolated { NSGraphicsContext.current?.cgContext.setFillColor(cgColor) } }
    public func setStroke() { MainActor.assumeIsolated { NSGraphicsContext.current?.cgContext.setStrokeColor(cgColor) } }

    public override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? NSColor else { return false }
        if self === other { return true }
        return SDColor.same(resolved(.light), other.resolved(.light)) && SDColor.same(resolved(.dark), other.resolved(.dark))
    }
    public override var hash: Int { let c = resolved(.dark); return Int(c.r * 255) << 16 | Int(c.g * 255) << 8 | Int(c.b * 255) }

    // MARK: macOS's

    private static func pair(_ light: UInt32, _ dark: UInt32) -> NSColor {
        @Sendable func color(_ hex: UInt32) -> SDColor { SDColor(r: Float(hex >> 16 & 0xFF) / 255, g: Float(hex >> 8 & 0xFF) / 255, b: Float(hex & 0xFF) / 255, a: 1) }
        return NSColor(name: nil) { NSColor(sd: color($0.isDark ? dark : light)) }
    }
    private static func ink(_ light: CGFloat, _ dark: CGFloat) -> NSColor { NSColor(name: nil) { $0.isDark ? NSColor(white: 1, alpha: dark) : NSColor(white: 0, alpha: light) } }

    public static let black = NSColor(white: 0, alpha: 1), white = NSColor(white: 1, alpha: 1), clear = NSColor(white: 0, alpha: 0), gray = NSColor(white: 0.5, alpha: 1)
    public static let darkGray = NSColor(white: 1 / 3, alpha: 1), lightGray = NSColor(white: 2 / 3, alpha: 1)
    public static let red = NSColor(red: 1, green: 0, blue: 0, alpha: 1), green = NSColor(red: 0, green: 1, blue: 0, alpha: 1), blue = NSColor(red: 0, green: 0, blue: 1, alpha: 1)
    public static let yellow = NSColor(red: 1, green: 1, blue: 0, alpha: 1), orange = NSColor(red: 1, green: 0.5, blue: 0, alpha: 1), purple = NSColor(red: 0.5, green: 0, blue: 0.5, alpha: 1)
    public static let labelColor = ink(0.85, 0.85), secondaryLabelColor = ink(0.5, 0.55), tertiaryLabelColor = ink(0.26, 0.25), quaternaryLabelColor = ink(0.1, 0.1), quinaryLabelColor = ink(0.05, 0.05)
    public static let textColor = labelColor, controlTextColor = labelColor, headerTextColor = labelColor, placeholderTextColor = tertiaryLabelColor, disabledControlTextColor = tertiaryLabelColor
    public static let separatorColor = ink(0.1, 0.1), gridColor = ink(0.1, 0.1)
    public static let systemFill = ink(0.1, 0.1), secondarySystemFill = ink(0.08, 0.08), tertiarySystemFill = ink(0.05, 0.05), quaternarySystemFill = ink(0.03, 0.03)
    public static let windowBackgroundColor = pair(0xECECEC, 0x282828), underPageBackgroundColor = pair(0x969696, 0x282828)
    public static let textBackgroundColor = pair(0xFFFFFF, 0x1E1E1E), controlBackgroundColor = pair(0xFFFFFF, 0x1E1E1E), controlColor = ink(0.06, 0.25)
    public static let selectedContentBackgroundColor = pair(0x0064E1, 0x0059D1), unemphasizedSelectedContentBackgroundColor = pair(0xDCDCDC, 0x464646)
    public static let selectedTextBackgroundColor = pair(0xB3D7FF, 0x3F638B), selectedControlColor = pair(0xB3D7FF, 0x3F638B)
    public static let alternateSelectedControlTextColor = white, selectedMenuItemTextColor = white
    public static let controlAccentColor = pair(0x007AFF, 0x0A84FF), linkColor = pair(0x0068DA, 0x419CFF), keyboardFocusIndicatorColor = controlAccentColor.withAlphaComponent(0.6)
    public static let alternatingContentBackgroundColors = [controlBackgroundColor, NSColor(name: nil) { $0.isDark ? NSColor(white: 1, alpha: 0.05) : NSColor(white: 0, alpha: 0.035) }]
    public static let systemRed = pair(0xFF3B30, 0xFF453A), systemOrange = pair(0xFF9500, 0xFF9F0A), systemYellow = pair(0xFFCC00, 0xFFD60A), systemGreen = pair(0x28CD41, 0x32D74B)
    public static let systemBlue = pair(0x007AFF, 0x0A84FF), systemPurple = pair(0xAF52DE, 0xBF5AF2), systemPink = pair(0xFF2D55, 0xFF375F), systemTeal = pair(0x59ADC4, 0x6AC4DC)
    public static let systemIndigo = pair(0x5856D6, 0x5E5CE6), systemBrown = pair(0xA2845E, 0xAC8E68), systemMint = pair(0x00C7BE, 0x66D4CF), systemCyan = pair(0x55BEF0, 0x5AC8F5), systemGray = pair(0x8E8E93, 0x98989D)
}
