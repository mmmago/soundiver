import SwiftUI

/// Everything an ENV or an LFO of the track can move, all at once: its own controls, those of the mixer, and the settings of the plugins. A click wires
/// one, or unwires it.
struct SamplerTargetList: View {
    let sampler: SamplerModel
    let source: SamplerSource

    var body: some View {
        let targets = Set(sampler.track.targets(of: source))
        SamplerPickPanel(groups: sampler.targetGroups(movedBy: source), isChosen: targets.contains) { sampler.toggle($0) }
    }
}

extension SamplerModel {
    /// All that a source can move for the track selected. nil: it isn't chosen yet.
    func targetGroups(movedBy source: SamplerSource?) -> [SamplerPickGroup<SamplerTarget>] {
        controlGroups(strips: [track] + heardTracks + [master]).compactMap { group in
            group.filter { item in source.map { SamplerPatch.canMove($0, item.id, on: selection) } ?? true }
        }
    }

    /// The other tracks that have a sound, as they are in the mixer.
    private var heardTracks: [SamplerTrack] { order.map { tracks[$0] }.filter { $0.id != selection && $0.sample != nil } }

    private func controlGroups(strips: [SamplerTrack]) -> [SamplerPickGroup<SamplerTarget>] {
        typealias Group = SamplerPickGroup<SamplerTarget>
        func items(_ parameters: [SamplerParameter], strip: Int) -> [Group.Item] { parameters.map { .init(id: .parameter($0, strip: strip), title: $0.title) } }
        var groups: [Group] = []
        if track.sample != nil {
            groups = SamplerParameter.sections.map { Group($0.title, items($0.parameters, strip: selection)) }
            groups += addedLFOs.map { lfo in Group(SamplerLFO.title(lfo), id: "Control LFO \(lfo)", SamplerParameter.ofLFO.map { .init(id: .lfo(lfo, $0, strip: selection), title: $0.title) }) }
        }
        // Its own strip first, then those that are heard.
        groups += strips.map { strip in
            Group("Mixer: \(title(ofStrip: strip.id))", perLine: strip.id == selection ? 1 : 2, items(SamplerParameter.allCases.filter { $0.isOfMixer && ($0 != .solo || !strip.isMaster) }, strip: strip.id))
        }
        // The sources in the room: the whole track, then each channel of a sound that has several. With more than two, only where they are: all of it wouldn't fit on a screen.
        for strip in strips where !strip.isMaster && strip.sample != nil {
            let isOwn = strip.id == selection, name = isOwn ? "Surround" : "Surround: \(title(ofStrip: strip.id))"
            let whole = SurroundSourceID(track: strip.id, side: .mono), channels = isOwn ? sources(ofTrack: strip.id).filter { $0 != whole } : []
            groups.append(Group(name, perLine: isOwn ? 1 : 2, SurroundParameter.allCases.map { .init(id: .source($0, whole), title: $0.title) }))
            for id in channels {
                let title = channels.count > 2 ? shortTitle(of: id) : speaker(of: id).title + " Side"
                groups.append(Group("\(name), \(title)", SurroundParameter.allCases.map { .init(id: .source($0, id), title: $0.title, isOnlyFound: channels.count > 2 && $0 != .x && $0 != .y) }))
            }
        }
        for (strip, chain) in player.effects.enumerated() {
            groups += chain.slots.map { slot in
                Group("\(slot.plugin.name) (\(title(ofStrip: strip)))", id: slot.id.uuidString, slot.parameters.map { .init(id: .plugin(slot: slot.id, strip: strip, parameter: $0.id), title: $0.name) })
            }
        }
        return groups
    }

    /// All that can move a control of the track selected. `target` nil: it isn't chosen yet.
    func sourceGroups(moving target: SamplerTarget?) -> [SamplerPickGroup<SamplerSource>] {
        typealias Group = SamplerPickGroup<SamplerSource>
        func items(_ sources: [SamplerSource]) -> [Group.Item] { sources.map { .init(id: $0, title: title(of: $0)) } }
        var groups: [Group] = []
        if let lastMIDI { groups.append(Group("Last Moved", items([.midi(lastMIDI)]))) }
        groups += [
            Group("Levels", items(([track] + heardTracks + [master]).flatMap { [.level(strip: $0.id), .amp(strip: $0.id)] })),
            Group("LFOs", items(addedLFOs.map(SamplerSource.lfo))),
            Group("ENVs", items(addedENVs.map(SamplerSource.env))),
            Group("Envelope Lines", items(SamplerLine.allCases.map { .setting(.parameter(SamplerParameter($0), strip: selection)) })),
            Group("Notes", SamplerNoteSource.allCases.map { .init(id: .note($0), title: $0.title, help: $0.help) }),
            Group("MIDI", items(SamplerMIDISource.named.map(SamplerSource.midi))),
            Group("Others", items([.mouseX, .mouseY, .constant])),
        ]
        // The place of every other control. The lines are there already.
        let strips = [track] + heardTracks + [master]
        groups += controlGroups(strips: strips).dropFirst(1).map { group in
            let isNamed = group.title.hasPrefix("Mixer") || group.title.hasPrefix("Surround")
            return Group(isNamed ? group.title : "Control: \(group.title)", id: "Setting \(group.id)", perLine: group.perLine, group.items.map { item in
                // Of the sources of the other tracks, where they are: with all their settings, 8 tracks wouldn't fit on a laptop's screen.
                var isOnlyFound = item.isOnlyFound
                if case .source(let parameter, let source) = item.id, source.track != selection { isOnlyFound = parameter != .x && parameter != .y }
                return .init(id: .setting(item.id), title: item.title, isOnlyFound: isOnlyFound)
            })
        }
        for other in heardTracks {
            let name = title(ofStrip: other.id)
            let slots = other.lfos.indices.filter { other.lfos[$0].isAdded } + other.envs.indices.filter { other.envs[$0].isAdded }.map { SamplerLFO.count + $0 }
            groups.append(Group("\(name): LFOs and ENVs", perLine: 2, slots.map { .init(id: .remote($0, track: other.id), title: SamplerSource(slot: $0).title) }))
            groups.append(Group("\(name): Controls", perLine: 2, SamplerParameter.sections.flatMap(\.parameters).map { .init(id: .setting(.parameter($0, strip: other.id)), title: $0.title) }))
        }
        // More than a hundred, by their number only.
        let others = (0..<120).filter { !SamplerMIDISource.named.contains(.controller($0)) }
        groups.append(Group("MIDI Controllers (CC)", perLine: 5, others.map { .init(id: .midi(.controller($0)), title: SamplerMIDISource.controller($0).title, short: "\($0)") }))
        return groups.compactMap { group in
            group.filter { item in target.map { SamplerPatch.canMove(item.id, $0, on: selection) } ?? true }
        }
    }
}
