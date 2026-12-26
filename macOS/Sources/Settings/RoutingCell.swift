import SwiftUI

/// Where a channel crosses an output.
struct RoutingCell: View {
    static let size: CGFloat = 30

    let channel: String
    let output: String
    let level: Double?
    /// Its polarity is inverted.
    var isInverted = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            RoundedRectangle(cornerRadius: 4)
                .fill(level.map { AnyShapeStyle(RoutingLevel.color(for: $0)) } ?? AnyShapeStyle(.quaternary.opacity(0.6)))
                .overlay {
                    if let level {
                        Text((isInverted ? "ø" : "") + RoutingLevel.text(level))
                            .font(.caption2.monospacedDigit())
                            .bold()
                            .foregroundStyle(.white)
                            .minimumScaleFactor(0.6)
                            .lineLimit(1)
                    }
                }
                .padding(2)
                .frame(width: Self.size, height: Self.size)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("\(channel) → \(output)" + (isInverted ? ", polarity inverted" : ""))
        .accessibilityLabel("\(channel) to \(output)")
        .accessibilityValue(level.map { RoutingLevel.text($0) + " dB" + (isInverted ? ", polarity inverted" : "") } ?? "Off")
    }
}
