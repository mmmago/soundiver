import Foundation
import Observation
import simd

/// The room of the sampler and its panel: the speakers, the sources of the tracks, those that are selected. Only the speakers are kept from one launch to the next.
@MainActor @Observable
final class SamplerSurround {
    /// The panel is open.
    var isShown = false { didSet { if !isShown { isDrawing = false } } }
    /// The next drag in the room draws a line for the sources selected.
    var isDrawing = false
    private(set) var state = SurroundState()
    var selection: Set<SurroundSourceID> = []
    /// Where the master is among the modules: the panel is beside it.
    var masterFrame: CGRect?

    @ObservationIgnored var changed: (SurroundState) -> Void = { _ in }
    /// nil: nothing is read nor saved, for the tests.
    @ObservationIgnored private let defaults: UserDefaults?
    private static let key = "samplerSurroundFormat"

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        if let format = defaults?.string(forKey: Self.key).flatMap(ChannelFormat.init), SurroundLayout.formats.contains(format) { state.chosenFormat = format }
    }

    /// Without a step to undo: `SamplerModel.editRoom`.
    func set(_ new: SurroundState) {
        let new = new.needing(state.neededFormat)
        guard new != state else { return }
        if new.chosenFormat != state.chosenFormat { defaults?.set(new.chosenFormat?.rawValue, forKey: Self.key) }
        state = new
        changed(new)
    }

    /// The speakers that the sounds of the tracks need have changed: they're there at once, unless the user chose others.
    func need(_ format: ChannelFormat) {
        guard format != state.neededFormat else { return }
        let old = state.format
        state = state.needing(format)
        if state.format != old { changed(state) }
    }

    /// Something else than plain stereo is heard, also with the panel closed.
    var isUsed: Bool { state.format != .stereo || state.sources.contains { !$0.isAtHome } }
}

// MARK: The sources of the tracks

extension SamplerModel {
    /// Changes the room: a step to undo by itself, or part of the gesture under way.
    func editRoom(_ change: (inout SurroundState) -> Void) {
        edit {
            var state = surround.state
            change(&state)
            surround.set(state)
        }
    }

    /// Those of a track: one for each channel of its sound but the LFE, as they're shown. None without a sound.
    func sources(ofTrack track: Int) -> [SurroundSourceID] {
        guard tracks.indices.contains(track), let sample = tracks[track].sample else { return [] }
        return sample.sources.map { .init(track: track, side: $0) }
    }

    /// The channel of its sound that a source is: "L", "Lrs". Empty for a sound with only one.
    func shortTitle(of source: SurroundSourceID) -> String { source.side == .mono ? "" : speaker(of: source).shortTitle }

    func speaker(of source: SurroundSourceID) -> Speaker { tracks[source.track].sample?.speaker(of: source.side) ?? source.side.speaker }

    /// Those selected, each track around the room: along a line, they follow each other as they do there.
    private var turningSources: [SurroundSourceID] {
        order.flatMap { track in sources(ofTrack: track).filter(surround.selection.contains).sorted { $0.side.turn < $1.side.turn } }
    }

    /// As the tracks are in the mixer.
    var shownSources: [SurroundSourceID] { order.flatMap(sources) }
    var selectedSources: [SurroundSourceID] { shownSources.filter(surround.selection.contains) }

    /// A setting of all those selected, for what moves it: the whole track when all its channels are.
    func selectedTargets(_ parameter: SurroundParameter) -> [SamplerTarget] {
        order.flatMap { track in
            let all = sources(ofTrack: track), chosen = all.filter(surround.selection.contains)
            return chosen.isEmpty ? [] : chosen.count == all.count ? [SurroundSourceID(track: track, side: .mono)] : chosen
        }.map { .source(parameter, $0) }
    }

    /// The first one selected has a line, or something gives it one.
    var hasLine: Bool { selectedSources.first.map { surround.state[$0].path != nil || !sources(moving: .source(.line, $0)).isEmpty } ?? false }

