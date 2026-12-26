import AppKit

/// The grains of the notes over the waveform: each is a dot where it is in the sound, on a thin line over the part
/// it plays, as strong as it's heard. Layers, since they move all the time and the waveform doesn't have to be drawn again.
@MainActor
final class SamplerGrainLayers {
    let layer = CALayer()
    private var shown: [(line: CALayer, dot: CALayer)] = []
    private static let dotSize: CGFloat = 4, lineHeight: CGFloat = 1
    private static let noActions: [String: any CAAction] = Dictionary(uniqueKeysWithValues: ["position", "bounds", "hidden", "opacity", "backgroundColor", "sublayers"].map { ($0, NSNull()) })

    init() { layer.actions = Self.noActions }

    /// `x`: where a frame of the sound is.
    func show(_ grains: [SamplerTrackOutput.Grain], in lanes: CGRect, x: (Double) -> CGFloat) {
        while shown.count < grains.count {
            let line = CALayer(), dot = CALayer()
            dot.cornerRadius = Self.dotSize / 2
            for layer in [line, dot] {
                layer.actions = Self.noActions
                self.layer.addSublayer(layer)
            }
            shown.append((line, dot))
        }
        // Clear of the points of the fades at the top and of the badges of the loop at the bottom.
        let rows = lanes.insetBy(dx: 0, dy: min(24, lanes.height / 4))
        for (index, (line, dot)) in shown.enumerated() {
            line.isHidden = index >= grains.count
            dot.isHidden = index >= grains.count
            guard index < grains.count else { continue }
            let grain = grains[index], from = x(Double(grain.start)), to = x(Double(grain.end)), y = rows.minY + CGFloat(grain.row) * rows.height
            line.frame = CGRect(x: from, y: y - Self.lineHeight / 2, width: max(0, to - from), height: Self.lineHeight)
            dot.frame = CGRect(x: x(Double(grain.position)) - Self.dotSize / 2, y: y - Self.dotSize / 2, width: Self.dotSize, height: Self.dotSize)
            line.opacity = 0.7 * grain.level
            dot.opacity = grain.level
        }
    }

    /// In the appearance that is current: white when it's dark.
    func color() {
        for (line, dot) in shown {
            line.backgroundColor = NSColor.labelColor.cgColor
            dot.backgroundColor = NSColor.labelColor.cgColor
        }
    }
}
