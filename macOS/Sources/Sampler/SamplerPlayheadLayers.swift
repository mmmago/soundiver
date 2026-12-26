import AppKit

/// The playheads over the waveform or a line: one for each note that is heard.
@MainActor
final class SamplerPlayheadLayers {
    let layer = CALayer()
    private static let noActions: [String: any CAAction] = Dictionary(uniqueKeysWithValues: ["position", "bounds", "hidden", "backgroundColor", "sublayers"].map { ($0, NSNull()) })

    init() { layer.actions = Self.noActions }

    /// At these places, from the left.
    func show(_ places: [CGFloat], height: CGFloat, in appearance: NSAppearance) {
        while layer.sublayers?.count ?? 0 < places.count {
            let line = CALayer()
            line.actions = Self.noActions
            layer.addSublayer(line)
        }
        appearance.performAsCurrentDrawingAppearance {
            for (index, line) in (layer.sublayers ?? []).enumerated() {
                line.isHidden = index >= places.count
                guard index < places.count else { continue }
                line.backgroundColor = NSColor.systemGreen.cgColor
                line.frame = CGRect(x: places[index], y: 0, width: 1, height: height)
            }
        }
    }
}