    /// Their track is then the one shown in the window.
    func selectSources(_ sources: some Sequence<SurroundSourceID>) {
        let chosen = Set(sources)
        if chosen != surround.selection { surround.selection = chosen }
        if let first = chosen.min(by: { $0.index < $1.index })?.track, !chosen.contains(where: { $0.track == selection }) { selection = first }
    }

    /// One more, or one less.
    func toggleSources(_ sources: [SurroundSourceID]) {
        selectSources(sources.allSatisfy(surround.selection.contains) ? surround.selection.subtracting(sources) : surround.selection.union(sources))
    }

    /// Another track is shown in the window: its sources are selected, unless one already is.
    func followSelection() {
        let sources = sources(ofTrack: selection)
        if !sources.isEmpty, !sources.contains(where: surround.selection.contains) { surround.selection = Set(sources) }
    }

    /// The panel is on screen: not while the mixer is folded or hidden, nor while the modules are moved.
    var isSurroundSeen: Bool { surround.isShown && !layout.isArranging }

    func toggleSurround() {
        surround.isShown.toggle()
        if surround.isShown {
            followSelection()
            if selectedSources.isEmpty { surround.selection = Set(shownSources.prefix(1).flatMap { self.sources(ofTrack: $0.track) }) }
        }
    }

    // MARK: Their lines

    /// Every source selected goes along that line. Those that had none are spread along it: the channels of a sound aren't in the same place.
    func follow(_ preset: SurroundPreset) {
        let sources = turningSources, path = SurroundPath.preset(preset)
        editRoom { room in
            let spreads = sources.allSatisfy { room[$0].path == nil }
            for (place, source) in sources.enumerated() {
                room[source].follow(path)
                if spreads { room[source].start = Self.share(place, of: sources.count) }
            }
        }
    }

    /// Evenly, on both sides of the beginning.
    private static func share(_ place: Int, of count: Int) -> Double {
        let share = (Double(place) + 0.5) / Double(count) - 0.5
        return share < 0 ? share + 1 : share
    }

    /// How far from a line that was drawn its sources may be.
    private static let widest = 0.25

    /// The line drawn in the room. Several sources go along it together, side by side as they were, but closer.
    func followLine(_ points: [SIMD2<Double>]) {
        let sources = selectedSources
        guard !sources.isEmpty, let line = SurroundTable.drawn(points) else { return }
        editRoom { room in
            let middle = sources.reduce(SIMD2<Double>.zero) { $0 + room[$1].anchor } / Double(sources.count)
            let farthest = sources.map { length(room[$0].anchor - middle) }.max() ?? 0, scale = farthest > Self.widest ? Self.widest / farthest : 1
            for source in sources {
                let place = line.center + (room[source].anchor - middle) * scale
                room[source].follow(.drawn(line.table))
                (room[source].center, room[source].size, room[source].angle) = (place.clamped(lowerBound: SIMD2(-1, -1), upperBound: SIMD2(1, 1)), line.size, 0)
            }
        }
    }

    /// They stay where they were before they had a line.
    func stopSources() { editRoom { room in for source in selectedSources { room[source].path = nil } } }

    /// Back where sounds are at first, without a line.
    func resetSources(_ sources: [SurroundSourceID]) { editRoom { room in for source in sources { room[source] = SurroundSource(source.side) } } }

    /// They don't all start at the same place of their line.
    var isSpread: Bool {
        let starts = selectedSources.map { surround.state[$0].start }
        return starts.contains { $0 != starts[0] }
    }

    /// Evenly along their line, or all together.
    func toggleSpread() {
        let sources = turningSources, isSpread = isSpread
        editRoom { room in for (place, source) in sources.enumerated() { room[source].start = isSpread ? 0 : Self.share(place, of: sources.count) } }
    }

    /// All those selected become as one of them is set.
    func setSources<Value>(_ path: WritableKeyPath<SurroundSource, Value>, to value: Value) {
        editRoom { room in for source in selectedSources { room[source][keyPath: path] = value } }
    }
}
