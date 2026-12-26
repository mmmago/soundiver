import Foundation

/// A note being played on a track, on the audio thread. The sound's pointers are its own: the track may have been given another one since.
struct SamplerVoice {
    var isActive = false
    var note = 0
    /// The higher, the later.
    var order = 0
    var sampleID = 0
    var channels = SamplerChannels()
    var frames = 0
    /// Where it is in the sound, in frames.
    var position = 0.0
    /// The envelope at the last frame rendered: the next ones go on from there, so that nothing clicks.
    var gain: Float = 0
    /// The same for the fades of the region and the AMP line.
    var level: Float = 0
    /// Since the key went down, in seconds.
    var held = 0.0
    /// Since it went up. nil while it's down.
    var released: Double?
    /// The envelope's level when it went up.
    var releaseLevel = 0.0
    /// The frames left of its last fade: E is near or behind, another note took its place, or the sound was taken out. nil before.
    var ending: Int?
    /// Where the crossfade of the loop started at the last block: when it's moved behind the note, what was heard fades into what is.
    private var loopFadeStart = Double.infinity
    private var glide = (position: 0.0, level: Float(0), left: 0)
    private var pressed = SamplerNote()
    /// S, E and the loop, as they were last heard.
    private var heard = SampleRegion(frames: 0)
    /// Where the pan is on its line, and the level of each side at the last frame rendered.
    private var pan = 0.0
    private var sides = SIMD2<Float>(1, 1)
    /// The same for the channels in the middle, which aren't panned.
    private var middle: Float = 1
    private var highPass = SamplerFilter(isLowPass: false), lowPass = SamplerFilter(isLowPass: true)
    /// Its own LFOs, which start with it, the ENVs of the track, the same for all its notes, and what else moves it.
    private var lfos = SamplerLFOState()
    /// Those that run in it.
    private var running: UInt64 = 0
    /// S, E and the fades, when an LFO gave them as it started: it keeps them.
    private var edges: SampleRegion?
    /// The portion of the sound it plays, in place of what is from S to E.
    private var portion: Range<Int>?
    /// The loop as an LFO last moved it, with the start of its crossfade.
    private var movedLoop: (region: SampleRegion, fadeStart: Double)?

    /// While the track is in grains, `position` is the playhead they're taken around, and nothing else is heard of the sound there.
    var grains = SamplerGrainCloud()
    /// From the sound itself to its grains, 0 to 1: one fades into the other when that changes.
    private var grainMix: Float = 0
    /// How far "Start" has moved the playhead, in frames.
    private var startShift = 0.0
    /// Its key went up while it was in grains: `gain` stays where it is, and each grain goes on to the end of its own fade. Those that still start are
    /// as loud as what is left of the release.
    private var ringsOut = false
    /// The level of the envelope, which `gain` follows but in grains.
    private var stage = 0.0
    /// How many frames of the sound its LFOs see go by for each one heard, the PITCH line aside.
    private(set) var pace = 1.0

    /// The gain is worked out every so many frames, and goes straight from one to the next.
    static let step = 16
    /// How long a note takes to leave its place to another, and a loop that is moved to be heard where it is: 5 ms at 48 kHz.
    static let shortFade = 240

    init() {}

