import Foundation

/// One of the tracks of the sampler: its sound, and what is done to it. Or the master, which has no sound: only a fader, a pan and mute.
/// Their effects are apart (`SamplerPlayer.effects`).
struct SamplerTrack: Identifiable, Equatable {
    enum Content: Equatable {
        case empty, loading, ready(SampleData), failed(String)
    }

    /// From 0. It stays the same wherever the track is moved to (`SamplerModel.order`).
    let id: Int
    var name = ""
    var content = Content.empty
    /// Which sound was asked for last: another one that comes after is dropped.
    var loadID: UUID?

    /// Of a preset, for the next sound of a track that has none.
    var waiting: SamplerTrackSettings?

    var region = SampleRegion(frames: 0)
    /// The parts of the sound selected on its waveform, in its frames. With "REGION", each note plays one of them, by chance.
    var portions = Portions()
    var playsPortions = false
    /// Its notes start when the keys go up ("REL. TRIG."), and are played once.
    var triggersOnRelease = false
    /// The AMP block's, in dB, before the fader.
    var gain = 0.0
    var envelope = SamplerEnvelope()
    var tuning = SamplerTuning()
    var grain = SamplerGrain()
    /// Drawn under the waveform.
    var lines = SamplerLines()
    /// What moves its controls, those of the mixer and the plugins, with what is wired to them and to all the rest.
    var lfos = SamplerLFO.atFirst
    var envs = SamplerENV.atFirst
    var modulations: [SamplerModulation] = []
    /// The most notes at once.
    var voices = 32
    static let voiceChoices = [1, 2, 4, 8, 16, 32, 64, SamplerRenderer.mostVoices]

    /// The fader of the mixer, from 0 to 1, with the same travel as the listening volume (`ListeningVolume`).
    var volume = ListeningVolume.unity
    var pan = StereoPan()
    var isMuted = false
    var isSoloed = false

    var isMaster: Bool { id == SamplerRenderer.master }

    /// Those that the notes play. nil: they play from S to E.
    var playedPortions: Portions? { playsPortions && !portions.isEmpty ? portions : nil }

    var sample: SampleData? { if case .ready(let sample) = content { sample } else { nil } }

    /// Those of its level: both sides for a sound that has one channel, as for its effects, or for none.
    var channelCount: Int { sample?.trackChannels ?? 2 }
    /// As the meters show them. Empty: as they are.
    var meterOrder: [Int] { sample.map { $0.channelCount > 2 ? $0.shownOrder : [] } ?? [] }

    /// A sound sent can go here.
    var isFree: Bool {
        switch content {
        case .empty, .failed: true
        case .loading, .ready: false
        }
    }

    /// The sound asked for as `loadID` has come, or not.
    mutating func load(_ content: Content, _ loadID: UUID?) {
        guard self.loadID == loadID, self.content == .loading else { return }
        self.content = content
        region = SampleRegion(frames: sample?.frames ?? 0)
        grain = firstGrain
        guard let sample else { return }
        if let waiting {
            waiting.apply(to: &self)
            self.waiting = nil
        }
        // What was selected in it, whatever the preset had.
        if !sample.portions.isEmpty { (portions, playsPortions) = (sample.portions, true) }
    }

    /// The grains as they are at first for its sound.
    var firstGrain: SamplerGrain { sample.map { .atFirst(seconds: Double($0.frames) / $0.sampleRate) } ?? SamplerGrain() }

    /// What an LFO, or anything else, is wired to in the track, turned on or not.
    func targets(of source: SamplerSource) -> [SamplerTarget] {
        modulations.reduce(into: []) { targets, row in
            if row.source == source, let target = row.target, !targets.contains(target) { targets.append(target) }
        }
    }

    /// Wires it, or unwires it.
    mutating func toggle(_ target: SamplerTarget, of source: SamplerSource) {
        let count = modulations.count
        modulations.removeAll { $0.source == source && $0.target == target }
        if modulations.count == count { modulations.append(SamplerModulation(source: source, target: target, range: range(of: source) ?? .init())) }
    }

    /// The range of one of its LFOs or of its ENVs. The other sources have none.
    func range(of source: SamplerSource) -> SamplerLFO.Range? {
        switch source {
        case .lfo(let index): lfos[index].range
        case .env(let index): envs[index].range
        default: nil
        }
    }

    mutating func setRange(_ range: SamplerLFO.Range, of source: SamplerSource) {
        switch source {
        case .lfo(let index): lfos[index].range = range
        case .env(let index): envs[index].range = range
        default: break
        }
    }

