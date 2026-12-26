import SwiftUI

/// The 8 tracks side by side, then the master, a little apart; or one under the other, at a side of the window (`SamplerModuleSpec.hasRows`). A track is dragged
/// to another place. Without enough room, they scroll.
/// Folded, only its title is left.
struct SamplerMixer: View {
    @Bindable var sampler: SamplerModel
    let meterStyle: MeterStyle
    /// The room it has.
    let size: CGSize
    /// The tracks are one under the other, with horizontal faders.
    let hasRows: Bool
    @State private var drag = SamplerTrackDrag()

    private static let spacing: CGFloat = 6
    /// Without scrolling, as long as few of the sounds are in surround.
    nonisolated static let wholeWidth: CGFloat = 1000
    /// Of a row, at least and at most, and of all of them, with the line before the master.
    private static let row: ClosedRange<CGFloat> = 70...92
    private var strips: [Int] { sampler.order + [SamplerRenderer.master] }
    private var wholeHeight: CGFloat { strips.reduce(Self.spacing * 9 + 1) { $0 + leastHeight(of: $1) } }
    /// Its meter has a bar for each channel.
    private func leastHeight(of strip: Int) -> CGFloat { sampler.channelCount(ofStrip: strip) > 2 ? 82 : Self.row.lowerBound }
    /// nil: as wide as the others that have two.
    private func leastWidth(of strip: Int) -> CGFloat? {
        let channels = sampler.channelCount(ofStrip: strip)
        return channels > 2 ? SamplerStrip.width(channels: channels) : nil
    }
    /// With the line before the master.
    private var neededWidth: CGFloat { max(Self.wholeWidth, strips.reduce(Self.spacing * 9 + 9) { $0 + (leastWidth(of: $1) ?? 100) }) }
    private static let title: CGFloat = 20

    private var axis: Axis { hasRows ? .vertical : .horizontal }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                SamplerFoldButton(title: "Mixer", isShown: $sampler.isMixerShown)
                // The arrows still go from track to track.
                if !sampler.isMixerShown {
                    Text([sampler.title(ofStrip: sampler.selection), sampler.track.name].filter { !$0.isEmpty }.joined(separator: ": "))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 0)
                if let error = sampler.player.error {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .lineLimit(1)
                        .help(error)
                }
            }
            .frame(height: Self.title)
            if sampler.isMixerShown {
                // Not in a scroll view that has nothing to scroll: the first click on a strip would only bring the window forward.
                if hasRows ? size.height >= Self.title + 6 + wholeHeight : size.width >= neededWidth {
                    mixer
                } else if hasRows {
                    ScrollView(.vertical) { mixer.frame(height: wholeHeight) }
                        .scrollIndicators(.never)
                } else {
                    ScrollView(.horizontal) { mixer.frame(width: neededWidth) }
                        .scrollIndicators(.never)
                }
            }
        }
    }

    private var mixer: some View {
        let layout = hasRows ? AnyLayout(VStackLayout(spacing: Self.spacing)) : AnyLayout(HStackLayout(spacing: Self.spacing))
        return layout {
            ForEach(Array(sampler.order.enumerated()), id: \.element) { place, strip in
                let isDragged = drag.moved?.strip == strip
                SamplerStrip(sampler: sampler, track: sampler.tracks[strip], meterStyle: meterStyle, drag: drag, isRow: hasRows)
                    // It goes over the others.
                    .background { if isDragged { RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: RGBColor.defaultBackground)).shadow(radius: 6) } }
                    .frame(minWidth: hasRows ? nil : leastWidth(of: strip))
                    .frame(minHeight: hasRows ? leastHeight(of: strip) : nil, maxHeight: hasRows ? Self.row.upperBound : nil)
                    .onGeometryChange(for: CGFloat.self) { [hasRows] in hasRows ? $0.size.height : $0.size.width } action: {
                        drag.steps[strip] = $0 + Self.spacing
                        drag.axis = axis
                    }
                    .offset(x: hasRows ? 0 : drag.offset(of: strip, at: place), y: hasRows ? drag.offset(of: strip, at: place) : 0)
                    .animation(isDragged ? nil : .snappy(duration: 0.2), value: drag.moved?.end)
                    .zIndex(isDragged ? 1 : 0)
            }
            Divider().padding(.horizontal, hasRows ? 0 : 4)
            SamplerStrip(sampler: sampler, track: sampler.master, meterStyle: meterStyle, drag: nil, isRow: hasRows)
                .frame(minWidth: hasRows ? nil : leastWidth(of: SamplerRenderer.master))
                .frame(minHeight: hasRows ? leastHeight(of: SamplerRenderer.master) : nil, maxHeight: hasRows ? Self.row.upperBound : nil)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(SamplerModules.space)) } action: { sampler.surround.masterFrame = $0 }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}