    /// `shared`: what the track is at, for all that isn't in each note.
    init(_ pressed: SamplerNote, track: SamplerRenderer.Track, edges: SampleRegion? = nil, portion: Range<Int>? = nil, envs: SIMD8<Double> = .zero, shared: SamplerLFOState = SamplerLFOState()) {
        isActive = true
        note = pressed.key
        order = pressed.order
        self.pressed = pressed
        sampleID = track.sampleID
        channels = track.channels
        frames = track.region.frames
        self.edges = edges
        self.portion = portion
        let wiring = track.lfos
        if wiring.movesNotes {
            lfos.follow(envs)
            for (place, feed) in wiring.feeds.enumerated() {
                let slot = SamplerSource.fixedCount + place
                lfos[slot] = feed.isOfNotes ? pressed.firstValue(of: feed, track, at: portion?.lowerBound) : shared[slot]
            }
            lfos.restart(wiring, wiring.usedByNotes, jumps: true)
        }
        running = wiring.usedByNotes
        grains = SamplerGrainCloud(seed: order)
        let region = self.region(of: track, wiring)
        heard = region
        let grain = grain(of: track, wiring)
        startShift = grain.start * Double(region.length)
        position = Double(region.start)
        if grain.isOn {
            grainMix = 1
            startShift = 0
            moveStart(grain, region)
        }
        level = Self.level(at: position, region: region, lines: wiring.moves(SamplerParameter.ampLine.bit) ? .init() : track.lines)
        pan = height(.panLine, track.lines.pan, at: position, wiring) ?? 0
        middle = ampLevel(track.lines.amp, at: position, wiring)
        sides = Self.sides(at: pan) * middle
        highPass = SamplerFilter(isLowPass: false, height: height(.highPass, track.lines.highPass, at: position, wiring))
        lowPass = SamplerFilter(isLowPass: true, height: height(.lowPass, track.lines.lowPass, at: position, wiring))
    }

    /// Its sound itself is heard, more than its grains.
    var showsPlayhead: Bool { grainMix < 0.5 }

    /// Of what it plays, in frames of the sound.
    var length: Int { heard.length }

    /// The state of an LFO that runs in it. nil: the track's is the only one.
    func lfoState(_ index: Int) -> SamplerLFOState? { running & 1 << UInt64(index) != 0 ? lfos : nil }

    // MARK: What its LFOs move

    /// The LFOs wired while it plays are where those of the track are, and so is all the rest.
    @inline(__always)
    mutating func join(_ shared: SamplerLFOState, _ track: SamplerRenderer.Track, _ inputs: SamplerInputs) {
        guard track.lfos.usedByNotes != running else { return }
        let new = track.lfos.usedByNotes & ~running
        lfos.join(shared, new)
        feed(new, nil, track, shared, inputs)
        running = track.lfos.usedByNotes
    }

    /// What moves it besides its LFOs and the ENVs, this many frames later. nil: at once.
    private mutating func feed(_ slots: UInt64, _ count: Int?, _ track: SamplerRenderer.Track, _ shared: SamplerLFOState, _ inputs: SamplerInputs) {
        var left = slots & ~(SamplerLFOState.lfos | SamplerLFOState.envs)
        while left != 0 {
            let slot = left.trailingZeroBitCount
            left &= left - 1
            let value = value(of: track.lfos.feeds[slot - SamplerSource.fixedCount], track, inputs) ?? shared[slot]
            if let count { lfos.move(slot, to: value, count) } else { lfos[slot] = value }
        }
    }

    /// Of what each note has for itself. nil for the rest.
    func value(of feed: SamplerFeed, _ track: SamplerRenderer.Track, _ inputs: SamplerInputs) -> Double? {
        switch feed {
        case .note(let source):
            if let value = pressed.value(of: source) { return value }
            switch source {
            case .held: return released == nil ? 1 : 0
            case .time: return min(1, (held + (released ?? 0)) / SamplerNoteSource.longestTime)
            case .envelope: return stage.clamped(0, 1)
            case .position: return ((position - Double(heard.start)) / Double(max(1, heard.length))).clamped(0, 1)
            case .loopPosition: return heard.isLooping ? ((position - Double(heard.loopStart)) / Double(max(1, heard.loopLength))).clamped(0, 1) : 0
            default: return nil
            }
        case .line(let parameter):
            let own = Self.linePosition(parameter, track.lines, at: position)
            return lfos.value(of: parameter, track.lfos, own: own) ?? own
        case .keyPressure: return inputs[SamplerInputs.place(ofKey: note)]
        default: return nil
        }
    }

