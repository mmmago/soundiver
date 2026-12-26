import Foundation

/// A control of the sampler that a modulation can move, and that can move others. Its value is then from 0 to 1 along the control's travel.
enum SamplerParameter: Int, CaseIterable, Identifiable, Sendable {
    // The lines, each note by itself.
    case ampLine, panLine, pitchLine, highPass, lowPass
    case octave, semitones, cents
    case attack, decay, sustain, release
    case loop, loopStart, loopEnd, crossfade
    case grain, grainStart, grainDensity, grainLength, grainSmooth, grainDetune, grainSpray, grainSpeed, grainSpread
    /// Of another LFO of the track (`SamplerTarget.lfo`).
    case lfoRate, lfoLow, lfoHigh, lfoShape
    // Read when a note starts, which keeps them.
    case start, end, fadeIn, fadeOut, voices
    // The track's, whatever its notes: moved from the last one on. All but the gain can also be another track's, or the master's.
    case gain, volume, pan, mute, solo

    var id: Self { self }

    /// Its place in the masks of `SamplerTrackWiring`.
    var bit: UInt64 { 1 << UInt64(rawValue) }
    static func bits(_ parameters: ClosedRange<Self>) -> UInt64 { (parameters.lowerBound.rawValue...parameters.upperBound.rawValue).reduce(0) { $0 | 1 << UInt64($1) } }

    /// Not of a track's notes.
    var isOfStrip: Bool { self >= .gain }
    /// Has one in each strip of the mixer. The master has no solo.
    var isOfMixer: Bool { self >= .volume }

    /// Its place among those of an LFO.
    var placeInLFO: Int? { self >= .lfoRate && self <= .lfoShape ? rawValue - Self.lfoRate.rawValue : nil }

    /// How the list shows those of the track itself.
    static let sections: [(title: String, parameters: [SamplerParameter])] = [
        ("Envelope Lines", [.ampLine, .panLine, .pitchLine, .highPass, .lowPass]), ("Amp and Pitch", [.gain, .octave, .semitones, .cents]),
        ("Sound", [.start, .end, .fadeIn, .fadeOut, .voices]), ("Loop", [.loop, .loopStart, .loopEnd, .crossfade]),
        ("Grain", [.grain, .grainStart, .grainDensity, .grainLength, .grainSmooth, .grainDetune, .grainSpray, .grainSpeed, .grainSpread]), ("ADSR", [.attack, .decay, .sustain, .release]),
    ]
    static let ofLFO: [SamplerParameter] = [.lfoRate, .lfoLow, .lfoHigh, .lfoShape]

    var title: String {
        switch self {
        case .ampLine: "AMP Line"
        case .panLine: "PAN Line"
        case .pitchLine: "PITCH Line"
        case .highPass: "HPF"
        case .lowPass: "LPF"
        case .octave: "Oct"
        case .semitones: "Semi"
        case .cents: "Cents"
        case .attack: "Attack"
        case .decay: "Decay"
        case .sustain: "Sustain"
        case .release: "Release"
        case .loop: "Loop"
        case .loopStart: "Loop Start"
        case .loopEnd: "Loop Stop"
        case .crossfade: "XFade"
        case .grain: "Grain"
        case .grainStart: "Grain Start"
        case .grainDensity: "Grain Density"
        case .grainLength: "Grain Length"
        case .grainSmooth: "Grain Smooth"
        case .grainDetune: "Grain Detune"
        case .grainSpray: "Grain Spray"
        case .grainSpeed: "Grain Speed"
        case .grainSpread: "Grain Spread"
        case .lfoRate: "Rate"
        case .lfoLow: "Range Low"
        case .lfoHigh: "Range High"
        case .lfoShape: "Shape"
        case .start: "Start"
        case .end: "End"
        case .fadeIn: "Fade In"
        case .fadeOut: "Fade Out"
        case .voices: "Voices"
        case .gain: "Gain"
        case .volume: "Volume"
        case .pan: "Pan"
        case .mute: "Mute"
        case .solo: "Solo"
        }
    }

    /// In a row of the list of modulations, which is narrow.
    var shortTitle: String {
        switch self {
        case .ampLine, .panLine, .pitchLine: line!.title
        case .loopStart: "L. Start"
        case .loopEnd: "L. Stop"
        case .grainStart, .grainDensity, .grainLength, .grainSmooth, .grainDetune, .grainSpray, .grainSpeed, .grainSpread: title.replacingOccurrences(of: "Grain ", with: "G. ")
        case .lfoLow: "Low"
        case .lfoHigh: "High"
        default: title
        }
    }

    var line: SamplerLine? {
        switch self {
        case .ampLine: .amp
        case .panLine: .pan
        case .pitchLine: .pitch
        case .highPass: .highPass
        case .lowPass: .lowPass
        default: nil
        }
    }

