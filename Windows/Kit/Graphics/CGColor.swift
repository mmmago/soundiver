import Foundation
import SDPlatform

public enum CGColorSpaceModel: Int32, Sendable { case monochrome, rgb }
public final class CGColorSpace: @unchecked Sendable, Hashable {
    public static let sRGB = "sRGB", displayP3 = "displayP3", linearSRGB = "linearSRGB", genericGrayGamma2_2 = "gray"
    public let isGray: Bool
    public init?(name: String) { isGray = name == Self.genericGrayGamma2_2 }
    init(isGray: Bool) { self.isGray = isGray }
    public var model: CGColorSpaceModel { isGray ? .monochrome : .rgb }
    public static func == (a: CGColorSpace, b: CGColorSpace) -> Bool { a.isGray == b.isGray }
    public func hash(into hasher: inout Hasher) { hasher.combine(isGray) }
}

public func CGColorSpaceCreateDeviceRGB() -> CGColorSpace { CGColorSpace(isGray: false) }
public func CGColorSpaceCreateDeviceGray() -> CGColorSpace { CGColorSpace(isGray: true) }

public final class CGColor: @unchecked Sendable, Hashable {
    public let components: [CGFloat]?
    public let alpha: CGFloat
    let sd: SDColor

    public static let black = CGColor(gray: 0, alpha: 1), white = CGColor(gray: 1, alpha: 1), clear = CGColor(gray: 0, alpha: 0)

    public init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        components = [red, green, blue, alpha]
        self.alpha = alpha
        sd = SDColor(r: Float(red), g: Float(green), b: Float(blue), a: Float(alpha))
    }
    public convenience init(srgbRed red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) { self.init(red: red, green: green, blue: blue, alpha: alpha) }
    public convenience init(gray: CGFloat, alpha: CGFloat) { self.init(red: gray, green: gray, blue: gray, alpha: alpha) }
    public convenience init?(colorSpace: CGColorSpace, components: UnsafePointer<CGFloat>) {
        if colorSpace.isGray { self.init(gray: components[0], alpha: components[1]) } else {
            self.init(red: components[0], green: components[1], blue: components[2], alpha: components[3])
        }
    }
    public func copy(alpha: CGFloat) -> CGColor? { CGColor(red: CGFloat(sd.r), green: CGFloat(sd.g), blue: CGFloat(sd.b), alpha: alpha) }
    public static func == (a: CGColor, b: CGColor) -> Bool { a === b || a.components == b.components }
    public func hash(into hasher: inout Hasher) { hasher.combine(components) }
}

extension SDColor {
    static let clear = SDColor(r: 0, g: 0, b: 0, a: 0)
    func faded(_ alpha: Double) -> SDColor { SDColor(r: r, g: g, b: b, a: a * Float(alpha)) }
    func mixed(_ other: SDColor, _ part: Double) -> SDColor {
        let t = Float(part)
        return SDColor(r: r + (other.r - r) * t, g: g + (other.g - g) * t, b: b + (other.b - b) * t, a: a + (other.a - a) * t)
    }
    static func same(_ x: SDColor, _ y: SDColor) -> Bool { x.r == y.r && x.g == y.g && x.b == y.b && x.a == y.a }
}

public struct CGGradientDrawingOptions: OptionSet, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
    public static let drawsBeforeStartLocation = Self(rawValue: 1), drawsAfterEndLocation = Self(rawValue: 2)
}

public final class CGGradient: @unchecked Sendable {
    let stops: [SDStop]
    public init?(colorsSpace: CGColorSpace?, colors: CFArray, locations: [CGFloat]?) {
        let list = colors as [AnyObject]
        guard !list.isEmpty else { return nil }
        stops = list.enumerated().map { index, color in
            SDStop(place: Float(locations.map { $0[index] } ?? CGFloat(index) / CGFloat(max(1, list.count - 1))), color: (color as? CGColor)?.sd ?? .clear)
        }
    }
}

public typealias CFArray = [AnyObject]