    /// Of a line: what moves it, or else its own.
    @inline(__always)
    private func height(_ parameter: SamplerParameter, _ line: SamplerLineData.Line, at position: Double, _ wiring: SamplerTrackWiring.Reader) -> Double? {
        guard wiring.moves(parameter.bit) else { return line.height(at: position) }
        return lfos.value(of: parameter, wiring, own: Self.position(ofHeight: line.height(at: position), parameter)).map { 2 * $0 - 1 } ?? line.height(at: position)
    }

    /// Where a line is on its travel. `height` nil: at rest.
    private static func position(ofHeight height: Double?, _ parameter: SamplerParameter) -> Double {
        ((height ?? (parameter == .highPass ? -1 : parameter == .lowPass ? 1 : 0)) + 1) / 2
    }

    static func linePosition(_ parameter: SamplerParameter, _ lines: SamplerLineData.Reader, at frame: Double) -> Double {
        let line = switch parameter {
        case .panLine: lines.pan
        case .pitchLine: lines.pitch
        case .highPass: lines.highPass
        case .lowPass: lines.lowPass
        default: lines.amp
        }
        return position(ofHeight: line.height(at: frame), parameter)
    }

    /// The AMP line's, when something moves it. Otherwise it's in `level`.
    private func ampLevel(_ line: SamplerLineData.Line, at position: Double, _ wiring: SamplerTrackWiring.Reader) -> Float {
        guard wiring.moves(SamplerParameter.ampLine.bit) else { return 1 }
        return height(.ampLine, line, at: position, wiring).map { ClipGain.level(ofHeight: $0) } ?? 1
    }

    /// The octaves and the semitones go by steps, as their knobs.
    private func tuning(of track: SamplerRenderer.Track, _ wiring: SamplerTrackWiring.Reader) -> Double {
        guard wiring.moves(SamplerTrackWiring.tuning) else { return track.tuning }
        var tuning = track.tuning
        if let value = lfos.value(of: .octave, wiring) { tuning += 12 * (SamplerParameter.value(value, in: SamplerTuning.octaves).rounded() - track.knobs.octave) }
        if let value = lfos.value(of: .semitones, wiring) { tuning += SamplerParameter.value(value, in: SamplerTuning.semitoneRange).rounded() - track.knobs.semitones }
        if let value = lfos.value(of: .cents, wiring) { tuning += (SamplerParameter.value(value, in: SamplerTuning.centRange) - track.knobs.cents) / 100 }
        return tuning
    }

    private func envelope(of track: SamplerRenderer.Track, _ wiring: SamplerTrackWiring.Reader) -> SamplerEnvelope {
        var envelope = track.envelope
        if let value = lfos.value(of: .attack, wiring) { envelope.attack = SamplerEnvelope.seconds(atPosition: value) }
        if let value = lfos.value(of: .decay, wiring) { envelope.decay = SamplerEnvelope.seconds(atPosition: value) }
        if let value = lfos.value(of: .sustain, wiring) { envelope.sustain = value }
        if let value = lfos.value(of: .release, wiring) { envelope.release = SamplerEnvelope.seconds(atPosition: value) }
        return envelope
    }

    private func grain(of track: SamplerRenderer.Track, _ wiring: SamplerTrackWiring.Reader) -> SamplerGrain {
        var grain = track.grain
        guard wiring.moves(SamplerTrackWiring.grain) else { return grain }
        if let value = lfos.value(of: .grain, wiring) { grain.isOn = value >= 0.5 }
        if let value = lfos.value(of: .grainStart, wiring) { grain.start = value }
        if let value = lfos.value(of: .grainDensity, wiring) { grain.density = SamplerGrain.density(atPosition: value) }
        if let value = lfos.value(of: .grainLength, wiring) { grain.length = SamplerGrain.length(atPosition: value) }
        if let value = lfos.value(of: .grainSmooth, wiring) { grain.smooth = value }
        if let value = lfos.value(of: .grainDetune, wiring) { grain.detune = SamplerGrain.detune(atPosition: value) }
        if let value = lfos.value(of: .grainSpray, wiring) { grain.spray = SamplerGrain.spray(atPosition: value, longest: Double(track.region.length) / track.sampleRate) }
        if let value = lfos.value(of: .grainSpeed, wiring) { grain.speed = SamplerGrain.speed(atPosition: value) }
        if let value = lfos.value(of: .grainSpread, wiring) { grain.spread = value }
        return grain
    }

