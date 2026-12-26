import Foundation

public enum Axis: Int8, CaseIterable, Sendable { case horizontal, vertical
    public struct Set: OptionSet, Sendable { public let rawValue: Int8; public init(rawValue: Int8) { self.rawValue = rawValue }; public static let horizontal = Set(rawValue: 1), vertical = Set(rawValue: 2) }
}
public enum Edge: Int8, CaseIterable, Sendable { case top, leading, bottom, trailing
    public struct Set: OptionSet, Sendable { public let rawValue: Int8; public init(rawValue: Int8) { self.rawValue = rawValue }
        public static let top = Set(rawValue: 1), leading = Set(rawValue: 2), bottom = Set(rawValue: 4), trailing = Set(rawValue: 8), all: Set = [.top, .leading, .bottom, .trailing], horizontal: Set = [.leading, .trailing], vertical: Set = [.top, .bottom]
        public init(_ edge: Edge) { rawValue = 1 << edge.rawValue }
    }
    public static let minX = Edge.leading, maxX = Edge.trailing, minY = Edge.top, maxY = Edge.bottom
}
public enum HorizontalEdge: Int8, Sendable { case leading, trailing }
public enum VerticalEdge: Int8, Sendable { case top, bottom }
public struct EdgeInsets: Equatable, Sendable { public var top, leading, bottom, trailing: CGFloat
    public init(top: CGFloat = 0, leading: CGFloat = 0, bottom: CGFloat = 0, trailing: CGFloat = 0) { (self.top, self.leading, self.bottom, self.trailing) = (top, leading, bottom, trailing) }
}

public struct HorizontalAlignment: Equatable, Sendable { let part: CGFloat; public static let leading = Self(part: 0), center = Self(part: 0.5), trailing = Self(part: 1) }
public struct VerticalAlignment: Equatable, Sendable { let part: CGFloat; var line: Int8 = 0
    public static let top = Self(part: 0), center = Self(part: 0.5), bottom = Self(part: 1), firstTextBaseline = Self(part: 1, line: 1), lastTextBaseline = Self(part: 1, line: 2)
}
public struct Alignment: Equatable, Sendable {
    public var horizontal: HorizontalAlignment, vertical: VerticalAlignment
    public init(horizontal: HorizontalAlignment, vertical: VerticalAlignment) { self.horizontal = horizontal; self.vertical = vertical }
    public static let center = Self(horizontal: .center, vertical: .center), leading = Self(horizontal: .leading, vertical: .center), trailing = Self(horizontal: .trailing, vertical: .center)
    public static let top = Self(horizontal: .center, vertical: .top), bottom = Self(horizontal: .center, vertical: .bottom)
    public static let topLeading = Self(horizontal: .leading, vertical: .top), topTrailing = Self(horizontal: .trailing, vertical: .top)
    public static let bottomLeading = Self(horizontal: .leading, vertical: .bottom), bottomTrailing = Self(horizontal: .trailing, vertical: .bottom)
    public static let leadingFirstTextBaseline = Self(horizontal: .leading, vertical: .firstTextBaseline), centerFirstTextBaseline = Self(horizontal: .center, vertical: .firstTextBaseline)
    func place(_ size: CGSize, in whole: CGSize) -> CGPoint { CGPoint(x: (whole.width - size.width) * horizontal.part, y: (whole.height - size.height) * vertical.part) }
}
public struct UnitPoint: Hashable, Sendable { public var x, y: CGFloat
    public init(x: CGFloat, y: CGFloat) { self.x = x; self.y = y }
    public static let zero = Self(x: 0, y: 0), center = Self(x: 0.5, y: 0.5), top = Self(x: 0.5, y: 0), bottom = Self(x: 0.5, y: 1), leading = Self(x: 0, y: 0.5), trailing = Self(x: 1, y: 0.5)
    public static let topLeading = zero, topTrailing = Self(x: 1, y: 0), bottomLeading = Self(x: 0, y: 1), bottomTrailing = Self(x: 1, y: 1)
}
public struct Angle: Hashable, Comparable, Sendable { public var radians: Double
    public init(radians: Double) { self.radians = radians }
    public init(degrees: Double) { radians = degrees * .pi / 180 }
    public var degrees: Double { radians * 180 / .pi }
    public static func degrees(_ v: Double) -> Self { Self(degrees: v) }
    public static func radians(_ v: Double) -> Self { Self(radians: v) }
    public static let zero = Self(radians: 0)
    public static func < (a: Self, b: Self) -> Bool { a.radians < b.radians }
}
public enum TextAlignment: Hashable, CaseIterable, Sendable { case leading, center, trailing }
public enum ContentMode: Hashable, Sendable { case fit, fill }
public struct ProposedViewSize: Equatable, Sendable { public var width, height: CGFloat?
    public init(width: CGFloat?, height: CGFloat?) { self.width = width; self.height = height }
    public init(_ size: CGSize) { width = size.width; height = size.height }
    public static let zero = Self(width: 0, height: 0), unspecified = Self(width: nil, height: nil), infinity = Self(width: .infinity, height: .infinity)
    public func replacingUnspecifiedDimensions(by size: CGSize = CGSize(width: 10, height: 10)) -> CGSize { CGSize(width: width ?? size.width, height: height ?? size.height) }
    init(_ p: Proposal) { width = p.width; height = p.height }
    var proposal: Proposal { Proposal(width: width, height: height) }
}
