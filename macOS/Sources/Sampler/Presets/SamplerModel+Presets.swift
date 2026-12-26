import Foundation

extension SamplerModel {
    var keyboard: SamplerPreset.Keyboard {
        get { .init(velocityCurve: velocityCurve, keyVelocity: keyVelocity, transposition: transposition, holdsNotes: holdsNotes, usesPedal: usesPedal, playsAllTracks: playsAllTracks, baseNote: baseNote) }
        set {
            velocityCurve = newValue.velocityCurve
            keyVelocity = newValue.keyVelocity
            transposition = newValue.transposition
            if holdsNotes != newValue.holdsNotes { holdsNotes = newValue.holdsNotes }
            if usesPedal != newValue.usesPedal { usesPedal = newValue.usesPedal }
            if playsAllTracks != newValue.playsAllTracks { playsAllTracks = newValue.playsAllTracks }
            shiftOctave(by: (newValue.baseNote - baseNote) / 12)
        }
    }

    /// All that is set now. The tracks are known by their place in the mixer. Throws when a plugin can't give its settings.
    func preset() throws -> SamplerPreset {
        var preset = SamplerPreset()
        for (place, index) in order.enumerated() {
            let track = tracks[index], strip = try strip(track)
            // What a sound would find there counts too.
            if strip.settings != nil || !strip.effects.isEmpty || track.volume != ListeningVolume.unity || !track.pan.isCentered || strip.sources.contains(where: { !$0.isAtHome }) { preset.strips[place] = strip }
        }
        preset.master = try strip(master)
        preset.master.settings = SamplerTrackSettings(master)
        (preset.format, preset.isFormatAutomatic, preset.keyboard) = (surround.state.format, surround.state.chosenFormat == nil, keyboard)
        return preset
    }

    private func strip(_ track: SamplerTrack) throws -> SamplerPreset.Strip {
        var strip = SamplerPreset.Strip()
        strip.settings = track.sample == nil ? track.waiting : SamplerTrackSettings(track)
        if let rows = strip.settings?.modulations { strip.settings!.modulations = rows.map { $0.moved { place(of: $0) } slot: { $0 } } }
        (strip.volume, strip.pan) = (track.volume, track.pan.position)
        if !track.isMaster { strip.sources = SurroundSourceID.Side.allCases.map { surround.state[.init(track: track.id, side: $0)] } }
        let chain = player.effects[track.id]
        strip.effects = zip(chain.slots, try chain.snapshot()).map { slot, state in
            .init(id: slot.id, state: state, resting: player.restingValues(of: slot.id).map { .init(parameter: $0.key, value: $0.value) }.sorted { $0.parameter < $1.parameter })
        }
        return strip
    }

    private func place(of strip: Int) -> Int { order.firstIndex(of: strip) ?? strip }

    /// Sets everything as in the preset, in one step to undo, the effects too. The sounds stay; an empty track keeps its settings for the next one it gets. Returns what couldn't be loaded.
    func load(_ preset: SamplerPreset) async -> [String] {
        var failures: [String] = [], slots: [(place: Int, slots: [EffectSlot])] = [], ids: [UUID: UUID] = [:]
        // The master is the last one.
        for (place, strip) in (preset.strips + [preset.master]).enumerated() {
            guard let strip else { continue }
            var loaded: [EffectSlot] = []
            for effect in strip.effects {
                let (new, problems) = await EffectChain.slots(of: [effect.state])
                failures += problems
                guard let slot = new.first else { continue }
                for setting in effect.resting { slot.processor.setValue(setting.value, of: setting.parameter) }
                ids[effect.id] = slot.id
                loaded.append(slot)
            }
            slots.append((place, loaded))
        }
        set(preset, slots: slots, ids: ids)
        return failures
    }

    /// `slots`: its plugins, by the place of their track, the master's last, and `ids` what the preset calls them. Those that aren't there leave their modulations to be filled.
    func set(_ preset: SamplerPreset, slots: [(place: Int, slots: [EffectSlot])] = [], ids: [UUID: UUID] = [:]) {
        // As the mixer is now.
        let strips = order + [SamplerRenderer.master]
        func settings(_ strip: SamplerPreset.Strip) -> SamplerTrackSettings? {
            guard var settings = strip.settings else { return nil }
            settings.modulations = settings.modulations.map { $0.moved { strips.indices.contains($0) ? strips[$0] : $0 } slot: { ids[$0] } }
            return settings
        }
        apply(effects: slots.map { (strips[$0.place], $0.slots) }, keyboard: preset.keyboard) { tracks, master, room in
            room.chosenFormat = preset.isFormatAutomatic ?? (preset.format == .stereo) ? nil : preset.format
            for (place, strip) in preset.strips.enumerated() {
                guard let strip else { continue }
                let index = strips[place]
                (tracks[index].volume, tracks[index].pan) = (strip.volume, StereoPan(strip.pan))
                for (side, source) in zip(SurroundSourceID.Side.allCases, strip.sources) { room[.init(track: index, side: side)] = source }
                guard let settings = settings(strip) else { continue }
                if tracks[index].sample == nil { tracks[index].waiting = settings } else { settings.apply(to: &tracks[index]) }
            }
            (master.volume, master.pan, master.isMuted) = (preset.master.volume, StereoPan(preset.master.pan), preset.master.settings?.isMuted ?? false)
        }
    }
}

extension SamplerModulation {
    /// The same row about other tracks and plugins: `slot` gives nil for a plugin that isn't there, which leaves the row to be filled.
    fileprivate func moved(_ strip: (Int) -> Int, slot: (UUID) -> UUID?) -> SamplerModulation {
        var row = SamplerModulation(source: source?.moved(strip, slot: slot), target: target?.moved(strip, slot: slot), range: range)
        (row.isOn, row.amount) = (isOn, amount)
        return row
    }
}

extension SamplerTarget {
    fileprivate func moved(_ strip: (Int) -> Int, slot: (UUID) -> UUID?) -> SamplerTarget? {
        switch self {
        case .parameter(let parameter, let track): .parameter(parameter, strip: strip(track))
        case .lfo(let lfo, let parameter, let track): .lfo(lfo, parameter, strip: strip(track))
        case .plugin(let id, let track, let parameter): slot(id).map { .plugin(slot: $0, strip: strip(track), parameter: parameter) }
        case .source(let parameter, let source): .source(parameter, .init(track: strip(source.track), side: source.side))
        }
    }
}

extension SamplerSource {
    fileprivate func moved(_ strip: (Int) -> Int, slot: (UUID) -> UUID?) -> SamplerSource? {
        switch self {
        case .remote(let slot, let track): .remote(slot, track: strip(track))
        case .level(let track): .level(strip: strip(track))
        case .amp(let track): .amp(strip: strip(track))
        case .setting(let target): target.moved(strip, slot: slot).map(SamplerSource.setting)
        case .env, .lfo, .note, .midi, .mouseX, .mouseY, .constant: self
        }
    }
}
