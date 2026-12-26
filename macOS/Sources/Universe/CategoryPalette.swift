import Foundation

/// The color of each category in the universe. Always the same for a category: its hue follows its id by the golden
/// angle, so that categories made one after the other are far apart on the color wheel.
enum CategoryPalette {
    static let uncategorized = RGBColor(red: 0.56, green: 0.56, blue: 0.6)

    static func color(for category: Int64?) -> RGBColor {
        guard let category else { return uncategorized }
        let hue = (0.02 + Double(category) * 0.618_033_988_75).truncatingRemainder(dividingBy: 1)
        let variant = Int(category % 3)
        let saturation = [0.78, 0.55, 0.92][variant]
        let brightness = [0.98, 0.95, 0.85][variant]
        return hsb(hue, saturation, brightness)
    }

    private static func hsb(_ hue: Double, _ saturation: Double, _ brightness: Double) -> RGBColor {
        let sector = hue * 6
        let f = sector - floor(sector)
        let p = brightness * (1 - saturation)
        let q = brightness * (1 - saturation * f)
        let t = brightness * (1 - saturation * (1 - f))
        switch Int(sector) % 6 {
        case 0: return RGBColor(red: brightness, green: t, blue: p)
        case 1: return RGBColor(red: q, green: brightness, blue: p)
        case 2: return RGBColor(red: p, green: brightness, blue: t)
        case 3: return RGBColor(red: p, green: q, blue: brightness)
        case 4: return RGBColor(red: t, green: p, blue: brightness)
        default: return RGBColor(red: brightness, green: p, blue: q)
        }
    }
}
