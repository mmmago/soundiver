/// The modulations of every track that do something, as routes: for the audio thread, and for what is shown.
struct SamplerPatch {
    /// What has the slots of each track after the LFOs' and the ENVs'. A row keeps its slot while it's turned off.
    private(set) var extras: [[SamplerSource]]
    /// Those that move each control, whatever their track.
    private(set) var routes: [SamplerTarget: [SamplerRoute]] = [:]
    /// The controls moved, in the order of the tracks and of their rows.
    private(set) var targets: [SamplerTarget] = []
    /// The slots of each track that move something, here or from another track.
    private(set) var used: [UInt64]
    /// The LFOs of each track that have an end of their range moved: they keep to it themselves, and so does what follows it.
    private(set) var movedRanges: [UInt64]

    /// Something is about where the sources are in the room, which has to be known.
    private(set) var usesRoom = false

    init(_ tracks: [SamplerTrack], room: SurroundState = .init()) {
        extras = Array(repeating: [], count: tracks.count)
        used = Array(repeating: 0, count: tracks.count)
        movedRanges = tracks.map { track in
            track.modulations.reduce(0) { moved, row in
                guard row.isOn, row.source != nil, case .lfo(let lfo, let end, track.id)? = row.target, end == .lfoLow || end == .lfoHigh else { return moved }
                return moved | 1 << UInt64(lfo)
            }
        }
        for (index, track) in tracks.enumerated() where track.sample != nil {
            for row in track.modulations {
                guard let source = row.source, let slot = slot(of: source, on: index, tracks) else { continue }
                if case .setting(.source) = source { usesRoom = true }
                guard row.isOn, let target = row.target, Self.canMove(source, target, on: track.id) else { continue }
                let range = isRanged(source, as: row.range, on: index, tracks) ? SamplerLFO.Range() : row.range
                for (target, shift) in Self.moved(by: target, tracks, room) {
                    if routes[target] == nil { targets.append(target) }
                    routes[target, default: []].append(SamplerRoute(track: index, slot: slot, amount: row.amount, low: range.low, high: range.high, shift: shift))
                }
                if case .source = target { usesRoom = true }
                used[index] |= 1 << UInt64(slot)
                if case .remote(let other, let track) = source { used[track] |= 1 << UInt64(other) }
            }
        }
    }

    /// The controls that a row moves: the one it says, or all the channels of its sound for a whole track, as far from each other along their line as they are. None for a channel that the sound doesn't have.
    private static func moved(by target: SamplerTarget, _ tracks: [SamplerTrack], _ room: SurroundState) -> [(SamplerTarget, shift: Double)] {
        guard case .source(let parameter, let source) = target else { return [(target, 0)] }
        let sides = tracks.indices.contains(source.track) ? tracks[source.track].sample?.sources ?? [.mono] : [.mono]
        guard source.side == .mono else { return sides.contains(source.side) ? [(target, 0)] : [] }
        let all = sides.map { SurroundSourceID(track: source.track, side: $0) }
        return all.map { (.source(parameter, $0), parameter == .start ? room[$0].start - room[all[0]].start : 0) }
    }

    /// nil when there's nothing there, or no slot left.
    private mutating func slot(of source: SamplerSource, on track: Int, _ tracks: [SamplerTrack]) -> Int? {
        if let slot = source.slot { return slot }
        if case .remote(_, let other) = source { guard other != track, tracks.indices.contains(other), tracks[other].sample != nil else { return nil } }
        if let place = extras[track].firstIndex(of: source) { return SamplerSource.fixedCount + place }
        guard extras[track].count < SamplerSource.slotCount - SamplerSource.fixedCount else { return nil }
        extras[track].append(source)
        return SamplerSource.fixedCount + extras[track].count - 1
    }

    /// The source is an LFO that already keeps to that range, which is moved.
    private func isRanged(_ source: SamplerSource, as range: SamplerLFO.Range, on index: Int, _ tracks: [SamplerTrack]) -> Bool {
        let (lfo, track): (Int, Int)
        switch source {
        case .lfo(let own): (lfo, track) = (own, index)
        case .remote(let slot, let other) where slot < SamplerLFO.count: (lfo, track) = (slot, other)
        default: return false
        }
        return movedRanges[track] & 1 << UInt64(lfo) != 0 && tracks[track].lfos[lfo].range == range
    }

    /// Not itself. And what is in the notes of a track is only moved by its own rows.
    static func canMove(_ source: SamplerSource, _ target: SamplerTarget, on track: Int) -> Bool {
        if source == .setting(target) { return false }
        switch target {
        case .lfo(let index, _, let strip): return strip == track && source != .lfo(index)
        case .parameter(let parameter, let strip): return parameter.isOfStrip || strip == track
        case .plugin, .source: return true
        }
    }

    /// Those of the track that only run while something plays.
    func ofNotes(_ track: Int) -> UInt64 {
        extras[track].enumerated().reduce(SamplerLFOState.envs) { sources, extra in
            Self.isOfNotes(extra.element, on: track) ? sources | 1 << UInt64(SamplerSource.fixedCount + extra.offset) : sources
        }
    }

    private static func isOfNotes(_ source: SamplerSource, on track: Int) -> Bool {
        switch source {
        case .note(.count): false
        case .note, .midi(.keyPressure): true
        case .setting(.parameter(let parameter, let strip)): parameter.line != nil && strip == track
        default: false
        }
    }
}
