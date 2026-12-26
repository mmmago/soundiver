import Foundation
import SwiftUI

/// Live preview of the waveform, selection highlight and spectrogram colors in Appearance settings.
struct WaveformPreview: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    let waveColor: RGBColor
    let highlightColor: RGBColor
    let spectrogramTint: RGBColor
    let spectrogramOpacity: Double

    /// 1016-column (high, low) peak envelope (UInt8 pairs, 0...255) captured from a real speech waveform, drawn at backing pixel resolution.
    private static let peaks: [(high: CGFloat, low: CGFloat)] = {
        let encoded =
            "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" +
            "AAAAAAAfAEk7SVdJNEJJQklCQkJCNEI0QjtXQnNXc3qPgbKkuaSWenplgVeBV3NXeleBXohlj2yWeqRznWyWbJ1znWWdbJ1sj2yP" +
            "bI9sj2yBbIFXbFdsXoFeiFeWV5Zsj2WdZaRlnV6WSXM7Xi1JLUI0Oy0tLSYtHx8YJhEYES0mJiYfGCYtLS07JjQtOzQ0Ji0tV0lX" +
            "SVBCUEJQV1Bsel5JQi0tNCYfEREKEQoKAAoKJhhJUF5zXmVQZVdsV2xXXldXV0k7OyYmGBgYERERERERChEKEQoRCgoACgAKAB8f" +
            "LSYYHyYYJh8tHy0mGBERESYRSUlQSVBQUFBXV1dXV1dXXldeXmVXZVdeUF5QV0lXUFdQV0lJQjs7NDQtJh8tGCYmQkJXZXNsenOB" +
            "c5ZziIGBeoh6c3NlQoFsbHqBV2VlbFdXUCYmEQoAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAfCh8KChEfenqriNWP6o/qj8eBq3qd" +
            "bJ1lj2WPXo9ej1eWV5ZXnVePUJZQj1CPV4hXgVdeSUlXV2VXXl5eXl5eXl5eXl5eXl5eXl5eXmVeXldeUFBJSUI0NC00LTQtQh9Q" +
            "QlAtLS0mLS0tLTQtOy1CO0lJSUlQXl5eZWVsZXNlemWBXo9ej3OPc49ziHOBc4FsgWV6XmxQbFBeSUI0GB8RGBEYERgREQAKAAAA" +
            "AAAAAAAAAAAAAAAAAAAAADQfSTs7Xl5XLR8mHxEREQoKChEKCgARERgKGBgfHyYfOy00JjQ7Oy00JjQtNC00OzQ7OztCO0I7O0JC" +
            "QklCSUlJUFBQV1dXXl5eXl5eXmVsXmxebF5sXnpeel56XoFXel6IZY9lUGWPXo9enV6WV51XpFedV4heiFCBUF5eZWxebHpsemyB" +
            "bHpsgWyBbIFsemyIbIFsiGxlbIhsgWx6ZXpXbFdeSVA7Qjs0JjQYJiYRHx8fERgRGAoRCgoACgAKADstSTRXUF5CSWU7UEJQUGxX" +
            "gWWWbJZsq3q5esCBwGyybKtlpGWWbJZzlmyIXohJeldzV3pXel5zXoFlgWyBeoh6j4GWiJ2BnY+ylsCdzpbVj+qk6qvcq9yd453V" +
            "j9WI1YHViNWBwHPAc6t6q3qWc4hsc2xzbIFziHqIeoh6iHqBeoF6XnOIc4h6iIiPiI+IgXqBc3plemVeSTs0OxgYGAAKCgoAAAAA" +
            "AAAAAAAAAAAAAAAAAAAACgAAAAAAGAoKAAoAESY0bGVsO2xec2VsXo9snWWdXrJswGXAbLJzll6dc4FlLWV6Xnpeel56STRJc1Bz" +
            "NHNCc0ItQmxCZSZlQl47STtlO0ItZUJlQklCZUJeNGVCZUJCQmxCZTRlQmVCGEJlQmU0ZUJeO1c7VzRXLVctUC07LUItOxg7QjQm" +
            "NC0tJiYmHyYYLS0mGB8fGBEfHzQ0SUI0LSYYJhgfGCYmLS0tJjQ0NCYtJiYmLTQmESYYJjQmLSZCLVc0VztsQiZJekKBV1BXiEmI" +
            "UIhXj1ePV49JgVBCQnM7bDtsO2U7ZTtlJmU7NDteNEkmSRgtLR8tOy0tJjQmNCY0Hy0mChgmHwofHx8KGBgYGBgYGBEREREKEQoK" +
            "AAoACgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABCGHOdUFc0NElCQjRJenOypNzV1cfc6rnOiMBzso+5q6Sy" +
            "pLLAzsDqx/+y/6TxpOOI1YHVj9yB3IHVj9WI1YHOiM6BuYjAj8CPwI/Oj86Iq4Grc6RspGykZZ1lnV6PXohegVd6V3NXZVdXSUJC" +
            "SUJCHx80LSYtJgAKAAoAHxgRAAoAAAAAAAAAAAAAAAAAAAAAAAAAAAAKChEAER8RERgKHyYtGC0tQjRCOzteSWxlXnp6enpzc16B" +
            "ZYFenV6kbKRzenOWc516q4GIermPq4GdenN6j4GWgYh6iEKPepZzj2WPUJZlj16PXo9Jj1eISY9JjztzLVcYVwoYERgRABgfGB8R" +
            "AAoAERERCgAKCgoYCh8YHxEKAAoAAAAAAAAAAAAAAAAAAAAAADsmSUk7Qjs0LS00LSYmHxgmHy0tOzs7QkJQSV5XZV5lJnNsemxz" +
            "V3NXXi0tNC00O0I7Ozs7NDsmNDQ0LTQmHyY0Hy0mLR8mHx8fHxgAGEItUGVQXkk7SXNQSVBsZYhzLXOPgZaBlnqdj6SIpIidgUJJ" +
            "pIGremVQq3OkbKRsnWWIXqRlpF6kZZ1XSWWdV6RepF6dSTRellCdZZ1Jll6WV5ZXQlCPSUJJiFCBO4FQbEJsSV47XkJXNFc7SS0t" +
            "O0ktSS07JhgtSS0tJiYtJkJQLTQYChgKHxgYAC1CLRgKABEAHzQfCgoAES0YLREAEQARHwoKGAAYJhERCgAAAAoAER8YABgAGB8f" +
            "HxEKEREREREKCgAKAAoAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" +
            "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" +
            "AAAAAAAAAA=="
        guard let data = Data(base64Encoded: encoded) else { return [] }
        let bytes = Array(data)
        return stride(from: 0, to: bytes.count - 1, by: 2).map { index in
            (CGFloat(bytes[index]) / 255, CGFloat(bytes[index + 1]) / 255)
        }
    }()

    private static let spectrogramRows = 48

    /// A made-up spectrogram of the same speech, in dB under its loudest: harmonics following a voice's pitch, quieter higher up.
    private static let spectrogramLevels: [Float] = {
        let columns = peaks.count, rows = spectrogramRows
        var levels = [Float](repeating: -100, count: columns * rows)
        var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
        func noise() -> Double {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(seed >> 11) / Double(1 << 53)
        }
        for column in 0..<columns {
            let energy = 20 * log10((peaks[column].high + peaks[column].low) / 2 + 0.002)
            let spacing = 3.4 + 1.1 * sin(Double(column) * 0.021)
            for row in 0..<rows {
                let height = Double(row) / Double(rows)
                let harmonic = pow(0.5 + 0.5 * cos(2 * Double.pi * Double(row) / spacing), 3)
                let voiced = (1 - harmonic) * (height < 0.6 ? 22 : 8)
                let level = Double(energy) - height * 34 - voiced + noise() * 9 - 4
                levels[row * columns + column] = Float(max(level, -78 + noise() * 10))
            }
        }
        return levels
    }()

    private var spectrogramImage: CGImage? {
        let columns = Self.peaks.count
        return SpectrogramPalette(tint: spectrogramTint).image(columns: columns, rows: Self.spectrogramRows, ceiling: 0) { row, column in
            Self.spectrogramLevels[row * columns + column]
        }
    }

    var body: some View {
        let spectrogram = spectrogramImage
        let background = colorScheme == .dark ? Color(white: 0.05) : Color(nsColor: .textBackgroundColor)
        let wave = waveColor.color
        let highlight = highlightColor.color
        let scale = max(1, displayScale)

        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(background))
            if let spectrogram {
                var layer = context
                layer.opacity = spectrogramOpacity
                // The first row, the lowest band, at the bottom.
                layer.draw(Image(decorative: spectrogram, scale: 1, orientation: .downMirrored).interpolation(.medium),
                           in: CGRect(origin: .zero, size: size))
            }

            let selectionRect = CGRect(
                x: (size.width * 0.20).rounded(),
                y: 0,
                width: (size.width * 0.54).rounded(),
                height: size.height
            )
            context.fill(Path(selectionRect), with: .color(highlight.opacity(0.2)))

            let midY = size.height / 2
            context.fill(
                Path(CGRect(x: 0, y: midY - 0.5, width: size.width, height: 1)),
                with: .color(Color(nsColor: .separatorColor))
            )

            let peaks = Self.peaks
            let columns = max(1, Int(size.width * scale))
            let barWidth = 1 / scale
            let maxHalf = size.height * 0.44
            var bars = Path()
            for column in 0..<columns {
                let index = min(peaks.count - 1, column * peaks.count / columns)
                let peak = peaks[index]
                let high = peak.high * maxHalf
                let low = peak.low * maxHalf
                let height = max(barWidth, high + low)
                let y = high + low < barWidth ? midY - barWidth / 2 : midY - high
                bars.addRect(CGRect(x: CGFloat(column) * barWidth, y: y, width: barWidth, height: height))
            }
            context.fill(bars, with: .color(wave))

            context.fill(Path(CGRect(x: selectionRect.minX, y: 0, width: 1, height: size.height)), with: .color(highlight))
            context.fill(Path(CGRect(x: selectionRect.maxX - 1, y: 0, width: 1, height: size.height)), with: .color(highlight))
        }
        .frame(height: 64)
        .clipShape(.rect(cornerRadius: 6))
        .overlay {
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(.separator, lineWidth: 1)
        }
        .accessibilityLabel("Waveform, selection highlight and spectrogram preview")
    }
}
