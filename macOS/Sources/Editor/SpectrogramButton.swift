import SwiftUI

/// At the bottom right of the big waveform: shows or hides the spectrogram behind it (`WaveformNSView`), which fades in and out.
/// Lit in the spectrogram's tint while it's shown. A subview of `WaveformNSView`, as large as its `spectrogramButtonArea` without the margin.
struct SpectrogramButton: View {
    @Bindable var model: AppModel
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    /// The first one came with macOS 15.1.
    private static let symbol = if #available(macOS 15.1, *) { "waveform.path.ecg.magnifyingglass" } else { "waveform.badge.magnifyingglass" }

    var body: some View {
        Button {
            model.showsSpectrogram.toggle()
        } label: {
            Image(systemName: Self.symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(model.showsSpectrogram ? AnyShapeStyle(model.effectiveSpectrogramColor.color) : AnyShapeStyle(isHovered ? .primary : .secondary))
                .frame(width: 22, height: 18)
                .background {
                    // As the badges of the channels.
                    RoundedRectangle(cornerRadius: 4)
                        .fill(colorScheme == .dark ? Color(white: 0.05).opacity(0.75) : Color(nsColor: .textBackgroundColor).opacity(0.75))
                    RoundedRectangle(cornerRadius: 4)
                        .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
                }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(model.showsSpectrogram ? "Hide the spectrogram" : "Show the spectrogram behind the waveform")
        .accessibilityLabel("Spectrogram")
        .accessibilityAddTraits(model.showsSpectrogram ? .isSelected : [])
    }
}
