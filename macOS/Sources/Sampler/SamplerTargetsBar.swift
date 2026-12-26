import SwiftUI

/// What an ENV or an LFO of the track moves: "+ Wire", the list of all that can be moved, then a chip for each control.
struct SamplerTargetsBar: View {
    let sampler: SamplerModel
    let source: SamplerSource
    @State private var isListShown = false

    private var isWiring: Bool { sampler.wiring == .shown }
    private var color: Color { Color(nsColor: source.color) }

    var body: some View {
        HStack(spacing: 6) {
            Button { if isWiring { sampler.stopWiring() } else { sampler.startWiring() } } label: {
                SamplerPill(fill: isWiring ? AnyShapeStyle(color) : nil) {
                    HStack(spacing: 3) {
                        Image(systemName: "plus").font(.system(size: 9, weight: .bold))
                        Text("Wire")
                    }
                    .foregroundStyle(isWiring ? AnyShapeStyle(.black) : AnyShapeStyle(.primary))
                }
            }
            .buttonStyle(.plain)
            .help("Then click the control that \(source.title) should move, or turn one in the window of a plugin of the sampler")
            .accessibilityValue(isWiring ? "On" : "Off")
            Button { isListShown = true } label: { SamplerPill { Image(systemName: "list.bullet") } }
                .buttonStyle(.plain)
                .help("Everything that \(source.title) can move, the plugins' settings too")
                .accessibilityLabel("Wire to…")
                .popover(isPresented: $isListShown, arrowEdge: .top) { SamplerTargetList(sampler: sampler, source: source) }
            if isWiring {
                Text("Click a control, or turn one in a plugin's window. Esc to cancel.")
                    .font(.caption)
                    .foregroundStyle(color)
                    .lineLimit(2)
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) { ForEach(sampler.targets(of: source), id: \.self, content: chip) }
                }
                .scrollIndicators(.never)
                .scrollBounceBehavior(.basedOnSize)
            }
            Spacer(minLength: 0)
        }
    }

    private func chip(_ target: SamplerTarget) -> some View {
        let title = sampler.title(of: target)
        return SamplerPill(fill: AnyShapeStyle(color.opacity(0.25))) {
            HStack(spacing: 5) {
                Text(title).frame(maxWidth: 200)
                Button { sampler.toggle(target) } label: {
                    Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(.secondary).frame(width: 12, height: 18).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help("Unwire “\(title)”: it goes back to its own setting")
                .accessibilityLabel("Unwire \(title)")
            }
        }
        .help(travel(of: target) ?? title)
    }

    /// From where to where it goes, in its own values.
    private func travel(of target: SamplerTarget) -> String? {
        guard let row = sampler.track.modulations.first(where: { $0.source == source && $0.target == target }) else { return nil }
        let places = [0, 1].map { sampler.position($0, sampler.modulation(row.id) ?? row) }
        let parameter: SamplerParameter
        switch target {
        case .parameter(let moved, _), .lfo(_, let moved, _): parameter = moved
        case .source(let moved, _): return "\(sampler.title(of: target)): from \(moved.text(at: places[0])) to \(moved.text(at: places[1]))" + (row.isOn ? "" : ". Turned off (MOD).")
        case .plugin: return nil
        }
        let track = target.strip == SamplerRenderer.master ? sampler.master : sampler.tracks[target.strip]
        var isReadFrom = "where \(source.title) is at the start"
        if case .lfo = source { isReadFrom = "the LFO running on by itself" }
        let ends = places.map { parameter.text(at: $0, on: track) }
        return "\(sampler.title(of: target)): from \(ends[0]) to \(ends[1])" + (parameter.isReadAtStart ? ". Read when a note starts, from \(isReadFrom)." : "") + (row.isOn ? "" : ". Turned off (MOD).")
    }
}