    /// Nothing else differs than the rates and the ranges of its LFOs and ENVs, and how much and how far its modulations go. And none of the LFOs and ENVs is
    /// back as it was at first, or no longer is ("Clear" comes and goes).
    func isSameButForAmounts(as other: SamplerTrack) -> Bool {
        guard modulations.count == other.modulations.count else { return false }
        var same = other
        for index in lfos.indices { (same.lfos[index].rate, same.lfos[index].range) = (lfos[index].rate, lfos[index].range) }
        for index in envs.indices { same.envs[index].range = envs[index].range }
        for index in modulations.indices { (same.modulations[index].amount, same.modulations[index].range) = (modulations[index].amount, modulations[index].range) }
        return same == self && zip(lfos, other.lfos).allSatisfy { $0.isAsAtFirst == $1.isAsAtFirst } && zip(envs, other.envs).allSatisfy { $0.isAsAtFirst == $1.isAsAtFirst }
    }

    /// The same track, with what differs between `from` and `to` as it is in `to`, for a step undone or redone. What belongs to a sound is
    /// left alone once the track has another one.
    func moving(from: SamplerTrack, to: SamplerTrack) -> SamplerTrack {
        var result = self
        func take<Value: Equatable>(_ field: WritableKeyPath<SamplerTrack, Value>) {
            if from[keyPath: field] != to[keyPath: field] { result[keyPath: field] = to[keyPath: field] }
        }
        if from.loadID == to.loadID {
            take(\.volume)
            take(\.pan)
            take(\.isMuted)
            take(\.isSoloed)
            guard loadID == from.loadID else { return result }
            take(\.waiting)
            if region.frames == to.region.frames {
                take(\.region)
                take(\.portions)
            }
            take(\.playsPortions)
            take(\.triggersOnRelease)
            take(\.gain)
            take(\.envelope)
            take(\.tuning)
            take(\.grain)
            take(\.voices)
            take(\.lines)
            take(\.lfos)
            take(\.envs)
            take(\.modulations)
        } else if loadID == from.loadID {
            // Its sound taken out, or back.
            result = to
            result.volume = volume
            result.pan = pan
        }
        return result
    }
}

// MARK: Where its controls are set

extension SamplerTrack {
    /// On the travel of the control, from 0 to 1. A line: where it is at S.
    func position(of parameter: SamplerParameter) -> Double {
        let rate = sample?.sampleRate ?? 48000, frames = Double(max(1, region.frames)), length = Double(max(1, region.length))
        func place(_ value: Double, in range: ClosedRange<Double>) -> Double { ((value - range.lowerBound) / (range.upperBound - range.lowerBound)).clamped(0, 1) }
        if let line = parameter.line { return (lines.height(of: line, at: Double(region.start)) + 1) / 2 }
        return switch parameter {
        case .octave: place(tuning.octave, in: SamplerTuning.octaves)
        case .semitones: place(tuning.semitones, in: SamplerTuning.semitoneRange)
        case .cents: place(tuning.cents, in: SamplerTuning.centRange)
        case .attack: SamplerEnvelope.position(ofSeconds: envelope.attack)
        case .decay: SamplerEnvelope.position(ofSeconds: envelope.decay)
        case .sustain: envelope.sustain
        case .release: SamplerEnvelope.position(ofSeconds: envelope.release)
        case .loop: region.isLooping ? 1 : 0
        case .loopStart: Double(region.loopStart) / frames
        case .loopEnd: Double(region.loopEnd) / frames
        case .crossfade: SamplerEnvelope.position(ofSeconds: Double(region.crossfade) / rate)
        case .grain: grain.isOn ? 1 : 0
        case .grainStart: grain.start
        case .grainDensity: SamplerGrain.position(ofDensity: grain.density)
        case .grainLength: SamplerGrain.position(ofLength: grain.length)
        case .grainSmooth: grain.smooth
        case .grainDetune: SamplerGrain.position(ofDetune: grain.detune)
        case .grainSpray: SamplerGrain.position(ofSpray: grain.spray, longest: length / rate)
        case .grainSpeed: SamplerGrain.position(ofSpeed: grain.speed)
        case .grainSpread: grain.spread
        case .start: Double(region.start) / frames
        case .end: Double(region.end) / frames
        case .fadeIn: Double(region.fadeIn) / length
        case .fadeOut: Double(region.fadeOut) / length
        case .voices: Double(Self.voiceChoices.firstIndex(of: voices) ?? 0) / Double(Self.voiceChoices.count - 1)
        case .gain: place(gain, in: SamplerParameter.gains)
        case .volume: volume
        case .pan: (pan.position + 1) / 2
        case .mute: isMuted ? 1 : 0
        case .solo: isSoloed ? 1 : 0
        case .ampLine, .panLine, .pitchLine, .highPass, .lowPass, .lfoRate, .lfoLow, .lfoHigh, .lfoShape: 0
        }
    }

    func position(ofLFO index: Int, _ parameter: SamplerParameter) -> Double {
        let lfo = lfos[index]
        return switch parameter {
        case .lfoRate: SamplerLFO.position(ofRate: lfo.rate ?? SamplerLFO.fittingRate(region, sampleRate: sample?.sampleRate ?? 48000))
        case .lfoLow: lfo.low
        case .lfoHigh: lfo.high
        case .lfoShape: Double(lfo.shape.rawValue) / Double(SamplerLFOShape.allCases.count - 1)
        default: 0
        }
    }
}
