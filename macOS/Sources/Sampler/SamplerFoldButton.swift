import SwiftUI

/// The title of a part of the sampler's window that folds, with its chevron.
struct SamplerFoldButton: View {
    let title: String
    @Binding var isShown: Bool

    var body: some View {
        Button { isShown.toggle() } label: {
            HStack(spacing: 5) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .rotationEffect(.degrees(isShown ? 90 : 0))
                    .frame(width: 12)
                Text(title).bold().fixedSize()
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityValue(isShown ? "Shown" : "Hidden")
    }
}