    private mutating func region(of track: SamplerRenderer.Track, _ wiring: SamplerTrackWiring.Reader) -> SampleRegion {
        var region = track.region
        if let edges, edges.frames == region.frames {
            region.moveStart(to: edges.start)
            region.moveEnd(to: edges.end)
            region.setFadeIn(edges.fadeIn)
            region.setFadeOut(edges.fadeOut)
        }
        if let portion, portion.upperBound <= region.frames { region = region.part(portion) }
        if pressed.isOnRelease {
            region.isLooping = false
            return region
        }
        guard wiring.moves(SamplerTrackWiring.loop) else { return region }
        // Its end is being mixed with its start: it waits until it has gone back.
        if let movedLoop, movedLoop.region.isLooping, movedLoop.region.frames == region.frames, position > movedLoop.fadeStart { return movedLoop.region }
        let frames = Double(region.frames)
        if let value = lfos.value(of: .loop, wiring) { region.isLooping = value >= 0.5 }
        if portion == nil {
            if let value = lfos.value(of: .loopStart, wiring) { region.moveLoopStart(to: Int(value * frames)) }
            if let value = lfos.value(of: .loopEnd, wiring) { region.moveLoopEnd(to: Int(value * frames)) }
        }
        if let value = lfos.value(of: .crossfade, wiring) { region.setCrossfade(Int(SamplerEnvelope.seconds(atPosition: value) * track.sampleRate)) }
        movedLoop = (region, Double(region.loopEnd - region.crossfade))
        return region
    }

    /// Brings the playhead where "Start" has moved, as far as it was moved. It stops at S, and right before E or the end of the loop: what couldn't be
    /// done isn't counted, so that it's back in its place with the knob.
    private mutating func moveStart(_ grain: SamplerGrain, _ region: SampleRegion) {
        let distance = grain.start * Double(region.length) - startShift
        guard distance != 0 else { return }
        let first = Double(region.start), last = max(first, Double(region.isLooping ? region.loopEnd : region.end) - 1)
        // Already past it: not back.
        let moved = (position + distance).clamped(min(first, position), max(last, position))
        startShift += moved - position
        position = moved
    }

    /// How many frames of the sound are played for each one heard, without the line.
    static func speed(ofNote note: Int, tuning: Double, track: SamplerRenderer.Track, sampleRate: Double) -> Double {
        track.sampleRate / sampleRate * exp2((Double(note - SamplerRenderer.rootNote) + tuning) / 12)
    }

    /// The fades of the region and the AMP line.
    private static func level(at position: Double, region: SampleRegion, lines: SamplerLineData.Reader) -> Float {
        let level = Float(region.level(at: position))
        return lines.amp.height(at: position).map { level * ClipGain.level(ofHeight: $0) } ?? level
    }

    /// The balance of `StereoPan`, without its steps. Left at the top of the line.
    private static func sides(at height: Double) -> SIMD2<Float> {
        guard height != 0 else { return SIMD2(1, 1) }
        let far = Float(max(0, cos(min(1, abs(height)) * .pi / 2)))
        return height > 0 ? SIMD2(1, far) : SIMD2(far, 1)
    }

    mutating func release() {
        if released == nil { released = 0 }
    }

    /// Another note takes its place.
    mutating func leave() { ending = min(ending ?? Self.shortFade, Self.shortFade) }

