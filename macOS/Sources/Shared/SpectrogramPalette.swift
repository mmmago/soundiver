import CoreGraphics
import Foundation

/// The colors of the spectrogram, from a tint: see-through where it's quiet, the tint darker then brighter, and paler where it's loudest,
/// so that it shows on a dark background as on a light one.
struct SpectrogramPalette: Equatable {
    let tint: RGBColor
    /// How far under the loudest band a level is still seen, in dB.
    static let span: Float = 85
    /// 256 premultiplied pixels, R G B A in memory, from silence to the loudest.
    private let colors: [UInt32]

    init(tint: RGBColor) {
        self.tint = tint
        func smoothstep(_ low: Double, _ high: Double, _ x: Double) -> Double {
            let t = min(1, max(0, (x - low) / (high - low)))
            return t * t * (3 - 2 * t)
        }
        let base = [tint.red, tint.green, tint.blue]
        // Toward white, a little less in blue: an orange glows yellow.
        let hot = zip(base, [0.9, 0.9, 0.5]).map { $0 + (1 - $0) * $1 }
        colors = (0..<256).map { index in
            let level = Double(index) / 255
            let alpha = smoothstep(0.04, 0.5, level)
            let brightness = 0.3 + 0.7 * smoothstep(0.1, 0.72, level)
            let paler = pow(max(0, (level - 0.7) / 0.3), 1.3) * 0.85
            let bytes: [UInt32] = zip(base, hot).map { color, hot in
                let mixed: Double = color * brightness * (1 - paler) + hot * paler
                return UInt32((mixed * alpha * 255).rounded())
            }
            return bytes[0] | bytes[1] << 8 | bytes[2] << 16 | UInt32((alpha * 255).rounded()) << 24
        }
    }

    static func == (lhs: SpectrogramPalette, rhs: SpectrogramPalette) -> Bool { lhs.tint == rhs.tint }

    /// An image of `rows` rows (the first one first in memory) by `columns`, of levels where `ceiling` is the loudest and
    /// `span` under it is silent. `level(row, column)` is read for each pixel.
    func image(columns: Int, rows: Int, ceiling: Float, level: (Int, Int) -> Float) -> CGImage? {
        guard columns > 0, rows > 0 else { return nil }
        let bottom = ceiling - Self.span
        var pixels = [UInt32](repeating: 0, count: columns * rows)
        for row in 0..<rows {
            for column in 0..<columns {
                let fraction = (level(row, column) - bottom) / Self.span
                pixels[row * columns + column] = colors[Int(min(1, max(0, fraction)) * 255)]
            }
        }
        guard let provider = CGDataProvider(data: pixels.withUnsafeBytes { Data($0) } as CFData) else { return nil }
        return CGImage(width: columns, height: rows, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: columns * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
