import AppKit

/// A color for each track in the room, and that of the panel.
enum SurroundColors {
    static let panel = NSColor.systemPurple
    private static let tracks: [NSColor] = [0.58, 0.09, 0.38, 0.93, 0.14, 0.48, 0.0, 0.70].map { NSColor(hue: $0, saturation: $0 == 0.70 ? 0.45 : 0.72, brightness: 1, alpha: 1) }
    static func color(ofTrack track: Int) -> NSColor { tracks[track % tracks.count] }
}
