import SwiftUI

/// The levels one can paint routes with. The last one can be typed.
struct RoutingLevelPicker: View {
    @Binding var level: RoutingLevel
    @Binding var customLevel: Double

    var body: some View {
        VStack(spacing: 6) {
            ForEach(RoutingLevel.allCases) { option in
                Button {
                    level = option
                } label: {
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(option.color)
                            .frame(width: 18, height: 18)
                        Text(option.decibels.map { RoutingLevel.text($0) + " dB" } ?? "Custom")
                        Spacer(minLength: 0)
                    }
                    .padding(8)
                    .background(level == option ? AnyShapeStyle(option.color.opacity(0.45)) : AnyShapeStyle(.quaternary.opacity(0.5)), in: .rect(cornerRadius: 6))
                    .overlay {
                        if level == option { RoundedRectangle(cornerRadius: 6).strokeBorder(option.color, lineWidth: 1.5) }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(level == option ? .isSelected : [])
            }
            HStack(spacing: 4) {
                TextField("Custom level", value: $customLevel, format: .number.precision(.fractionLength(0...1)))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                Text("dB").foregroundStyle(.secondary)
            }
        }
        .frame(width: 104)
        .onChange(of: customLevel) { _, new in
            level = .custom
            let clamped = min(max(new, RoutingLevel.customRange.lowerBound), RoutingLevel.customRange.upperBound)
            if clamped != new { customLevel = clamped }
        }
    }
}
