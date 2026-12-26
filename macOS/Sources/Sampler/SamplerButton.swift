import SwiftUI

/// "Sampler" opens its window, and sends it what is selected if that's on in Settings, "Sampler". The "v" beside it, a button of its own, sends what is selected to a track.
struct SamplerButton: View {
    let model: AppModel

    var body: some View {
        // The gap shows that they are two.
        HStack(spacing: 2) {
            Button("Sampler") { model.openSampler() }
                .buttonStyle(SamplerButtonStyle())
                .help(model.sampler.sendsWhenOpened ? "Open the sampler, with the selected sounds or the selected portions in its first free tracks" : "Open the sampler")
                .accessibilityLabel("Open the Sampler")
            Menu {
                ForEach(Array(model.sampler.order.enumerated()), id: \.element) { place, strip in
                    Button(Self.title(place, model.sampler.tracks[strip])) { model.chooseSamplerTrack(strip) }
                }
                .disabled(model.selectedIDs.isEmpty)
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .bold))
                    .modifier(SamplerButtonBackground(width: 24, corners: .init(topLeading: 0, bottomLeading: 0, bottomTrailing: 6, topTrailing: 6)))
            }
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .disabled(model.isSpotting)
            .help(model.keys.hint("Send the selected sounds, or the selected portions, to a track of the sampler, as they are heard. To the first free track:", .sendToSampler))
            .accessibilityLabel("Send to a Track of the Sampler")
        }
        .fixedSize()
    }

    /// With the sound it has, which would be replaced.
    static func title(_ place: Int, _ track: SamplerTrack) -> String {
        let title = "Send to Track \(place + 1)"
        guard !track.isFree else { return title }
        return "\(title) (\(track.name.count > 32 ? track.name.prefix(16) + "…" + track.name.suffix(15) : track.name))"
    }
}

private struct SamplerButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 10)
            .modifier(SamplerButtonBackground(corners: .init(topLeading: 6, bottomLeading: 6, bottomTrailing: 0, topTrailing: 0), isPressed: configuration.isPressed))
    }
}

/// Half of the button, in the style of `BarButtonStyle`.
private struct SamplerButtonBackground: ViewModifier {
    var width: CGFloat?
    let corners: RectangleCornerRadii
    var isPressed = false
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        let shape = UnevenRoundedRectangle(cornerRadii: corners)
        content
            .foregroundStyle(.primary)
            .frame(width: width, height: 24)
            .background(.quaternary, in: shape)
            .overlay { if isPressed { shape.fill(.primary.opacity(0.12)) } }
            .contentShape(shape)
            .opacity(isEnabled ? 1 : 0.4)
    }
}
