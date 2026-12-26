import SwiftUI

/// The shape of an LFO, each with its first cycle.
struct SamplerLFOShapeMenu: View {
    let sampler: SamplerModel
    let index: Int

    var body: some View {
        let current = sampler.track.lfos[index].shape
        Menu {
            Picker("Shape", selection: Binding { current } set: { shape in sampler.edit(sampler.selection) { $0.lfos[index].shape = shape } }) {
                ForEach(SamplerLFOShape.sections, id: \.self) { shapes in
                    ForEach(shapes) { shape in Label { Text(shape.title) } icon: { Image(nsImage: Self.icon(shape)) } }
                    if shapes != SamplerLFOShape.sections.last { Divider() }
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            SamplerPill {
                HStack(spacing: 5) {
                    Image(nsImage: Self.icon(current))
                    // Nothing moves beside it from one to another.
                    Text(current.title).frame(width: 66, alignment: .leading)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .bold))
                }
            }
        }
        .buttonStyle(.plain)
        .tint(Color?.none)  // Under the window's, macOS 27 draws the pictures of a menu in black, also in the dark.
        .fixedSize()
        .help("What it draws in each cycle. The random ones always draw the same, as shown.")
        .accessibilityLabel("Shape")
        .accessibilityValue(current.title)
    }

    /// The first cycle.
    private static let icons: [SamplerLFOShape: NSImage] = Dictionary(uniqueKeysWithValues: SamplerLFOShape.allCases.map { shape in
        let image = NSImage(size: NSSize(width: 20, height: 12), flipped: false) { bounds in
            let path = NSBezierPath(), area = bounds.insetBy(dx: 1, dy: 1.5)
            for step in 0...80 {
                let phase = min(0.9999, Double(step) / 80), point = CGPoint(x: area.minX + area.width * phase, y: area.minY + area.height * shape.level(at: phase, seed: 0))
                if step == 0 { path.move(to: point) } else { path.line(to: point) }
            }
            path.lineWidth = 1.2
            path.lineJoinStyle = .round
            NSColor.black.setStroke()
            path.stroke()
            return true
        }
        image.isTemplate = true
        return (shape, image)
    })
    private static func icon(_ shape: SamplerLFOShape) -> NSImage { icons[shape]! }
}
