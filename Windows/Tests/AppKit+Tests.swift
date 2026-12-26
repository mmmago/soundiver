import AppKit
import Foundation

// What only the tests use of Apple's.

/// C has one too, for whole numbers.
func abs<T: SignedNumeric & Comparable>(_ value: T) -> T { Swift.abs(value) }
func abs(_ value: SIMD2<Double>) -> SIMD2<Double> { value.replacing(with: -value, where: value .< 0) }

extension NSWindow {
    var className: String { kind == .popover ? "NSPopoverWindow" : "NSWindow" }
}

extension CGRect {
    var debugDescription: String { "(\(minX), \(minY), \(width), \(height))" }
}

extension NSBitmapImageRep {
    enum ColorSpaceName { case deviceRGB }
    convenience init?(bitmapDataPlanes: OpaquePointer?, pixelsWide: Int, pixelsHigh: Int, bitsPerSample: Int, samplesPerPixel: Int, hasAlpha: Bool, isPlanar: Bool, colorSpaceName: ColorSpaceName,
                      bytesPerRow: Int, bitsPerPixel: Int) {
        self.init(size: CGSize(width: pixelsWide, height: pixelsHigh), scale: 1)
    }
}

extension CGImage {
    struct Pixels { let data: Data }
    /// Red, green, blue and alpha of each.
    var dataProvider: Pixels? {
        let picture = NSBitmapImageRep(cgImage: self)
        return Pixels(data: Data((0..<height).flatMap { y in (0..<width).flatMap { x -> [UInt8] in
            guard let color = picture.colorAt(x: x, y: y), color.alphaComponent > 0 else { return [0, 0, 0, 0] }
            return [color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent].map { UInt8(($0 * 255).rounded()) }
        } }))
    }
}

@MainActor extension Array where Element: NSView {
    /// The views come back in another order each time they're made: here always the same, by where they are.
    var placed: Self {
        let places = map { $0.convert($0.bounds, to: nil).origin }
        return indices.sorted { (places[$0].y, places[$0].x) < (places[$1].y, places[$1].x) }.map { self[$0] }
    }
}
