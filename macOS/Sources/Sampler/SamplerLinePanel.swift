import SwiftUI

/// The lines of the track along its sound, then its ENVs and its LFOs, one per tab. They show the same part of the sound as the waveform, whatever their width.
/// Folded, only its title is left.
struct SamplerLinePanel: View {
    @Bindable var sampler: SamplerModel
    @Environment(\.waveformHighlightColor) private var highlightColor

    /// The lowest that a line, an ENV or an LFO can be.
    nonisolated static let least: CGFloat = 96

    var body: some View {
        let track = sampler.track, line = sampler.shownLine
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                SamplerFoldButton(title: "Envelope", isShown: $sampler.isLineShown)
                if sampler.isLineShown {
                    // With many of them in a small window, only their numbers.
                    ViewThatFits(in: .horizontal) {
                        tabs(track, isShort: false)
                        tabs(track, isShort: true)
                        ScrollView(.horizontal) { tabs(track, isShort: true) }.scrollIndicators(.never)
                    }
                    .padding(.leading, 2)
                    // It still folds.
                    .disabled(track.sample == nil)
                }
                Spacer(minLength: 0)
                if sampler.isLineShown {
                    switch sampler.shownSource {
                    case .lfo(let index)?: buttons(.lfo(index), isAsAtFirst: track.lfos[index].isAsAtFirst && track.targets(of: .lfo(index)).isEmpty, isFirst: index < SamplerLFO.firstCount) { sampler.clearLFO(index) } remove: { sampler.removeLFO(index) }
                    case .env(let index)?: buttons(.env(index), isAsAtFirst: track.envs[index].isAsAtFirst && track.targets(of: .env(index)).isEmpty, isFirst: index < SamplerENV.firstCount) { sampler.clearENV(index) } remove: { sampler.removeENV(index) }
                    default: if !track.lines[line].isEmpty { button("Clear", help: "Remove every point of the \(line.title) line") { sampler.track.lines[line] = Envelope() } }
                    }
                }
            }
            .frame(height: 20)
            if sampler.isLineShown {
                switch sampler.shownSource {
                case .lfo(let index)?: SamplerLFOPanel(sampler: sampler, index: index)
                case .env(let index)?: SamplerENVPanel(sampler: sampler, index: index)
                default:
                    SamplerLineEditor(sampler: sampler, subject: .line(line), color: highlightColor?.nsColor ?? .controlAccentColor)
                        .frame(minHeight: Self.least, maxHeight: .infinity)
                        .clipShape(.rect(cornerRadius: 6))
                }
            }
        }
    }

    @ViewBuilder private func buttons(_ source: SamplerSource, isAsAtFirst: Bool, isFirst: Bool, clear: @escaping () -> Void, remove: @escaping () -> Void) -> some View {
        if !isAsAtFirst { button("Clear", help: "Unwire \(source.title) from everything, and set it as it was at first", action: clear) }
        if !isFirst { button("Remove", help: "Take \(source.title) out of the track", action: remove) }
    }

    private func button(_ title: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { SamplerPill { Text(title) } }
            .buttonStyle(.plain)
            .help(help)
    }

    private func tabs(_ track: SamplerTrack, isShort: Bool) -> some View {
        HStack(spacing: 6) {
            ForEach(SamplerLine.allCases) { line in tab(line, isDrawn: !track.lines[line].isEmpty) }
            Divider().frame(height: 14)
            ForEach(sampler.addedENVs, id: \.self) { index in
                tab(.env(index), isShort: isShort, help: "A line along the sound that moves the controls wired to it, following the last note pressed")
                    .wireable(as: .env(index), in: sampler)
                    .contextMenu { if index >= SamplerENV.firstCount { Button("Remove \(SamplerENV.title(index))") { sampler.removeENV(index) } } }
            }
            addButton("ENV", help: "Add an ENV to the track", full: "A track has \(SamplerENV.count) ENVs at most", canAdd: sampler.canAddENV) { sampler.addENV() }
            Divider().frame(height: 14)
            ForEach(sampler.addedLFOs, id: \.self) { index in
                // Clicked while another one is being wired: its rate. While a modulation asks for its source: the LFO itself.
                tab(.lfo(index), isShort: isShort, help: "Moves the controls wired to it by itself, again and again")
                    .wireable([.lfoRate], ofLFO: index, isWired: sampler.shownSource != .lfo(index), in: sampler)
                    .contextMenu { if index >= SamplerLFO.firstCount { Button("Remove \(SamplerLFO.title(index))") { sampler.removeLFO(index) } } }
            }
            addButton("LFO", help: "Add an LFO to the track", full: "A track has \(SamplerLFO.count) LFOs at most", canAdd: sampler.canAddLFO) { sampler.addLFO() }
        }
        // The dots of what moves them, when it scrolls.
        .padding(.vertical, 2)
    }

    private func addButton(_ name: String, help: String, full: String, canAdd: Bool, add: @escaping () -> Void) -> some View {
        let isEnabled = canAdd || sampler.track.sample == nil
        return Button(action: add) {
            SamplerPill { Image(systemName: "plus").font(.system(size: 9, weight: .bold)) }
        }
        .buttonStyle(.plain)
        .disabled(!canAdd)
        .opacity(isEnabled ? 1 : 0.4)
        .help(isEnabled ? help : full)
        .accessibilityLabel("Add \(name)")
    }

    /// With a dot once it has points: what isn't shown is still heard.
    private func tab(_ line: SamplerLine, isDrawn: Bool) -> some View {
        tab(line.title, isShown: sampler.shownSource == nil && sampler.shownLine == line, dot: isDrawn ? highlightColor?.color ?? .accentColor : nil, help: line.help) { sampler.shownLine = line }
            .wireable(SamplerParameter(line), showsBar: true, in: sampler)
    }

    /// With a dot once it moves something.
    private func tab(_ source: SamplerSource, isShort: Bool, help: String) -> some View {
        let number = source.slot! % SamplerLFO.count
        return tab(isShort && number > 0 ? "\(number + 1)" : source.title, isShown: sampler.shownSource == source, dot: sampler.targets(of: source).isEmpty ? nil : Color(nsColor: source.color), help: help) {
            sampler.shownSource = source
        }
    }

    private func tab(_ title: String, isShown: Bool, dot: Color?, help: String, show: @escaping () -> Void) -> some View {
        Button(action: show) {
            SamplerPill(fill: isShown ? AnyShapeStyle(.quaternary) : nil) {
                HStack(spacing: 4) {
                    Text(title)
                    if let dot { Circle().fill(dot).frame(width: 5, height: 5) }
                }
            }
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityAddTraits(isShown ? .isSelected : [])
    }
}
