import SwiftUI

/// A line that can be chosen, as it goes.
struct SurroundPresetButton: View {
    let preset: SurroundPreset
    let isOn: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(nsImage: Self.icons[preset]!)
                .foregroundStyle(isOn ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .frame(maxWidth: .infinity)
                .frame(height: 30)
                .background(isOn ? AnyShapeStyle(Color(nsColor: SurroundColors.panel)) : AnyShapeStyle(.quaternary.opacity(isHovered ? 1 : 0.5)), in: .rect(cornerRadius: 5))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(preset.help)
        .accessibilityLabel(preset.title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private static let icons = Dictionary(uniqueKeysWithValues: SurroundPreset.allCases.map { ($0, icon($0)) })

    /// Its line, or a moment of a pendulum.
    private static func icon(_ preset: SurroundPreset) -> NSImage {
        let table = preset.table
        let image = NSImage(size: NSSize(width: 24, height: 24), flipped: false) { bounds in
            let area = bounds.insetBy(dx: 2.5, dy: 2.5), path = NSBezierPath()
            func place(_ point: SIMD2<Float>) -> CGPoint { CGPoint(x: area.midX + CGFloat(point.x) * area.width / 2, y: area.midY + CGFloat(point.y) * area.height / 2) }
            NSColor.black.set()
            path.lineWidth = 1.1
            path.lineJoinStyle = .round
            path.lineCapStyle = .round
            if preset == .teleport {
                for index in stride(from: 32, to: table.count, by: 128) { NSBezierPath(ovalIn: CGRect(origin: place(table.points[index]), size: .zero).insetBy(dx: -1.4, dy: -1.4)).fill() }
                return true
            }
            if !table.joints.isEmpty {
                // Hanging from the top, so that it's seen whole.
                let spread: [[Double]] = [[35], [40, -25], [40, -25], [40, -30, 25]], rods = spread[preset == .pendulum ? 0 : preset == .triplePendulum ? 3 : 1]
                let length = area.height * (rods.count == 1 ? 0.85 : 1.0) / CGFloat(rods.count)
                var end = CGPoint(x: area.midX - (rods.count == 1 ? 4 : 2), y: area.maxY)
                path.move(to: end)
                var bobs: [CGPoint] = []
                for angle in rods {
                    end = CGPoint(x: end.x + length * sin(angle * .pi / 180), y: end.y - length * cos(angle * .pi / 180))
                    path.line(to: end)
                    bobs.append(end)
                }
                path.stroke()
                for bob in bobs { NSBezierPath(ovalIn: CGRect(origin: bob, size: .zero).insetBy(dx: -2, dy: -2)).fill() }
                if preset == .spinningPendulum {
                    let turn = NSBezierPath()
                    turn.appendArc(withCenter: CGPoint(x: area.midX, y: area.midY), radius: area.width / 2, startAngle: -60, endAngle: 60)
                    turn.lineWidth = 1
                    turn.stroke()
                }
                return true
            }
            let last = preset == .lorenz ? table.count / 3 : table.count - 1
            // The straight one only has its two ends.
            for index in stride(from: 0, through: last, by: last < 4 ? 1 : 4) {
                if index == 0 { path.move(to: place(table.points[index])) } else { path.line(to: place(table.points[index])) }
            }
            path.lineWidth = [.butterfly, .hilbert, .lorenz, .spirograph, .sunflower, .bounce].contains(preset) ? 0.7 : 1.1
            path.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }
}
