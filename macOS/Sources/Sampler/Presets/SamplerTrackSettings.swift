/// All that a track is set to, without its sound nor what is the mixer's (its fader and its pan): what a preset keeps of it.
struct SamplerTrackSettings: Equatable, Codable, Sendable {
    /// Of the sound it was made with: the region and the lines are in its frames.
    var sampleRate = 48000.0
    var region = SampleRegion(frames: 48000)
    var portions = Portions()
    var playsPortions = false
    var triggersOnRelease = false
    var gain = 0.0
    var envelope = SamplerEnvelope()
    var tuning = SamplerTuning()
    var grain = SamplerGrain()
    var lines = SamplerLines()
    var lfos = SamplerLFO.atFirst
    var envs = SamplerENV.atFirst
    var modulations: [SamplerModulation] = []
    var voices = 32
    var isMuted = false
    var isSoloed = false

    init() {}

    init(_ track: SamplerTrack) {
        if let sample = track.sample { (sampleRate, region, portions) = (sample.sampleRate, track.region, track.portions) }
        (playsPortions, triggersOnRelease) = (track.playsPortions, track.triggersOnRelease)
        (gain, envelope, tuning, grain, lines) = (track.gain, track.envelope, track.tuning, track.grain, track.lines)
        (lfos, envs, modulations, voices) = (track.lfos, track.envs, track.modulations, track.voices)
        (isMuted, isSoloed) = (track.isMuted, track.isSoloed)
    }

    /// On a track that has a sound. On another one, S and E, the loop and the lines are where they were along the first one, and the fades last as long.
    func apply(to track: inout SamplerTrack) {
        guard let sample = track.sample else { return }
        let ratio = Double(sample.frames) / Double(max(1, region.frames))
        track.region = region.adapted(to: sample.frames, rate: sample.sampleRate / sampleRate)
        // Without any, those of the sound that is there stay.
        if !portions.isEmpty { track.portions = portions.scaled(by: ratio).relative(to: 0..<sample.frames) }
        (track.playsPortions, track.triggersOnRelease) = (playsPortions, triggersOnRelease)
        (track.gain, track.envelope, track.tuning, track.grain) = (gain, envelope, tuning, grain)
        track.lines = lines
        track.envs = envs
        if ratio != 1 {
            for line in SamplerLine.allCases { track.lines[line] = lines[line].scaled(by: ratio) }
            for index in envs.indices { track.envs[index].line = envs[index].line.scaled(by: ratio) }
        }
        (track.lfos, track.modulations, track.voices) = (lfos, modulations, voices)
        (track.isMuted, track.isSoloed) = (isMuted, isSoloed)
    }

    /// What was read from a file, which may have been changed by anything: the audio thread trusts all of it.
    func limited() -> Self {
        var result = self
        func limit(_ path: WritableKeyPath<Self, Double>, _ range: ClosedRange<Double>) { result[keyPath: path] = result[keyPath: path].clamped(range.lowerBound, range.upperBound) }
        limit(\.sampleRate, 8000...768_000)
        result.region = region.adapted(to: region.frames.clamped(1, 1 << 32), rate: 1)
        result.portions = Portions(Array(Portions(portions.ranges).relative(to: 0..<result.region.frames).ranges.prefix(SamplerPortionDraw.most)))
        limit(\.gain, SamplerParameter.gains)
        for path in [\Self.envelope.attack, \.envelope.decay, \.envelope.release] { limit(path, 0...SamplerEnvelope.longest) }
        limit(\.envelope.sustain, 0...1)
        limit(\.tuning.octave, SamplerTuning.octaves)
        limit(\.tuning.semitones, SamplerTuning.semitoneRange)
        limit(\.tuning.cents, SamplerTuning.centRange)
        for path in [\Self.grain.start, \.grain.smooth, \.grain.spread] { limit(path, 0...1) }
        limit(\.grain.density, SamplerGrain.densities)
        limit(\.grain.length, SamplerGrain.lengths)
        limit(\.grain.detune, 0...SamplerGrain.widestDetune)
        // Infinite: anywhere in the sound.
        limit(\.grain.spray, 0...Double.infinity)
        limit(\.grain.speed, 0...SamplerGrain.fastest)
        for (index, first) in SamplerLFO.atFirst.enumerated() {
            guard lfos.indices.contains(index) else { result.lfos.append(first); continue }
            result.lfos[index].rate = lfos[index].rate?.clamped(SamplerLFO.rates.lowerBound, SamplerLFO.rates.upperBound)
            if index < SamplerLFO.firstCount { result.lfos[index].isAdded = true }
        }
        for (index, first) in SamplerENV.atFirst.enumerated() {
            guard envs.indices.contains(index) else { result.envs.append(first); continue }
            if index < SamplerENV.firstCount { result.envs[index].isAdded = true }
        }
        result.lfos.removeLast(result.lfos.count - SamplerLFO.count)
        result.envs.removeLast(result.envs.count - SamplerENV.count)
        result.modulations = modulations.prefix(SamplerModulation.most).map { row in
            var row = row
            row.amount = row.amount.clamped(SamplerModulation.amounts.lowerBound, SamplerModulation.amounts.upperBound)
            if row.source?.isPossible == false { row.source = nil }
            if row.target?.isPossible == false { row.target = nil }
            return row
        }
        result.voices = SamplerTrack.voiceChoices.min { abs($0 - voices.clamped(1, 1000)) < abs($1 - voices.clamped(1, 1000)) }!
        return result
    }
}

extension SamplerTarget {
    /// About something that a sampler has.
    fileprivate var isPossible: Bool {
        switch self {
        case .parameter(let parameter, let strip): parameter.placeInLFO == nil && (0..<(parameter.isOfMixer ? SamplerRenderer.stripCount : SamplerRenderer.trackCount)).contains(strip)
        case .lfo(let lfo, let parameter, let strip): parameter.placeInLFO != nil && (0..<SamplerLFO.count).contains(lfo) && (0..<SamplerRenderer.trackCount).contains(strip)
        case .plugin(_, let strip, _): (0..<SamplerRenderer.stripCount).contains(strip)
        case .source(_, let source): (0..<SamplerRenderer.trackCount).contains(source.track)
        }
    }
}

extension SamplerSource {
    fileprivate var isPossible: Bool {
        switch self {
        case .lfo(let index): (0..<SamplerLFO.count).contains(index)
        case .env(let index): (0..<SamplerENV.count).contains(index)
        case .remote(let slot, let track): (0..<Self.fixedCount).contains(slot) && (0..<SamplerRenderer.trackCount).contains(track)
        case .midi(.controller(let number)): (0..<128).contains(number)
        case .level(let strip), .amp(let strip): (0..<SamplerRenderer.stripCount).contains(strip)
        case .setting(let target): target.isPossible
        case .note, .midi, .mouseX, .mouseY, .constant: true
        }
    }
}
