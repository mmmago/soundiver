import SwiftUI

/// The tracks that have a sound, as in the mixer: a click selects its sources, or only one of its channels. ⇧-click and ⌘-click select more than one.
struct SurroundSourceList: View {
    let sampler: SamplerModel

    var body: some View {
        let tracks = sampler.order.filter { sampler.tracks[$0].sample != nil }, all = sampler.shownSources
        VStack(alignment: .leading, spacing: 4) {
            Button { sampler.selectSources(all) } label: {
                SamplerPill(fill: !all.isEmpty && sampler.selectedSources.count == all.count ? AnyShapeStyle(Color(nsColor: SurroundColors.panel)) : nil, isWide: true) {
                    Text("All Sources").frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.plain)
            .disabled(all.isEmpty)
            .help("Select them all, to move them together (⌘A)")
            .padding(.bottom, 2)
            // Not in a scroll view that has nothing to scroll.
            ViewThatFits(in: .vertical) {
                rows(tracks)
                ScrollView(.vertical) { rows(tracks) }.scrollIndicators(.never)
            }
            Spacer(minLength: 0)
        }
    }

    private func rows(_ tracks: [Int]) -> some View { VStack(spacing: 4) { ForEach(tracks, id: \.self) { row($0) } } }

    /// The channels of a sound that has more than two are under its name.
    private func row(_ track: Int) -> some View {
        let sources = sampler.sources(ofTrack: track), color = Color(nsColor: SurroundColors.color(ofTrack: track))
        let isSelected = sources.contains(where: sampler.surround.selection.contains)
        return VStack(spacing: 0) {
            HStack(spacing: 4) {
                name(track, sources, color, isSelected: isSelected)
                if sources.count == 2 { ForEach(sources, id: \.self) { channel($0, color).frame(width: 16) } }
            }
            .frame(height: 24)
            if sources.count > 2 {
                HStack(spacing: 2) { ForEach(sources, id: \.self) { channel($0, color) } }
                    .padding(.bottom, 4)
            }
        }
        .font(.caption)
        .padding(.horizontal, 6)
        .background(color.opacity(isSelected ? 0.25 : 0), in: .rect(cornerRadius: 5))
        .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 5))
    }

    private func name(_ track: Int, _ sources: [SurroundSourceID], _ color: Color, isSelected: Bool) -> some View {
        let title = sampler.title(ofStrip: track), count = sources.count == 1 ? "Mono, one source" : sources.count == 2 ? "Stereo, two sources" : "\(sources.count) sources"
        let lfe = sampler.tracks[track].sample?.hasLFE == true ? ", and its LFE, which goes to that speaker" : ""
        return Button { select(sources) } label: {
            HStack(spacing: 5) {
                Circle().fill(color).frame(width: 8, height: 8)
                Text(sampler.tracks[track].name).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("\(title): \(sampler.tracks[track].name). \(count)\(lfe)")
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func channel(_ source: SurroundSourceID, _ color: Color) -> some View {
        let isOn = sampler.surround.selection.contains(source), title = sampler.speaker(of: source).title.lowercased()
        return Button { select([source]) } label: {
            Text(sampler.shortTitle(of: source))
                .font(.system(size: 9, weight: .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(isOn ? AnyShapeStyle(.black) : AnyShapeStyle(.secondary))
                .frame(maxWidth: .infinity)
                .frame(height: 16)
                .background(isOn ? AnyShapeStyle(color) : AnyShapeStyle(.quaternary), in: .rect(cornerRadius: 4))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("Only its \(title) \(sampler.sources(ofTrack: source.track).count > 2 ? "channel" : "side")")
        .accessibilityLabel("\(sampler.title(ofStrip: source.track)), \(title)")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func select(_ sources: [SurroundSourceID]) {
        let flags = NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags
        if flags.isDisjoint(with: [.shift, .command]) { sampler.selectSources(sources) } else { sampler.toggleSources(sources) }
    }
}