    init(_ line: SamplerLine) {
        self = switch line {
        case .amp: .ampLine
        case .pan: .panLine
        case .pitch: .pitchLine
        case .highPass: .highPass
        case .lowPass: .lowPass
        }
    }

    // MARK: Values, also on the audio thread

    static func value(_ position: Double, in range: ClosedRange<Double>) -> Double { range.lowerBound + position * (range.upperBound - range.lowerBound) }
    static let gains = -24.0...24.0

    /// Which of `count` choices.
    static func choice(_ position: Double, of count: Int) -> Int { min(count - 1, max(0, Int(position * Double(count)))) }

    /// How a control takes a place on its travel: as it is, or as the nearest of its settings.
    enum Steps: Hashable, Sendable {
        case none
        /// This many choices along the travel, each as long as the others.
        case choices(Int)
        /// This many steps from one end to the other.
        case steps(Int)

        func taken(_ position: Double) -> Double {
            switch self {
            case .none: position
            case .choices(let count): Double(SamplerParameter.choice(position, of: count)) / Double(count - 1)
            case .steps(let count): (position * Double(count)).rounded() / Double(count)
            }
        }
    }

    @MainActor var steps: Steps {
        switch self {
        case .octave: .steps(Int(SamplerTuning.octaves.upperBound - SamplerTuning.octaves.lowerBound))
        case .semitones: .steps(Int(SamplerTuning.semitoneRange.upperBound - SamplerTuning.semitoneRange.lowerBound))
        case .voices: .choices(SamplerTrack.voiceChoices.count)
        case .loop, .grain, .mute, .solo: .choices(2)
        default: .none
        }
    }

    /// By a note, which then keeps it.
    var isReadAtStart: Bool { self >= .start && self <= .voices }

    /// What a place on its travel means, on a track.
    @MainActor func text(at position: Double, on track: SamplerTrack) -> String {
        let rate = track.sample?.sampleRate ?? 48000
        func signed(_ value: Double) -> String { value.formatted(.number.sign(strategy: .always(includingZero: false)).precision(.fractionLength(0))) }
        func time(_ frames: Int) -> String { TimeText.string(position * Double(frames) / rate, decimals: 3) }
        switch self {
        case .ampLine, .panLine, .pitchLine, .highPass, .lowPass: return line!.text(ofHeight: 2 * position - 1)
        case .octave: return signed(Self.value(position, in: SamplerTuning.octaves).rounded())
        case .semitones: return signed(Self.value(position, in: SamplerTuning.semitoneRange).rounded())
        case .cents: return signed(Self.value(position, in: SamplerTuning.centRange))
        case .attack, .decay, .release, .crossfade: return SamplerAmpBlock.duration(SamplerEnvelope.seconds(atPosition: position))
        case .start, .end, .loopStart, .loopEnd: return time(track.region.frames)
        case .fadeIn, .fadeOut: return time(track.region.length)
        case .grainStart: return TimeText.string((Double(track.region.start) + position * Double(track.region.length)) / rate, decimals: 3)
        case .grainDensity: return SamplerGrain.text(ofDensity: SamplerGrain.density(atPosition: position))
        case .grainLength: return SamplerAmpBlock.duration(SamplerGrain.length(atPosition: position))
        case .grainDetune: return SamplerGrain.text(ofDetune: SamplerGrain.detune(atPosition: position))
        case .grainSpray: return SamplerGrain.text(ofSpray: SamplerGrain.spray(atPosition: position, longest: Double(track.region.length) / rate))
        case .grainSpeed: return SamplerGrain.speed(atPosition: position).formatted(.percent.precision(.fractionLength(0)))
        case .lfoRate: return SamplerLFO.text(ofRate: SamplerLFO.rate(atPosition: position))
        case .lfoShape: return SamplerLFOShape.allCases[Self.choice(position, of: SamplerLFOShape.allCases.count)].title
        case .voices: return "\(SamplerTrack.voiceChoices[Self.choice(position, of: SamplerTrack.voiceChoices.count)])"
        case .gain: return SamplerAmpBlock.decibels(Self.value(position, in: Self.gains))
        case .volume: return position > 0 ? SamplerAmpBlock.decibels(ListeningVolume.decibels(at: position)) : "−∞ dB"
        case .pan: return StereoPan(2 * position - 1).text
        case .loop, .grain, .mute, .solo: return position >= 0.5 ? "On" : "Off"
        case .sustain, .grainSmooth, .grainSpread, .lfoLow, .lfoHigh: return position.formatted(.percent.precision(.fractionLength(0)))
        }
    }
}

extension SamplerParameter: Comparable {
    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}
