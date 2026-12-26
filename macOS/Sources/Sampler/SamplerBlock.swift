import SwiftUI

/// A titled block, AMP or PITCH. Disabled, it's only a trace of itself.
struct SamplerBlock<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption)
                .bold()
                .foregroundStyle(.secondary)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(8)
        .opacity(isEnabled ? 1 : 0.4)
        .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 6))
    }
}
