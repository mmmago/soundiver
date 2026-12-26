import AppKit
import SwiftUI

/// A persisted sRGB color for appearance settings.
struct RGBColor: Codable, Equatable, Sendable {
    let red: Double
    let green: Double
    let blue: Double

    init(red: Double, green: Double, blue: Double) {
        self.red = min(max(red, 0), 1)
        self.green = min(max(green, 0), 1)
        self.blue = min(max(blue, 0), 1)
    }

    init?(nsColor: NSColor) {
        guard let rgb = nsColor.usingColorSpace(.sRGB) else { return nil }
        self.init(red: rgb.redComponent, green: rgb.greenComponent, blue: rgb.blueComponent)
    }

    init?(color: Color) {
        self.init(nsColor: NSColor(color))
    }

    /// The app's default accent color on install.
    static let defaultAccent = RGBColor(red: 0.3324, green: 0.3527, blue: 0.3585)
    /// The app's default waveform color on install.
    static let defaultWaveform = RGBColor(red: 0.2037, green: 0.3639, blue: 1.0)
    /// The app's default waveform selection color on install.
    static let defaultWaveformHighlight = RGBColor(red: 0.9973, green: 0.7446, blue: 0.0)
    /// The app's default spectrogram tint on install: violet blue.
    static let defaultSpectrogram = RGBColor(red: 0.3729, green: 0.0, blue: 0.9745)

    /// The background of the main window in dark mode.
    static let darkBackground = RGBColor(red: 0.078, green: 0.077, blue: 0.083)

    /// The background of the main window: near black in dark mode, the gray of macOS in light mode.
    static let defaultBackground = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? darkBackground.nsColor : .windowBackgroundColor
    }

    /// The same to the eye: a color that goes through the color panel comes back slightly different.
    func isClose(to other: RGBColor) -> Bool {
        max(abs(red - other.red), abs(green - other.green), abs(blue - other.blue)) < 0.01
    }

    var nsColor: NSColor {
        NSColor(srgbRed: red, green: green, blue: blue, alpha: 1)
    }

    var color: Color {
        Color(.sRGB, red: red, green: green, blue: blue, opacity: 1)
    }

    static func load(forKey key: String, from defaults: UserDefaults = .standard) -> RGBColor? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(RGBColor.self, from: data)
    }

    static func save(_ value: RGBColor?, forKey key: String, to defaults: UserDefaults = .standard) {
        if let value, let data = try? JSONEncoder().encode(value) {
            defaults.set(data, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }
}