    /// Adds `count` frames to the buffers of the track, from `start`. All of the channels of its own sound, which may be more than the track has now. `sounds` false: the track has another sound, it goes silent at once. `mostGrains`: at once. `envs`: where they go meanwhile. `shared`: what the track is at.
    mutating func render(_ count: Int, sampleRate: Double, track: SamplerRenderer.Track, sounds: Bool, mostGrains: Int = SamplerGrain.most, envs: (from: SIMD8<Double>, to: SIMD8<Double>) = (.zero, .zero),
                         shared: SamplerLFOState, inputs: SamplerInputs,
                         into outputs: UnsafeMutablePointer<UnsafeMutablePointer<Float>>, from start: Int) {
        guard channels.pairCount > 0 else {
            isActive = false
            return
        }
        // The lines and the LFOs are the new sound's when the track has another one.
        let table = SincTable.shared, lines = sounds ? track.lines : SamplerLineData.Reader(), wiring = sounds ? track.lfos : SamplerTrackWiring.Reader()
        let region = self.region(of: track, wiring), isMoved = wiring.movesNotes, isTuned = wiring.moves(SamplerTrackWiring.tuning), usesENVs = wiring.usesENVs
        let levelLines = wiring.moves(SamplerParameter.ampLine.bit) ? SamplerLineData.Reader() : lines
        heard = region
        let fed = wiring.usedByNotes & ~(SamplerLFOState.lfos | SamplerLFOState.envs)
        var envelope = track.envelope
        var tunedSpeed = Self.speed(ofNote: note, tuning: tuning(of: track, wiring), track: track, sampleRate: sampleRate)
        // Of the sound itself, and of the playhead, which is the same but in grains.
        var pitchSpeed = tunedSpeed, kernel = table.kernel(speed: pitchSpeed)
        let ownSpeed = track.sampleRate / sampleRate, isGrainMoved = wiring.moves(SamplerTrackWiring.grain)
        var grain = self.grain(of: track, wiring)
        // The new sound's too.
        if !sounds { grain.isOn = grainMix > 0.5 }
        let end = Double(region.end)
        let isLooping = sounds && region.isLooping
        // Its last frames, from `fadeStart`, are mixed with its first ones. Then it goes on after those: `period` frames back.
        let loopEnd = Double(region.loopEnd), fade = Double(region.crossfade)
        let fadeStart = isLooping ? loopEnd - fade : .infinity, period = Double(region.loopLength) - fade
        // Over by the end of the block: the sound's memory goes away after it.
        if !sounds { ending = min(ending ?? Self.step, count) }
        if fadeStart != loopFadeStart {
            if position > fadeStart {
                if glide.left == 0 { glide = (position, level, Self.shortFade) }
                if position >= loopEnd {
                    position = loopEnd - period + fmod(position - loopEnd, period)
                    level = Self.level(at: position, region: region, lines: levelLines)
                }
            }
            loopFadeStart = fadeStart
        }
        var frame = 0
        while frame < count, isActive {
            if isTuned { tunedSpeed = Self.speed(ofNote: note, tuning: tuning(of: track, wiring), track: track, sampleRate: sampleRate) }
            let bend = height(.pitchLine, lines.pitch, at: position, wiring)
            if bend != nil || isTuned {
                pitchSpeed = tunedSpeed * exp2(PitchLine.semitones(ofHeight: bend ?? 0) / 12)
                kernel = table.kernel(speed: pitchSpeed)
            }
            if isGrainMoved { grain = self.grain(of: track, wiring) }
            // Only with nothing left of the sound itself, which would jump. Turned on during a note, it goes on from where it is.
            if !grain.isOn { startShift = grain.start * Double(region.length) } else if sounds, grainMix == 1 { moveStart(grain, region) }
            // At E, the last grains go on without it.
            let isAtEnd = grain.isOn && !isLooping && position >= end
            let speed = isAtEnd ? 0 : grain.isOn ? ownSpeed * grain.speed : pitchSpeed
            pace = grain.isOn ? (grain.speed > 0 ? ownSpeed * grain.speed : ownSpeed) : tunedSpeed
            var length = min(Self.step, count - frame)
            if isLooping {
                // To the end of the loop at most: it goes back between two steps.
                length = min(length, max(1, Int(min(Double(Self.step), ((loopEnd - position) / speed).rounded(.up)))))
            } else if grain.isOn {
                if isAtEnd {
                    if grains.isEmpty, ending == nil { ending = Self.step }
                } else {
                    length = min(length, max(1, Int(min(Double(Self.step), ((end - position) / speed).rounded(.up)))))
                }
            } else if ending == nil {
                let remaining = (end - position) / speed
                if remaining <= Double(2 * Self.step) { ending = Int(remaining.rounded(.up)).clamped(Self.step, 2 * Self.step) }
            }
            if let ending { length = min(length, ending) }
            let elapsed = Double(length) / sampleRate
            if isMoved {
                if usesENVs { lfos.follow(envs.from + (envs.to - envs.from) * (Double(frame + length) / Double(count))) }
                if fed != 0 { feed(fed, length, track, shared, inputs) }
                lfos.advance(length, wiring, wiring.usedByNotes, sampleRate: sampleRate, speed: speed > 0 ? speed : ownSpeed, length: region.length)
                if wiring.moves(SamplerTrackWiring.envelope) { envelope = self.envelope(of: track, wiring) }
            }
            var target = 0.0, targetLevel = level, birthLevel: Float = 1
            if let ending {
                target = Double(gain) * (1 - Double(length) / Double(ending))
                self.ending = ending - length
                if length == ending { isActive = false }
            } else if let released {
                let left = envelope.released(released + elapsed)
                stage = releaseLevel * left
                target = stage
                self.released = released + elapsed
                if grain.isOn, ringsOut || grainMix == 1 {
                    ringsOut = true
                    target = Double(gain)
                    birthLevel = Float(left)
                    if left <= 0, grains.isEmpty { isActive = false }
                } else if ringsOut {
                    // No longer in grains: from where it stayed, without a click.
                    target = max(target, Double(gain) - Double(length) / Double(Self.shortFade))
                    if left <= 0, target <= 0 { isActive = false }
                } else if left <= 0 {
                    isActive = false
                }
            } else {
                held += elapsed
                target = envelope.level(held: held)
                releaseLevel = target
                stage = target
                // Its playhead stands still, and no key will be released.
                if pressed.isOnRelease, grain.isOn, speed == 0, held >= envelope.attack + envelope.decay { release() }
            }
            let next = position + Double(length) * speed
            // At its very end, the loop hasn't gone back yet.
            if ending == nil { targetLevel = Self.level(at: isLooping ? min(next, loopEnd.nextDown) : next, region: region, lines: levelLines) }
            let slope = (Float(target) - gain) / Float(length), levelSlope = (targetLevel - level) / Float(length)
            // The start of the loop, mixed with its end: its own level at both ends of the step.
            var otherLevel: Float = 0, otherSlope: Float = 0
            if fade > 0, next > fadeStart {
                otherLevel = Self.level(at: max(position - period, Double(region.start)), region: region, lines: levelLines)
                otherSlope = (Self.level(at: max(next - period, Double(region.start)), region: region, lines: levelLines) - otherLevel) / Float(length)
            }
            // Like the filters', it never jumps: a loop goes back to another place of the line.
            pan += ((height(.panLine, lines.pan, at: next, wiring) ?? 0) - pan).clamped(-SamplerFilter.fastest, SamplerFilter.fastest)
            let targetMiddle = ampLevel(lines.amp, at: next, wiring), middleSlope = (targetMiddle - middle) / Float(length)
            let targetSides = Self.sides(at: pan) * targetMiddle, sideSlope = (targetSides - sides) / Float(length)
            highPass.follow(height(.highPass, lines.highPass, at: next, wiring), sampleRate: sampleRate)
            lowPass.follow(height(.lowPass, lines.lowPass, at: next, wiring), sampleRate: sampleRate)
            let isHighPassed = highPass.isOn, isLowPassed = lowPass.isOn
            // The grains, in place of the sound or fading into it.
            let mix = grainMix, targetMix = mix + ((grain.isOn ? 1 : 0) - mix).clamped(-Float(length) / Float(Self.shortFade), Float(length) / Float(Self.shortFade))
            let isWhole = mix < 1 || targetMix < 1, isInGrains = mix > 0 || targetMix > 0, mixSlope = (targetMix - mix) / Float(length)
            var cloud = SamplerGrainCloud.Step()
            if isInGrains {
                if grain.isOn, sounds, !isAtEnd, birthLevel > 0 {
                    grains.add(length, grain, most: mostGrains, level: birthLevel * Self.level(at: position, region: region, lines: levelLines), position: position, speed: speed, rate: pitchSpeed,
                               own: ownSpeed, region: region, sampleRate: sampleRate)
                }
                grains.render(length, rate: pitchSpeed, channels, frames: frames, into: &cloud)
            } else {
                grains.clear()
            }
            if !isWhole { glide.left = 0 }
            let first = (gain: gain, level: level, otherLevel: otherLevel, sides: sides, middle: middle, grainMix: grainMix, position: position, glide: glide)
            for pair in 0..<channels.pairCount {
                // Each pair of channels goes along the same frames.
                if pair > 0 { (gain, level, otherLevel, sides, middle, grainMix, position, glide) = first }
                let both = channels.pairs[pair], isPanned = both.isPanned
                guard let left = both.left, let right = both.right else { continue }
                let outputLeft = both.leftChannel < 0 ? nil : outputs[both.leftChannel] + start, outputRight = both.rightChannel < 0 ? nil : outputs[both.rightChannel] + start
                for index in frame..<frame + length {
                    gain += slope
                    level += levelSlope
                    otherLevel += otherSlope
                    sides += sideSlope
                    middle += middleSlope
                    var sum = SIMD2<Float>.zero
                    if isWhole {
                        var sample = table.read(kernel, left, right, frames: frames, at: position)
                        sample.0 *= level
                        sample.1 *= level
                        if position > fadeStart, fade > 0 {
                            // Of equal power: what goes and what comes aren't alike. A square root would start with a click.
                            let angle = min(1, (position - fadeStart) / fade) * .pi / 2, before = position - period
                            let other = table.read(kernel, left, right, frames: frames, at: before)
                            let going = Float(cos(angle)), coming = Float(sin(angle)) * otherLevel
                            sample.0 = sample.0 * going + other.0 * coming
                            sample.1 = sample.1 * going + other.1 * coming
                        }
                        if glide.left > 0 {
                            let old = table.read(kernel, left, right, frames: frames, at: glide.position)
                            let part = Float(glide.left) / Float(Self.shortFade)
                            sample.0 += (old.0 * glide.level - sample.0) * part
                            sample.1 += (old.1 * glide.level - sample.1) * part
                            glide.position += pitchSpeed
                            glide.left -= 1
                        }
                        sum = SIMD2(sample.0, sample.1)
                    }
                    if isInGrains {
                        grainMix += mixSlope
                        sum = sum * (1 - grainMix) + cloud[pair * Self.step + index - frame] * grainMix
                    }
                    if isHighPassed { sum = highPass.process(sum, pair: pair) }
                    if isLowPassed { sum = lowPass.process(sum, pair: pair) }
                    sum *= (isPanned ? sides : SIMD2(repeating: middle)) * (gain * pressed.velocity)
                    if let outputLeft { outputLeft[index] += sum.x }
                    if let outputRight { outputRight[index] += sum.y }
                    position += speed
                }
            }
            gain = Float(target)
            level = targetLevel
            sides = targetSides
            middle = targetMiddle
            grainMix = targetMix
            if grain.isOn, !isLooping { position = min(position, end) }
            if isLooping, position >= loopEnd {
                // More than one turn at a time for a short loop played fast.
                position = loopEnd - period + fmod(position - loopEnd, period)
                level = Self.level(at: position, region: region, lines: levelLines)
            }
            frame += length
        }
    }
}
