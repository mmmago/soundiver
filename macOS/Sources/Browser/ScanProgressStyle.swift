import SwiftUI

/// The bar under a database while its files are read (blue) or transcribed (yellow). Always that color: neither the accent color of the settings (gray by default)
/// nor a window in the background changes it, as macOS does with its own bars.
struct ScanProgressStyle: ProgressViewStyle {
    var color = Color.blue
    private static let height: CGFloat = 5
    /// While the disk is being looked through: a part of the bar, from one end to the other and back.
    private static let slidingPart = 0.3
    private static let slidingPeriod = 2.4

    func makeBody(configuration: Configuration) -> some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            if let fraction = configuration.fractionCompleted {
                Capsule()
                    .fill(color)
                    .frame(width: max(Self.height, width * min(max(fraction, 0), 1)))
            } else {
                TimelineView(.animation) { context in
                    let phase = context.date.timeIntervalSinceReferenceDate / Self.slidingPeriod
                    Capsule()
                        .fill(color)
                        .frame(width: width * Self.slidingPart)
                        .offset(x: width * (1 - Self.slidingPart) * (1 - cos(phase * 2 * .pi)) / 2)
                }
            }
        }
        .frame(height: Self.height)
        .background(.quaternary, in: .capsule)
        // As much room as the small bar of macOS.
        .padding(.vertical, 3)
    }
}
