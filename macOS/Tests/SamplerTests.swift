import AppKit
import AVFoundation
import CoreMIDI
import SwiftUI
import Testing
@testable import Soundiver

private func sample(_ channels: [[Float]], rate: Double = 48000) throws -> SampleData {
    let buffer = AVAudioPCMBuffer(pcmFormat: .float(sampleRate: rate, channels: channels.count), frameCapacity: AVAudioFrameCount(channels[0].count))!
    buffer.frameLength = buffer.frameCapacity
    for (index, channel) in channels.enumerated() { buffer.floatChannelData![index].update(from: channel, count: channel.count) }
    return try SampleData(buffer)
}

private func sine(_ frequency: Double, frames: Int, rate: Double = 48000, level: Float = 0.5) -> [Float] {
    (0..<frames).map { level * Float(sin(2 * .pi * frequency * Double($0) / rate)) }
}

/// An LFO or an ENV with what it's wired to.
@dynamicMemberLookup private struct Wired<Value> {
    var value: Value
    var targets: [SamplerTarget] = []

    subscript<Field>(dynamicMember path: WritableKeyPath<Value, Field>) -> Field {
        get { value[keyPath: path] }
        set { value[keyPath: path] = newValue }
    }
}

/// The routes of the only thing that moves a control, on the first track.
private func routes(_ source: SamplerSource, _ range: SamplerLFO.Range = .init()) -> [SamplerRoute] { [SamplerRoute(slot: source.slot!, low: range.low, high: range.high)] }

/// The renderer without the engine: what the outputs get, block by block.
private final class Bench {
    let effects = (0..<SamplerRenderer.stripCount).map { _ in EffectChainRenderer() }
    let renderer: SamplerRenderer
    private var sounds: [SampleData] = []
    private var lines: [SamplerLineData] = []

    /// Kept as long as the renderer.
    func lines(_ points: [SamplerLine: [Envelope.Point]], envs: [Wired<SamplerENV>] = []) -> SamplerLineData.Reader {
        var lines = SamplerLines()
        for (line, points) in points { lines[line] = Envelope(points) }
        self.lines.append(SamplerLineData(lines, envs: envs.map(\.line)))
        return self.lines.last!.reader
    }

    init(rate: Double = 48000, map: ChannelMap = ChannelMap(from: 2, to: 2)) {
        renderer = SamplerRenderer(effects: effects)
        renderer.prepare(sampleRate: rate, map: map)
    }

    func put(_ effect: any EffectProcessor, on strip: Int) {
        let pass = EffectPass(stages: [EffectStage(processor: effect, throughStereo: false)], channels: 2)
        effects[strip].state.withLockUnchecked { $0.pass = pass }
    }

    func track(_ sound: SampleData, id: Int = 1, _ change: (inout SamplerRenderer.Track) -> Void = { _ in }) -> SamplerRenderer.Track {
        sounds.append(sound)
        var track = SamplerRenderer.Track(sampleID: id, channels: sound.channels, sampleRate: sound.sampleRate,
                                          region: SampleRegion(frames: sound.frames))
        change(&track)
        return track
    }

    func render(_ frames: Int, outputs: Int = 2, block: Int = 480) -> [[Float]] {
        var result = [[Float]](repeating: [], count: outputs)
        var left = frames
        while left > 0 {
            let count = min(left, block)
            let buffer = AVAudioPCMBuffer(pcmFormat: .float(sampleRate: 48000, channels: outputs), frameCapacity: AVAudioFrameCount(count))!
            buffer.frameLength = buffer.frameCapacity
            renderer.render(count, UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList))
            for output in 0..<outputs { result[output] += UnsafeBufferPointer(start: buffer.floatChannelData![output], count: count) }
            left -= count
        }
        return result
    }
}

/// Gives back what it got `delay` frames earlier, at half level, and nothing else.
private final class Delay: EffectProcessor, @unchecked Sendable {
    private var past: [[Float]]
    /// What it gives instead, once it has gone wrong.
    var broken: Float?
    init(_ delay: Int) { past = .init(repeating: .init(repeating: 0, count: delay), count: 2) }

    func prepare(sampleRate: Double, channels: Int, offline: Bool) throws {}
    func process(_ channels: UnsafeMutablePointer<UnsafeMutablePointer<Float>>, count: Int, frames: Int) {
        for channel in 0..<count {
            past[channel] += UnsafeBufferPointer(start: channels[channel], count: frames)
            for frame in 0..<frames { channels[channel][frame] = broken ?? past[channel][frame] * 0.5 }
            past[channel].removeFirst(frames)
        }
    }
    func reset() {}
    var latency: Int { 0 }
    var tail: Double { 0 }
    func state() throws -> Data { Data() }
    func restore(_ state: Data) throws {}
    func close() {}

    private(set) var moved: [(id: UInt64, value: Double)] = []
    func moveParameter(_ parameter: UInt64, to value: Double) { moved.append((parameter, value)) }
}

@Suite struct SampleRegionTests {
    /// The loop stays between S and E, and on them until it's moved.
    @Test func loopStaysInside() {
        var region = SampleRegion(frames: 10_000)
        region.moveStart(to: 1000)
        region.moveEnd(to: 9000)
        #expect(region.loopStart == 1000 && region.loopEnd == 9000)
        region.moveLoopStart(to: 4000)
        region.moveLoopEnd(to: 0)
        #expect(region.loopEnd == 4000 + SampleRegion.shortest && region.crossfade == SampleRegion.shortest / 2)
        region.moveLoopEnd(to: 6000)
        region.setCrossfade(5000)
        #expect(region.crossfade == 1000)
        region.moveStart(to: 5000)
        #expect(region.loopStart == 5000 && region.loopEnd == 6000 && region.crossfade == 500)
        region.moveStart(to: 0)
        region.moveEnd(to: 5500)
        // On S, it goes back with it.
        #expect(region.loopStart == 0 && region.loopEnd == 5500)
        region.moveLoopStart(to: 4000)
        region.moveEnd(to: 3000)
        #expect(region.loopEnd == 3000 && region.loopStart == 3000 - SampleRegion.shortest)
        region.moveLoopStart(to: -10)
        region.moveLoopEnd(to: 20_000)
        #expect(region.loopStart == 0 && region.loopEnd == 3000)
    }

    @Test func edgesAndFadesStayInOrder() {
        var region = SampleRegion(frames: 1000)
        region.setFadeIn(400)
        region.setFadeOut(900)
        #expect(region.fadeIn == 400 && region.fadeOut == 600)
        // The fade on the side that moves gives way first.
        region.moveStart(to: 300)
        #expect(region.start == 300 && region.fadeIn == 100 && region.fadeOut == 600)
        region.moveStart(to: 5000)
        #expect(region.start == 1000 - SampleRegion.shortest && region.fadeIn == 0 && region.fadeOut == SampleRegion.shortest)
        region.moveEnd(to: -5)
        #expect(region.end == 1000)
        region.moveStart(to: -5)
        region.moveEnd(to: 500)
        #expect(region.start == 0 && region.end == 500 && region.length == 500)
    }

    @Test func fadesBendThroughTheMouse() {
        var region = SampleRegion(frames: 1000)
        region.setFadeIn(200)
        region.setFadeOut(400)
        #expect(region.level(at: 0) == 0 && region.level(at: 100) == 0.5 && region.level(at: 300) == 1 && region.level(at: 800) == 0.5 && region.level(at: 1000) == 0)
        region.bendFadeIn(through: 0.8, at: 100)
        #expect(abs(region.level(at: 100) - 0.8) < 1e-9 && region.fadeInCurve > 0)
        region.bendFadeOut(through: 0.2, at: 700)
        #expect(abs(region.level(at: 700) - 0.2) < 1e-9 && region.fadeOutCurve < 0)
        region.bendFadeIn(through: 5, at: 100)
        #expect(region.fadeInCurve == 1)
        region.straightenFadeIn()
        #expect(region.level(at: 100) == 0.5)
    }

    /// Bent through the mouse, up and down; a point added on a curve, or taken out again, leaves it as it was; the audio thread reads the same.
    @Test func linesBend() {
        func point(_ frame: Int, _ height: Double) -> Envelope.Point { Envelope.Point(frame: frame, height: height) }
        for (end, through) in [(1.0, 0.6), (1, -0.9), (-0.8, -0.3), (-0.8, 0.35)] {
            var line = Envelope([point(100, end == 1 ? -1 : 0.5), point(1100, end)])
            let straight = line.height(at: 400)
            line.bend(0, through: through, at: 400)
            #expect(abs(line.height(at: 400) - through) < 1e-6 && through != straight && line.segment(at: 99) == nil && line.segment(at: 400) == 0)
            let before = (0...1200).map { line.height(at: Double($0)) }
            #expect(before[100] == line.points[0].height && before[1100] == end && before[1150] == end)
            // Always the same way.
            #expect(zip(before[100...1100], before[101...1100]).allSatisfy { end == 1 ? $0 <= $1 : $0 >= $1 })
            let index = line.insert(at: 700)
            #expect((0...1200).allSatisfy { abs(line.height(at: Double($0)) - before[$0]) < 1e-9 } && line.points.count == 3)
            let data = SamplerLineData(SamplerLines(), envs: [line])
            #expect((0...1200).allSatisfy { abs(data.reader.envs(at: Double($0))[0] - (before[$0] + 1) / 2) < 1e-9 })
            line.remove(index)
            #expect((0...1200).allSatisfy { abs(line.height(at: Double($0)) - before[$0]) < 1e-9 })
            line.straighten(0)
            #expect(line.height(at: 400) == straight)
        }
        // A level part stays level.
        var level = Envelope([point(0, 0.2), point(100, 0.2)])
        level.bend(0, through: 1, at: 50)
        #expect(level.points[0].bend == 0)
    }

    /// A part stays between its neighbours and the whole in the sound, as they are to each other.
    @Test func linesShift() {
        let line = Envelope([10, 20, 30, 40].map { Envelope.Point(frame: $0, height: Double($0) / 100) })
        func shifted(_ points: Range<Int>, _ distance: Int, _ height: Double) -> [Envelope.Point] {
            var line = line
            line.shift(points, by: distance, height: height, in: 0...100)
            return line.points
        }
        #expect(shifted(1..<3, 5, 0.1).map(\.frame) == [10, 25, 35, 40] && abs(shifted(1..<3, 5, 0.1)[2].height - 0.4) < 1e-9)
        #expect(shifted(1..<3, 50, 0).map(\.frame) == [10, 29, 39, 40] && shifted(1..<3, -50, 0).map(\.frame) == [10, 11, 21, 40])
        #expect(shifted(0..<4, 500, 0).map(\.frame) == [70, 80, 90, 100] && shifted(0..<4, -500, 0).map(\.frame) == [0, 10, 20, 30])
        let top = shifted(0..<4, 0, 5).map(\.height)
        #expect(top.last == 1 && abs(top[0] - 0.7) < 1e-9 && shifted(0..<0, 5, 1) == line.points)
    }

    @Test func envelopeGoesFromOneStageToTheNext() {
        let envelope = SamplerEnvelope(attack: 0.1, decay: 0.2, sustain: 0.4, release: 0.5)
        #expect(envelope.level(held: 0) == 0 && abs(envelope.level(held: 0.05) - 0.5) < 1e-9 && abs(envelope.level(held: 0.1) - 1) < 1e-9)
        #expect(abs(envelope.level(held: 0.3) - 0.4) < 1e-9 && abs(envelope.level(held: 9) - 0.4) < 1e-9)
        #expect(envelope.released(0) == 1 && envelope.released(0.5) == 0)
        for seconds in [0, 0.001, 0.2, 10] { #expect(abs(SamplerEnvelope.seconds(atPosition: SamplerEnvelope.position(ofSeconds: seconds)) - seconds) < 1e-9) }
    }
}

@Suite struct SamplerRendererTests {
    private func looping(_ track: inout SamplerRenderer.Track, _ range: Range<Int>, crossfade: Int) {
        track.region.isLooping = true
        track.region.moveLoopEnd(to: range.upperBound)
        track.region.moveLoopStart(to: range.lowerBound)
        track.region.setCrossfade(crossfade)
    }

    /// Without a crossfade, the loop is exact, frame for frame; with one, it's that much shorter. It goes on until the note has died out.
    @Test(arguments: [0, 200]) func loopsBetweenItsEnds(crossfade: Int) throws {
        let bench = Bench(), ramp = (0..<9600).map { Float($0) / 9600 }
        _ = bench.renderer.setTracks([bench.track(try sample([ramp])) { looping(&$0, 1000..<2000, crossfade: crossfade) }])
        bench.renderer.send(.press(note: 60, tracks: 1))
        let output = bench.render(48_000)[0]
        #expect(Array(output[16..<2000 - crossfade]) == Array(ramp[16..<2000 - crossfade]))
        for turn in 0..<30 {
            let start = 2000 + turn * (1000 - crossfade)
            let expected = ramp[1000 + crossfade..<2000 - crossfade]
            #expect(zip(output[start...], expected).allSatisfy { abs($0 - $1) < 1e-5 })
        }
        #expect(bench.renderer.hasNotes && (1000..<2000).contains(bench.renderer.outputs[0].position!))
        bench.renderer.send(.release(note: 60))
        #expect(bench.render(4800)[0].last == 0 && !bench.renderer.isSounding)
    }

    /// Very short and played very fast: more than a turn per frame.
    @Test func shortestLoopPlayedFast() throws {
        let bench = Bench()
        _ = bench.renderer.setTracks([bench.track(try sample([sine(440, frames: 9600)])) {
            $0.tuning = 60
            looping(&$0, 1000..<1064, crossfade: 32)
        }])
        bench.renderer.send(.press(note: 108, tracks: 1))
        #expect(bench.render(9600)[0].allSatisfy { $0.isFinite && abs($0) < 1 })
        #expect((1000..<1064).contains(bench.renderer.outputs[0].position!))
    }

    /// The end of the loop moved behind the note, or looping turned off and on: nothing clicks.
    @Test func movingTheLoopDoesntClick() throws {
        let bench = Bench()
        var track = bench.track(try sample([sine(100, frames: 96_000)])) { looping(&$0, 0..<48_000, crossfade: 960) }
        _ = bench.renderer.setTracks([track])
        bench.renderer.send(.press(note: 60, tracks: 1))
        var output = bench.render(30_000)[0]
        track.region.moveLoopEnd(to: 12_345)
        _ = bench.renderer.setTracks([track])
        output += bench.render(30_000)[0]
        track.region.isLooping = false
        _ = bench.renderer.setTracks([track])
        output += bench.render(20_000)[0]
        track.region.isLooping = true
        _ = bench.renderer.setTracks([track])
        output += bench.render(20_000)[0]
        #expect(bench.renderer.outputs[0].position! < 12_345)
        #expect(zip(output, output.dropFirst()).allSatisfy { abs($0 - $1) < 0.02 })
    }

    /// One more note than the track has voices: the oldest leaves its place without a click, that of a released key first.
    @Test func voicesAreLimited() throws {
        let bench = Bench()
        var track = bench.track(try sample([[Float](repeating: 0.25, count: 96_000)])) {
            $0.voices = 2
            $0.envelope.release = 5
        }
        _ = bench.renderer.setTracks([track])
        func level() -> Float { bench.render(960)[0].last! }
        for note in [60, 61, 62] { bench.renderer.send(.press(note: note, tracks: 1)) }
        #expect(abs(level() - 0.5) < 0.001)
        bench.renderer.send(.release(note: 62))
        bench.renderer.send(.press(note: 63, tracks: 1))
        // 61, held, is still there: 62 left.
        #expect(abs(level() - 0.5) < 0.001)
        track.voices = 1
        _ = bench.renderer.setTracks([track])
        var output = bench.render(480)[0]
        bench.renderer.send(.press(note: 64, tracks: 1))
        output += bench.render(960)[0]
        #expect(abs(output.last! - 0.25) < 0.001)
        #expect(zip(output, output.dropFirst()).allSatisfy { abs($0 - $1) < 0.02 })
        // All 128 of them.
        track.voices = SamplerRenderer.mostVoices
        track.region.isLooping = true
        track.gain = 0.01
        _ = bench.renderer.setTracks([track])
        for note in 0..<200 { bench.renderer.send(.press(note: note, tracks: 1)) }
        #expect(abs(bench.render(9600)[0].last! - 0.01 * 0.25 * 128) < 0.01)
    }

    @Test func tracksAndMasterArePanned() throws {
        let bench = Bench(), sound = try sample([[Float](repeating: 0.5, count: 48_000)])
        var master = SamplerRenderer.Track()
        master.level = 0.5
        _ = bench.renderer.setTracks([bench.track(sound) { $0.sides = (1, 0) }, bench.track(sound, id: 2) { $0.sides = (0, 0.5) }], master: master)
        bench.renderer.send(.press(note: 60, tracks: 0b11))
        var output = bench.render(4800)
        #expect(output[0].last == 0.25 && output[1].last == 0.125)
        #expect(bench.renderer.outputs[0].takeMixPeaks() == [0.5, 0] && bench.renderer.outputs[SamplerRenderer.master].takeMixPeaks() == [0.25, 0.125])
        #expect(bench.renderer.mainWindowOutput.takeMixPeaks() == [0.25, 0.125])
        // The listening volume isn't in the meters.
        master.sides = (0, 1)
        _ = bench.renderer.setTracks([bench.track(sound) { $0.sides = (1, 0) }, bench.track(sound, id: 2) { $0.sides = (0, 0.5) }], master: master)
        bench.renderer.setVolume(0)
        output = bench.render(960)
        #expect(output[0].last == 0 && output[1].last == 0)
        _ = bench.renderer.mainWindowOutput.takeMixPeaks()
        _ = bench.render(480)
        #expect(bench.renderer.mainWindowOutput.takeMixPeaks() == [0, 0.125])
    }

    /// Those of a track are only heard on it, before its fader; the master's on all. What they make of the last note is heard to its end.
    @Test func effectsOfATrackAndOfTheMaster() throws {
        let bench = Bench(), sound = try sample([[Float](repeating: 0.5, count: 4800)])
        bench.put(Delay(9600), on: 1)
        _ = bench.renderer.setTracks([bench.track(sound), bench.track(sound, id: 2) { $0.level = 0.5 }])
        bench.renderer.send(.press(note: 60, tracks: 0b11))
        var output = bench.render(4800)[0]
        #expect(abs(output[2400] - 0.5) < 0.0001)
        output = bench.render(4800)[0]
        #expect(output.allSatisfy { $0 == 0 } && !bench.renderer.hasNotes && bench.renderer.isSounding)
        output = bench.render(4800)[0]
        #expect(abs(output[2400] - 0.125) < 0.0001)
        _ = bench.render(48_000)
        #expect(!bench.renderer.isSounding)
        bench.put(Delay(480), on: SamplerRenderer.master)
        bench.renderer.send(.press(note: 60, tracks: 0b01))
        output = bench.render(4800)[0]
        #expect(output[..<480].allSatisfy { $0 == 0 } && abs(output[2400] - 0.25) < 0.0001)
    }

    private func point(_ frame: Int, _ height: Double) -> Envelope.Point { Envelope.Point(frame: frame, height: height) }

    /// AMP and PAN follow their lines along the sound, not the time: an octave up, twice as fast.
    @Test(arguments: [60, 72]) func levelAndPanFollowTheirLines(note: Int) throws {
        let bench = Bench(), speed = note == 72 ? 2 : 1
        _ = bench.renderer.setTracks([bench.track(try sample([[Float](repeating: 0.5, count: 48_000)])) {
            $0.lines = bench.lines([.amp: [point(0, 0), point(24_000, -1)], .pan: [point(0, 0), point(12_000, 1), point(24_000, 1), point(24_001, 0)]])
        }])
        bench.renderer.send(.press(note: note, tracks: 1))
        let output = bench.render(20_000)
        #expect(abs(output[0][12_000 / speed] - 0.125) < 0.001 && abs(output[1][12_000 / speed]) < 0.001)
        #expect(abs(output[1][6000 / speed] - 0.5 * 0.5625 * Float(0.5).squareRoot()) < 0.001)
        #expect(zip(output[1].dropFirst(100), output[1].dropFirst(101)).allSatisfy { abs($0 - $1) < 0.02 })
    }

    @Test func pitchFollowsItsLine() throws {
        let bench = Bench()
        _ = bench.renderer.setTracks([bench.track(try sample([sine(440, frames: 96_000)])) { $0.lines = bench.lines([.pitch: [point(20_000, 0), point(20_001, 0.5)]]) }])
        bench.renderer.send(.press(note: 60, tracks: 1))
        let output = bench.render(48_000)[0]
        #expect(abs(frequency(Array(output[..<19_000]), rate: 48_000) - 440) < 0.5)
        #expect(abs(frequency(Array(output[21_000..<45_000]), rate: 48_000) - 880) < 1)
    }

    /// -3 dB at the frequency of the line, 12 dB per octave past it, and untouched on the other side.
    @Test func filtersCutWhereTheirLinesSay() throws {
        let height = { (frequency: Double) in 2 * log(frequency / 20) / log(1000) - 1 }
        #expect(abs(SamplerLine.frequency(ofHeight: height(1000)) - 1000) < 1e-6)
        func level(_ line: SamplerLine, of tone: Double, cut: Double) throws -> Float {
            let bench = Bench()
            _ = bench.renderer.setTracks([bench.track(try sample([sine(tone, frames: 48_000), sine(tone, frames: 48_000, level: 0.25)])) { $0.lines = bench.lines([line: [point(0, height(cut))]]) }])
            bench.renderer.send(.press(note: 60, tracks: 1))
            let output = bench.render(24_000)
            let peaks = output.map { $0[12_000...].map(abs).max()! }
            #expect(abs(peaks[0] - 2 * peaks[1]) < 0.001)
            return 20 * log10(peaks[0] / 0.5)
        }
        for line in [SamplerLine.lowPass, .highPass] {
            #expect(abs(try level(line, of: 1000, cut: 1000) + 3) < 0.1)
            let isLow = line == .lowPass
            #expect(abs(try level(line, of: isLow ? 4000 : 250, cut: 1000) + 24) < 1.5)
            #expect(abs(try level(line, of: isLow ? 100 : 10_000, cut: 1000)) < 0.1)
        }
    }

    /// Lines drawn, moved and removed while a loop plays: nothing clicks.
    @Test func editingLinesDoesntClick() throws {
        let bench = Bench()
        var track = bench.track(try sample([sine(100, frames: 48_000)])) { looping(&$0, 0..<24_000, crossfade: 960) }
        _ = bench.renderer.setTracks([track])
        bench.renderer.send(.press(note: 60, tracks: 1))
        var output = bench.render(10_000)
        for points in [[SamplerLine.lowPass: [point(0, 0.2)]], [.lowPass: [point(0, 1), point(12_000, -0.5)], .highPass: [point(5000, -0.8)], .pan: [point(3000, -1), point(9000, 1)]],
                       [.pitch: [point(0, -0.2), point(20_000, 0.2)], .amp: [point(4000, -0.3), point(9000, 0)]], [:]] {
            track.lines = bench.lines(points)
            _ = bench.renderer.setTracks([track])
            for (index, side) in bench.render(30_000).enumerated() { output[index] += side }
        }
        for side in output { #expect(zip(side, side.dropFirst()).map { abs($0 - $1) }.max()! < 0.03) }
        // Without any line, sample for sample as before.
        let plain = bench.render(4800)[0]
        #expect(plain.map(abs).max()! > 0.49)
    }

    // MARK: LFOs

    /// Never let go of: the renderers read it.
    private func wiring(_ lfos: [Wired<SamplerLFO>], _ envs: [Wired<SamplerENV>] = []) -> SamplerTrackWiring.Reader {
        var track = SamplerTrack(id: 0)
        track.content = .ready(try! sample([[0, 0]]))
        for (index, lfo) in lfos.enumerated() {
            track.lfos[index] = lfo.value
            track.modulations += lfo.targets.map { SamplerModulation(source: .lfo(index), target: $0, range: lfo.value.range) }
        }
        for (index, env) in envs.enumerated() {
            track.envs[index] = env.value
            track.modulations += env.targets.map { SamplerModulation(source: .env(index), target: $0, range: env.value.range) }
        }
        return Unmanaged.passRetained(SamplerTrackWiring(track, SamplerPatch([track])) { _ in nil }).takeUnretainedValue().reader
    }

    /// Those of an LFO are the next one's, or `other`'s.
    private func lfo(_ shape: SamplerLFOShape, rate: Double? = nil, range: ClosedRange<Double> = 0...1, moves parameters: SamplerParameter..., of other: Int = 1) -> Wired<SamplerLFO> {
        var lfo = Wired(value: SamplerLFO())
        lfo.shape = shape
        lfo.rate = rate
        lfo.range.moveLow(to: range.lowerBound)
        lfo.range.moveHigh(to: range.upperBound)
        lfo.targets = parameters.map { $0.placeInLFO == nil ? .parameter($0, strip: 0) : .lfo(other, $0, strip: 0) }
        return lfo
    }

    @Test func shapesStayInTheirRange() {
        for shape in SamplerLFOShape.allCases {
            let levels = (0..<4000).map { shape.level(at: Double($0) / 1000, seed: 3) }
            #expect(levels.allSatisfy { (0...1).contains($0) } && levels.max()! > 0.8 && levels.min()! < 0.2, "\(shape)")
            #expect(levels == (0..<4000).map { shape.level(at: Double($0) / 1000, seed: 3) })
            // All of them in the menu, and one per place of a wire to the shape.
            #expect(SamplerLFOShape.sections.joined().contains(shape))
        }
        #expect(SamplerLFOShape.saw.level(at: 0, seed: 0) == 0 && SamplerLFOShape.random.level(at: 0.3, seed: 0) != SamplerLFOShape.random.level(at: 0.3, seed: 1))
        #expect(SamplerLFOShape.allCases.last == .glitch && SamplerParameter.allCases.count <= 64)
        for rate in [0.01, 0.5, 50] { #expect(abs(SamplerLFO.rate(atPosition: SamplerLFO.position(ofRate: rate)) - rate) < 1e-9) }
        var lfo = SamplerLFO()
        lfo.range.moveLow(to: 0.4)
        lfo.range.moveHigh(to: 0.2)
        #expect(lfo.low == 0.4 && lfo.high == 0.4)
        lfo.range.moveHigh(to: 0.6)
        lfo.range.shift(by: 0.55)
        #expect(abs(lfo.low - 0.8) < 1e-9 && lfo.high == 1)
        // Linked: around the middle, up to where they meet, and to each end of the travel.
        var range = SamplerLFO.Range()
        range.widen(by: -0.2)
        #expect(abs(range.low - 0.2) < 1e-9 && abs(range.high - 0.8) < 1e-9)
        range.widen(by: -2)
        #expect(abs(range.low - 0.5) < 1e-9 && abs(range.high - 0.5) < 1e-9)
        range.shift(by: 0.2)
        range.widen(by: 0.5)
        #expect(abs(range.low - 0.2) < 1e-9 && range.high == 1)
    }

    /// Without a rate, one saw from S to E, whatever the key; the AMP line, from silence to +24 dB, goes by 0 dB halfway.
    @Test(arguments: [60, 72]) func sawGoesAlongTheSound(note: Int) throws {
        let bench = Bench(), speed = note == 72 ? 2 : 1
        _ = bench.renderer.setTracks([bench.track(try sample([[Float](repeating: 0.05, count: 48_000)])) { $0.lfos = wiring([lfo(.saw, moves: .ampLine)]) }])
        bench.renderer.send(.press(note: note, tracks: 1))
        let output = bench.render(47_000 / speed)[0]
        #expect(abs(output[24_000 / speed] - 0.05) < 0.001 && abs(output[12_000 / speed] - 0.0125) < 0.0005)
        #expect(abs(output[36_000 / speed] - 0.05 * Float(pow(10, 12 / 20.0))) < 0.002)
    }

    /// Each note has its own; in Hz, it goes with the time. The semitones go by steps.
    @Test func squareMovesThePitch() throws {
        let bench = Bench()
        _ = bench.renderer.setTracks([bench.track(try sample([sine(440, frames: 192_000)])) { $0.lfos = wiring([lfo(.square, rate: 1, range: 0.5...1, moves: .semitones)]) }])
        bench.renderer.send(.press(note: 60, tracks: 1))
        let output = bench.render(48_000)[0]
        #expect(abs(frequency(Array(output[1000..<23_000]), rate: 48_000) - 880) < 1 && abs(frequency(Array(output[25_000..<47_000]), rate: 48_000) - 440) < 1)
    }

    /// LFO2 moves the range of LFO1, which moves the pan.
    @Test func oneMovesTheOther() throws {
        let bench = Bench()
        _ = bench.renderer.setTracks([bench.track(try sample([[Float](repeating: 0.5, count: 48_000)])) { $0.lfos = wiring([lfo(.sawDown, rate: 0.01, moves: .panLine), lfo(.square, rate: 1, moves: .lfoHigh, of: 0)]) }])
        bench.renderer.send(.press(note: 60, tracks: 1))
        let output = bench.render(47_000)
        // At the top, the line is all the way left.
        #expect(abs(output[1][12_000]) < 0.01 && output[0][12_000] == 0.5)
        #expect(abs(output[0][36_000]) < 0.01 && output[1][36_000] == 0.5)
    }

    /// The last one, through all the others: each moves the top of the range of the one before, and the first the pan. Without wires, none runs.
    @Test func eightInARow() throws {
        let bench = Bench()
        var lfos = (0..<SamplerLFO.count).map { index in index == 0 ? lfo(.sawDown, rate: 0.0001, moves: .panLine) : lfo(.sawDown, rate: 0.0001, moves: .lfoHigh, of: index - 1) }
        lfos[7].shape = .square
        lfos[7].rate = 1
        let set = wiring(lfos)
        #expect(set.used == 0xFF && set.usedByNotes == 0xFF && wiring([]).used == 0)
        _ = bench.renderer.setTracks([bench.track(try sample([[Float](repeating: 0.5, count: 48_000)])) { $0.lfos = set }])
        bench.renderer.send(.press(note: 60, tracks: 1))
        let output = bench.render(47_000)
        #expect(abs(output[1][12_000]) < 0.02 && abs(output[0][12_000] - 0.5) < 0.001)
        #expect(abs(output[0][36_000]) < 0.02 && abs(output[1][36_000] - 0.5) < 0.001)
    }

    /// The faders, of its track, of another and of the master: without a note of the track too.
    @Test func faderPanAndMuteFollow() throws {
        let bench = Bench(), sound = try sample([[Float](repeating: 0.5, count: 96_000)])
        let source = routes(.lfo(0)), other = routes(.lfo(1))
        let wires = SamplerWiring(strips: [.init(routes: source, strip: 1, parameter: .volume), .init(routes: source, strip: SamplerRenderer.master, parameter: .pan),
                                           .init(routes: other, strip: 0, parameter: .mute)], plugins: [])
        let tracks = [bench.track(sound) { $0.lfos = wiring([lfo(.sawDown, moves: .volume, .pan), lfo(.square, rate: 1, moves: .mute)]) }, bench.track(sound, id: 2)]
        _ = bench.renderer.setTracks(tracks, wiring: wires.reader)
        // The second track alone: it's moved by the first one's, as in the last quarter of the second here.
        bench.renderer.send(.press(note: 60, tracks: 0b10))
        let alone = bench.render(36_000)
        #expect(abs(alone[1][24_000] - 0.5 * Float(ListeningVolume.level(at: 0.75))) < 0.005 && abs(alone[0][24_000] / alone[1][24_000] - Float(cos(0.5 * .pi / 2))) < 0.01)
        bench.renderer.send(.press(note: 60, tracks: 0b11))
        let output = bench.render(48_000)
        // From the start again. After a quarter of a second, the first is muted, the fader at 7/8, and the master nearly at the right. The muted one comes back at half a second.
        #expect(abs(output[1][12_000] - 0.5 * Float(ListeningVolume.level(at: 0.875))) < 0.005)
        #expect(abs(output[1][36_000] - 0.5 - 0.5 * Float(ListeningVolume.level(at: 0.625))) < 0.005)
        #expect(abs(output[0][36_000] / output[1][36_000] - Float(cos(0.25 * .pi / 2))) < 0.01)
        // Taken out, everything is back.
        _ = bench.renderer.setTracks(tracks)
        #expect(abs(bench.render(960)[0].last! - 1) < 0.001)
    }

    /// Wired while a note plays: they move at once, the track's and the note's own together.
    @Test func wiredWhileANotePlays() throws {
        let bench = Bench(), sound = try sample([[Float](repeating: 0.5, count: 96_000)])
        _ = bench.renderer.setTracks([bench.track(sound)])
        bench.renderer.send(.press(note: 60, tracks: 1))
        #expect(bench.render(4800)[0].last! == 0.5)
        let fader = SamplerWiring(strips: [.init(routes: routes(.lfo(0)), strip: 0, parameter: .mute)], plugins: [])
        _ = bench.renderer.setTracks([bench.track(sound) { $0.lfos = wiring([lfo(.square, rate: 1, moves: .mute)]) }], wiring: fader.reader)
        #expect(bench.render(4800)[0].last! == 0)
        // Then its pan line, a tenth of a second later: half a cycle after the first wire, both change.
        _ = bench.renderer.setTracks([bench.track(sound) { $0.lfos = wiring([lfo(.square, rate: 1, moves: .mute, .panLine)]) }], wiring: fader.reader)
        _ = bench.render(18_000)
        let output = bench.render(4800)
        // The bottom of the PAN line is the right.
        #expect(output[1].last! == 0.5 && abs(output[0].last!) < 0.001)
    }

    /// What the controls show: every 64 frames, with or without a note, those that move something only.
    @Test func motionIsTraced() throws {
        let bench = Bench(), trace = bench.renderer.trace, first = SamplerLFOTrace.place(0, ofTrack: 0, isFree: false)
        _ = bench.renderer.setTracks([bench.track(try sample([[Float](repeating: 0.5, count: 48_000)])) { $0.lfos = wiring([lfo(.saw, moves: .panLine)]) }])
        _ = bench.render(4800)
        #expect(trace.written == 4800 / SamplerLFOTrace.step && abs(trace.value(trace.written - 1, at: first) - 0.1) < 0.005)
        let start = trace.written
        bench.renderer.send(.press(note: 60, tracks: 1))
        _ = bench.render(24_000)
        #expect(abs(trace.written - start - 24_000 / SamplerLFOTrace.step) <= 1)
        #expect(abs(trace.value(trace.written - 1, at: first) - 0.5) < 0.005 && trace.value(trace.written - 1, at: first + 1).isNaN)
        // The same note again: its own LFO starts again, the one that S would read goes on, also in silence.
        bench.renderer.send(.press(note: 60, tracks: 1))
        _ = bench.render(4800)
        #expect(abs(trace.value(trace.written - 1, at: first) - 0.1) < 0.01 && abs(trace.value(trace.written - 1, at: SamplerLFOTrace.place(0, ofTrack: 0, isFree: true)) - 0.7) < 0.01)
    }

    /// While the engine is stopped, they go on, and from there once it starts.
    @Test func lfosGoOnWithoutTheEngine() throws {
        let bench = Bench(), trace = bench.renderer.trace, first = SamplerLFOTrace.place(0, ofTrack: 0, isFree: false)
        let env = Wired(value: SamplerENV(), targets: [.parameter(.cents, strip: 0)])
        _ = bench.renderer.setTracks([bench.track(try sample([[Float](repeating: 0.5, count: 48_000)])) { $0.lfos = wiring([lfo(.saw, moves: .panLine)], [env]) }])
        for _ in 0..<30 { bench.renderer.idle(1 / 60.0) }
        #expect(abs(trace.value(trace.written - 1, at: first) - 0.5) < 0.005 && !bench.renderer.isSounding)
        #expect(trace.value(trace.written - 1, at: first + SamplerSource.env(0).slot!).isNaN, "an ENV waits for a note")
        bench.renderer.prepare(sampleRate: 48_000, map: ChannelMap(from: 2, to: 2))
        #expect(!trace.value(trace.written - 1, at: first).isNaN)
        _ = bench.render(12_000)
        #expect(abs(trace.value(trace.written - 1, at: first) - 0.75) < 0.005)
    }

    // MARK: ENVs

    private func env(_ points: [Envelope.Point], moves parameters: SamplerParameter...) -> Wired<SamplerENV> {
        var env = Wired(value: SamplerENV())
        env.line = Envelope(points)
        env.targets = parameters.map { $0.placeInLFO == nil ? .parameter($0, strip: 0) : .lfo(0, $0, strip: 0) }
        return env
    }

    /// From its bottom to its top along the sound: where the last note pressed is, and once it's over, the one before it, which goes on.
    @Test func envFollowsTheLastNote() throws {
        let bench = Bench(), trace = bench.renderer.trace, place = SamplerLFOTrace.place(SamplerSource.env(0).slot!, ofTrack: 0, isFree: false)
        let ramp = env([point(0, -1), point(48_000, 1)], moves: .panLine)
        _ = bench.renderer.setTracks([bench.track(try sample([[Float](repeating: 0.25, count: 48_000)])) {
            $0.lfos = wiring([], [ramp])
            $0.lines = bench.lines([:], envs: [ramp])
        }])
        var value: Double { Double(trace.value(trace.written - 1, at: place)) }
        _ = bench.render(4800)
        #expect(value.isNaN, "no note yet")
        bench.renderer.send(.press(note: 60, tracks: 1))
        _ = bench.render(24_000)
        #expect(abs(value - 0.5) < 0.01)
        // An octave higher, twice as fast. Both notes are heard where it is, on the right at first.
        bench.renderer.send(.press(note: 72, tracks: 1))
        let both = bench.render(6000)
        #expect(abs(value - 0.25) < 0.01 && abs(both[1].last! - 0.5) < 0.001 && abs(both[0].last! / 0.5 - Float(cos(0.5 * .pi / 2))) < 0.02, "\(value) \(both.map { $0.last! })")
        for side in both { #expect(zip(side.dropFirst(100), side.dropFirst(101)).map { abs($0 - $1) }.max()! < 0.01) }
        // Released, it's the first note's again, 34 800 frames in.
        bench.renderer.send(.release(note: 72))
        _ = bench.render(4800)
        #expect(abs(value - 34_800 / 48_000) < 0.01)
        _ = bench.render(24_000)
        #expect(value.isNaN && !bench.renderer.hasNotes, "over, its controls go back")
        // Again, from its start at once.
        bench.renderer.send(.press(note: 60, tracks: 1))
        let again = bench.render(4800)
        #expect(abs(value - 0.1) < 0.01 && abs(again[0][100]) < 0.002)
    }

    /// A fader, and what a note only reads as it starts: where the line is at S. Without a point, halfway.
    @Test func envMovesFadersAndTheStart() throws {
        let bench = Bench(), sound = try sample([(0..<48_000).map { Float($0) / 48_000 }])
        let half = env([], moves: .volume), start = env([point(0, -0.5), point(48_000, 1)], moves: .start)
        let wires = SamplerWiring(strips: [.init(routes: routes(.env(0)), strip: 0, parameter: .volume)], plugins: [])
        _ = bench.renderer.setTracks([bench.track(sound) {
            $0.lfos = wiring([], [half, start])
            $0.lines = bench.lines([:], envs: [half, start])
        }], wiring: wires.reader)
        bench.renderer.send(.press(note: 60, tracks: 1))
        let output = bench.render(4800)[0]
        #expect(abs(bench.renderer.outputs[0].position! - 16_800) <= 1)
        #expect(abs(output.last! - Float(16_800) / 48_000 * Float(ListeningVolume.level(at: 0.5))) < 0.002)
    }

    /// From one note to another, whatever it moves: nothing jumps. With curves too.
    @Test func envDoesntClick() throws {
        let sound = try sample([sine(100, frames: 48_000, level: 0.05)])
        for parameter in SamplerParameter.allCases where parameter != .loop {
            let bench = Bench()
            var moving = env([point(0, -0.4), point(3000, 0.4), point(3001, -0.4), point(6000, 0.4)], moves: parameter)
            moving.line.bend(2, through: 0.3, at: 3500)
            let wires = SamplerWiring(strips: parameter.isOfStrip ? [.init(routes: routes(.env(0)), strip: 0, parameter: parameter)] : [], plugins: [])
            _ = bench.renderer.setTracks([bench.track(sound) {
                looping(&$0, 0..<6000, crossfade: 480)
                $0.lfos = wiring([lfo(.drift, rate: 5, moves: .lowPass)], [moving])
                $0.lines = bench.lines([:], envs: [moving])
            }], wiring: wires.reader)
            var output: [Float] = []
            for note in [60, 64, 67] {
                bench.renderer.send(.press(note: note, tracks: 1))
                output += bench.render(5000)[0]
            }
            bench.renderer.send(.release(note: 67))
            output += bench.render(5000)[0]
            let jump = zip(output.dropFirst(500), output.dropFirst(501)).map { abs($0 - $1) }.max()!
            #expect(output.allSatisfy(\.isFinite) && jump < 0.02, "\(parameter): \(jump)")
        }
    }

    /// S is where the LFO was when the key went down; a plugin gets its setting in its own values.
    @Test func startAndPluginsFollow() throws {
        let bench = Bench(), ramp = (0..<48_000).map { Float($0) / 48_000 }, plugin = Delay(1)
        bench.put(plugin, on: 0)
        let wires = SamplerWiring(strips: [], plugins: [.init(routes: routes(.lfo(1)), strip: 0, processor: ObjectIdentifier(plugin), parameter: .init(id: 7, low: 10, high: 1000, isLogarithmic: true))])
        _ = bench.renderer.setTracks([bench.track(try sample([ramp])) { $0.lfos = wiring([lfo(.saw, moves: .start), lfo(.sine, rate: 0.01, moves: .gain)]) }], wiring: wires.reader)
        #expect(plugin.moved.isEmpty)
        bench.renderer.send(.press(note: 60, tracks: 1))
        _ = bench.render(12_000)
        #expect(bench.renderer.outputs[0].position == 12_000)
        // A quarter of the sound later.
        bench.renderer.send(.press(note: 60, tracks: 1))
        _ = bench.render(480)
        #expect(abs(bench.renderer.outputs[0].position! - 12_480) < 200)
        #expect(plugin.moved.allSatisfy { $0.id == 7 } && abs(plugin.moved.last!.value - 100) < 2)
    }

    /// A plugin that gives infinite values, or none at all: silence, for its track only, and the meters go on.
    @Test(arguments: [Float.infinity, .nan]) func brokenPluginIsSilenced(value: Float) throws {
        let bench = Bench(), sound = try sample([[Float](repeating: 0.5, count: 48_000)]), plugin = Delay(1)
        plugin.broken = value
        bench.put(plugin, on: 0)
        _ = bench.renderer.setTracks([bench.track(sound), bench.track(sound, id: 2)])
        bench.renderer.send(.press(note: 60, tracks: 0b11))
        #expect(bench.render(960).map { $0.last! } == [0.5, 0.5])
        var meter = LevelMeterState()
        meter.reset(channels: 2)
        for _ in 0..<3 { meter.update(peaks: [value, 0.5], elapsed: 0.02) }
        #expect(meter.channels.allSatisfy { $0.level.isFinite && $0.held.isFinite } && MeterLamps.lit(meter.channels[0], segments: 30).count == 31)
    }

    /// Any shape, on anything, while a loop plays: nothing jumps, and it's heard.
    @Test(arguments: SamplerLFOShape.allCases) func movingDoesntClick(shape: SamplerLFOShape) throws {
        let sound = try sample([sine(100, frames: 48_000, level: 0.1)])
        for parameter in SamplerParameter.allCases where parameter != .loop {
            let bench = Bench(), set = lfo(shape, rate: 20, range: 0.3...0.7, moves: parameter)
            let wires = SamplerWiring(strips: parameter.isOfStrip ? [.init(routes: routes(.lfo(0), set.value.range), strip: 0, parameter: parameter)] : [], plugins: [])
            _ = bench.renderer.setTracks([bench.track(sound) {
                looping(&$0, 0..<6000, crossfade: 480)
                $0.lfos = wiring([set, lfo(.drift, rate: 5, moves: .lowPass)])
            }], wiring: wires.reader)
            bench.renderer.send(.press(note: 60, tracks: 1))
            let output = bench.render(14_400)[0]
            let jump = zip(output.dropFirst(500), output.dropFirst(501)).map { abs($0 - $1) }.max()!
            #expect(output.allSatisfy(\.isFinite) && jump < 0.02, "\(parameter): \(jump)")
        }
    }

    /// A key held on a loop, with all of it moved at once and the tuning too: it goes on until the key is released.
    @Test(arguments: [SamplerLFOShape.sine, .square, .random, .glitch]) func movedLoopNeverEnds(shape: SamplerLFOShape) throws {
        let sound = try sample([sine(100, frames: 96_000, level: 0.1)])
        for (rate, other) in [(15.0, 15.0), (0.4, 11), (37, 3)] {
            let bench = Bench()
            _ = bench.renderer.setTracks([bench.track(sound) {
                looping(&$0, 0..<96_000, crossfade: 480)
                $0.lfos = wiring([lfo(shape, rate: rate, moves: .start, .loopEnd, .semitones, .attack), lfo(.triangle, rate: other, range: 0.6...1, moves: .end, .fadeIn, .loopStart, .cents),
                                  lfo(.drift, rate: 7, moves: .crossfade, .octave)])
            }])
            // Whatever S and E were as it started.
            for press in 0..<12 {
                bench.renderer.send(.press(note: 60, tracks: 1))
                #expect(bench.render(20_000 + press * 777).allSatisfy { $0.allSatisfy(\.isFinite) })
                #expect(bench.renderer.hasNotes, "\(shape) \(rate) \(press)")
                bench.renderer.send(.releaseAll)
                _ = bench.render(4800)
            }
            #expect(!bench.renderer.hasNotes)
        }
    }

    // MARK: Grains

    private func grains(_ change: (inout SamplerGrain) -> Void = { _ in }) -> SamplerGrain {
        var grain = SamplerGrain()
        grain.isOn = true
        grain.spray = 0
        change(&grain)
        return grain
    }

    /// Each fading in as the one before it fades out, all right at the playhead: the sound itself.
    @Test func grainsAddUpToTheSound() throws {
        let bench = Bench(), left = sine(440, frames: 48_000), right = sine(700, frames: 48_000)
        _ = bench.renderer.setTracks([bench.track(try sample([left, right])) { $0.grain = grains() }])
        bench.renderer.send(.press(note: 60, tracks: 1))
        let output = bench.render(40_000)
        #expect(zip(output[0][4800...], left[4800...]).allSatisfy { abs($0 - $1) < 0.001 } && zip(output[1][4800...], right[4800...]).allSatisfy { abs($0 - $1) < 0.001 })
        // About one on its way in and one on its way out, around the playhead.
        let shown = bench.renderer.outputs[0].shownGrains
        #expect((2...3).contains(shown.count) && bench.renderer.outputs[0].position == 40_000)
        #expect(shown.allSatisfy { $0.position == 40_000 && $0.start <= 40_000 && abs($0.end - $0.start - 4800) < 3 && $0.end >= 40_000 })
    }

    /// The key and the tuning are the grains', "Speed" the playhead's.
    @Test func grainsKeepTheSpeedOfThePlayhead() throws {
        for (note, tuning, speed, expected) in [(72, 0.0, 1.0, 880.0), (60, -12, 0.5, 220), (60, 0, 0, 440), (60, 0, SamplerGrain.fastest, 440)] {
            let bench = Bench()
            _ = bench.renderer.setTracks([bench.track(try sample([sine(440, frames: 96_000)])) {
                $0.tuning = tuning
                $0.grain = grains { ($0.speed, $0.length) = (speed, 0.5) }
                $0.grain.density = 2
            }])
            bench.renderer.send(.press(note: note, tracks: 1))
            // In the middle of one: they aren't in step with each other.
            let output = bench.render(18_000)[0]
            #expect(abs(frequency(Array(output[6000...]), rate: 48_000) - expected) < 1)
            #expect(bench.renderer.outputs[0].position == Int(18_000 * speed))
        }
    }

    /// At 0%, for as long as the key is held. Otherwise the last grains go on past E, then it's over.
    @Test func grainsEnd() throws {
        let sound = try sample([sine(440, frames: 24_000)])
        for (speed, isOver) in [(0.0, false), (1, true)] {
            let bench = Bench()
            _ = bench.renderer.setTracks([bench.track(sound) { $0.grain = grains { $0.speed = speed } }])
            bench.renderer.send(.press(note: 60, tracks: 1))
            _ = bench.render(24_480)
            #expect(bench.renderer.hasNotes)
            _ = bench.render(24_000)
            #expect(bench.renderer.hasNotes != isOver)
            bench.renderer.send(.releaseAll)
            #expect(bench.render(9600)[0].last == 0 && !bench.renderer.hasNotes && bench.renderer.outputs[0].shownGrains.isEmpty)
        }
    }

    /// Whatever the spray, what is before S and after E isn't heard, and a cloud is about as loud as the sound.
    @Test func grainsStayBetweenStartAndEnd() throws {
        let bench = Bench()
        let loud = (0..<96_000).map { (24_000..<48_000).contains($0) ? 0 : Float.random(in: -1...1) }
        var track = bench.track(try sample([loud])) {
            $0.region.moveStart(to: 24_100)
            $0.region.moveEnd(to: 47_900)
            looping(&$0, 24_100..<47_900, crossfade: 480)
            $0.grain = grains { ($0.spray, $0.density, $0.length) = (1, 100, 0.2) }
        }
        _ = bench.renderer.setTracks([track])
        bench.renderer.send(.press(note: 60, tracks: 1))
        #expect(bench.render(36_000)[0].allSatisfy { abs($0) < 0.001 })
        // Most of it, at once.
        track = bench.track(try sample([(0..<96_000).map { _ in Float.random(in: -0.5...0.5) }]), id: 2) { [grain = track.grain] in
            looping(&$0, 0..<96_000, crossfade: 480)
            $0.grain = grain
            $0.grain.detune = 3
        }
        _ = bench.renderer.setTracks([track])
        bench.renderer.send(.press(note: 60, tracks: 1))
        let output = bench.render(36_000)[0].dropFirst(9600), level = (output.reduce(0) { $0 + $1 * $1 } / Float(output.count)).squareRoot()
        #expect((0.15...0.45).contains(level), "\(level)")
    }

    /// "Start" is where the playhead starts, and moves it while the note plays, there and back. It never ends the note by itself.
    @Test func startMovesThePlayhead() throws {
        let bench = Bench(), sound = try sample([sine(440, frames: 96_000)])
        var track = bench.track(sound) {
            $0.region.moveStart(to: 16_000)
            $0.grain = grains { ($0.start, $0.speed) = (0.5, 0) }
        }
        func head(_ start: Double, speed: Double = 0) -> Int? {
            (track.grain.start, track.grain.speed) = (start, speed)
            _ = bench.renderer.setTracks([track])
            _ = bench.render(480)
            return bench.renderer.outputs[0].position
        }
        _ = bench.renderer.setTracks([track])
        bench.renderer.send(.press(note: 72, tracks: 1))
        #expect(head(0.5) == 56_000 && head(0.25) == 36_000 && head(1) == 95_999 && head(0) == 16_000)
        // As it goes: past the end it stops, and comes back to its place.
        #expect(head(0.5, speed: 1) == 56_480 && head(0.75, speed: 1) == 76_960 && head(1) == 95_999 && head(0.75) == 76_960)
        _ = bench.render(48_000)
        #expect(bench.renderer.hasNotes)
        // Turned on during a note, it goes on from where that is.
        bench.renderer.send(.releaseAll)
        _ = bench.render(9600)
        track.grain.isOn = false
        _ = bench.renderer.setTracks([track])
        bench.renderer.send(.press(note: 60, tracks: 1))
        #expect(head(0.5, speed: 1) == 16_480)
        track.grain.isOn = true
        #expect(head(0.5, speed: 1) == 16_960)
    }

    /// All the way up, the spray goes from S to E, as much everywhere, wherever the playhead is.
    @Test(arguments: [0.0, 0.3, 1]) func sprayGoesAllOverTheSound(start: Double) throws {
        #expect(SamplerGrain.spray(atPosition: 1, longest: 4) == .infinity && SamplerGrain.position(ofSpray: .infinity, longest: 4) == 1)
        #expect(abs(SamplerGrain.position(ofSpray: SamplerGrain.spray(atPosition: 0.6, longest: 300), longest: 300) - 0.6) < 0.0001)
        let bench = Bench()
        _ = bench.renderer.setTracks([bench.track(try sample([[Float](repeating: 0.1, count: 480_000)])) {
            $0.grain = grains { ($0.start, $0.speed, $0.spray, $0.density, $0.length) = (start, 0, .infinity, 200, 0.02) }
        }])
        bench.renderer.send(.press(note: 60, tracks: 1))
        var places: Set<Int> = []
        for _ in 0..<200 {
            _ = bench.render(480)
            for grain in bench.renderer.outputs[0].shownGrains { places.insert(grain.start) }
        }
        let quarters = (0..<4).map { quarter in places.count { $0 / 120_000 == quarter } }
        #expect(places.count > 300 && quarters.allSatisfy { Double($0) > 0.17 * Double(places.count) }, "\(quarters)")
    }

    /// Of 5 s, as long as the knob goes: whole, and without a click.
    @Test func longGrains() throws {
        #expect(SamplerGrain.length(atPosition: 1) == 5 && SamplerGrain.speed(atPosition: 1) == 5 && SamplerGrain.speed(atPosition: 0) == 0)
        #expect(SamplerGrain.speed(atPosition: SamplerGrain.position(ofSpeed: 1)) == 1)
        let bench = Bench()
        _ = bench.renderer.setTracks([bench.track(try sample([sine(100, frames: 384_000, level: 0.1)])) {
            $0.grain = grains { ($0.density, $0.length, $0.speed) = (1, 5, SamplerGrain.fastest) }
        }])
        bench.renderer.send(.press(note: 60, tracks: 1))
        var output = bench.render(48_000)[0]
        let shown = bench.renderer.outputs[0].shownGrains
        #expect(!shown.isEmpty && shown.allSatisfy { abs($0.end - $0.start - 240_000) < 3 })
        // The playhead is at E after 1.6 s, the last grain goes on for up to 5 s.
        output += bench.render(144_000)[0]
        #expect(bench.renderer.hasNotes)
        output += bench.render(192_000)[0]
        #expect(!bench.renderer.hasNotes && output.contains { abs($0) > 0.05 } && zip(output, output.dropFirst()).allSatisfy { abs($0 - $1) < 0.02 })
    }

    /// Turned on and off while a note plays, with every setting moved: nothing jumps.
    @Test func grainsDontClick() throws {
        let sound = try sample([sine(100, frames: 48_000, level: 0.1)]), bench = Bench()
        var track = bench.track(sound) { looping(&$0, 0..<6000, crossfade: 480) }
        var output: [Float] = []
        _ = bench.renderer.setTracks([track])
        bench.renderer.send(.press(note: 60, tracks: 1))
        for isOn in [false, true, false, true, true, false] {
            track.grain.isOn = isOn
            _ = bench.renderer.setTracks([track])
            output += bench.render(4000)[0]
        }
        #expect(zip(output, output.dropFirst()).allSatisfy { abs($0 - $1) < 0.02 })
        for parameter in SamplerParameter.allCases where parameter >= .grain && parameter <= .grainSpread {
            let bench = Bench()
            _ = bench.renderer.setTracks([bench.track(sound) {
                looping(&$0, 0..<6000, crossfade: 480)
                $0.grain = grains { $0.spray = 0.01 }
                $0.lfos = wiring([lfo(.square, rate: 15, range: 0.2...0.7, moves: parameter)])
            }])
            bench.renderer.send(.press(note: 60, tracks: 1))
            let output = bench.render(14_400)[0], jump = zip(output, output.dropFirst()).map { abs($0 - $1) }.max()!
            #expect(output.allSatisfy(\.isFinite) && output.contains { abs($0) > 0.02 } && jump < 0.03, "\(parameter): \(jump)")
        }
    }

    /// Dense, long, high, on many keys: every note has its share of the grains.
    @Test func manyGrains() throws {
        let bench = Bench(), sound = try sample([sine(100, frames: 96_000, level: 0.01), sine(150, frames: 96_000, level: 0.01)])
        _ = bench.renderer.setTracks([bench.track(sound) {
            looping(&$0, 0..<96_000, crossfade: 480)
            $0.grain = grains { ($0.density, $0.length, $0.detune, $0.spray, $0.spread) = (200, 1, SamplerGrain.widestDetune, .infinity, 1) }
        }])
        for note in 48..<80 { bench.renderer.send(.press(note: note, tracks: 1)) }
        let output = bench.render(24_000, block: 512)[0]
        #expect(output.allSatisfy(\.isFinite) && output.contains { $0 != 0 } && (100...SamplerTrackOutput.mostGrains).contains(bench.renderer.outputs[0].shownGrains.count))
    }

    @Test func grainsAtFirst() {
        for (seconds, length, spray) in [(0.5, 0.1, 0.1), (4, 0.1, 0.4), (12.3, 0.3, 1.2), (40, 1, 4), (275, 1, 27.5)] {
            let grain = SamplerGrain.atFirst(seconds: seconds)
            #expect(abs(grain.length - length) < 1e-9 && abs(grain.spray - spray) < 1e-9 && !grain.isOn, "\(seconds): \(grain)")
        }
        var track = SamplerTrack(id: 0)
        track.content = .loading
        track.load(.ready(try! sample([[Float](repeating: 0, count: 480_000)])), nil)
        #expect(track.grain == .atFirst(seconds: 10) && track.grain == track.firstGrain)
    }

    /// The key released, no grain is cut: each goes to the end of its own fade, then the note is over.
    @Test func grainsRingOut() throws {
        let bench = Bench()
        _ = bench.renderer.setTracks([bench.track(try sample([sine(100, frames: 192_000, level: 0.3)])) {
            $0.envelope.release = 0.05
            $0.grain = grains { ($0.density, $0.length) = (4, 0.5) }
        }])
        bench.renderer.send(.press(note: 60, tracks: 1))
        var output = bench.render(48_000)[0]
        bench.renderer.send(.release(note: 60))
        // Four times the release later, those that had started are still there, and heard.
        output += bench.render(9600)[0]
        #expect(bench.renderer.hasNotes && !bench.renderer.outputs[0].shownGrains.isEmpty)
        #expect(output.suffix(960).map(abs).max()! > 0.05)
        let left = bench.renderer.outputs[0].shownGrains.count
        output += bench.render(7200)[0]
        #expect(bench.renderer.outputs[0].shownGrains.count < left)
        output += bench.render(14_400)[0]
        #expect(!bench.renderer.hasNotes && bench.renderer.outputs[0].shownGrains.isEmpty && output.last == 0)
        #expect(zip(output, output.dropFirst()).allSatisfy { abs($0 - $1) < 0.01 })
        // Turned off meanwhile, it ends too.
        bench.renderer.send(.press(note: 60, tracks: 1))
        _ = bench.render(24_000)
        bench.renderer.send(.release(note: 60))
        output = bench.render(4800)[0]
        _ = bench.renderer.setTracks([bench.track(try sample([sine(100, frames: 192_000, level: 0.3)]))])
        output += bench.render(24_000)[0]
        #expect(!bench.renderer.hasNotes && output.last == 0)
    }

    /// One for each note that is heard, none for those in grains, all of whose grains are shown.
    @Test func everyNoteHasItsPlayhead() throws {
        let bench = Bench(), output = bench.renderer.outputs[0]
        var track = bench.track(try sample([sine(100, frames: 96_000)]))
        _ = bench.renderer.setTracks([track])
        bench.renderer.send(.press(note: 60, tracks: 1))
        _ = bench.render(4800)
        #expect(output.shownPlayheads == [4800])
        _ = bench.render(43_200)
        bench.renderer.send(.press(note: 72, tracks: 1))
        _ = bench.render(2400)
        #expect(output.shownPlayheads.sorted() == [4800, 50_400] && output.position == 4800)
        track.grain = grains { $0.density = 40 }
        _ = bench.renderer.setTracks([track])
        _ = bench.render(4800)
        // Around both notes.
        let places = output.shownGrains.map(\.position)
        #expect(output.shownPlayheads.isEmpty && places.contains { $0 > 40_000 } && places.contains { $0 < 20_000 }, "\(places)")
        track.grain.isOn = false
        _ = bench.renderer.setTracks([track])
        _ = bench.render(4800)
        #expect(output.shownPlayheads.count == 2 && output.shownGrains.isEmpty)
        bench.renderer.send(.releaseAll)
        _ = bench.render(9600)
        #expect(output.shownPlayheads.isEmpty && output.position == nil)
    }

    /// The line drawn goes by what is heard, at the playhead and further on: with other keys, in grains, once its rate was turned, and after a loop.
    @Test func lfosAreDrawnWhereTheyAre() throws {
        #expect(SamplerLFO().rate == 1)
        let sound = try sample([[Float](repeating: 0.2, count: 192_000)])
        func level(_ picture: SamplerLFOPicture, at frame: Double) -> Double { picture.low + (picture.high - picture.low) * picture.shape.level(at: picture.origin + frame * picture.pace, seed: 0) }
        for parameter in [SamplerParameter.panLine, .volume] {
            for (name, note, rate, change) in [("plain", 60, 1.0, { _ in }), ("octave", 72, 1, { _ in }), ("tuned", 60, 3, { $0.tuning = -7 }), ("whole", 72, nil, { _ in }),
                                               ("grains", 72, 1.7, { $0.grain = self.grains { $0.speed = 0.5 } })] as [(String, Int, Double?, (inout SamplerRenderer.Track) -> Void)] {
                let bench = Bench(), output = bench.renderer.outputs[0]
                var track = bench.track(sound) { change(&$0); $0.lfos = wiring([lfo(.triangle, rate: rate, range: 0.1...0.8, moves: parameter)]) }
                _ = bench.renderer.setTracks([track])
                bench.renderer.send(.press(note: note, tracks: 1))
                _ = bench.render(12_000)
                let first = try #require(output.lfo(0))
                #expect(abs(level(first, at: first.position) - first.value) < 0.01 && Int(first.position) == output.position, "\(name) \(parameter)")
                _ = bench.render(9600)
                let next = try #require(output.lfo(0))
                #expect(next.position > first.position && abs(level(first, at: next.position) - next.value) < 0.01, "\(name) \(parameter): \(first), \(next)")
                guard rate != nil else { continue }
                // Turned: the line drawn before would be elsewhere.
                track.lfos = wiring([lfo(.triangle, rate: 2.3, range: 0.1...0.8, moves: parameter)])
                _ = bench.renderer.setTracks([track])
                _ = bench.render(7200)
                let turned = try #require(output.lfo(0))
                #expect(abs(level(turned, at: turned.position) - turned.value) < 0.01 && turned.origin != first.origin, "\(name) \(parameter)")
            }
        }
        // Its cycles don't fit in the loop.
        let bench = Bench()
        _ = bench.renderer.setTracks([bench.track(sound) { looping(&$0, 0..<20_000, crossfade: 480); $0.lfos = wiring([lfo(.triangle, rate: 1, moves: .panLine)]) }])
        bench.renderer.send(.press(note: 60, tracks: 1))
        for _ in 0..<12 {
            _ = bench.render(7300)
            let picture = try #require(bench.renderer.outputs[0].lfo(0))
            #expect(abs(level(picture, at: picture.position) - picture.value) < 0.01)
        }
        // In silence, it goes along the sound by itself. Without a wire, nothing.
        bench.renderer.send(.releaseAll)
        _ = bench.render(9600)
        let last = try #require(bench.renderer.outputs[0].lfo(0))
        _ = bench.renderer.setTracks([bench.track(sound, id: 2) { $0.lfos = wiring([lfo(.triangle, rate: 1, moves: .panLine)]) }])
        for _ in 0..<30 { bench.renderer.idle(1 / 60.0) }
        let quiet = try #require(bench.renderer.outputs[0].lfo(0))
        #expect(abs(level(quiet, at: quiet.position) - quiet.value) < 0.02 && quiet.position != last.position && (0..<192_000).contains(quiet.position))
        _ = bench.renderer.setTracks([bench.track(sound, id: 2)])
        _ = bench.render(480)
        #expect(bench.renderer.outputs[0].lfo(0) == nil)
    }

    @Test func softKeysAreQuieter() throws {
        let bench = Bench()
        _ = bench.renderer.setTracks([bench.track(try sample([[Float](repeating: 0.5, count: 48_000)]))])
        bench.renderer.send(.press(note: 60, tracks: 1, velocity: 0.5))
        #expect(bench.render(960)[0].last == 0.25)
        bench.renderer.send(.press(note: 64, tracks: 1))
        #expect(abs(bench.render(960)[0].last! - 0.75) < 0.001)
    }

    /// C3 is the sound itself, sample for sample, once it has faded in over the first 16.
    @Test func rootNoteIsTheSoundItself() throws {
        let bench = Bench(), left = sine(440, frames: 9600), right = sine(700, frames: 9600)
        _ = bench.renderer.setTracks([bench.track(try sample([left, right]))])
        bench.renderer.send(.press(note: 60, tracks: 1))
        let output = bench.render(12_000)
        #expect(Array(output[0][16..<9500]) == Array(left[16..<9500]) && Array(output[1][16..<9500]) == Array(right[16..<9500]))
        #expect(output[0][9600...].allSatisfy { $0 == 0 })
        #expect(!bench.renderer.isSounding && bench.renderer.outputs[0].position == nil)
        // The meters had its peak.
        #expect(abs(bench.renderer.outputs[0].takeAmpPeaks()[0] - 0.5) < 0.001 && bench.renderer.outputs[0].takeAmpPeaks() == [0, 0])
    }

    /// The keys, the tuning and another sample rate, all as speed.
    @Test(arguments: [(72, 0.0, 48000.0, 880.0), (60, -12, 48000, 220), (67, 0.5, 48000, 440 * pow(2, 7.5 / 12)), (60, 0, 44100, 440)])
    func keysAndTuningChangeThePitch(note: Int, tuning: Double, rate: Double, expected: Double) throws {
        let bench = Bench()
        _ = bench.renderer.setTracks([bench.track(try sample([sine(440, frames: 48000, rate: rate)], rate: rate)) { $0.tuning = tuning }])
        bench.renderer.send(.press(note: note, tracks: 1))
        let output = bench.render(20_000)[0]
        #expect(abs(frequency(output, rate: 48000) - expected) < 0.5)
        #expect(abs(output[5000..<15_000].map(abs).max()! - 0.5) < 0.005)
    }

    /// Played an octave up, what goes over half the sample rate is filtered: it doesn't fold back.
    @Test func highNotesDontFoldBack() throws {
        let bench = Bench()
        _ = bench.renderer.setTracks([bench.track(try sample([sine(18_000, frames: 48000)]))])
        bench.renderer.send(.press(note: 72, tracks: 1))
        #expect(bench.render(12_000)[0][2000..<10_000].map(abs).max()! < 0.01)
    }

    @Test func playsFromStartToEndWithTheFades() throws {
        let bench = Bench()
        let track = bench.track(try sample([[Float](repeating: 0.5, count: 20_000)])) {
            $0.region.moveStart(to: 2000)
            $0.region.moveEnd(to: 12_000)
            $0.region.setFadeIn(4000)
            $0.region.setFadeOut(2000)
        }
        _ = bench.renderer.setTracks([track])
        bench.renderer.send(.press(note: 60, tracks: 1))
        let output = bench.render(12_000)[0]
        #expect(abs(output[2000] - 0.25) < 0.001 && abs(output[6000] - 0.5) < 0.001 && abs(output[9000] - 0.25) < 0.001)
        #expect(output[10_000...].allSatisfy { $0 == 0 })
    }

    /// Whatever happens to a note, its level never jumps.
    @Test func nothingClicks() throws {
        let bench = Bench(), sound = try sample([[Float](repeating: 0.5, count: 96_000)])
        var track = bench.track(sound) { $0.envelope = SamplerEnvelope(attack: 0, decay: 0, sustain: 1, release: 0) }
        _ = bench.renderer.setTracks([track])
        bench.renderer.send(.press(note: 60, tracks: 1))
        var output = bench.render(960)[0]
        track.level = 0
        _ = bench.renderer.setTracks([track])
        output += bench.render(960)[0]
        track.level = 1
        _ = bench.renderer.setTracks([track])
        output += bench.render(960)[0]
        // E goes before the playhead, then the note is played again and released.
        track.region.moveEnd(to: 1000)
        _ = bench.renderer.setTracks([track])
        output += bench.render(960)[0]
        #expect(output.last == 0)
        track.region.moveEnd(to: 96_000)
        _ = bench.renderer.setTracks([track])
        bench.renderer.send(.press(note: 60, tracks: 1))
        output += bench.render(960)[0]
        #expect(output.last == 0.5)
        bench.renderer.send(.release(note: 60))
        output += bench.render(960)[0]
        #expect(output.last == 0)
        #expect(zip(output, output.dropFirst()).allSatisfy { abs($0 - $1) <= 0.5 / 16 + 0.0001 })
    }

    @Test func releaseFallsFromWhereTheNoteWas() throws {
        let bench = Bench()
        _ = bench.renderer.setTracks([bench.track(try sample([[Float](repeating: 1, count: 96_000)])) {
            $0.envelope = SamplerEnvelope(attack: 0.01, decay: 0.05, sustain: 0.5, release: 0.1)
        }])
        bench.renderer.send(.press(note: 60, tracks: 1))
        #expect(abs(bench.render(9600)[0].last! - 0.5) < 0.001)
        bench.renderer.send(.release(note: 60))
        let output = bench.render(9600)[0]
        #expect(abs(output[2400] - 0.0625) < 0.005 && output[4850...].allSatisfy { $0 == 0 })
        #expect(!bench.renderer.isSounding)
    }

    /// Several tracks at once, each on its own meter, and sent to the outputs of the interface that the routing says.
    @Test func layersTheTracksOnTheRoutedOutputs() throws {
        let map = ChannelMap(gains: [[0, 0], [0, 0], [1, 0], [0, 1]])
        let bench = Bench(map: map), high = try sample([[Float](repeating: 0.25, count: 9600)]), low = try sample([[Float](repeating: 0.5, count: 9600)])
        _ = bench.renderer.setTracks([bench.track(high, id: 1), bench.track(low, id: 2) { $0.gain = 0.5 }, bench.track(low, id: 3) { $0.level = 0 }])
        bench.renderer.send(.press(note: 60, tracks: 0b111))
        let output = bench.render(4800, outputs: 4)
        #expect(output[0].allSatisfy { $0 == 0 } && output[1].allSatisfy { $0 == 0 })
        #expect(abs(output[2][2000] - 0.5) < 0.0001 && abs(output[3][2000] - 0.5) < 0.0001)
        // Muted, it's still seen before the fader.
        #expect(bench.renderer.outputs[2].takeMixPeaks() == [0, 0] && bench.renderer.outputs[2].takeAmpPeaks() == [0.5, 0.5])
        // Only the tracks asked for.
        bench.renderer.send(.releaseAll)
        _ = bench.render(9600, outputs: 4)
        bench.renderer.send(.press(note: 60, tracks: 0b001))
        #expect(abs(bench.render(960, outputs: 4)[2][500] - 0.25) < 0.0001)
    }

    /// The sound taken out of a track isn't read any more once its version has been taken.
    @Test func soundTakenOutIsLetGoOf() throws {
        let bench = Bench()
        _ = bench.renderer.setTracks([bench.track(try sample([[Float](repeating: 0.5, count: 96_000)]))])
        bench.renderer.send(.press(note: 60, tracks: 1))
        _ = bench.render(960)
        let version = bench.renderer.setTracks([SamplerRenderer.Track()])
        #expect(bench.renderer.takenVersion < version && bench.renderer.isSounding)
        #expect(bench.render(480)[0].last == 0)
        #expect(bench.renderer.takenVersion == version && !bench.renderer.isSounding)
    }

    /// More notes than there are voices: the oldest go.
    @Test func survivesManyNotes() throws {
        let bench = Bench()
        _ = bench.renderer.setTracks((1...8).map { id in bench.track(try! sample([sine(100, frames: 9600, level: 0.01)]), id: id) })
        for note in 40..<70 { bench.renderer.send(.press(note: note, tracks: .max)) }
        #expect(bench.render(480)[0].allSatisfy { $0.isFinite && abs($0) < 2 })
    }
}

/// Its SwiftUI controls and gestures also take the clicks while the app isn't in front.
private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor @Suite struct SamplerModulationTests {
    /// The whole way, without the engine: a sampler whose tracks are given sounds and modulations here, played block by block.
    @MainActor private struct Patched {
        let sampler: SamplerModel

        init(_ sounds: [SampleData]) {
            sampler = SamplerModel(routing: OutputRouting(), defaults: nil)
            for (index, sound) in sounds.enumerated() {
                sampler.edit(index) { track in
                    track.content = .ready(sound)
                    track.region = SampleRegion(frames: sound.frames)
                }
            }
            sampler.player.renderer.prepare(sampleRate: 48_000, map: ChannelMap(from: 2, to: 2))
        }

        @discardableResult
        func add(_ source: SamplerSource, _ target: SamplerTarget, amount: Double = 1, _ range: ClosedRange<Double> = 0...1, on track: Int = 0) -> UUID {
            var row = SamplerModulation(source: source, target: target)
            row.amount = amount
            row.range.moveLow(to: range.lowerBound)
            row.range.moveHigh(to: range.upperBound)
            sampler.edit(track) { $0.modulations.append(row) }
            return row.id
        }

        func press(_ note: Int = 60, _ tracks: UInt8 = 1, velocity: Float = 1) { sampler.player.renderer.send(.press(note: note, tracks: tracks, velocity: velocity)) }

        func render(_ frames: Int) -> [[Float]] {
            var result: [[Float]] = [[], []], left = frames
            while left > 0 {
                let count = min(left, 480), buffer = AVAudioPCMBuffer(pcmFormat: .float(sampleRate: 48_000, channels: 2), frameCapacity: AVAudioFrameCount(count))!
                buffer.frameLength = buffer.frameCapacity
                sampler.player.renderer.render(count, UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList))
                for side in 0..<2 { result[side] += UnsafeBufferPointer(start: buffer.floatChannelData![side], count: count) }
                left -= count
            }
            return result
        }
    }

    private func level(_ position: Double) -> Float { Float(ListeningVolume.level(at: position)) }
    private func flat(_ level: Float = 0.5, frames: Int = 96_000) throws -> SampleData { try sample([[Float](repeating: level, count: frames)]) }

    /// ×0 leaves the control where it's set, ×1 brings it where the source is, more goes further, within the range and never past where it's set on the other side.
    @Test func amountAndRange() {
        #expect(SamplerRoute(amount: 0, low: 0.6, high: 0.9).value(1, own: 0.3) == 0.3)
        #expect(SamplerRoute(amount: 1, low: 0.2, high: 0.6).value(0.5, own: 0.9) == 0.4)
        #expect(abs(SamplerRoute(amount: 0.5).value(1, own: 0.5) - 0.75) < 1e-9 && abs(SamplerRoute(amount: 2).value(0.6, own: 0.5) - 0.7) < 1e-9)
        #expect(SamplerRoute(amount: 6, low: 0.2, high: 0.8).value(0.9, own: 0.5) == 0.8 && SamplerRoute(amount: 6, low: 0.2, high: 0.8).value(0, own: 0.5) == 0.2)
        #expect(SamplerModulation.text(ofAmount: 1.5).hasPrefix("×1") && SamplerModulation().amount == 1 && SamplerModulation().range == SamplerLFO.Range())
        for source in SamplerNoteSource.allCases { #expect(!source.title.isEmpty && !source.help.isEmpty && !source.shortTitle.isEmpty) }
    }

    /// The range of an LFO or an ENV is that of all it moves, on every track, in one step. One of them can have its own; when they all have the same, it's the source's.
    @Test func rangesAreShared() throws {
        let bench = Patched([try flat(), try flat()]), sampler = bench.sampler
        func range(_ low: Double, _ high: Double) -> SamplerLFO.Range {
            var range = SamplerLFO.Range()
            range.moveLow(to: low)
            range.moveHigh(to: high)
            return range
        }
        for (index, source) in [SamplerSource.lfo(1), .env(0)].enumerated() {
            sampler.selection = 0
            let pan = bench.add(source, .parameter(.pan, strip: 0)), other = bench.add(source, .parameter(.attack, strip: 0)), away = bench.add(.remote(source.slot!, track: 0), .parameter(.decay, strip: 1), on: 1)
            let apart = bench.add(.note(.velocity), .parameter(.release, strip: 0))
            func ranges() -> [SamplerLFO.Range] { [pan, other].map { sampler.modulation($0)!.range } + [sampler.tracks[1].modulations.first { $0.id == away }!.range, sampler.range(of: source)] }
            sampler.setRange(range(0.2, 0.6), of: source)
            #expect(ranges().allSatisfy { $0 == range(0.2, 0.6) } && sampler.modulation(apart)?.range == .init(), "\(source)")
            #expect(sampler.undo() && ranges().allSatisfy { $0 == .init() } && sampler.redo() && sampler.selection == 0)
            // One of its own.
            sampler.editModulation(pan) { $0.range = range(0, 0.5) }
            #expect(sampler.modulation(pan)?.range == range(0, 0.5) && sampler.range(of: source) == range(0.2, 0.6) && sampler.modulation(other)?.range == range(0.2, 0.6))
            // All the same again, the last one from the other track.
            sampler.editModulation(other) { $0.range = range(0, 0.5) }
            #expect(sampler.range(of: source) == range(0.2, 0.6))
            sampler.selection = 1
            sampler.editModulation(away) { $0.range = range(0, 0.5) }
            sampler.selection = 0
            #expect(ranges().allSatisfy { $0 == range(0, 0.5) })
            // What is wired next, by a click or in the list, takes it; not one that has its own.
            sampler.shownSource = source
            sampler.toggle(.parameter(.sustain, strip: 0))
            #expect(sampler.track.modulations.last?.range == range(0, 0.5))
            sampler.setSource(source, of: apart)
            #expect(sampler.modulation(apart)?.range == range(0, 0.5))
            sampler.setSource(.note(.key), of: apart)
            sampler.editModulation(apart) { $0.range = range(0.7, 0.8) }
            sampler.setSource(source, of: apart)
            #expect(sampler.modulation(apart)?.range == range(0.7, 0.8) && sampler.range(of: source) == range(0, 0.5), "\(index)")
            sampler.edit(0) { $0.modulations = [] }
            sampler.edit(1) { $0.modulations = [] }
        }
    }

    /// The range is only applied once: by the row, or by the LFO itself when an end of its range is moved.
    @Test func rangeIsAppliedOnce() throws {
        for isMoved in [false, true] {
            let bench = Patched([try flat()]), sampler = bench.sampler
            sampler.edit(0) { $0.lfos[0].shape = .square; $0.lfos[0].rate = 2 }
            bench.add(.lfo(0), .parameter(.volume, strip: 0))
            // Its low end is brought where it already is.
            if isMoved { bench.add(.constant, .lfo(0, .lfoLow, strip: 0), 0.4...0.4) }
            var range = SamplerLFO.Range()
            range.moveLow(to: 0.4)
            range.moveHigh(to: 0.6)
            sampler.setRange(range, of: .lfo(0))
            if isMoved { sampler.edit(0) { $0.modulations[1].range = SamplerLFO.Range(); $0.modulations[1].range.moveHigh(to: 0.4) } }
            bench.press()
            let output = bench.render(48_000)[0].dropFirst(4800).map(abs)
            #expect(abs(output.max()! - 0.5 * level(0.6)) < 0.005 && abs(output.min()! - 0.5 * level(0.4)) < 0.005, "\(isMoved): \(output.min()!) to \(output.max()!), \(0.5 * level(0.4)) to \(0.5 * level(0.6))")
        }
    }

    /// Everything there is to choose is in the columns, once and in order, on any screen that has room for it.
    @Test func panelShowsEverything() throws {
        let bench = Patched(try (0..<8).map { _ in try flat(frames: 4800) }), sampler = bench.sampler
        #expect(sampler.title(of: SamplerSource.amp(strip: 1)) == "Track 2 Envelope (PRE)")
        let sources = sampler.sourceGroups(moving: nil), targets = sampler.targetGroups(movedBy: nil)
        #expect(sources.prefix(3).map(\.title) == ["Levels", "LFOs", "ENVs"])
        #expect(sources.last?.perLine == 5 && sources.last?.items.allSatisfy { $0.title == "CC \($0.short!)" } == true)
        for sizes in [sources.compactMap { $0.shown()?.size }, targets.compactMap { $0.shown()?.size }, [3, 400, 2].map { .init(lines: $0, width: 100) }, [.init(lines: 1, width: 60)], []] {
            for room in [CGSize(width: 1376, height: 760), CGSize(width: 1200, height: 640), CGSize(width: 2400, height: 1300)] {
                let layout = SamplerPickLayout(sizes, in: room), parts = layout.columns.joined()
                #expect(sizes.indices.allSatisfy { group in parts.filter { $0.group == group }.flatMap(\.lines) == Array(0..<sizes[group].lines) })
                #expect(layout.columns.allSatisfy { $0.reduce(-1) { $0 + 2 + $1.lines.count } <= layout.height } && layout.size.height <= room.height)
                // 8 tracks need a laptop's: it scrolls on a smaller one.
                #expect(layout.size.width <= room.width || room.width < 1300, "\(layout.size) in \(room)")
            }
        }
    }

    /// Each control has a place on its travel, which means what it's set to.
    @Test func controlsHaveAPlace() throws {
        var track = SamplerTrack(id: 0)
        track.content = .ready(try flat())
        track.region = SampleRegion(frames: 96_000)
        track.region.moveStart(to: 24_000)
        track.tuning.semitones = 6
        track.voices = 8
        track.gain = 12
        track.pan = StereoPan(-0.5)
        track.grain.spray = .infinity
        track.lfos[1].shape = .glitch
        #expect(track.position(of: .start) == 0.25 && track.position(of: .semitones) == 0.75 && track.position(of: .gain) == 0.75 && track.position(of: .pan) == 0.25)
        #expect(track.position(of: .grainSpray) == 1 && track.position(of: .lowPass) == 1 && track.position(of: .highPass) == 0 && track.position(ofLFO: 1, .lfoShape) == 1)
        for voices in SamplerTrack.voiceChoices {
            track.voices = voices
            #expect(SamplerTrack.voiceChoices[SamplerParameter.choice(track.position(of: .voices), of: SamplerTrack.voiceChoices.count)] == voices)
        }
        for parameter in SamplerParameter.allCases { #expect((0...1).contains(track.position(of: parameter)), "\(parameter)") }
        let travel = EffectParameter.Travel(id: 0, low: 10, high: 1000, isLogarithmic: true)
        #expect(abs(travel.position(of: travel.value(at: 0.3)) - 0.3) < 1e-9)
    }

    /// Two notes at once, each with its own velocity; a fader follows the last one. Turned off, it's as if it weren't there.
    @Test func velocityIsOfEachNote() throws {
        let patched = Patched([try flat(0.25), try flat(0.25)])
        // The PAN line: left at the top.
        let id = patched.add(.note(.velocity), .parameter(.panLine, strip: 0))
        patched.press(60, velocity: 1)
        var output = patched.render(4800)
        #expect(abs(output[0].last! - 0.25) < 0.001 && abs(output[1].last!) < 0.001)
        // Hardly touched: right, at 1 % of the level.
        patched.press(64, velocity: 0.0001)
        output = patched.render(4800)
        #expect(abs(output[0].last! - 0.25) < 0.001 && abs(output[1].last!) < 0.001)
        patched.sampler.editModulation(id) { $0.isOn = false }
        output = patched.render(4800)
        #expect(abs(output[1].last! - 0.25) < 0.001)
        patched.sampler.player.renderer.send(.releaseAll)
        _ = patched.render(9600)
        patched.add(.note(.velocity), .parameter(.volume, strip: 1))
        patched.press(60, 0b10)
        output = patched.render(4800)
        #expect(abs(output[0].last! - 0.25) < 0.001, "no note of the first track yet")
        patched.press(60, 0b01, velocity: 0.25)
        output = patched.render(4800)
        #expect(abs(output[0].last! - 0.25 * 0.25 - 0.25 * level(0.5)) < 0.002)
    }

    /// From MIDI, the last value sent, also before the note; half as strong from where the control is set.
    @Test func midiMovesControls() throws {
        let patched = Patched([try flat()]), sampler = patched.sampler
        patched.add(.midi(.controller(1)), .parameter(.volume, strip: 0))
        sampler.receive(.controller(1, 0.5))
        #expect(sampler.lastMIDI == .controller(1) && sampler.sourceGroups(moving: nil).first?.items.map(\.id) == [.midi(.controller(1))])
        patched.press()
        #expect(abs(patched.render(4800)[0].last! - 0.5 * level(0.5)) < 0.002)
        sampler.receive(.controller(1, 1))
        let output = patched.render(4800)[0]
        #expect(abs(output.last! - 0.5 * level(1)) < 0.002 && zip(output, output.dropFirst()).allSatisfy { abs($0 - $1) < 0.02 })
        sampler.edit(0) { $0.modulations = [] }
        #expect(abs(patched.render(4800)[0].last! - 0.5) < 0.002)
        // The bend, at rest in the middle: an octave up at the top, with half of the PITCH line's two.
        patched.add(.midi(.bend), .parameter(.pitchLine, strip: 0), amount: 0.5)
        sampler.edit(0) { $0.content = .ready(try! sample([sine(440, frames: 192_000)])); $0.region = SampleRegion(frames: 192_000) }
        patched.press()
        #expect(abs(frequency(Array(patched.render(24_000)[0].dropFirst(4800)), rate: 48_000) - 440) < 1)
        sampler.receive(.bend(1))
        #expect(abs(frequency(Array(patched.render(24_000)[0].dropFirst(4800)), rate: 48_000) - 880) < 2)
        // The pressure of each key is its own.
        #expect(SamplerMIDISource.keyPressure.title != SamplerMIDISource.pressure.title && SamplerInputs.place(of: .keyPressure) == nil)
    }

    /// The level of a track ducks another one; the fader of one moves the pan of another, itself moved by an LFO; the LFO of another track is heard here.
    @Test func tracksMoveEachOther() throws {
        let patched = Patched([try flat(frames: 192_000), try flat(0.25, frames: 192_000)])
        patched.sampler.edit(0) { $0.isMuted = true }
        patched.press(60, 0b11)
        #expect(abs(patched.render(4800)[0].last! - 0.25) < 0.001)
        // At -6 dB, seven eighths of its travel.
        patched.add(.amp(strip: 0), .parameter(.volume, strip: 1), on: 1)
        #expect(abs(patched.render(9600)[0].last! - 0.25 * level(1 - 6.02 / 48)) < 0.004)
        patched.sampler.edit(1) { $0.modulations = [] }

        patched.add(.setting(.parameter(.volume, strip: 0)), .parameter(.pan, strip: 1), on: 1)
        patched.sampler.edit(0) { $0.volume = 0 }
        var output = patched.render(9600)
        #expect(abs(output[0].last! - 0.25) < 0.001 && abs(output[1].last!) < 0.001)
        patched.sampler.edit(0) { $0.lfos[0].shape = .square; $0.lfos[0].rate = 0.01 }
        patched.add(.lfo(0), .parameter(.volume, strip: 0))
        output = patched.render(9600)
        #expect(abs(output[1].last! - 0.25) < 0.001 && abs(output[0].last!) < 0.001, "the fader as it's moved")
        patched.sampler.edit(0) { $0.modulations = [] }
        patched.sampler.edit(1) { $0.modulations = [] }

        patched.add(.remote(0, track: 0), .parameter(.panLine, strip: 1), on: 1)
        output = patched.render(9600)
        #expect(abs(output[0].last! - 0.25) < 0.001 && abs(output[1].last!) < 0.001)
        // Two that move each other settle, halfway.
        patched.sampler.edit(1) { $0.modulations = [] }
        patched.add(.setting(.parameter(.pan, strip: 1)), .parameter(.volume, strip: 1), on: 1)
        patched.add(.setting(.parameter(.volume, strip: 1)), .parameter(.pan, strip: 1), on: 1)
        _ = patched.render(48_000)
        output = patched.render(4800)
        #expect(output.allSatisfy { ($0.max()! - $0.min()!) < 0.001 })
    }

    /// From anything, to anything: finite, and nothing clicks.
    @Test(arguments: SamplerNoteSource.allCases) func anythingMovesAnything(source: SamplerNoteSource) throws {
        let sound = try sample([sine(100, frames: 48_000, level: 0.05)])
        for parameter in SamplerParameter.allCases where parameter != .loop && parameter.placeInLFO == nil {
            let patched = Patched([sound])
            patched.sampler.edit(0) { $0.region.isLooping = true; $0.region.moveLoopEnd(to: 6000); $0.region.setCrossfade(480) }
            patched.add(.note(source), .parameter(parameter, strip: 0), amount: 1.5, 0.3...0.7)
            patched.add(.setting(.parameter(parameter, strip: 0)), .parameter(.lowPass, strip: 0), 0.5...1)
            patched.add(.note(source), .lfo(0, .lfoRate, strip: 0))
            var output: [Float] = []
            for note in [60, 67] {
                patched.press(note, velocity: note == 60 ? 1 : 0.5)
                output += patched.render(4800)[0]
            }
            patched.sampler.player.renderer.send(.releaseAll)
            output += patched.render(4800)[0]
            let jump = zip(output.dropFirst(500), output.dropFirst(501)).map { abs($0 - $1) }.max()!
            #expect(output.allSatisfy(\.isFinite) && jump < 0.02, "\(source) \(parameter): \(jump)")
        }
    }

    /// Wiring an LFO makes a row, and a row wires it. Turning its knob is told to nobody else; each edit is a step; nothing moves itself.
    @Test func wiringAndTheListAreTheSame() throws {
        let sampler = Patched([try flat(), try flat()]).sampler, pan = SamplerTarget.parameter(.pan, strip: 0)
        sampler.shownSource = .lfo(0)
        sampler.toggle(pan)
        #expect(sampler.track.modulations.map(\.source) == [.lfo(0)] && sampler.track.modulations.map(\.target) == [pan])
        let id = sampler.track.modulations[0].id
        final class Told: @unchecked Sendable { var count = 0 }
        let told = Told(), row = Told()
        withObservationTracking { _ = sampler.tracks } onChange: { told.count += 1 }
        withObservationTracking { _ = sampler.modulation(id) } onChange: { row.count += 1 }
        sampler.editModulation(id) { $0.amount = 3 }
        #expect(told.count == 0 && row.count == 1 && sampler.modulation(id)?.amount == 3)
        sampler.editModulation(id) { $0.isOn = false }
        #expect(told.count == 1 && sampler.sources(moving: pan).isEmpty && sampler.targets(of: .lfo(0)) == [pan])
        #expect(sampler.undo() && sampler.undo() && sampler.modulation(id)?.amount == 1 && sampler.sources(moving: pan) == [.lfo(0)])
        sampler.toggle(pan)
        #expect(sampler.track.modulations.isEmpty)
        // A row to fill does nothing. Its source, then its target, by a click on a control.
        sampler.addModulation()
        let other = sampler.track.modulations[0].id
        #expect(!sampler.motion.movesWithoutNotes)
        sampler.startWiring(for: .source(other))
        sampler.wire(.lfo(1, .lfoRate, strip: 0))
        #expect(sampler.modulation(other)?.source == .lfo(1) && !sampler.isWiring)
        sampler.startWiring(for: .target(other))
        sampler.wire(.lfo(1, .lfoRate, strip: 0))
        #expect(sampler.modulation(other)?.target == nil, "itself")
        sampler.startWiring(for: .target(other))
        sampler.wire(pan)
        #expect(sampler.sources(moving: pan) == [.lfo(1)] && sampler.motion.movesWithoutNotes)
        sampler.startWiring(for: .source(other))
        sampler.wire(.parameter(.volume, strip: 1))
        #expect(sampler.modulation(other)?.source == .setting(.parameter(.volume, strip: 1)) && sampler.title(of: SamplerSource.setting(.parameter(.volume, strip: 1))) == "Track 2 Volume")
        sampler.setSource(.setting(pan), of: other)
        #expect(sampler.modulation(other)?.source != .setting(pan), "itself")
        // The lists have it all once, and not what can't be.
        let sources = sampler.sourceGroups(moving: pan).flatMap(\.items).map(\.id), targets = sampler.targetGroups(movedBy: .lfo(0)).flatMap(\.items).map(\.id)
        #expect(Set(sources).count == sources.count, "each once")
        #expect(sources.count > 200 && !sources.contains(.setting(pan)) && sources.contains(.remote(0, track: 1)), "\(sources.count)")
        #expect(Set(targets).count == targets.count && !targets.contains(.lfo(0, .lfoRate, strip: 0)) && targets.contains(.lfo(1, .lfoRate, strip: 0)))
        #expect(Set(sampler.sourceGroups(moving: nil).map(\.id)).count == sampler.sourceGroups(moving: nil).count)
        // As many as there can be, and one taken out.
        while sampler.canAddModulation { sampler.addModulation() }
        #expect(sampler.track.modulations.count == SamplerModulation.most)
        sampler.removeModulation(other)
        #expect(sampler.modulation(other) == nil && sampler.undo() && sampler.modulation(other) != nil)
        // An LFO of another track that is taken out isn't followed any more.
        sampler.selection = 1
        sampler.addLFO()
        sampler.edit(0) { $0.modulations = [SamplerModulation(source: .remote(2, track: 1), target: pan)] }
        sampler.removeLFO(2)
        #expect(sampler.tracks[0].modulations.isEmpty && sampler.undo() && sampler.tracks[0].modulations.count == 1 && sampler.track.lfos[2].isAdded)
    }
}

@MainActor @Suite(.serialized) struct SamplerModelTests {
    private func wait(until condition: () -> Bool, at location: SourceLocation = #_sourceLocation) async throws {
        for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        try #require(condition(), sourceLocation: location)
    }

    private func model(_ scratch: borrowing Scratch, files: Int, channels: Int = 2, seconds: Double = 1, level: Float = 0) async throws -> AppModel {
        for index in 0..<files { _ = try scratch.tone("Sounds/\(index).wav", frequencies: .init(repeating: 440, count: channels), seconds: seconds, level: level) }
        let model = try AppModel(store: LibraryStore(location: scratch.url.appending(path: "Library.sqlite")))
        model.addDatabase(scratch.url.appending(path: "Sounds"))
        try await wait { model.results.count == files && model.scans.isEmpty }
        if let addition = model.soundAddition { model.dismiss(addition) }
        // As it was before the sampler was opened: nothing in front of the user.
        model.window.openSampler = {}
        return model
    }

    private func select(_ count: Int, in model: AppModel) async throws {
        let ids = Array(model.results.prefix(count))
        model.select(ids, showing: try #require(try model.store.files([ids[0]]).first), autoplay: false)
        try await wait { model.waveform?.channels.first?.isEmpty == false }
    }

    @Test func soundsGoToTheFirstFreeTracks() async throws {
        let scratch = try Scratch()
        let model = try await model(scratch, files: 3), sampler = model.sampler
        try await select(1, in: model)
        // The whole sound, then two portions of it, each on its own (`SamplerRegionModelTests`: together).
        sampler.sendsRegions = false
        model.sendToSampler()
        model.portions = Portions([0..<9600, 24_000..<28_800])
        model.sendToSampler()
        try await wait { sampler.tracks.prefix(3).allSatisfy { $0.sample != nil } }
        #expect(sampler.tracks.prefix(3).map { $0.sample!.frames } == [48_000, 9600, 4800])
        #expect(sampler.tracks.prefix(3).map(\.name) == ["0", "0-01", "0-02"] && sampler.tracks[3].isFree && sampler.selection == 1)
        #expect(sampler.tracks[2].region == SampleRegion(frames: 4800))
        // A cleared track is the next one filled; then the others, until there are none left.
        sampler.clear(1)
        try await select(3, in: model)
        model.sendToSampler()
        try await wait { sampler.tracks.prefix(5).allSatisfy { $0.sample != nil } }
        #expect(sampler.tracks[1].name == "0" && sampler.tracks[3].name == "1" && sampler.selection == 1)
        model.sendToSampler()
        #expect(sampler.freeTracks.isEmpty)
        model.sendToSampler()
        guard case .failed = model.spotStatus else { Issue.record("Full, and nothing says so"); return }
    }

    /// As it's heard: with the gain and the pitch.
    @Test func soundsAreSentAsTheyAreHeard() async throws {
        let scratch = try Scratch()
        let model = try await model(scratch, files: 1, level: 0.25)
        try await select(1, in: model)
        let keepsLength = model.settings.keepsLength
        defer { model.settings.keepsLength = keepsLength }
        model.settings.keepsLength = false
        model.settings.semitones = 12
        model.settings.gain = -6
        model.sendToSampler()
        try await wait { model.sampler.tracks[0].sample != nil }
        let sound = model.sampler.tracks[0].sample!
        #expect(abs(sound.frames - 24_000) <= 1)
        #expect(abs(sound.range(of: 0, from: 5000, to: 20_000).high - 0.1253) < 0.002)
    }

    /// Up to 7.1, a sound keeps its channels. What the room doesn't have goes to its speakers, and what isn't known in the middle.
    @Test(arguments: [(6, nil, ChannelFormat.surround51), (8, nil, .surround71), (3, nil, .lrc), (6, .surround51, .surround51), (7, .surround61, .surround61), (7, nil, .stereo), (12, .surround714, .surround71),
                      (8, .surround512, .surround51), (8, .sdds71, .surround51), (4, .ambisonics1, .surround70), (10, nil, .stereo)] as [(Int, ChannelFormat?, ChannelFormat)])
    func surroundKeepsItsChannels(channels: Int, layout: ChannelFormat?, expected: ChannelFormat) async throws {
        let scratch = try Scratch()
        let url = try scratch.tone("a.wav", frequencies: .init(repeating: 440, count: channels))
        var settings = AudioSettings()
        settings.sourceLayout = layout
        let sound = try await SampleData.load(SpotJob(file: url, settings: settings, description: ""))
        #expect(sound.speakers == expected.speakers && sound.channelCount == expected.channelCount && sound.frames == 48_000, "\(sound.speakers)")
        #expect(sound.shownOrder == expected.filmOrder && sound.sources.count == expected.channelCount - (expected.speakers.contains(.lfe) ? 1 : 0))
    }

    /// Only the channels soloed, each still for its speaker.
    @Test func soloedChannelsAreSent() async throws {
        let scratch = try Scratch()
        let url = try scratch.tone("a.wav", frequencies: [200, 300, 400, 500, 600, 700])
        var settings = AudioSettings()
        settings.spottedChannels = [2, 3, 5]
        let sound = try await SampleData.load(SpotJob(file: url, settings: settings, description: ""))
        #expect(sound.speakers == [.center, .lfe, .rightSurround] && sound.sources == [.center, .rightSurround] && sound.hasLFE)
        let samples = (0..<3).map { channel in Array(UnsafeBufferPointer(start: sound.samples(of: channel), count: sound.frames)) }
        #expect(zip(samples, [400.0, 500, 700]).allSatisfy { abs(frequency($0, rate: 48_000) - $1) < 1 })
        // Two of them are a stereo sound, as before.
        settings.spottedChannels = [2, 5]
        #expect(try await SampleData.load(SpotJob(file: url, settings: settings, description: "")).speakers == [.left, .right])
    }

    @Test func tooLongIsRefused() async throws {
        let scratch = try Scratch()
        let url = try scratch.tone("a.wav", frequencies: [440], seconds: SampleData.longest + 1, rate: 8000)
        await #expect(throws: SamplerError.self) { try await SampleData.load(SpotJob(file: url, settings: AudioSettings(), description: "")) }
        var job = SpotJob(file: url, settings: AudioSettings(), description: "")
        job.frames = 0..<8000
        #expect(try await SampleData.load(job).frames == 8000)
    }

    /// On the real output, with a silent sound.
    @Test func keysPlayAndRelease() async throws {
        let scratch = try Scratch()
        let model = try await model(scratch, files: 1), sampler = model.sampler
        try await select(1, in: model)
        model.sendToSampler()
        try await wait { sampler.tracks[0].sample != nil }
        // A, held, then an octave up meanwhile: it still releases its own note.
        #expect(sampler.pressKey(0, isRepeat: false) && sampler.pressedNotes == [60])
        #expect(sampler.pressKey(0, isRepeat: true))
        try await wait { sampler.player.renderer.outputs[0].position ?? 0 > 0 }
        #expect(sampler.player.isSounding)
        #expect(sampler.pressKey(7, isRepeat: false) && sampler.baseNote == 72)
        #expect(sampler.pressKey(2, isRepeat: false) && sampler.pressedNotes == [60, 76])
        sampler.releaseKey(0)
        sampler.releaseKey(2)
        #expect(sampler.pressedNotes.isEmpty)
        try await wait { !sampler.player.isSounding }
        // Not one of the notes: left to the others.
        #expect(!sampler.pressKey(49, isRepeat: false))
        #expect(sampler.pressKey(0, isRepeat: false) && sampler.pressedNotes == [72])
        sampler.releaseKey(0)
        try await wait { !sampler.player.isSounding }
        for _ in 0..<20 { sampler.shiftOctave(by: 1) }
        #expect(PianoLayout.notes.contains(sampler.baseNote + 16))
        // Cleared while it plays: what is the mixer's stays.
        sampler.edit(0) { $0.pan = StereoPan(0.5) }
        sampler.togglePlayback()
        try await wait { sampler.player.renderer.outputs[0].position ?? 0 > 0 }
        sampler.clear(0)
        try await wait { !sampler.player.isSounding }
        var empty = SamplerTrack(id: 0)
        empty.pan = StereoPan(0.5)
        #expect(sampler.tracks[0] == empty)
    }

    /// On the real output, silently: a real plugin on a track and one on the master, then Space while they ring.
    @Test func playsThroughPlugins() async throws {
        let scratch = try Scratch()
        let model = try await model(scratch, files: 1), sampler = model.sampler
        try await select(1, in: model)
        model.sendToSampler()
        try await wait { sampler.tracks[0].sample != nil }
        let lowpass = EffectPlugin(kind: .audioUnit(type: kAudioUnitType_Effect, subtype: 0x6C70_6173, manufacturer: 0x6170_706C), name: "AULowpass", manufacturer: "Apple")
        #expect(sampler.effects === sampler.player.effects[0])
        try await sampler.effects.add(lowpass)
        while sampler.stepSelection(by: 1) {}
        #expect(sampler.selection == SamplerRenderer.master && sampler.track.isMaster && sampler.effects.slots.isEmpty)
        try await sampler.effects.add(lowpass)
        #expect(sampler.player.effects.map(\.slots.count) == [1, 0, 0, 0, 0, 0, 0, 0, 1] && model.effects.slots.isEmpty)
        // The master selected, every track plays.
        sampler.playsAllTracks = false
        sampler.togglePlayback()
        try await wait { sampler.player.renderer.outputs[0].position ?? 0 > 0 }
        #expect(sampler.player.error == nil && sampler.player.effects.allSatisfy { $0.slots.allSatisfy(\.isActive) })
        sampler.togglePlayback()
        try await wait { !sampler.player.isSounding }
        sampler.player.effects.forEach { $0.removeAll() }
    }

    @Test func pianoKeysAreWhereTheyAreDrawn() {
        let layout = PianoLayout(size: CGSize(width: 200, height: 84), first: 48)
        #expect(layout.shownNotes == 48...72)
        for note in layout.shownNotes {
            let rect = layout.rect(of: note)
            #expect(layout.note(at: CGPoint(x: rect.midX, y: PianoLayout.isBlack(note) ? 10 : 80)) == note)
        }
        #expect(layout.rect(of: 72).maxX.rounded() == 200 && PianoLayout.name(of: 60) == "C3" && layout.note(at: CGPoint(x: -1, y: 5)) == nil)
        #expect(Set(ComputerKeys.notes.values) == Set(0...16) && ComputerKeys.labels().count == 17)
    }

    @Test func velocityCurveBends() {
        #expect([0, 0.3, 1].allSatisfy { abs(VelocityCurve().output($0) - $0) < 1e-9 } && VelocityCurve().output(1) == 1)
        #expect(VelocityCurve.Preset.soft.curve.output(0.5) > 0.6 && VelocityCurve.Preset.hard.curve.output(0.5) < 0.4 && VelocityCurve.Preset.fixed.curve.output(0.01) == 1)
        #expect(VelocityCurve.Preset.allCases.allSatisfy { $0.curve.preset == $0 })
        var curve = VelocityCurve(low: 0.2, high: 0.8)
        curve.bend(through: 0.6, at: 0.4)
        #expect(abs(curve.output(0.4) - 0.6) < 0.01 && curve.output(0) == 0.2 && abs(curve.output(1) - 0.8) < 1e-9 && curve.preset == nil)
        // Level, it moves.
        curve = VelocityCurve.Preset.fixed.curve
        curve.bend(through: 0.5, at: 0.3)
        #expect(curve == VelocityCurve(low: 0.5, high: 0.5))
    }

    @Test func midiMessagesAreRead() {
        #expect(MIDIMessage(word: 0x2090_3C7F) == .noteOn(60, level: 1) && MIDIMessage(word: 0x209F_3C00) == .noteOff(60) && MIDIMessage(word: 0x2583_4040) == .noteOff(64))
        #expect(MIDIMessage(word: 0x20B0_407F) == .controller(64, 1) && MIDIMessage(word: 0x20B0_4000) == .controller(64, 0) && MIDIMessage(word: 0x20B0_7B00) == .allNotesOff)
        #expect(MIDIMessage(word: 0x20B0_017F) == .controller(1, 1) && MIDIMessage(word: 0x10F8_0000) == nil && MIDIMessage(word: 0x20B0_7A00) == nil)
        #expect(MIDIMessage(word: 0x20E0_0040) == .bend(0.5) && MIDIMessage(word: 0x20E0_0000) == .bend(0) && MIDIMessage(word: 0x20E0_7F7F) == .bend(1))
        #expect(MIDIMessage(word: 0x20D0_7F00) == .pressure(1) && MIDIMessage(word: 0x20A0_3C7F) == .keyPressure(60, 1))
        var list = MIDIEventList()
        // A system exclusive message of two words, whose second one looks like a note, then a note.
        let words: [UInt32] = [0x3006_0102, 0x2090_3C7F, 0x2090_4540]
        let packet = MIDIEventListInit(&list, ._1_0)
        _ = MIDIEventListAdd(&list, MemoryLayout<MIDIEventList>.size, packet, 0, words.count, words)
        #expect(MIDIMessage.messages(in: &list) == [.noteOn(69, level: MIDIMessage.level(ofVelocity: 64))])
    }

    /// A keyboard made here, plugged in and out, plays through Core MIDI.
    @Test func midiKeyboardPlays() async throws {
        let sampler = SamplerModel(routing: OutputRouting(), defaults: nil), midi = sampler.midi
        // Only ours: the user's may be connected, and played.
        midi.choice = .none
        midi.start()
        defer { midi.stop() }
        var client = MIDIClientRef(), source = MIDIEndpointRef()
        #expect(MIDIClientCreateWithBlock("Test" as CFString, &client, nil) == noErr)
        defer { MIDIClientDispose(client) }
        let name = "Keyboard \(UUID().uuidString)"
        #expect(MIDISourceCreateWithProtocol(client, name as CFString, ._1_0, &source) == noErr)
        try await wait { midi.sources.contains { $0.name.contains(name) } }
        let ours = try #require(midi.sources.first { $0.name.contains(name) })
        func send(_ word: UInt32) {
            var list = MIDIEventList()
            _ = MIDIEventListAdd(&list, MemoryLayout<MIDIEventList>.size, MIDIEventListInit(&list, ._1_0), 0, 1, [word])
            MIDIReceivedEventList(source, &list)
        }
        send(0x2090_3C7F)
        try await Task.sleep(for: .milliseconds(100))
        #expect(sampler.pressedNotes.isEmpty)
        midi.choice = .source(ours)
        send(0x2090_3C7F)
        send(0x2090_4040)
        try await wait { sampler.pressedNotes == [60, 64] }
        // With the pedal, a key released goes on until the pedal is.
        send(0x20B0_407F)
        send(0x2080_3C00)
        send(0x2080_4000)
        try await Task.sleep(for: .milliseconds(100))
        #expect(sampler.pressedNotes == [60, 64])
        send(0x20B0_4000)
        try await wait { sampler.pressedNotes.isEmpty }
        // Another app in front: it's left to it.
        sampler.hearsMIDI = false
        send(0x2090_3C7F)
        try await Task.sleep(for: .milliseconds(100))
        #expect(sampler.pressedNotes.isEmpty)
        sampler.hearsMIDI = true
        // Unplugged with a key down.
        send(0x2090_3C7F)
        try await wait { sampler.pressedNotes == [60] }
        MIDIEndpointDispose(source)
        try await wait { sampler.pressedNotes.isEmpty && !midi.sources.contains(ours) }
        #expect(midi.choice == .source(ours))
    }

    /// Everything but the effects, one gesture at a time.
    @Test func undoAndRedo() async throws {
        let scratch = try Scratch()
        let model = try await model(scratch, files: 2), sampler = model.sampler
        try await select(1, in: model)
        #expect(!sampler.undo() && !sampler.redo())
        model.sendToSampler()
        try await wait { sampler.tracks[0].sample != nil }
        // A sound sent isn't a step.
        #expect(!sampler.undo())
        let fresh = sampler.tracks[0]
        // A drag is one, however many values it goes through.
        sampler.beginEdit()
        for volume in [0.7, 0.5, 0.3] { sampler.edit(0) { $0.volume = volume } }
        #expect(sampler.undo() && sampler.tracks[0].volume == 0.3)
        sampler.endEdit()
        sampler.edit(SamplerRenderer.master) { $0.pan = StereoPan(-0.5) }
        sampler.track.region.moveStart(to: 1000)
        sampler.track.lines[.lowPass] = Envelope([Envelope.Point(frame: 10, height: 0)])
        sampler.track.envelope.attack = 1
        sampler.track.tuning.octave = 1
        sampler.track.voices = 4
        let edited = sampler.tracks[0]
        sampler.selection = 5
        for _ in 0..<5 { #expect(sampler.undo()) }
        // Where it happened is shown.
        #expect(sampler.selection == 0 && sampler.master.pan == StereoPan(-0.5) && sampler.tracks[0].volume == 0.3 && sampler.tracks[0].region == fresh.region)
        #expect(sampler.undo() && sampler.master.pan.isCentered)
        #expect(sampler.undo() && sampler.tracks[0] == fresh && !sampler.undo())
        while sampler.redo() {}
        #expect(sampler.tracks[0] == edited && sampler.master.pan == StereoPan(-0.5))
        // A track cleared by mistake comes back with its sound. With another sound, what was done to the first is skipped.
        sampler.clear(0)
        #expect(sampler.undo() && sampler.tracks[0] == edited)
        #expect(sampler.redo() && sampler.tracks[0].isFree)
        model.sendToSampler()
        try await wait { sampler.tracks[0].sample != nil }
        let other = sampler.tracks[0]
        #expect(sampler.undo() && sampler.master.pan.isCentered && sampler.tracks[0].region == other.region && sampler.tracks[0].sample == other.sample)
        #expect(sampler.undo() && sampler.tracks[0].volume == ListeningVolume.unity && !sampler.undo())
    }

    /// Several tracks: their faders go as far as the one held, their switches as the one clicked, and all of it is one step.
    @Test func severalTracksAreSelected() throws {
        let sampler = SamplerModel(routing: OutputRouting(), defaults: nil), sound = try sample([[Float](repeating: 0, count: 4800)])
        for index in 0..<4 { sampler.edit(index) { $0.content = .loading; $0.loadID = UUID(); $0.load(.ready(sound), $0.loadID) } }
        while sampler.undo() {}
        sampler.moveTrack(3, to: 0)
        sampler.selection = 0
        // By their places: 3, 0, 1, 2.
        sampler.extendSelection(to: 2)
        #expect(sampler.selection == 0 && sampler.selectedStrips == [0, 1, 2])
        sampler.toggleSelection(3)
        sampler.toggleSelection(1)
        #expect(sampler.selectedStrips == [3, 0, 2] && sampler.alsoSelected == [2, 3])
        let volumes = sampler.tracks.map(\.volume)
        sampler.edit(2) { $0.volume = 0.05 }
        sampler.beginEdit()
        for step in 1...10 {
            sampler.move(3, to: volumes[3] - 0.01 * Double(step), in: 0...1) { $0.volume } _: { $0.volume = $1 }
        }
        sampler.endEdit()
        // Each from where it was, down to its end.
        #expect(abs(sampler.tracks[3].volume - volumes[3] + 0.1) < 1e-9 && abs(sampler.tracks[0].volume - volumes[0] + 0.1) < 1e-9 && sampler.tracks[2].volume == 0 && sampler.tracks[1].volume == volumes[1])
        #expect(sampler.undo() && sampler.tracks[0].volume == volumes[0] && sampler.tracks[2].volume == 0.05 && sampler.selectedStrips == [3, 0, 2])
        // The others become as it does.
        sampler.edit(0) { $0.isMuted = true }
        sampler.toggle(\.isMuted, of: 2)
        #expect([0, 2, 3].allSatisfy { sampler.tracks[$0].isMuted } && !sampler.tracks[1].isMuted)
        sampler.toggle(\.isMuted, of: 0)
        #expect(sampler.tracks.allSatisfy { !$0.isMuted })
        // One that isn't among them is alone.
        sampler.toggle(\.isSoloed, of: 1)
        #expect(sampler.tracks.filter(\.isSoloed).map(\.id) == [1])
        sampler.playsAllTracks = false
        #expect(sampler.playedTracks == 0b1101)
        let tracks = sampler.tracks
        #expect(sampler.clearSelection() && sampler.tracks.prefix(4).map(\.isFree) == [true, false, true, true])
        #expect(sampler.undo() && sampler.tracks == tracks)
        // The master alone, and one track shown is one track selected.
        sampler.extendSelection(to: SamplerRenderer.master)
        #expect(sampler.selectedStrips == [SamplerRenderer.master] && !sampler.clearSelection())
        sampler.extendSelection(to: 1)
        #expect(sampler.selectedStrips == [1])
    }

    /// "Sampler" also sends the selection when that was asked for, once.
    @Test func openingSends() async throws {
        let scratch = try Scratch()
        let model = try await model(scratch, files: 2), sampler = model.sampler
        var opened = 0
        model.window.openSampler = { opened += 1 }
        try await select(1, in: model)
        #expect(!sampler.sendsWhenOpened)
        sampler.sendsRegions = false
        model.openSampler()
        #expect(sampler.freeTracks.count == 8 && opened == 1)
        sampler.sendsWhenOpened = true
        model.openSampler()
        try await wait { sampler.tracks[0].sample != nil }
        model.openSampler()
        #expect(sampler.freeTracks.count == 7 && opened == 3, "the same")
        // Changed, it's another sound; so are its portions. Taken out, it can come back.
        model.settings.gain = -6
        model.openSampler()
        model.portions = Portions([0..<9600, 24_000..<28_800])
        model.openSampler()
        model.openSampler()
        try await wait { sampler.tracks.prefix(4).allSatisfy { $0.sample != nil } }
        #expect(sampler.freeTracks == [4, 5, 6, 7])
        sampler.clear(3)
        model.openSampler()
        #expect(sampler.freeTracks == [5, 6, 7] || sampler.freeTracks == [6, 7], "\(sampler.freeTracks)")
    }

    /// The sound of the main window pauses where it is when the sampler comes, and only then.
    @Test func samplerPausesTheMainWindow() async throws {
        let scratch = try Scratch()
        let model = try await model(scratch, files: 1, seconds: 4), sampler = model.sampler
        let volume = model.volume
        defer { model.volume = volume }
        model.volume = 0
        model.window.openSampler = {}
        try await select(1, in: model)
        func playsOn(from frame: Int) async throws -> Int {
            model.togglePlayback()
            try await wait { model.player.isPlaying && (model.player.position ?? 0) > frame + 4800 }
            return model.player.position ?? 0
        }
        // "Sampler".
        var heard = try await playsOn(from: 0)
        model.openSampler()
        #expect(!model.player.isPlaying && model.cursor >= heard && model.cursor < heard + 24_000, "\(model.cursor) \(heard)")
        // Space goes on from there. A track that is taken: once it's confirmed.
        heard = try await playsOn(from: model.cursor)
        model.sendToSampler(to: 2)
        #expect(!model.player.isPlaying && model.cursor >= heard)
        try await wait { sampler.tracks[2].sample != nil }
        _ = try await playsOn(from: model.cursor)
        model.chooseSamplerTrack(2)
        #expect(model.isConfirmingReplacement && model.player.isPlaying)
        model.isConfirmingReplacement = false
        model.sendToSampler(to: 2)
        #expect(!model.player.isPlaying)
        // Through the selected portions, which are kept.
        let portions = Portions([48_000..<96_000])
        model.portions = portions
        heard = try await playsOn(from: 48_000)
        model.openSampler()
        #expect(!model.player.isPlaying && model.portions == portions && model.restingPlayhead >= heard && model.restingPlayhead < 96_000)
        // Nothing plays: nothing moves.
        let resting = model.restingPlayhead
        model.openSampler()
        #expect(model.restingPlayhead == resting)
    }

    /// The settings under the piano: the curve, the velocity of the computer's keys, the transposition, "HOLD" and "PEDAL".
    @Test func keysPlayAsTheyAreSet() async throws {
        let scratch = try Scratch()
        let model = try await model(scratch, files: 1, level: 0.4), sampler = model.sampler
        let volume = model.volume
        defer { model.volume = volume }
        model.volume = 0
        try await select(1, in: model)
        model.sendToSampler()
        try await wait { sampler.tracks[0].sample != nil }
        sampler.track.region.isLooping = true
        /// How loud the only note is, before the effects.
        func peak() async throws -> Float {
            _ = sampler.player.renderer.outputs[0].takeAmpPeaks()
            try await Task.sleep(for: .milliseconds(200))
            return sampler.player.renderer.outputs[0].takeAmpPeaks().max() ?? 0
        }
        sampler.pressOwnKey(60)
        try await Task.sleep(for: .milliseconds(300))
        let full = try await peak()
        #expect(full > 0.01 && sampler.lastVelocity == 1)
        sampler.release(60)
        try await wait { !sampler.player.hasNotes }
        sampler.keyVelocity = 63.5
        sampler.pressOwnKey(60)
        try await Task.sleep(for: .milliseconds(300))
        let half = try await peak()
        #expect(abs(half / full - 0.25) < 0.05, "\(half) of \(full)")
        sampler.release(60)
        try await wait { !sampler.player.hasNotes }
        // A MIDI key goes through the curve too.
        sampler.velocityCurve = VelocityCurve.Preset.fixed.curve
        sampler.receive(.noteOn(60, level: 0.01))
        try await Task.sleep(for: .milliseconds(300))
        let fixed = try await peak()
        #expect(abs(fixed / full - 1) < 0.1 && abs(sampler.lastVelocity! - 0.1) < 0.001, "\(fixed) of \(full)")
        sampler.receive(.noteOff(60))
        // The pedal, then without it.
        sampler.receive(.controller(64, 1))
        sampler.receive(.noteOn(62, level: 1))
        sampler.receive(.noteOff(62))
        #expect(sampler.pressedNotes == [62])
        sampler.usesPedal = false
        #expect(sampler.pressedNotes.isEmpty)
        sampler.receive(.controller(64, 1))
        sampler.receive(.noteOn(62, level: 1))
        sampler.receive(.noteOff(62))
        #expect(sampler.pressedNotes.isEmpty)
        // Transposed: the key shown is the one that's down. One pressed before stays as it was, and is released.
        sampler.pressOwnKey(60)
        sampler.transposition = 12
        sampler.receive(.keyPressure(64, 0.7))
        #expect(abs(sampler.player.renderer.inputs[SamplerInputs.place(ofKey: 76)] - 0.7) < 0.001)
        sampler.receive(.keyPressure(60, 0.4))
        #expect(abs(sampler.player.renderer.inputs[SamplerInputs.place(ofKey: 60)] - 0.4) < 0.001)
        sampler.release(60)
        try await wait { !sampler.player.hasNotes }
        sampler.press(120)
        #expect(sampler.pressedNotes.isEmpty, "past the last key")
        // Space is always the sound's own pitch.
        sampler.togglePlayback()
        #expect(sampler.pressedNotes == [60])
        sampler.togglePlayback()
        try await wait { !sampler.player.hasNotes }
        sampler.transposition = 0
        // Held until it's pressed again, from the computer or from MIDI.
        sampler.holdsNotes = true
        #expect(sampler.pressKey(0, isRepeat: false) && sampler.pressedNotes == [60])
        sampler.releaseKey(0)
        #expect(sampler.pressedNotes == [60])
        sampler.receive(.noteOn(64, level: 1))
        sampler.receive(.noteOff(64))
        #expect(sampler.pressedNotes == [60, 64])
        sampler.receive(.noteOn(64, level: 1))
        #expect(sampler.pressKey(0, isRepeat: false) && sampler.pressedNotes.isEmpty)
        sampler.releaseKey(0)
        try await wait { !sampler.player.hasNotes }
        sampler.press(60)
        sampler.release(60)
        sampler.holdsNotes = false
        #expect(sampler.pressedNotes.isEmpty)
        try await wait { !sampler.player.hasNotes }
    }

    /// The waveform is as low as it can be, the lines take the rest, and the bars between the modules share the room.
    @Test func roomIsShared() async throws {
        let scratch = try Scratch()
        let model = try await model(scratch, files: 1, seconds: 4, level: 0.4), sampler = model.sampler
        try await select(1, in: model)
        model.sendToSampler()
        try await wait { sampler.tracks[0].sample != nil }
        sampler.track.lines[.amp] = Envelope([Envelope.Point(frame: 0, height: 0), Envelope.Point(frame: 60_000, height: 0.7), Envelope.Point(frame: 150_000, height: 0.1)])
        sampler.layout.set(.former)
        let window = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 820), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = FirstMouseHostingView(rootView: SamplerView(model: model))
        window.orderFrontRegardless()
        defer { window.close() }
        let content = try #require(window.contentView)
        try await wait { (sampler.viewport.waveform?.bounds.width ?? 0) > 100 && sampler.viewport.line?.window != nil }
        try await Task.sleep(for: .milliseconds(300))
        func frame(_ view: NSView) -> CGRect { view.convert(view.bounds, to: nil) }
        var waveform: CGRect { frame(sampler.viewport.waveform!) }
        var line: CGRect { frame(sampler.viewport.line!) }
        let least = SamplerLinePanel.least
        #expect(NSHostingView(rootView: SamplerPitchBlock(sampler: sampler, isRow: false)).fittingSize.height <= SamplerModuleSpec.pitchColumn)
        // The lines are under AMP and PITCH too, and show the same part of the sound.
        #expect(waveform.height == 256 && line.height > least + 20 && line.minX < waveform.minX - 150 && line.maxX == waveform.maxX, "\(waveform) \(line)")
        #expect(abs(sampler.viewport.x(of: 192_000, across: line.width) - line.width) < 0.01 && abs(sampler.viewport.frame(at: line.width / 2, across: line.width) - 96_000) < 1)
        // The envelope of the notes at the bottom right of the waveform.
        let knobs = views(KnobNSView.self, in: content).filter { ["Attack", "Decay", "Sustain", "Release"].contains($0.accessibilityLabel() ?? "") }.map(frame)
        #expect(knobs.count == 4 && knobs.allSatisfy { $0.maxY < waveform.minY && $0.minY > line.maxY && $0.minX > waveform.midX } && knobs.map(\.maxX).max()! > waveform.maxX - 60, "\(knobs)")
        // The piano at the top left, its settings under it down to the mixer.
        let piano = frame(try #require(views(PianoNSView.self, in: content).first)), curve = frame(try #require(views(VelocityCurveNSView.self, in: content).first))
        #expect(piano.maxX <= 210 && piano.maxY > waveform.maxY - 40 && curve.maxY < piano.minY && curve.minY > line.minY && curve.height > 60, "\(piano) \(curve)")
        try picture("ROOM_PICTURE", of: window)
        let sum = waveform.height + line.height
        func drag(from start: CGPoint, by distance: CGSize) async throws {
            func send(_ type: NSEvent.EventType, _ part: CGFloat) async throws {
                NSApp.postEvent(try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: start.x + distance.width * part, y: start.y + distance.height * part), modifierFlags: [],
                                                                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)), atStart: false)
                try await Task.sleep(for: .milliseconds(25))
            }
            try await send(.leftMouseDown, 0)
            for part in 1...8 { try await send(.leftMouseDragged, CGFloat(part) / 8) }
            try await send(.leftMouseUp, 1)
            try await Task.sleep(for: .milliseconds(250))
        }
        // Down: a higher waveform, by as much.
        try await drag(from: CGPoint(x: 700, y: waveform.minY - 4), by: CGSize(width: 0, height: -20))
        #expect(abs(waveform.height - 276) <= 2 && abs(waveform.height + line.height - sum) < 1, "\(waveform) \(line)")
        // Under the lines: with the mixer.
        try await drag(from: CGPoint(x: 700, y: line.minY - 4), by: CGSize(width: 0, height: -40))
        #expect(abs(waveform.height - 276) <= 2 && abs(waveform.height + line.height - sum - 40) <= 2, "\(waveform) \(line)")
        // Beside the piano.
        try await drag(from: CGPoint(x: 215, y: waveform.midY), by: CGSize(width: 50, height: 0))
        #expect(abs(frame(views(PianoNSView.self, in: content)[0]).width - 250) <= 2)
        try picture("ROOM_DRAGGED_PICTURE", of: window)
        // Neither goes past its least.
        try await drag(from: CGPoint(x: 700, y: waveform.minY - 4), by: CGSize(width: 0, height: -500))
        #expect(line.height == least, "\(waveform) \(line)")
        // The smallest window: everything is there.
        sampler.layout.set(.former)
        try await Task.sleep(for: .milliseconds(300))
        let smallest = window.contentMinSize
        window.setContentSize(smallest)
        try await Task.sleep(for: .milliseconds(400))
        #expect(waveform.height == 256 && line.height >= least && smallest.width < 900 && smallest.height < 760 + SamplerTopBar.height, "\(smallest) \(waveform) \(line)")
        try picture("ROOM_SMALLEST_PICTURE", of: window)
        window.setContentSize(CGSize(width: 1180, height: 820))
        try await Task.sleep(for: .milliseconds(300))
        // The curve, by the mouse.
        let editor = try #require(views(VelocityCurveNSView.self, in: content).first)
        func edit(_ from: CGPoint, _ to: CGPoint, _ flags: NSEvent.ModifierFlags = []) {
            editor.mouseDown(with: mouse(.leftMouseDown, from, in: editor, flags))
            editor.mouseDragged(with: mouse(.leftMouseDragged, to, in: editor, flags))
            editor.mouseUp(with: mouse(.leftMouseUp, to, in: editor, flags))
        }
        let size = editor.bounds.size
        edit(CGPoint(x: 7, y: size.height - 7), CGPoint(x: 7, y: size.height / 2))
        #expect(abs(sampler.velocityCurve.low - 0.5) < 0.02 && sampler.velocityCurve.high == 1)
        try await Task.sleep(for: .milliseconds(100))
        edit(CGPoint(x: 7, y: 20), CGPoint(x: 7, y: 20), .option)
        #expect(sampler.velocityCurve == VelocityCurve())
        try await Task.sleep(for: .milliseconds(100))
        edit(CGPoint(x: size.width / 2, y: size.height / 2), CGPoint(x: size.width / 2, y: size.height * 0.3))
        #expect(sampler.velocityCurve.bend < 0 && sampler.velocityCurve.low == 0)
        // Only the modulations.
        sampler.isModulationShown = true
        try await wait { views(PianoNSView.self, in: content).isEmpty && views(VelocityCurveNSView.self, in: content).isEmpty }
        // Folded, the waveform has it all.
        sampler.isLineShown = false
        let before = waveform.height
        try await wait { waveform.height > before + 90 }
    }

    /// "Layout": the modules are dragged, swapped, hidden and brought back in the window itself, whose controls don't get the mouse meanwhile.
    @Test func modulesAreMoved() async throws {
        let scratch = try Scratch()
        let model = try await model(scratch, files: 1, seconds: 4, level: 0.4), sampler = model.sampler, layout = sampler.layout
        try await select(1, in: model)
        model.sendToSampler()
        try await wait { sampler.tracks[0].sample != nil }
        sampler.layout.set(.former)
        let window = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 820), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = FirstMouseHostingView(rootView: SamplerView(model: model))
        window.orderFrontRegardless()
        defer { window.close() }
        let content = try #require(window.contentView)
        try await wait { model.window.sampler === window && (sampler.viewport.waveform?.bounds.width ?? 0) > 100 }
        let waveform = try #require(sampler.viewport.waveform), size = content.bounds.size
        func covers() -> [SamplerModuleGripNSView] { views(SamplerModuleGripNSView.self, in: content) }
        #expect(covers().isEmpty)
        func tiling() -> SamplerTiling { SamplerTiling(layout.arrangement, sampler.moduleState, in: CGSize(width: size.width - 20, height: size.height - 20 - SamplerTopBar.height)) }
        /// In the window, from the bottom.
        func point(_ module: SamplerModule, _ x: CGFloat, _ y: CGFloat) -> CGPoint {
            let frame = tiling().frames[module]!
            return CGPoint(x: 10 + frame.minX + frame.width * x, y: size.height - SamplerTopBar.height - 10 - frame.minY - frame.height * y)
        }
        func send(_ type: NSEvent.EventType, _ point: CGPoint) async throws {
            NSApp.postEvent(try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                            context: nil, eventNumber: 0, clickCount: 1, pressure: 1)), atStart: false)
            try await Task.sleep(for: .milliseconds(25))
        }
        func drag(_ start: CGPoint, to end: CGPoint, halfway: () throws -> Void = {}) async throws {
            try await send(.leftMouseDown, start)
            for part in 1...8 { try await send(.leftMouseDragged, CGPoint(x: start.x + (end.x - start.x) * CGFloat(part) / 8, y: start.y + (end.y - start.y) * CGFloat(part) / 8)) }
            try await Task.sleep(for: .milliseconds(100))
            try halfway()
            try await send(.leftMouseUp, end)
            try await Task.sleep(for: .milliseconds(450))
        }
        func key(_ characters: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) async throws {
            NSApp.postEvent(try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                          context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)), atStart: false)
            try await Task.sleep(for: .milliseconds(350))
        }
        // The button in the top bar, at the left of "Presets", which is at the left of the last minute.
        func recorder() throws -> CGRect { let view = try #require(views(SamplerRecorderNSView.self, in: content).first); return view.convert(view.bounds, to: nil) }
        let place = CGPoint(x: try recorder().minX - 132, y: try recorder().midY)
        window.makeKey()
        try await send(.leftMouseDown, place)
        try await send(.leftMouseUp, place)
        try await wait { layout.isArranging && covers().count == 9 }
        let tracks = sampler.tracks
        // Onto the middle: they change places. The waveform is the same view.
        try await drag(point(.lines, 0.5, 0.5), to: point(.waveform, 0.5, 0.5)) { try picture("LAYOUT_SWAP_PICTURE", of: window) }
        let swapped = SamplerArrangement.former.tile.swapping(.lines, .waveform)
        #expect(layout.arrangement.tile == swapped && sampler.viewport.waveform === waveform && waveform.window === window)
        let expected = tiling().frames[.waveform]!, shown = waveform.convert(waveform.bounds, to: content)
        #expect(abs(shown.width - expected.width) < 1 && abs(shown.minX - expected.minX - 10) < 1, "\(shown) \(expected)")
        #expect(sampler.tracks == tracks, "no control was touched")
        // ⌘Z takes back where they go, not what was done to the sounds.
        try await key("z", 6, .command)
        #expect(layout.arrangement.tile == SamplerArrangement.former.tile && sampler.tracks == tracks)
        // To the right edge of the window: all along it.
        try await drag(point(.velocity, 0.5, 0.5), to: point(.waveform, 0.999, 0.5)) { try picture("LAYOUT_EDGE_PICTURE", of: window) }
        guard case .split(.row, let columns) = layout.arrangement.tile else { Issue.record("\(layout.arrangement.tile)"); return }
        #expect(columns.last == .module(.velocity))
        // Its cross, then "Add".
        let cross = point(.amp, 1, 0)
        try await send(.leftMouseDown, CGPoint(x: cross.x - 10, y: cross.y - 10))
        try await send(.leftMouseUp, CGPoint(x: cross.x - 10, y: cross.y - 10))
        try await wait { layout.arrangement.hiddenModules == [.modulations, .amp] && covers().count == 8 }
        #expect(layout.add(.modulations, sampler.moduleState, largest: sampler.largestModules(in: window)))
        try await wait { covers().count == 9 }
        try await Task.sleep(for: .milliseconds(300))
        try picture("LAYOUT_PICTURE", of: window)
        // At the right end of the top bar, whatever is beside it.
        let corner = try recorder()
        #expect(abs(corner.maxX - size.width + 10) < 1 && corner.size == SamplerRecorderPicture.size && corner.minY > size.height - SamplerTopBar.height && corner.maxY < size.height, "\(corner) \(window.frame)")
        if let path = ProcessInfo.processInfo.environment["LAYOUT_TITLE_PICTURE"], let whole = window.contentView?.superview, let picture = whole.bitmapImageRepForCachingDisplay(in: whole.bounds) {
            whole.cacheDisplay(in: whole.bounds, to: picture)
            try picture.representation(using: .png, properties: [:])?.write(to: URL(filePath: path))
        }
        // ⌫ clears nothing, and Esc only ends it.
        try await key("\u{7F}", 51)
        #expect(sampler.tracks == tracks)
        try await key("\u{1B}", 53)
        #expect(!layout.isArranging && window.isVisible && covers().isEmpty)
        try picture("LAYOUT_DONE_PICTURE", of: window)
        // An arrangement that needs more makes the window larger.
        window.setContentSize(window.contentMinSize)
        try await Task.sleep(for: .milliseconds(300))
        let before = content.bounds.size
        let stacked = try #require(layout.arrangement.tile.removing(.velocity)?.inserting(.velocity, .top, of: [.effects]))
        layout.set(layout.arrangement.with(stacked)!)
        try await Task.sleep(for: .milliseconds(400))
        let least = SamplerTiling(layout.arrangement, sampler.moduleState).minimum
        #expect(content.bounds.height >= least.height + 20 + SamplerTopBar.height - 1 && content.bounds.height > before.height, "\(content.bounds.size) from \(before), \(least)")
    }

    /// The meters are as high as the window lets them be, picture included.
    @Test func metersFollowTheWindow() async throws {
        let scratch = try Scratch()
        let model = try await model(scratch, files: 1)
        let window = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 860), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SamplerView(model: model))
        window.orderBack(nil)
        defer { window.close() }
        let content = try #require(window.contentView)
        try await wait { (model.sampler.viewport.waveform?.bounds.width ?? 0) > 100 }
        var heights: [CGFloat] = []
        for height in [860.0, 1000, 820, 900] {
            window.setContentSize(CGSize(width: 1180, height: height))
            try await Task.sleep(for: .milliseconds(250))
            let meters = views(LevelMeterNSView.self, in: content)
            #expect(meters.count == 10)
            for meter in meters {
                window.displayIfNeeded()
                let picture = try #require(meter.layer?.sublayers?.first)
                // With the light around the lamps.
                #expect(picture.frame.height == meter.bounds.height + 24, "\(height)")
            }
            heights.append(meters.map(\.bounds.height).min()!)
            // The gain's.
            #expect(meters.contains { abs($0.bounds.height - model.sampler.viewport.waveform!.bounds.height) < 60 }, "\(meters.map(\.bounds.height)) \(model.sampler.viewport.waveform!.bounds.height)")
        }
        #expect(views(LevelMeterNSView.self, in: content).map(\.bounds.height).max()! > 100, "\(heights)")
    }

    /// Moved in the mixer, a track keeps all it has. The numbers, ← / →, the free tracks and undo follow the order shown.
    @Test func tracksAreMoved() async throws {
        let scratch = try Scratch()
        let model = try await model(scratch, files: 3), sampler = model.sampler
        try await select(3, in: model)
        model.sendToSampler()
        try await wait { sampler.tracks.prefix(3).allSatisfy { $0.sample != nil } }
        sampler.shownSource = .lfo(0)
        sampler.toggle(.parameter(.pan, strip: 1))
        let tracks = sampler.tracks
        sampler.moveTrack(0, to: 2)
        #expect(sampler.order == [1, 2, 0, 3, 4, 5, 6, 7] && sampler.tracks == tracks && sampler.selection == 0)
        #expect(sampler.title(ofStrip: 0) == "Track 3" && sampler.title(ofStrip: SamplerRenderer.master) == "Master" && sampler.title(of: .parameter(.pan, strip: 1)) == "Track 1 Pan")
        sampler.moveTrack(7, to: 0)
        sampler.moveTrack(7, to: 0)
        #expect(sampler.order == [7, 1, 2, 0, 3, 4, 5, 6] && sampler.freeTracks == [7, 3, 4, 5, 6])
        #expect(sampler.stepSelection(by: -1) && sampler.selection == 2 && sampler.stepSelection(by: 1) && sampler.selection == 0)
        sampler.selection = 7
        #expect(!sampler.stepSelection(by: -1))
        sampler.selection = 6
        #expect(sampler.stepSelection(by: 1) && sampler.selection == SamplerRenderer.master && !sampler.stepSelection(by: 1))
        #expect(sampler.undo() && sampler.order == [1, 2, 0, 3, 4, 5, 6, 7] && sampler.undo() && sampler.order == Array(0..<8) && sampler.redo())
        #expect(sampler.order == [1, 2, 0, 3, 4, 5, 6, 7])
        sampler.moveTrack(1, to: 40)
        #expect(sampler.order == [2, 0, 3, 4, 5, 6, 7, 1])
        // Out of the mixer, nothing.
        sampler.moveTrack(SamplerRenderer.master, to: 0)
        #expect(sampler.order == [2, 0, 3, 4, 5, 6, 7, 1])
    }

    /// To the track chosen, in place of its sound, which an undo brings back, even before the new one has come.
    @Test func soundsAreSentToATrack() async throws {
        let scratch = try Scratch()
        let model = try await model(scratch, files: 3), sampler = model.sampler
        try await select(1, in: model)
        model.sendToSampler(to: 4)
        try await wait { sampler.tracks[4].sample != nil }
        #expect(sampler.freeTracks == [0, 1, 2, 3, 5, 6, 7] && sampler.selection == 4)
        // The empty track isn't a step.
        #expect(!sampler.undo())
        sampler.edit(4) { $0.volume = 0.5; $0.gain = 3 }
        let first = sampler.tracks[4]
        // Three: the first one there, the others in the free tracks that follow, then from the left.
        sampler.clear(6)
        try await select(3, in: model)
        model.sendToSampler(to: 6)
        try await wait { sampler.tracks[6].sample != nil && sampler.tracks[7].sample != nil && sampler.tracks[0].sample != nil }
        #expect(sampler.freeTracks == [1, 2, 3, 5] && sampler.tracks[4] == first)
        model.sendToSampler(to: 4)
        #expect(sampler.tracks[4].content == .loading && sampler.tracks[4].volume == 0.5 && sampler.tracks[4].gain == 0)
        #expect(sampler.undo() && sampler.tracks[4] == first)
        #expect(sampler.redo())
        try await wait { sampler.tracks[4].sample != nil }
        #expect(sampler.tracks[4].loadID != first.loadID && sampler.tracks[4].region == SampleRegion(frames: 48_000))
        #expect(sampler.undo() && sampler.tracks[4] == first)
        // Come while it was undone.
        model.sendToSampler(to: 4)
        #expect(sampler.undo())
        try await Task.sleep(for: .milliseconds(500))
        #expect(sampler.tracks[4] == first && sampler.redo() && sampler.tracks[4].sample != nil && sampler.tracks[4].loadID != first.loadID)
        // Cleared while it loads, too.
        #expect(sampler.undo())
        model.sendToSampler(to: 4)
        #expect(sampler.clear(4) && sampler.tracks[4].isFree && !sampler.clear(4) && !sampler.clear(SamplerRenderer.master))
        #expect(sampler.undo())
        try await wait { sampler.tracks[4].sample != nil }
        #expect(sampler.undo() && sampler.tracks[4] == first)
        // From the menu: asked first, only when it has a sound.
        model.chooseSamplerTrack(4)
        #expect(model.isConfirmingReplacement && model.replacedStrip == 4 && sampler.tracks[4] == first)
        model.isConfirmingReplacement = false
        sampler.clear(1)
        model.chooseSamplerTrack(1)
        #expect(!model.isConfirmingReplacement && !sampler.tracks[1].isFree)
        #expect(SamplerButton.title(1, first) == "Send to Track 2 (0)" && SamplerButton.title(0, SamplerTrack(id: 3)) == "Send to Track 1")
    }

    /// With the mouse and the keyboard, in the window.
    @Test func tracksAreDraggedAndDeleted() async throws {
        let scratch = try Scratch()
        let model = try await model(scratch, files: 3), sampler = model.sampler
        try await select(3, in: model)
        model.sendToSampler()
        try await wait { sampler.tracks.prefix(3).allSatisfy { $0.sample != nil } }
        let window = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 860), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        // The app isn't in front during the tests.
        window.contentView = FirstMouseHostingView(rootView: SamplerView(model: model))
        window.orderFrontRegardless()
        defer { window.close() }
        let content = try #require(window.contentView)
        try await wait { model.window.sampler === window && (sampler.viewport.waveform?.bounds.width ?? 0) > 100 }
        try await Task.sleep(for: .milliseconds(300))
        func send(_ type: NSEvent.EventType, _ point: CGPoint, _ flags: NSEvent.ModifierFlags = []) async throws {
            // Posted: the sliders read them in a loop of their own.
            NSApp.postEvent(try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                            context: nil, eventNumber: 0, clickCount: 1, pressure: 1)), atStart: false)
            try await Task.sleep(for: .milliseconds(30))
        }
        // The pan sliders say where the strips are.
        func frames() -> [CGRect] {
            views(ResettableNSSlider.self, in: content).filter { !$0.isVertical && ($0.accessibilityLabel() ?? "").hasPrefix("Pan, ") }.map { $0.convert($0.bounds, to: nil) }.sorted { $0.minX < $1.minX }
        }
        let strips = frames()
        try #require(strips.count == 9)
        let step = strips[1].midX - strips[0].midX, y = strips[0].maxY + 14
        func drag(_ strip: Int, by distance: CGFloat, y: CGFloat, halfway: () throws -> Void = {}) async throws {
            let start = CGPoint(x: strips[strip].midX, y: y)
            try await send(.leftMouseDown, start)
            for part in 1...10 { try await send(.leftMouseDragged, CGPoint(x: start.x + distance * CGFloat(part) / 10, y: y)) }
            try await Task.sleep(for: .milliseconds(300))
            try halfway()
            try await send(.leftMouseUp, CGPoint(x: start.x + distance, y: y))
            try await Task.sleep(for: .milliseconds(400))
        }
        // By its values, two places to the right: the others make room, and all are in their place once it's let go of.
        try await drag(0, by: step * 1.8, y: y) {
            #expect(sampler.order == Array(0..<8))
            try picture("DRAG_PICTURE", of: window)
        }
        #expect(sampler.order == [1, 2, 0, 3, 4, 5, 6, 7] && sampler.selection == 0)
        #expect(zip(frames(), strips).allSatisfy { abs($0.minX - $1.minX) < 1 })
        // By its name, too far to the left.
        try await drag(2, by: -step * 4, y: strips[0].minY + 190)
        #expect(sampler.order == Array(0..<8))
        // Its controls are still its own: the pan slider only pans.
        func slide(_ strip: Int) async throws {
            for (type, distance) in [(NSEvent.EventType.leftMouseDown, 0), (.leftMouseDragged, 0.1), (.leftMouseDragged, 0.2), (.leftMouseUp, 0.2)] {
                NSApp.postEvent(try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: strips[strip].midX + step * distance, y: strips[strip].midY), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)), atStart: false)
            }
            try await Task.sleep(for: .milliseconds(300))
        }
        func click(_ strip: Int, y: CGFloat, _ flags: NSEvent.ModifierFlags = []) async throws {
            try await send(.leftMouseDown, CGPoint(x: strips[strip].midX, y: y), flags)
            try await send(.leftMouseUp, CGPoint(x: strips[strip].midX, y: y), flags)
            try await Task.sleep(for: .milliseconds(150))
        }
        try await slide(1)
        #expect(sampler.order == Array(0..<8) && !sampler.tracks[1].pan.isCentered && sampler.selection == 0)
        // A click selects, by the values, the name, the meter or between the controls, and the first one after a slider isn't lost.
        for (strip, height) in [(4, y), (8, y), (3, strips[0].minY + 190), (5, strips[0].minY - 3), (6, y)] {
            try await slide(1)
            try await click(strip, y: height)
            #expect(sampler.selection == strip)
        }
        // The master stays where it is.
        try await drag(8, by: -step * 3, y: y)
        #expect(sampler.order == Array(0..<8))
        try await click(2, y: y)
        #expect(sampler.selection == 2)
        func key(_ characters: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) async throws {
            NSApp.postEvent(try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                          context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)), atStart: false)
            try await Task.sleep(for: .milliseconds(100))
        }
        // ⇧ from there to that one, ⌘ one more or one less; a pan slider then pans them all, and a click is one track again.
        try await click(5, y: y, .shift)
        #expect(sampler.selection == 2 && sampler.alsoSelected == [3, 4, 5])
        try await click(4, y: y, .command)
        #expect(sampler.selection == 2 && sampler.alsoSelected == [3, 5])
        try picture("SELECTION_PICTURE", of: window)
        try await slide(5)
        #expect(sampler.selection == 2 && !sampler.tracks[5].pan.isCentered && sampler.tracks[2].pan == sampler.tracks[5].pan && sampler.tracks[3].pan == sampler.tracks[5].pan && sampler.tracks[4].pan.isCentered)
        #expect(sampler.undo() && sampler.tracks[2].pan.isCentered && sampler.tracks[5].pan.isCentered)
        try await click(1, y: y)
        #expect(sampler.selection == 1 && sampler.alsoSelected.isEmpty)
        try await click(2, y: y, .shift)
        let both = sampler.tracks
        try await key("\u{7F}", 51)
        #expect(sampler.tracks[1].content == .empty && sampler.tracks[2].content == .empty && sampler.tracks[0].sample != nil)
        try await key("z", 6, .command)
        #expect(sampler.tracks == both)
        try await click(2, y: y)
        let track = sampler.tracks[2]
        try await key("\u{7F}", 51)
        #expect(sampler.tracks[2].content == .empty && sampler.tracks[0].sample != nil && sampler.tracks[1].sample != nil)
        try await key("z", 6, .command)
        #expect(sampler.tracks[2] == track)
        try await key("\u{F728}", 117)
        #expect(sampler.tracks[2].content == .empty)
    }

    /// A click on the clip lamps of a track, or of the main window, puts them out; on the rest of the meter, it still selects the track.
    @Test func clipLampsArePutOutByAClick() async throws {
        let scratch = try Scratch()
        let model = try await model(scratch, files: 1, seconds: 3, level: 0.5), sampler = model.sampler, volume = model.volume
        defer { model.volume = volume }
        model.volume = 0
        try await select(1, in: model)
        model.sendToSampler()
        try await wait { sampler.tracks[0].sample != nil }
        func window(_ size: CGSize, _ content: NSView) -> KeyWindow {
            let window = KeyWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = content
            window.orderFrontRegardless()
            return window
        }
        let main = window(CGSize(width: 80, height: 300), FirstMouseHostingView(rootView: MainLevelMeter(model: model)))
        let own = window(CGSize(width: 1180, height: 860), FirstMouseHostingView(rootView: SamplerView(model: model)))
        defer {
            main.close()
            own.close()
        }
        try await wait { model.window.sampler === own && (sampler.viewport.waveform?.bounds.width ?? 0) > 100 && !views(LevelMeterNSView.self, in: main.contentView!).isEmpty }
        try await Task.sleep(for: .milliseconds(300))
        func click(_ view: NSView, y: CGFloat) async throws {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                NSApp.postEvent(try #require(NSEvent.mouseEvent(with: type, location: view.convert(CGPoint(x: 10, y: y), to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                                windowNumber: view.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)), atStart: false)
                try await Task.sleep(for: .milliseconds(30))
            }
            try await Task.sleep(for: .milliseconds(200))
        }
        sampler.edit(0) { $0.gain = 12 }
        sampler.togglePlayback()
        // From left to right, the first track's is the first of the mixer: AMP is higher up.
        let meters = views(LevelMeterNSView.self, in: own.contentView!).map { ($0, $0.convert($0.bounds, to: nil)) }, lowest = meters.map(\.1.minY).min()!
        let track = try #require(meters.filter { $0.1.minY < lowest + 5 }.min { $0.1.minX < $1.1.minX }?.0), whole = try #require(views(LevelMeterNSView.self, in: main.contentView!).first)
        try await wait { track.hasClipped && whole.hasClipped }
        sampler.togglePlayback()
        try await wait { !sampler.player.isSounding }
        sampler.selection = 2
        for meter in [track, whole] {
            #expect(meter.hasClipped)
            try await click(meter, y: meter.bounds.height - 3)
            #expect(!meter.hasClipped)
        }
        #expect(sampler.selection == 2)
        try await click(track, y: track.bounds.height - 3)
        #expect(sampler.selection == 0)
        sampler.selection = 2
        try await click(track, y: track.bounds.height / 2)
        #expect(sampler.selection == 0)
    }

    /// At the right of the window, the mixer's tracks lie one under the other: horizontal faders with their level under them, a knob for the pan. They're selected,
    /// moved and dragged there as side by side.
    @Test func mixerLiesAtTheSide() async throws {
        let scratch = try Scratch()
        let model = try await model(scratch, files: 3, seconds: 4, level: 0.4), sampler = model.sampler, style = model.meterStyle
        defer { model.meterStyle = style }
        try await select(3, in: model)
        model.sendToSampler()
        try await wait { sampler.tracks.prefix(3).allSatisfy { $0.sample != nil } }
        let window = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: 1220, height: 827), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = FirstMouseHostingView(rootView: SamplerView(model: model))
        window.orderFrontRegardless()
        defer { window.close() }
        let content = try #require(window.contentView)
        try await wait { model.window.sampler === window && (sampler.viewport.waveform?.bounds.width ?? 0) > 100 }
        try await Task.sleep(for: .milliseconds(300))
        func faders(_ isVertical: Bool) -> [CGRect] {
            views(ResettableNSSlider.self, in: content).filter { $0.isVertical == isVertical && ($0.accessibilityLabel() ?? "").hasPrefix("Volume, ") }.map { $0.convert($0.bounds, to: nil) }.sorted { $0.maxY > $1.maxY }
        }
        func knobs() -> [CGRect] { views(KnobNSView.self, in: content).filter { ($0.accessibilityLabel() ?? "").hasPrefix("Pan, ") }.map { $0.convert($0.bounds, to: nil) }.sorted { $0.maxY > $1.maxY } }
        #expect(faders(true).count == 9 && faders(false).isEmpty && knobs().isEmpty)
        try picture("SIDE_BEFORE_PICTURE", of: window)
        let start = sampler.layout.arrangement, others = try #require(start.tile.removing(.mixer))
        sampler.layout.set(try #require(start.with(others.inserting(.mixer, .right, of: Set(others.modules)))))
        try await wait { faders(false).count == 9 && faders(true).isEmpty && knobs().count == 9 }
        try await Task.sleep(for: .milliseconds(400))
        let rows = faders(false), pans = knobs(), step = rows[0].midY - rows[1].midY
        #expect(rows.allSatisfy { $0.minX > 900 && $0.width > 120 && $0.minX == rows[0].minX } && step > 60 && step < 100, "\(rows)")
        #expect(zip(rows, pans).allSatisfy { $1.minX > $0.maxX && $1.maxX < 1210 && abs($0.midY - $1.midY) < 20 }, "\(pans)")
        #expect(rows[8].minY > 10, "the master is in the window")
        let meters = views(LevelMeterNSView.self, in: content).filter { $0.bounds.width > $0.bounds.height }.map { $0.convert($0.bounds, to: nil) }
        #expect(meters.count == 9 && meters.allSatisfy { $0.width == rows[0].width })
        func send(_ type: NSEvent.EventType, _ point: CGPoint, _ flags: NSEvent.ModifierFlags = []) async throws {
            NSApp.postEvent(try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                            context: nil, eventNumber: 0, clickCount: 1, pressure: 1)), atStart: false)
            try await Task.sleep(for: .milliseconds(30))
        }
        func drag(_ start: CGPoint, by distance: CGSize, halfway: () throws -> Void = {}) async throws {
            try await send(.leftMouseDown, start)
            for part in 1...10 { try await send(.leftMouseDragged, CGPoint(x: start.x + distance.width * CGFloat(part) / 10, y: start.y + distance.height * CGFloat(part) / 10)) }
            try await Task.sleep(for: .milliseconds(300))
            try halfway()
            try await send(.leftMouseUp, CGPoint(x: start.x + distance.width, y: start.y + distance.height))
            try await Task.sleep(for: .milliseconds(400))
        }
        /// On its name.
        func name(_ row: Int) -> CGPoint { CGPoint(x: rows[row].minX + 20, y: rows[row].maxY + 9) }
        // Down by its name: two places, and the others go up.
        try await drag(name(0), by: CGSize(width: 0, height: -step * 1.8)) { try picture("SIDE_DRAG_PICTURE", of: window) }
        #expect(sampler.order == [1, 2, 0, 3, 4, 5, 6, 7])
        #expect(zip(faders(false), rows).allSatisfy { abs($0.minY - $1.minY) < 1 })
        try await drag(name(2), by: CGSize(width: 0, height: step * 4))
        #expect(sampler.order == Array(0..<8))
        // The fader and the knob are the track's.
        let volume = sampler.tracks[1].volume
        try await drag(CGPoint(x: rows[1].minX + 8 + (rows[1].width - 16) * volume, y: rows[1].midY), by: CGSize(width: -60, height: 0))
        #expect(sampler.tracks[1].volume < volume - 0.2 && sampler.tracks[0].volume == volume && sampler.order == Array(0..<8), "\(sampler.tracks[1].volume)")
        try await drag(CGPoint(x: pans[1].midX, y: pans[1].midY), by: CGSize(width: 60, height: 0))
        #expect(sampler.tracks[1].pan.position > 0.1 && sampler.tracks[0].pan.isCentered)
        try await send(.leftMouseDown, name(4))
        try await send(.leftMouseUp, name(4))
        try await Task.sleep(for: .milliseconds(200))
        #expect(sampler.selection == 4)
        try await send(.leftMouseDown, name(2), .shift)
        try await send(.leftMouseUp, name(2), .shift)
        try await Task.sleep(for: .milliseconds(200))
        #expect(sampler.alsoSelected == [2, 3])
        sampler.selection = 0
        // Both looks of the meters, while they show something.
        for (name, look) in [("CLASSIC", MeterStyle.classic), ("ANALOG", .analog)] {
            model.meterStyle = look
            sampler.press(60)
            try await Task.sleep(for: .milliseconds(500))
            try picture("SIDE_\(name)_PICTURE", of: window)
            sampler.release(60)
            try await Task.sleep(for: .milliseconds(200))
        }
        // Too low for all of them: they scroll, none is squeezed.
        sampler.layout.set(try #require(start.with(start.tile.swapping(.mixer, .lines))))
        try await Task.sleep(for: .milliseconds(500))
        #expect(faders(false).count >= 3 && faders(true).isEmpty)
        try picture("SIDE_LOW_PICTURE", of: window)
        // Back under everything.
        sampler.layout.set(start)
        try await wait { faders(true).count == 9 && faders(false).isEmpty }
    }

    private func views<View: NSView>(_ type: View.Type, in view: NSView) -> [View] { (view as? View).map { [$0] } ?? view.subviews.flatMap { views(type, in: $0) } }

    private func picture(_ name: String, of window: NSWindow) throws {
        guard let path = ProcessInfo.processInfo.environment[name] else { return }
        let content = try #require(window.contentView), picture = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
        content.cacheDisplay(in: content.bounds, to: picture)
        try picture.representation(using: .png, properties: [:])?.write(to: URL(filePath: path))
    }

    /// "GRAIN" makes room for its settings under the waveform, and nothing else moves. The grains are drawn around the playhead while a note plays.
    @Test func grainsAreShown() async throws {
        let scratch = try Scratch()
        let model = try await model(scratch, files: 1, seconds: 4, level: 0.4), sampler = model.sampler
        let volume = model.volume
        defer { model.volume = volume }
        model.volume = 0
        try await select(1, in: model)
        model.sendToSampler()
        try await wait { sampler.tracks[0].sample != nil }
        // The smallest window.
        let window = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: 1060, height: 800), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SamplerView(model: model))
        window.orderBack(nil)
        defer { window.close() }
        let content = try #require(window.contentView)
        try await wait { (sampler.viewport.waveform?.bounds.width ?? 0) > 100 }
        let view = try #require(sampler.viewport.waveform), height = view.bounds.height, width = view.bounds.width
        // What is said to be enough for their settings is.
        func needed(_ view: some View) -> CGFloat { NSHostingView(rootView: view).fittingSize.width }
        let options = [needed(SamplerOptions(sampler: sampler, isNarrow: false)), needed(SamplerOptions(sampler: sampler, isNarrow: true)), needed(SamplerGrainPanel(sampler: sampler, isNarrow: false)), needed(SamplerGrainPanel(sampler: sampler, isNarrow: true))]
        let room = [SamplerModuleSpec.playbackRow, SamplerModuleSpec(module: .playback, state: .init()).minimumWidth, SamplerModuleSpec.grainRow, 340]
        #expect(zip(options, room).allSatisfy { $0 <= $1 }, "\(options) of \(room)")
        #expect(needed(SamplerPitchBlock(sampler: sampler, isRow: true)) <= SamplerModuleSpec.pitchRow && needed(SamplerPitchBlock(sampler: sampler, isRow: false)) <= 62 && needed(SamplerAmpBlock(sampler: sampler, meterStyle: .classic)) <= 108)
        try await Task.sleep(for: .milliseconds(200))
        #expect(view.bounds.height == height)
        func knobs() -> [NSRect] { views(KnobNSView.self, in: content).map { $0.convert($0.bounds, to: nil) } }
        let before = knobs()
        sampler.edit(0) { $0.grain.isOn = true }
        try await wait { knobs().count == before.count + 8 }
        #expect(view.bounds.height == height - 44 && view.bounds.width == width)
        #expect(Set(before.map(\.debugDescription)).isSubset(of: knobs().map(\.debugDescription)))
        #expect(sampler.undo() && !sampler.track.grain.isOn && sampler.redo() && sampler.track.grain.isOn)
        // They can be wired as the others.
        #expect(SamplerParameter.sections.flatMap(\.parameters).count { $0 >= .grain && $0 <= .grainSpread } == 9)
        sampler.edit(0) { ($0.grain.density, $0.grain.length, $0.grain.spray, $0.grain.spread) = (40, 0.2, 0.3, 0.5) }
        #expect(sampler.player.renderer.outputs[0].shownGrains.isEmpty)
        sampler.press(60)
        try await Task.sleep(for: .milliseconds(1200))
        let output = sampler.player.renderer.outputs[0], grains = output.shownGrains, playhead = try #require(output.position)
        #expect(grains.count > 3 && grains.allSatisfy { abs($0.start - playhead) < 48_000 && $0.end >= $0.start && $0.position >= $0.start })
        // Only them: no playhead.
        #expect(output.shownPlayheads.isEmpty && sampler.viewport.playheads.isEmpty)
        if let path = ProcessInfo.processInfo.environment["GRAIN_PICTURE"] {
            // With its layers, which a view's own picture doesn't have.
            func render(_ view: NSView, to suffix: String) throws {
                let scale = 2.0, size = view.bounds.size, context = try #require(CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.scaleBy(x: scale, y: scale)
                if view.isFlipped { (context.translateBy(x: 0, y: size.height), context.scaleBy(x: 1, y: -1)) }
                view.layer?.render(in: context)
                try NSBitmapImageRep(cgImage: #require(context.makeImage())).representation(using: .png, properties: [:])?.write(to: URL(filePath: path + suffix))
            }
            try render(view, to: ".waveform.png")
            try picture("GRAIN_PICTURE", of: window)
        }
        sampler.release(60)
        try await wait { !sampler.player.isSounding }
        #expect(output.shownGrains.isEmpty)
        sampler.edit(0) { $0.grain.isOn = false }
        try await wait { view.bounds.height == height }
    }

    /// The waveform goes with the AMP gain, in red where it clips.
    @Test func waveformFollowsTheGain() async throws {
        let scratch = try Scratch()
        let model = try await model(scratch, files: 1, level: 0.25), sampler = model.sampler
        try await select(1, in: model)
        model.sendToSampler()
        try await wait { sampler.tracks[0].sample != nil }
        let window = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 860), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SamplerView(model: model))
        window.orderBack(nil)
        defer { window.close() }
        try await wait { (sampler.viewport.waveform?.bounds.width ?? 0) > 100 }
        let view = try #require(sampler.viewport.waveform)
        /// How high the wave is in a column of the first channel, away from the handles, and how much of it is red.
        func column() async throws -> (height: Int, red: Int) {
            try await Task.sleep(for: .milliseconds(150))
            let picture = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: picture)
            let scale = Double(picture.pixelsWide) / view.bounds.width, x = Int(view.bounds.width * 0.3 * scale), wave = model.effectiveWaveformColor.nsColor.usingColorSpace(.sRGB)!
            var height = 0, red = 0
            for y in Int(view.lanes.minY * scale)..<Int((view.lanes.minY + view.lanes.height / 2) * scale) {
                guard let color = picture.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                if color.redComponent > 0.7, color.greenComponent < 0.45, color.blueComponent < 0.45 { red += 1 }
                if abs(color.redComponent - wave.redComponent) + abs(color.greenComponent - wave.greenComponent) + abs(color.blueComponent - wave.blueComponent) < 0.25 { height += 1 }
            }
            return (height, red)
        }
        let flat = try await column()
        sampler.edit(0) { $0.gain = 6 }
        let louder = try await column()
        #expect(flat.height > 10 && flat.red == 0 && louder.red == 0 && abs(Double(louder.height) / Double(flat.height) - 2) < 0.15, "\(flat), \(louder)")
        sampler.edit(0) { $0.gain = 18 }
        let clipped = try await column()
        try picture("GAIN_PICTURE", of: window)
        #expect(clipped.red > louder.height && clipped.height == 0, "\(clipped)")
        #expect(sampler.undo())
        let back = try await column()
        #expect(back == louder)
    }

    /// Everything to choose from, laid out at once: no list to scroll.
    @Test func panelHasRoomForAll() async throws {
        let scratch = try Scratch()
        let model = try await model(scratch, files: 8), sampler = model.sampler
        for count in [1, 8] {
            try await select(count, in: model)
            model.sendToSampler()
            try await wait { sampler.tracks.count { $0.sample != nil } >= count }
            sampler.selection = 0
            let screen = CGSize(width: 1440, height: 875), sources = sampler.sourceGroups(moving: nil), targets = sampler.targetGroups(movedBy: nil)
            let panels: [(String, AnyView, Int)] = [
                ("SOURCES", AnyView(SamplerPickPanel(groups: sources, isChosen: { $0 == .lfo(0) }, shortcut: ("Click a Control", {}), screen: screen) { _ in }), sources.flatMap(\.items).count),
                ("TARGETS", AnyView(SamplerPickPanel(groups: targets, isChosen: { $0 == .parameter(.pan, strip: 0) }, shortcut: ("Click a Control", {}), screen: screen) { _ in }), targets.flatMap(\.items).count),
            ]
            for (name, panel, items) in panels {
                let hosting = NSHostingView(rootView: panel.background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, .dark)), size = hosting.fittingSize
                #expect(size.width <= screen.width && size.height <= screen.height, "\(name), \(count): \(size) for \(items)")
                let window = KeyWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.contentView = hosting
                window.orderBack(nil)
                try await Task.sleep(for: .milliseconds(200))
                for scroll in views(NSScrollView.self, in: hosting) { #expect((scroll.documentView?.frame.width ?? 0) <= scroll.contentSize.width + 1, "\(name), \(count) scrolls") }
                try picture("PANEL_\(name)_\(count)_PICTURE", of: window)
                window.close()
            }
        }
    }

    /// A click on the source of a row opens them all in a popover, which is whole on the screen.
    @Test func panelOpensOnTheScreen() async throws {
        let scratch = try Scratch()
        let model = try await model(scratch, files: 8), sampler = model.sampler
        try await select(8, in: model)
        model.sendToSampler()
        try await wait { sampler.tracks.allSatisfy { $0.sample != nil } }
        let screen = try #require(NSScreen.main).visibleFrame
        let window = KeyWindow(contentRect: NSRect(x: screen.midX - 590, y: screen.minY + 20, width: 1180, height: 760), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = FirstMouseHostingView(rootView: SamplerView(model: model))
        window.orderBack(nil)
        defer { window.close() }
        let content = try #require(window.contentView)
        sampler.isModulationShown = true
        sampler.edit(0) { $0.modulations = [SamplerModulation(source: .lfo(0), target: .parameter(.pan, strip: 0))] }
        try await wait { views(RangeNSSlider.self, in: content).contains { $0.isCompact } }
        try await Task.sleep(for: .milliseconds(200))
        let slider = try #require(views(RangeNSSlider.self, in: content).first { $0.isCompact })
        let source = CGPoint(x: -3 * SamplerModulationList.spacing - SamplerModulationList.knobWidth - SamplerModulationList.targetWidth - SamplerModulationList.sourceWidth / 2, y: slider.bounds.midY)
        let known = Set(NSApp.windows.map(ObjectIdentifier.init))
        NSApp.postEvent(mouse(.leftMouseDown, source, in: slider), atStart: false)
        NSApp.postEvent(mouse(.leftMouseUp, source, in: slider), atStart: false)
        func popover() -> NSWindow? { NSApp.windows.first { !known.contains(ObjectIdentifier($0)) && $0.isVisible && $0.className.contains("Popover") } }
        try await wait { popover() != nil }
        try await Task.sleep(for: .milliseconds(500))
        let panel = try #require(popover()), frame = panel.frame, visible = try #require(panel.screen).visibleFrame
        #expect(visible.insetBy(dx: -14, dy: -14).contains(frame), "\(frame) in \(visible)")
        let scroll = try #require(views(NSScrollView.self, in: panel.contentView!).max { $0.frame.width < $1.frame.width })
        #expect(scroll.frame.width > 1000 && (scroll.documentView?.frame.width ?? 0) <= scroll.contentSize.width + 1 && (scroll.documentView?.frame.height ?? 0) <= scroll.contentSize.height + 1, "\(scroll.documentView?.frame ?? .zero) in \(scroll.frame), \(frame)")
        #expect(panel.contentView!.convert(scroll.bounds, from: scroll).height <= frame.height)
        try picture("PANEL_POPOVER_PICTURE", of: panel)
        panel.close()
    }

    /// Sending brings the sampler to the front with the keyboard, opened or not.
    @Test func sendingShowsTheSampler() async throws {
        let scratch = try Scratch()
        let model = try await model(scratch, files: 1)
        try await select(1, in: model)
        final class Front: NSWindow {
            var fronts = 0
            override var isVisible: Bool { true }
            override var isKeyWindow: Bool { fronts > 0 }
            // Nothing in front of the user.
            override func makeKeyAndOrderFront(_ sender: Any?) { fronts += 1 }
        }
        let window = Front(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        var opened = 0
        model.window.openSampler = { opened += 1 }
        model.window.sampler = window
        model.chooseSamplerTrack(3)
        try await wait { window.fronts == 1 }
        #expect(opened == 1)
        window.fronts = 0
        model.sendToSampler()
        try await wait { window.fronts == 1 }
        #expect(opened == 2)
    }

    /// "MOD" in place of the piano, as wide and as high; its rows fit, and turn as the other controls.
    @Test func modulationsTakeThePlaceOfThePiano() async throws {
        let scratch = try Scratch()
        let model = try await model(scratch, files: 2, seconds: 4, level: 0.4), sampler = model.sampler
        try await select(2, in: model)
        model.sendToSampler()
        try await wait { sampler.tracks.prefix(2).allSatisfy { $0.sample != nil } }
        sampler.layout.set(.former)
        let window = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 860), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SamplerView(model: model))
        window.orderBack(nil)
        defer { window.close() }
        let content = try #require(window.contentView)
        try await wait { (sampler.viewport.waveform?.bounds.width ?? 0) > 100 && !views(PianoNSView.self, in: content).isEmpty }
        let waveform = sampler.viewport.waveform!.frame.size
        let rows: [(SamplerSource?, SamplerTarget?)] = [(.note(.velocity), .parameter(.lowPass, strip: 0)), (.midi(.controller(1)), .parameter(.volume, strip: 1)), (.lfo(1), .parameter(.semitones, strip: 0)),
                                                        (.level(strip: 1), .parameter(.pan, strip: 0)), (.setting(.parameter(.pan, strip: 1)), .lfo(1, .lfoRate, strip: 0)), (nil, nil)]
        sampler.edit(0) { track in track.modulations = rows.map { SamplerModulation(source: $0.0, target: $0.1) } }
        sampler.edit(0) { $0.modulations[1].isOn = false; $0.modulations[2].amount = 2.5; $0.modulations[2].range.widen(by: -0.2) }
        sampler.isModulationShown = true
        try await wait { views(RangeNSSlider.self, in: content).count == rows.count && views(PianoNSView.self, in: content).isEmpty }
        try await Task.sleep(for: .milliseconds(200))
        #expect(sampler.viewport.waveform!.frame.size == waveform)
        for slider in views(RangeNSSlider.self, in: content) {
            let frame = slider.convert(slider.bounds, to: content)
            #expect(slider.isCompact && frame.width >= 40 && frame.maxX < 210, "\(frame)")
        }
        try picture("MODULATION_PICTURE", of: window)
        // The top one: its ends move together.
        let slider = try #require(views(RangeNSSlider.self, in: content).min { $0.convert(CGPoint.zero, to: nil).y > $1.convert(CGPoint.zero, to: nil).y }), y = slider.bounds.midY
        NSApp.postEvent(mouse(.leftMouseDragged, CGPoint(x: 3 + 18, y: y), in: slider), atStart: false)
        NSApp.postEvent(mouse(.leftMouseUp, CGPoint(x: 3 + 18, y: y), in: slider), atStart: false)
        slider.mouseDown(with: mouse(.leftMouseDown, CGPoint(x: 3, y: y), in: slider))
        let first = sampler.track.modulations[0].range
        #expect(abs(first.low - 0.2) < 0.011 && abs(first.high - 0.8) < 0.011)
        #expect(sampler.undo() && sampler.track.modulations[0].range == SamplerLFO.Range())
        // The keys still play.
        #expect(sampler.pressKey(0, isRepeat: false) && sampler.pressedNotes == [60])
        sampler.releaseKey(0)
        // Folded, nothing moves either.
        sampler.isLineShown = false
        try await Task.sleep(for: .milliseconds(200))
        let folded = sampler.viewport.waveform!.frame.size
        try picture("MODULATION_FOLDED_PICTURE", of: window)
        sampler.isModulationShown = false
        try await wait { !views(PianoNSView.self, in: content).isEmpty }
        try await Task.sleep(for: .milliseconds(200))
        #expect(sampler.viewport.waveform!.frame.size == folded)
        #expect(NSHostingView(rootView: SamplerKeyboard(sampler: sampler)).fittingSize.width <= 200, "nothing goes past the piano")
        try picture("MODULATION_PIANO_PICTURE", of: window)
        sampler.isLineShown = true
        sampler.isModulationShown = true
        sampler.selection = SamplerRenderer.master
        try await Task.sleep(for: .milliseconds(200))
        try picture("MODULATION_MASTER_PICTURE", of: window)
    }

    /// Every control on screen is wired by a click on it, once; then the plugins', by turning them. On the real output, silently.
    @Test func lfosAreWired() async throws {
        let scratch = try Scratch()
        let model = try await model(scratch, files: 1, seconds: 4, level: 0.4), sampler = model.sampler
        let volume = model.volume
        defer { model.volume = volume }
        model.volume = 0
        try await select(1, in: model)
        model.sendToSampler()
        try await wait { sampler.tracks[0].sample != nil }
        sampler.track.region.isLooping = true
        // Its settings are there too: wiring it would show them.
        sampler.track.grain.isOn = true
        sampler.track.region.setFadeIn(9600)
        // Its lines are wider than its waveform.
        sampler.layout.set(.former)
        let window = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 860), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SamplerView(model: model))
        window.orderBack(nil)
        defer { window.close() }
        let content = try #require(window.contentView)
        try await wait { (sampler.viewport.waveform?.bounds.width ?? 0) > 100 }
        // Not without an LFO.
        sampler.startWiring()
        #expect(!sampler.isWiring)
        let height = sampler.viewport.waveform!.bounds.height
        sampler.shownSource = .lfo(0)
        try await wait { sampler.viewport.lfo?.window != nil && !views(RangeNSSlider.self, in: content).isEmpty }
        // Nothing around it moves.
        try await Task.sleep(for: .milliseconds(100))
        #expect(sampler.viewport.waveform!.bounds.height == height && sampler.viewport.lfo!.bounds.width > sampler.viewport.waveform!.bounds.width)
        var spots: [SamplerWireSpotNSView] { views(SamplerWireSpotNSView.self, in: content) }
        sampler.startWiring()
        try await wait { spots.count > 30 }
        try await Task.sleep(for: .milliseconds(200))
        try picture("WIRING_PICTURE", of: window)
        // In front of their controls: the click is theirs.
        let count = spots.count
        for spot in spots { #expect(content.hitTest(content.superview!.convert(CGPoint(x: spot.bounds.midX, y: spot.bounds.midY), from: spot)) === spot) }
        for index in 0..<count {
            sampler.startWiring()
            try await wait { spots.count == count }
            let spot = spots[index]
            spot.mouseDown(with: mouse(.leftMouseDown, CGPoint(x: spot.bounds.midX, y: spot.bounds.midY), in: spot))
            #expect(!sampler.isWiring)
            try await wait { spots.isEmpty }
        }
        // S, on the waveform.
        sampler.startWiring()
        let waveform = sampler.viewport.waveform!
        waveform.mouseDown(with: mouse(.leftMouseDown, CGPoint(x: 8, y: 18 + (waveform.bounds.height - 18) / 2), in: waveform))
        #expect(!sampler.isWiring && sampler.track.region.start == 0)
        // LFO2's rate, by its tab.
        let own = SamplerParameter.allCases.filter { ![.end, .fadeIn, .fadeOut].contains($0) && $0.placeInLFO == nil }.map { SamplerTarget.parameter($0, strip: 0) } + [.lfo(1, .lfoRate, strip: 0)]
        let others = (1...8).flatMap { strip in [SamplerParameter.volume, .pan, .mute, .solo].filter { $0 != .solo || strip < 8 }.map { SamplerTarget.parameter($0, strip: strip) } }
        #expect(Set(sampler.track.targets(of: .lfo(0))) == Set(own + others) && sampler.track.targets(of: .lfo(0)).count == own.count + others.count)
        // Each is a step.
        #expect(sampler.undo() && !sampler.track.targets(of: .lfo(0)).contains(.parameter(.start, strip: 0)))
        sampler.clearLFO(0)

        // A plugin's, as its own window changes it, on the master.
        let lowpass = EffectPlugin(kind: .audioUnit(type: kAudioUnitType_Effect, subtype: 0x6C70_6173, manufacturer: 0x6170_706C), name: "AULowpass", manufacturer: "Apple")
        let slot = try await sampler.player.effects[SamplerRenderer.master].add(lowpass), effect = try #require(slot.processor as? AudioUnitEffect)
        #expect(slot.parameters.map(\.id) == [UInt64(kLowPassParam_CutoffFrequency), UInt64(kLowPassParam_Resonance)] && slot.parameters[0].travel.isLogarithmic && slot.parameters[0].travel.low == 10)
        func turn(_ value: Float) {
            var parameter = AudioUnitParameter(mAudioUnit: effect.unit.audioUnit, mParameterID: kLowPassParam_CutoffFrequency, mScope: kAudioUnitScope_Global, mElement: 0)
            AUParameterSet(nil, nil, &parameter, value, 0)
        }
        turn(5000)
        try await Task.sleep(for: .milliseconds(100))
        #expect(sampler.track.targets(of: .lfo(0)).isEmpty)
        sampler.startWiring()
        turn(6000)
        try await wait { !sampler.isWiring }
        let cutoff = SamplerTarget.plugin(slot: slot.id, strip: SamplerRenderer.master, parameter: slot.parameters[0].id)
        #expect(sampler.track.targets(of: .lfo(0)) == [cutoff] && sampler.title(of: cutoff) == "AULowpass: \(slot.parameters[0].name)")
        var set: Float { var value: Float = 0; AudioUnitGetParameter(effect.unit.audioUnit, kLowPassParam_CutoffFrequency, kAudioUnitScope_Global, 0, &value); return value }
        sampler.track.lfos[0].range.moveHigh(to: 0.5)
        #expect(set == 6000)
        sampler.togglePlayback()
        try await wait { set < 100 }
        try await wait { set > 100 }
        // Unwired, it's back where it was.
        sampler.toggle(cutoff)
        try await wait { set == 6000 }
        sampler.togglePlayback()

        sampler.toggle(cutoff)
        sampler.toggle(.parameter(.semitones, strip: 0))
        sampler.toggle(.parameter(.pan, strip: SamplerRenderer.master))
        sampler.track.lfos[0].shape = .bounce
        sampler.track.lfos[0].rate = 1.5
        sampler.track.toggle(.parameter(.lowPass, strip: 0), of: .lfo(1))
        sampler.track.lfos[1].shape = .drift
        try await Task.sleep(for: .milliseconds(300))
        try picture("LFO_PICTURE", of: window)
        sampler.shownSource = .lfo(1)
        try await Task.sleep(for: .milliseconds(300))
        try picture("LFO2_PICTURE", of: window)
        // The range by its two hands, then between them; each drag is a step.
        let slider = try #require(views(RangeNSSlider.self, in: content).first)
        func drag(_ from: CGFloat, to: CGFloat, _ flags: NSEvent.ModifierFlags = []) {
            let y = slider.bounds.midY
            NSApp.postEvent(mouse(.leftMouseDragged, CGPoint(x: to, y: y), in: slider), atStart: false)
            NSApp.postEvent(mouse(.leftMouseUp, CGPoint(x: to, y: y), in: slider), atStart: false)
            slider.mouseDown(with: mouse(.leftMouseDown, CGPoint(x: from, y: y), in: slider, flags))
        }
        let travel = FaderDrawing.rangeTravel(in: slider.bounds)
        // Linked, unless ⌘ is held.
        drag(10, to: 10 + travel / 4)
        #expect(abs(sampler.track.lfos[1].low - 0.25) < 0.011 && abs(sampler.track.lfos[1].high - 0.75) < 0.011)
        #expect(sampler.undo())
        try await wait { slider.range == SamplerLFO.Range() }
        drag(slider.bounds.maxX - 10, to: slider.bounds.maxX - 10 - travel)
        #expect(abs(sampler.track.lfos[1].low - 0.5) < 0.011 && sampler.track.lfos[1].high == sampler.track.lfos[1].low)
        #expect(sampler.undo())
        try await wait { slider.range == SamplerLFO.Range() }
        drag(10, to: 10 + travel / 4, .command)
        #expect(abs(sampler.track.lfos[1].low - 0.25) < 0.011 && sampler.track.lfos[1].high == 1)
        try await wait { slider.range == sampler.track.lfos[1].range }
        drag(slider.bounds.maxX - 10, to: slider.bounds.maxX - 10 - travel / 4, .command)
        #expect(abs(sampler.track.lfos[1].high - 0.75) < 0.011)
        try await wait { slider.range == sampler.track.lfos[1].range }
        // ⇧, from a hand too: both.
        drag(10 + travel / 4, to: 10 + travel / 4 + travel / 10, .shift)
        #expect(abs(sampler.track.lfos[1].low - 0.35) < 0.021 && abs(sampler.track.lfos[1].high - 0.85) < 0.021)
        #expect(sampler.undo())
        try await wait { slider.range == sampler.track.lfos[1].range }
        drag(slider.bounds.midX, to: slider.bounds.maxX + 200)
        #expect(sampler.track.lfos[1].high == 1 && abs(sampler.track.lfos[1].low - 0.5) < 0.021)
        #expect(sampler.undo() && sampler.undo() && sampler.undo() && sampler.track.lfos[1].low == 0 && sampler.track.lfos[1].high == 1)
        // More of them, up to 8; one taken out leaves the others as they are, and nothing that was about it.
        sampler.addLFO()
        #expect(sampler.shownSource == .lfo(2) && sampler.addedLFOs == [0, 1, 2])
        sampler.toggle(.lfo(2, .lfoRate, strip: 0))
        #expect(sampler.track.targets(of: .lfo(2)).isEmpty, "itself")
        for _ in 0..<8 { sampler.addLFO() }
        #expect(sampler.addedLFOs == Array(0..<8) && sampler.shownSource == .lfo(7) && !sampler.canAddLFO)
        sampler.toggle(.lfo(2, .lfoLow, strip: 0))
        sampler.toggle(.parameter(.highPass, strip: 0))
        #expect(sampler.title(of: .lfo(2, .lfoLow, strip: 0)) == "LFO3 Range Low" && sampler.sources(moving: .parameter(.highPass, strip: 0)) == [.lfo(7)])
        try await Task.sleep(for: .milliseconds(300))
        try picture("LFO8_PICTURE", of: window)
        sampler.removeLFO(2)
        #expect(sampler.addedLFOs == [0, 1, 3, 4, 5, 6, 7] && sampler.shownSource == .lfo(7) && sampler.track.targets(of: .lfo(7)) == [.parameter(.highPass, strip: 0)])
        #expect(sampler.undo() && sampler.addedLFOs == Array(0..<8) && sampler.track.targets(of: .lfo(7)).count == 2)
        sampler.removeLFO(7)
        #expect(sampler.shownSource == .lfo(6))
        sampler.removeLFO(1)
        #expect(sampler.addedLFOs == Array(0..<7), "the first two stay")
        // The ENVs too; what's wired to an LFO that is taken out goes.
        sampler.addENV()
        #expect(sampler.addedENVs == [0, 1, 2] && sampler.shownSource == .env(2))
        sampler.toggle(.lfo(6, .lfoRate, strip: 0))
        sampler.toggle(.parameter(.pan, strip: 3))
        #expect(sampler.sources(moving: .lfo(6, .lfoRate, strip: 0)) == [.env(2)] && sampler.title(of: .lfo(6, .lfoRate, strip: 0)) == "LFO7 Rate")
        sampler.track.envs[2].line = Envelope([Envelope.Point(frame: 0, height: -0.8), Envelope.Point(frame: 60_000, height: 0.8), Envelope.Point(frame: 150_000, height: -0.4)])
        sampler.track.envs[2].line.bend(0, through: -0.4, at: 40_000)
        sampler.track.envs[2].line.bend(1, through: -0.2, at: 90_000)
        try await wait { sampler.viewport.line?.window != nil }
        #expect(sampler.viewport.waveform!.bounds.height == height)
        try await Task.sleep(for: .milliseconds(300))
        try picture("ENV_PICTURE", of: window)
        sampler.removeLFO(6)
        #expect(sampler.track.targets(of: .env(2)) == [.parameter(.pan, strip: 3)])
        sampler.removeENV(2)
        #expect(sampler.addedENVs == [0, 1] && sampler.shownSource == .env(1) && sampler.undo() && sampler.track.targets(of: .env(2)).count == 1)
        while sampler.canAddENV { sampler.addENV() }
        window.setContentSize(window.contentMinSize.width > 100 ? window.contentMinSize : CGSize(width: 900, height: 860))
        try await Task.sleep(for: .milliseconds(300))
        try picture("TABS_PICTURE", of: window)
        window.setContentSize(CGSize(width: 1180, height: 860))
        // The plugin taken out, its chip goes; another line or track ends the wiring.
        sampler.player.effects[SamplerRenderer.master].removeAll()
        #expect(sampler.targets(of: .lfo(0)).count == 2)
        sampler.startWiring()
        sampler.shownLine = .pan
        #expect(!sampler.isWiring && sampler.shownSource == nil)
        try picture("LINES_PICTURE", of: window)
    }

    /// A view and what it was told, frame by frame, as an LFO goes at a given rate.
    private func motions(_ shape: SamplerLFOShape, rate: Double, to lastRate: Double? = nil, moving parameter: SamplerParameter = .volume, seconds: Double = 2) -> [ControlMotion?] {
        let trace = SamplerLFOTrace(), motion = SamplerMotion(trace: trace), view = NSView()
        trace.prepare(sampleRate: 48000)
        var track = SamplerTrack(id: 0)
        track.content = .ready(try! sample([[0, 0]]))
        // The mixer's in any strip, the others of its own track.
        let target = SamplerTarget.parameter(parameter, strip: parameter.isOfStrip ? 3 : 0)
        track.toggle(target, of: .lfo(0))
        motion.setTracks([track])
        var shown: ControlMotion?, result: [ControlMotion?] = []
        motion.follow(target, by: view) { shown = $0 }
        var step = 0, phase = 0.0
        for frame in 0..<Int(seconds * 60) {
            // The audio comes in blocks of 512, the picture every sixtieth.
            while Double(step) * trace.interval < Double((frame * 800 / 512 + 1) * 512) / 48000 {
                trace.write(Float(shape.level(at: phase, seed: 0)), at: SamplerLFOTrace.place(0, ofTrack: 0, isFree: false))
                trace.next()
                step += 1
                // Its knob turned evenly from one to the other.
                phase += trace.interval * rate * pow((lastRate ?? rate) / rate, Double(step) * trace.interval / seconds)
            }
            motion.tick(at: Double(frame) / 60, isMoving: true)
            result.append(shown)
        }
        // Then back to its own setting, in a quarter of a second.
        motion.tick(at: seconds, isMoving: false)
        #expect(!motion.isSettled && shown?.rest == 0)
        motion.tick(at: seconds + 0.1, isMoving: false)
        #expect(shown!.rest > 0.3 && shown!.rest < 1)
        motion.tick(at: seconds + 0.3, isMoving: false)
        #expect(motion.isSettled && shown == nil)
        return result
    }

    /// The setting of a plugin is shown in its window, while it's open: where it is, or the middle of the blur.
    @Test func pluginWindowsAreShown() throws {
        let trace = SamplerLFOTrace(), motion = SamplerMotion(trace: trace), target = SamplerTarget.plugin(slot: UUID(), strip: 0, parameter: 7)
        trace.prepare(sampleRate: 48000)
        var track = SamplerTrack(id: 0), isOpen = true, shown: [Double] = []
        track.content = .ready(try sample([[0, 0]]))
        track.toggle(target, of: .lfo(0))
        motion.setTracks([track])
        motion.pluginWindow = { $0 == target && isOpen ? { shown.append($0) } : nil }
        for step in 0..<200 {
            trace.write(0.25, at: SamplerLFOTrace.place(0, ofTrack: 0, isFree: false))
            trace.next()
            if step % 10 == 0 { motion.tick(at: Double(step) * trace.interval, isMoving: true) }
        }
        #expect(shown.count > 4 && shown.allSatisfy { abs($0 - 0.25) < 0.001 })
        let count = shown.count
        isOpen = false
        motion.tick(at: 0.3, isMoving: true)
        motion.tick(at: 0.32, isMoving: true)
        #expect(shown.count == count)
    }

    /// Slow: one sharp place, that of the LFO. Fast: the same blur from one picture to the next. A square: both ends.
    @Test func motionIsSharpThenBlurred() throws {
        let slow = motions(.triangle, rate: 0.25).compactMap(\.self).dropFirst(10)
        #expect(slow.count > 100 && slow.allSatisfy { $0.places.count == 1 })
        let steps = zip(slow, slow.dropFirst()).map { $1.mean - $0.mean }
        // Half a cycle in two seconds: all the way, evenly.
        #expect(steps.allSatisfy { $0 > 0.003 && $0 < 0.015 } && slow.last!.mean > 0.93)
        for rate in [12.0, 20, 50] {
            let fast = motions(.sine, rate: rate).compactMap(\.self).dropFirst(60)
            func covered(_ motion: ControlMotion) -> CGFloat { motion.places.last!.position - motion.places.first!.position }
            #expect(fast.allSatisfy { abs($0.places.reduce(0) { $0 + $1.weight } - 1) < 0.03 && covered($0) > 0.9 }, "\(rate)")
            let means = fast.map(\.mean)
            #expect(means.max()! - means.min()! < 0.04, "\(rate): \(means.min()!) to \(means.max()!)")
        }
        let square = motions(.square, rate: 20).compactMap(\.self).dropFirst(60)
        #expect(square.allSatisfy { motion in motion.places.allSatisfy { $0.position < 0.03 || $0.position > 0.97 } && abs(motion.mean - 0.5) < 0.06 })
        // By steps, as it's taken.
        let semitones = motions(.saw, rate: 0.5, moving: .octave).compactMap(\.self).flatMap(\.places)
        let count = SamplerTuning.octaves.upperBound - SamplerTuning.octaves.lowerBound
        #expect(semitones.contains { abs($0.position * count - ($0.position * count).rounded()) < 0.001 })
    }

    /// A fast LFO whose rate is being turned, up or down: a blur all along, which doesn't jump from one picture to the next.
    @Test func motionStaysABlurWhileTheRateIsTurned() {
        for (from, to) in [(12.0, 50.0), (50, 12), (20, 25)] {
            let shown = motions(.sine, rate: from, to: to).compactMap(\.self).dropFirst(60)
            func ends(_ motion: ControlMotion) -> [CGFloat] { [motion.places.first!.position, motion.mean, motion.places.last!.position] }
            let jumps = zip(shown, shown.dropFirst()).map { zip(ends($0), ends($1)).map { abs($0 - $1) }.max()! }
            #expect(shown.count > 50 && shown.allSatisfy { $0.places.count > 10 }, "\(from) to \(to)")
            #expect(jumps.max()! < 0.05, "\(from) to \(to): \(jumps.max()!)")
        }
    }

    /// Turning the rate or moving the range is only told to what shows them: the whole window made again at each step would make what the LFOs
    /// move stutter.
    @Test func lfoSettingsAreToldApart() throws {
        let sampler = SamplerModel(routing: OutputRouting(), defaults: nil)
        final class Told: @unchecked Sendable { var names: Set<String> = [] }
        func told(_ change: () -> Void) -> Set<String> {
            let told = Told()
            withObservationTracking { _ = sampler.tracks } onChange: { told.names.insert("tracks") }
            withObservationTracking { _ = sampler.lfoRate(0) } onChange: { told.names.insert("rate") }
            withObservationTracking { _ = sampler.range(of: .lfo(0)) } onChange: { told.names.insert("range") }
            withObservationTracking { _ = sampler.lfo(0) } onChange: { told.names.insert("lfo") }
            change()
            return told.names
        }
        let all: Set = ["tracks", "rate", "range", "lfo"]
        // With what it moves.
        sampler.edit(0) { $0.toggle(.parameter(.pan, strip: 0), of: .lfo(0)) }
        sampler.edit(0) { $0.toggle(.parameter(.pan, strip: 0), of: .env(0)) }
        #expect(told { sampler.track.lfos[0].rate = 3 } == all, "\"Clear\" comes")
        #expect(told { sampler.track.lfos[0].rate = 4 } == ["rate", "lfo"])
        #expect(told { sampler.track.lfos[0].range.moveLow(to: 0.3) } == ["range", "lfo"])
        #expect(told { sampler.setRange(sampler.range(of: .lfo(0)), of: .lfo(0)) } == [], "its row follows, without a word to the others")
        var range = sampler.range(of: .lfo(0))
        range.moveHigh(to: 0.9)
        #expect(told { sampler.setRange(range, of: .lfo(0)) } == ["range", "lfo"] && sampler.track.modulations[0].range == range)
        range.moveHigh(to: 0.8)
        sampler.setRange(range, of: .env(0))
        range.moveHigh(to: 0.7)
        #expect(told { sampler.setRange(range, of: .env(0)) } == ["range", "lfo"] && sampler.track.modulations[1].range == range)
        #expect(told { sampler.track.lfos[0].rate = 4 } == [], "the same")
        #expect(told { sampler.track.lfos[0].shape = .sine } == all)
        #expect(told { sampler.track.gain = 3 } == all)
        #expect(told { _ = sampler.undo() } == all)
        #expect(sampler.lfoRate(0) == 4 && sampler.range(of: .lfo(0)).low == 0.3 && sampler.track.lfos[0].rate == 4)
    }

    /// The controls that are wired move on screen while it's heard, and go back to where they're set. On the real output, silently.
    @Test func wiredControlsMove() async throws {
        var last = CACurrentMediaTime()
        let scratch = try Scratch()
        let model = try await model(scratch, files: 1, seconds: 4, level: 0.4), sampler = model.sampler
        let volume = model.volume
        defer { model.volume = volume }
        model.volume = 0
        try await select(1, in: model)
        model.sendToSampler()
        try await wait { sampler.tracks[0].sample != nil }
        sampler.track.region.isLooping = true
        sampler.track.region.setFadeIn(9600)
        let window = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 860), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SamplerView(model: model))
        window.orderBack(nil)
        defer { window.close() }
        let content = try #require(window.contentView)
        try await wait { (sampler.viewport.waveform?.bounds.width ?? 0) > 100 }
        var followers: [any MotionFollower] { views(NSView.self, in: content).flatMap { [$0] + $0.subviews.flatMap(all) }.compactMap { $0 as? any MotionFollower } }
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        /// The display link of a window that is covered may not run: its frames are asked for here.
        func frames(_ count: Int) async throws {
            for _ in 0..<count {
                let time = CACurrentMediaTime()
                sampler.player.idle(time - last)
                last = time
                sampler.motion.tick(at: time, isMoving: sampler.player.isSounding || sampler.motion.movesWithoutNotes)
                CATransaction.flush()
                try await Task.sleep(for: .milliseconds(10))
            }
        }
        func wait(until condition: () -> Bool, at location: SourceLocation = #_sourceLocation) async throws {
            for _ in 0..<300 where !condition() { try await frames(1) }
            try #require(condition(), sourceLocation: location)
        }
        sampler.shownSource = .lfo(0)
        sampler.addLFO()
        sampler.shownSource = .lfo(0)
        for parameter in [SamplerParameter.semitones, .start, .loopEnd, .gain, .pan, .mute, .ampLine, .attack] { sampler.toggle(.parameter(parameter, strip: 0)) }
        for strip in 1..<9 { sampler.toggle(.parameter(.volume, strip: strip)) }
        sampler.track.lfos[0].shape = .sine
        sampler.track.lfos[1].shape = .triangle
        sampler.shownSource = .lfo(1)
        for parameter in [SamplerParameter.end, .fadeIn, .loopStart, .cents] { sampler.toggle(.parameter(parameter, strip: 0)) }
        for (name, rate) in [("SLOW", 0.4), ("FAST", 15.0)] {
            sampler.track.lfos[0].rate = rate
            sampler.track.lfos[1].rate = rate
            sampler.track.lfos[1].range.moveLow(to: 0.6)
            // Without a note, then with one.
            try await wait { followers.count { $0.motion != nil } > 12 }
            #expect(!sampler.player.isSounding)
            sampler.togglePlayback()
            // The blur settles.
            try await frames(60)
            let places = followers.compactMap { $0.motion?.places.count }
            let state = "\(name): \(places), \(sampler.player.isSounding), \(sampler.player.hasNotes), \(sampler.pressedNotes)"
            #expect(places.count > 12, "\(state)")
            #expect(name == "SLOW" ? places.allSatisfy { $0 == 1 } : (places.max() ?? 0) > 10, "\(state)")
            try picture("MOTION_\(name)_PICTURE", of: window)
            let own = sampler.track.region
            sampler.togglePlayback()
            try await wait { !sampler.player.isSounding }
            try await frames(30)
            #expect(followers.count { $0.motion != nil } > 12 && sampler.track.region == own, "still, and only on screen")
        }
        // Unwired, all go back.
        let wired = (sampler.track.lfos, sampler.track.modulations)
        sampler.clearLFO(0)
        sampler.clearLFO(1)
        #expect(!sampler.motion.movesWithoutNotes)
        try await wait { followers.allSatisfy { $0.motion == nil } && sampler.motion.isSettled }
        // An ENV: only while a note plays.
        sampler.shownSource = .env(0)
        sampler.toggle(.parameter(.volume, strip: 2))
        sampler.track.envs[0].line = Envelope([Envelope.Point(frame: 0, height: 1), Envelope.Point(frame: 192_000, height: -1)])
        try await frames(30)
        #expect(followers.allSatisfy { $0.motion == nil })
        sampler.togglePlayback()
        try await wait { followers.contains { $0.motion != nil } }
        try await frames(20)
        #expect(followers.count { $0.motion != nil } == 1)
        sampler.togglePlayback()
        try await wait { followers.allSatisfy { $0.motion == nil } && sampler.motion.isSettled }
        sampler.edit(0) { ($0.lfos, $0.modulations) = wired }
        sampler.shownLine = .amp
        sampler.togglePlayback()
        try await wait { views(SamplerLineNSView.self, in: content).first?.motion != nil }
        try await frames(40)
        try picture("MOTION_LINE_PICTURE", of: window)
        sampler.togglePlayback()
    }

    /// The window follows an LFO as soon as it's wired, by itself, without a note: nothing here runs its frames. Before the first note, then
    /// while the engine waits after one, then once more.
    @Test func motionStartsWithTheWiring() async throws {
        let scratch = try Scratch()
        let model = try await model(scratch, files: 1, seconds: 2), sampler = model.sampler
        try await select(1, in: model)
        model.sendToSampler()
        try await wait { sampler.tracks[0].sample != nil }
        let window = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 860), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SamplerView(model: model))
        window.orderFrontRegardless()
        defer { window.close() }
        let content = try #require(window.contentView)
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        func places() -> [CGFloat] { all(content).compactMap { ($0 as? any MotionFollower)?.motion?.mean } }
        try await wait { (sampler.viewport.waveform?.bounds.width ?? 0) > 100 }
        let waveform = try #require(sampler.viewport.waveform)
        for (index, parameter) in [SamplerParameter.volume, .semitones, .gain, .pan].enumerated() {
            sampler.shownSource = .lfo(0)
            try await wait { !waveform.isFollowing }
            sampler.startWiring()
            try await Task.sleep(for: .milliseconds(100))
            // A click on the control.
            let spots = views(SamplerWireSpotNSView.self, in: content)
            #expect(spots.count > 20)
            sampler.wire(.parameter(parameter, strip: 0))
            try await Task.sleep(for: .milliseconds(200))
            let first = places()
            try await Task.sleep(for: .milliseconds(300))
            let next = places()
            #expect(waveform.isFollowing && !first.isEmpty && next != first && !sampler.player.isSounding, "\(parameter): \(first), \(next), \(sampler.pressedNotes)")
            sampler.clearLFO(0)
            guard index == 1 else { continue }
            sampler.togglePlayback()
            try await Task.sleep(for: .milliseconds(200))
            sampler.togglePlayback()
            try await wait { !sampler.player.isSounding }
        }
    }

    /// The settings of a real VST3 plugin, asked for with its path: moved, heard, and back.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["VST3_PLUGIN"] != nil)) func movesAVST3() throws {
        let effect = try VST3Effect(path: ProcessInfo.processInfo.environment["VST3_PLUGIN"]!, classID: nil)
        defer { effect.close() }
        try effect.prepare(sampleRate: 48000, channels: 2, offline: false)
        let parameters = effect.parameters
        print("VST3:", parameters.count, parameters.prefix(12).map(\.name))
        func level() -> Float {
            let sides = UnsafeMutablePointer<UnsafeMutablePointer<Float>>.allocate(capacity: 2)
            for side in 0..<2 { sides[side] = .allocate(capacity: 512) }
            defer { (0..<2).forEach { sides[$0].deallocate() }; sides.deallocate() }
            var peak: Float = 0
            for block in 0..<100 {
                for frame in 0..<512 { sides[0][frame] = 0.25 * Float(sin(0.05 * Double(block * 512 + frame))); sides[1][frame] = sides[0][frame] }
                if let moved { effect.moveParameter(moved.0, to: moved.1) }
                effect.process(sides, count: 2, frames: 512)
                if block > 50 { for frame in 0..<512 { peak = max(peak, abs(sides[0][frame])) } }
            }
            return peak
        }
        var moved: (UInt64, Double)?
        let plain = level(), name = ProcessInfo.processInfo.environment["VST3_PARAMETER"] ?? "Output Level"
        let parameter = try #require(parameters.first { $0.name.localizedStandardContains(name) }), before = try #require(effect.value(of: parameter.id))
        moved = (parameter.id, 0)
        let low = level()
        moved = nil
        effect.setValue(before, of: parameter.id)
        let back = level()
        // Only in its window.
        effect.showValue(0.123, of: parameter.id)
        #expect(abs(try #require(effect.value(of: parameter.id)) - 0.123) < 0.01 && abs(level() - plain) < 0.01)
        print("VST3:", parameter.name, before, plain, low, back)
        #expect(low < plain / 2 && abs(back - plain) < 0.01)
    }

    /// L C R and the recorders' tracks: the first and the third. Otherwise, where the left and right are.
    @Test func mainWindowMeterChannels() {
        #expect(MainLevelMeter.sides(channels: 3, layout: .lcr) == [0, 1].map { ChannelFormat.lcr.speakers.firstIndex(of: $0 == 0 ? .left : .right)! })
        #expect(MainLevelMeter.sides(channels: 3, layout: .lcr) == [0, 2] && MainLevelMeter.sides(channels: 6, layout: .surround51) == [0, 1])
        #expect(ChannelFormat.surround51.filmOrder.firstIndex(of: 1) == 2)
        #expect(MainLevelMeter.sides(channels: 8, layout: nil) == [0, 2] && MainLevelMeter.sides(channels: 3, layout: nil) == [0, 2])
        #expect(MainLevelMeter.sides(channels: 2, layout: .stereo) == [0, 1] && MainLevelMeter.sides(channels: 1, layout: .mono) == [0, 1])
    }

    private func mouse(_ type: NSEvent.EventType, _ point: CGPoint, in view: NSView, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil), modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                           windowNumber: view.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    /// The whole window: the handles of the waveform, the piano, and the keys.
    @Test func windowEditsAndPlays() async throws {
        let scratch = try Scratch()
        let model = try await model(scratch, files: 2, seconds: 4, level: 0.4), sampler = model.sampler
        // Seen, not heard.
        let volume = model.volume
        defer { model.volume = volume }
        model.volume = 0
        try await select(2, in: model)
        model.sendToSampler()
        try await wait { sampler.tracks.prefix(2).allSatisfy { $0.sample != nil } }
        // Its lines are wider than its waveform.
        sampler.layout.set(.former)
        let window = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 860), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SamplerView(model: model))
        window.orderBack(nil)
        defer { window.close() }
        try await wait { model.window.sampler === window && (model.sampler.viewport.waveform?.bounds.width ?? 0) > 100 }
        window.layoutIfNeeded()
        let view = try #require(model.sampler.viewport.waveform), width = view.bounds.width
        let middle = 18 + (view.bounds.height - 18) / 2
        func drag(_ from: CGPoint, _ to: CGPoint, _ flags: NSEvent.ModifierFlags = []) {
            view.mouseDown(with: mouse(.leftMouseDown, from, in: view, flags))
            view.mouseDragged(with: mouse(.leftMouseDragged, to, in: view, flags))
            view.mouseUp(with: mouse(.leftMouseUp, to, in: view, flags))
        }
        // S and E by their badges, then the fades by their points.
        drag(CGPoint(x: 8, y: middle), CGPoint(x: 8 + width / 10, y: middle))
        #expect(abs(sampler.track.region.start - 19_200) < 400)
        drag(CGPoint(x: width - 8, y: middle), CGPoint(x: width - 8 - width / 10, y: middle))
        #expect(abs(sampler.track.region.end - 172_800) < 400)
        drag(CGPoint(x: width * 0.1, y: 25), CGPoint(x: width * 0.3, y: 25))
        #expect(abs(sampler.track.region.fadeIn - 38_400) < 400)
        drag(CGPoint(x: width * 0.9, y: 25), CGPoint(x: width * 0.6, y: 25))
        #expect(abs(sampler.track.region.fadeOut - 57_600) < 400)
        // ⌘ bends them, ⌥-click makes them straight again.
        drag(CGPoint(x: width * 0.2, y: middle), CGPoint(x: width * 0.2, y: 50), .command)
        #expect(sampler.track.region.fadeInCurve > 0.2 && sampler.track.region.fadeOutCurve == 0)
        drag(CGPoint(x: width * 0.75, y: middle), CGPoint(x: width * 0.75, y: view.bounds.height - 20), .command)
        #expect(sampler.track.region.fadeOutCurve < -0.2)

        func send(_ type: NSEvent.EventType, _ key: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = [], to other: NSWindow? = nil) async throws {
            NSApp.postEvent(try #require(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                                          windowNumber: (other ?? window).windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code)), atStart: false)
            try await Task.sleep(for: .milliseconds(100))
        }
        // The loop, by its badges at the bottom.
        sampler.track.region.isLooping = true
        try await wait { view.handle(at: CGPoint(x: width * 0.1 + 6, y: view.bounds.height - 8), flags: []) == .loopStart }
        let bottom = view.bounds.height - 8
        drag(CGPoint(x: width * 0.1 + 6, y: bottom), CGPoint(x: width * 0.4 + 6, y: bottom))
        drag(CGPoint(x: width * 0.9 - 6, y: bottom), CGPoint(x: width * 0.8 - 6, y: bottom))
        #expect(abs(sampler.track.region.loopStart - 76_800) < 400 && abs(sampler.track.region.loopEnd - 153_600) < 400)
        sampler.track.region.setCrossfade(9600)
        sampler.edit(0) { $0.pan = StereoPan(-0.3) }
        // The line under it, wider: a click on it adds a point, dragged at once, ⌘-click one under the mouse, ⌥-click removes one.
        sampler.isLineShown = true
        sampler.shownLine = .lowPass
        try await wait { (sampler.viewport.line?.bounds.width ?? 0) > width }
        // The tab chosen is shown at the next update.
        try await Task.sleep(for: .milliseconds(200))
        let line = try #require(sampler.viewport.line), lineHeight = line.bounds.height, lineWidth = line.bounds.width
        func click(_ point: CGPoint, to end: CGPoint? = nil, _ flags: NSEvent.ModifierFlags = []) {
            line.mouseDown(with: mouse(.leftMouseDown, point, in: line, flags))
            if let end { line.mouseDragged(with: mouse(.leftMouseDragged, end, in: line, flags)) }
            line.mouseUp(with: mouse(.leftMouseUp, end ?? point, in: line, flags))
        }
        var points: [Envelope.Point] { sampler.track.lines[.lowPass].points }
        click(CGPoint(x: lineWidth * 0.5, y: lineHeight / 2))
        #expect(points.isEmpty)
        click(CGPoint(x: lineWidth * 0.5, y: 8), to: CGPoint(x: lineWidth * 0.6, y: lineHeight / 2))
        #expect(points.count == 1 && abs(points[0].frame - 115_200) < 400 && abs(points[0].height) < 0.02)
        click(CGPoint(x: lineWidth * 0.2, y: 20), .command)
        #expect(points.count == 2 && abs(points[0].frame - 38_400) < 400 && points[0].height > 0.5)
        click(CGPoint(x: lineWidth * 0.6, y: lineHeight / 2), .option)
        #expect(points.count == 1 && points[0].frame < 40_000)
        try await send(.keyDown, "z", 6, .command)
        #expect(points.count == 2)
        try await send(.keyDown, "z", 6, [.command, .shift])
        #expect(points.count == 1)
        try await send(.keyDown, "z", 6, .command)
        click(CGPoint(x: lineWidth * 0.8, y: 14), .command)
        // On an ENV: ⌘-drag on the line bends it, ⌥-click puts it back straight, ⇧-drag moves a part of it, or all of it from off the line.
        sampler.shownSource = .env(1)
        try await wait { sampler.viewport.line !== line && sampler.viewport.line?.window != nil }
        try await Task.sleep(for: .milliseconds(200))
        let editor = try #require(sampler.viewport.line), editorHeight = editor.bounds.height
        #expect(editor.bounds.width == lineWidth)
        var envPoints: [Envelope.Point] { sampler.track.envs[1].line.points }
        func place(_ x: Double, _ height: Double) -> CGPoint { CGPoint(x: lineWidth * x, y: editorHeight / 2 - height * (editorHeight - 16) / 2) }
        func move(_ from: CGPoint, _ to: CGPoint, _ flags: NSEvent.ModifierFlags) {
            editor.mouseDown(with: mouse(.leftMouseDown, from, in: editor, flags))
            editor.mouseDragged(with: mouse(.leftMouseDragged, to, in: editor, flags))
            editor.mouseUp(with: mouse(.leftMouseUp, to, in: editor, flags))
        }
        // Without any point, ⇧ lifts it all; a click alone changes nothing.
        move(place(0.5, 0), place(0.5, 0), .shift)
        #expect(envPoints.isEmpty)
        move(place(0.5, 0), place(0.5, 0.5), .shift)
        #expect(envPoints.count == 1 && abs(envPoints[0].height - 0.5) < 0.01)
        #expect(sampler.undo() && envPoints.isEmpty)
        sampler.track.envs[1].line = Envelope([Envelope.Point(frame: 38_400, height: -0.5), Envelope.Point(frame: 115_200, height: 0.5), Envelope.Point(frame: 153_600, height: 0)])
        try await Task.sleep(for: .milliseconds(200))
        move(place(0.4, 0), place(0.4, 0.35), .command)
        #expect(envPoints.count == 3 && envPoints[0].bend < 0 && abs(sampler.track.envs[1].line.height(at: 76_800) - 0.35) < 0.02)
        move(place(0.4, 0.35), place(0.4, 0.35), .option)
        #expect(envPoints[0].bend == 0)
        move(place(0.4, 0), place(0.45, 0.2), .shift)
        #expect(abs(envPoints[0].frame - 48_000) < 400 && abs(envPoints[1].frame - 124_800) < 400 && envPoints[2].frame == 153_600)
        #expect(abs(envPoints[0].height + 0.3) < 0.01 && abs(envPoints[1].height - 0.7) < 0.01 && envPoints[2].height == 0)
        move(place(0.1, 0.8), place(0.05, 0.7), .shift)
        #expect(abs(envPoints[0].frame - 38_400) < 400 && abs(envPoints[2].frame - 144_000) < 400 && abs(envPoints[2].height + 0.1) < 0.01)
        // Off the line, ⌘ still adds a point. Each was a step.
        move(place(0.3, 0.9), place(0.3, 0.9), .command)
        #expect(envPoints.count == 4 && sampler.undo() && envPoints.count == 3 && sampler.undo() && sampler.undo() && envPoints[0].frame == 38_400 && envPoints[0].bend == 0)
        #expect(sampler.undo() && envPoints[0].bend < 0)
        sampler.shownLine = .lowPass
        sampler.track.lines[.amp] = Envelope([Envelope.Point(frame: 90_000, height: 0), Envelope.Point(frame: 120_000, height: -0.5)])
        // Zoomed, they stay together.
        sampler.viewport.zoom(by: 4)
        #expect(sampler.viewport.framesPerPoint < 48_000 * 4 / Double(width) / 3.9)
        sampler.viewport.zoom(by: 0.1)
        // ← and → go from track to track, to the master, and stop there.
        try await send(.keyDown, "\u{F703}", 124)
        #expect(sampler.selection == 1)
        try await send(.keyDown, "\u{F702}", 123)
        try await send(.keyDown, "\u{F702}", 123)
        #expect(sampler.selection == 0)
        try await send(.keyDown, "q", 0)
        try await send(.keyDown, "d", 2)
        #expect(sampler.pressedNotes == [60, 64])
        sampler.edit(1) { $0.isMuted = true }
        try await Task.sleep(for: .milliseconds(900))
        if let path = ProcessInfo.processInfo.environment["SAMPLER_PICTURE"] {
            let content = try #require(window.contentView), picture = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
            content.cacheDisplay(in: content.bounds, to: picture)
            try picture.representation(using: .png, properties: [:])?.write(to: URL(filePath: path))
        }
        try await send(.keyUp, "q", 0)
        try await send(.keyUp, "d", 2)
        #expect(sampler.pressedNotes.isEmpty)
        try await wait { !sampler.player.isSounding }
        if let path = ProcessInfo.processInfo.environment["MASTER_PICTURE"] {
            sampler.selection = SamplerRenderer.master
            try await Task.sleep(for: .milliseconds(300))
            let content = try #require(window.contentView), picture = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
            content.cacheDisplay(in: content.bounds, to: picture)
            try picture.representation(using: .png, properties: [:])?.write(to: URL(filePath: path))
            sampler.selection = 0
        }
        // Space, to the end of the sound.
        try await send(.keyDown, " ", 49)
        #expect(sampler.pressedNotes == [60] && sampler.player.isSounding)
        try await send(.keyDown, " ", 49)
        #expect(sampler.pressedNotes.isEmpty)
        drag(CGPoint(x: width * 0.2, y: middle), CGPoint(x: width * 0.2, y: middle), .option)
        #expect(sampler.track.region.fadeInCurve == 0)
        // From the window of one of its plugins, the notes play too; its other keys are its own.
        let lowpass = EffectPlugin(kind: .audioUnit(type: kAudioUnitType_Effect, subtype: 0x6C70_6173, manufacturer: 0x6170_706C), name: "AULowpass", manufacturer: "Apple")
        let slot = try await sampler.effects.add(lowpass)
        let plugins = { NSApp.windows.filter { ($0.delegate as? EffectWindow)?.slot === slot } }
        slot.showWindow()
        try await wait { !plugins().isEmpty }
        let plugin = plugins()[0]
        try await send(.keyDown, "q", 0, to: plugin)
        #expect(sampler.pressedNotes == [60])
        try await send(.keyUp, "q", 0, to: plugin)
        #expect(sampler.pressedNotes.isEmpty)
        try await send(.keyDown, "\u{F703}", 124, to: plugin)
        #expect(sampler.selection == 0)
        sampler.effects.removeAll()
        // Folded, the waveform takes the room.
        let height = view.bounds.height
        sampler.isMixerShown = false
        sampler.isLineShown = false
        try await wait { view.bounds.height > height + 250 }
        if let path = ProcessInfo.processInfo.environment["FOLDED_PICTURE"] {
            let content = try #require(window.contentView), picture = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
            content.cacheDisplay(in: content.bounds, to: picture)
            try picture.representation(using: .png, properties: [:])?.write(to: URL(filePath: path))
        }
        // While something is typed, as in the search of "+ FX", the letters are only letters: neither the zoom nor the piano.
        let field = NSTextField(frame: NSRect(x: 10, y: 10, width: 100, height: 22)), zoom = sampler.viewport.framesPerPoint
        window.contentView!.addSubview(field)
        #expect(window.makeFirstResponder(field))
        for (key, code) in [("r", 15), ("t", 17), ("q", 0)] as [(String, UInt16)] { try await send(.keyDown, key, code) }
        try await send(.keyDown, "T", 17, .shift)
        #expect(sampler.viewport.framesPerPoint == zoom && sampler.pressedNotes.isEmpty)
        window.makeFirstResponder(nil)
        field.removeFromSuperview()
        try await send(.keyDown, "T", 17, .shift)
        #expect(sampler.viewport.framesPerPoint < zoom)
        // ⌘Q does nothing: the tests would end here.
        try await send(.keyDown, "q", 12, .command)
        #expect(window.isVisible)
        // Esc closes it.
        try await send(.keyDown, "\u{1B}", 53)
        try await wait { !window.isVisible }
    }

    /// With the sampler's button too, the bar above the waveform fits in the smallest window.
    @Test func transportBarFitsInTheSmallestWindow() throws {
        let model = try AppModel(), bar = TransportBar(model: model)
        // Whatever DAW is chosen. It's never changed here: that would install its extension on this Mac.
        func width(_ target: SpotTarget) -> CGFloat { NSHostingView(rootView: MenuPickerLabel(target.title)).fittingSize.width }
        let longest = SpotTarget.allCases.map(width).max()! - width(model.spotTarget)
        let bare = NSHostingView(rootView: bar.row(isCompact: true)).fittingSize.width
        // The editor is as wide as the window, less its margins.
        #expect(bare + longest <= ContentView.minWidth - 20, "\(bare) + \(longest)")
        if let path = ProcessInfo.processInfo.environment["BAR_PICTURE"] {
            let view = NSHostingView(rootView: VStack(spacing: 10) { ForEach([920, 1100, 1300], id: \.self) { bar.frame(width: $0) } })
            view.appearance = NSAppearance(named: .darkAqua)
            view.frame = NSRect(origin: .zero, size: view.fittingSize)
            view.layoutSubtreeIfNeeded()
            let picture = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: picture)
            try picture.representation(using: .png, properties: [:])?.write(to: URL(filePath: path))
        }
    }

    /// The meter of the main window moves with the sampler, its own sound not being played, then falls.
    @Test func mainWindowMeterShowsTheSampler() async throws {
        let scratch = try Scratch()
        let model = try await model(scratch, files: 1, seconds: 3, level: 0.5), sampler = model.sampler
        let volume = model.volume
        defer { model.volume = volume }
        model.volume = 0
        try await select(1, in: model)
        model.sendToSampler()
        try await wait { sampler.tracks[0].sample != nil }
        let window = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: 80, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: MainLevelMeter(model: model))
        window.orderBack(nil)
        defer { window.close() }
        func meter(in view: NSView) -> LevelMeterNSView? { view as? LevelMeterNSView ?? view.subviews.lazy.compactMap { meter(in: $0) }.first }
        try await wait { window.contentView.flatMap(meter) != nil }
        let view = try #require(window.contentView.flatMap(meter))
        #expect(view.accessibilityValue() as? String == "-60 decibels")
        sampler.togglePlayback()
        try await wait { view.accessibilityValue() as? String == "-6 decibels" }
        #expect(!model.player.isPlaying)
        sampler.togglePlayback()
        try await wait { view.accessibilityValue() as? String == "-60 decibels" }
    }

    /// ⌃S in the main window sends without leaving it, and the Window menu has the sampler.
    @Test func shortcutAndMenu() async throws {
        let scratch = try Scratch()
        let model = try await model(scratch, files: 1)
        let window = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: 940, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ContentView(model: model))
        window.orderBack(nil)
        defer { window.close() }
        try await wait { model.window.fileTable?.numberOfRows == 1 && model.window.fileTable?.window === window }
        var opened = 0
        model.window.openSampler = { opened += 1 }
        try await select(1, in: model)
        NSApp.postEvent(try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .control, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                      context: nil, characters: "\u{13}", charactersIgnoringModifiers: "s", isARepeat: false, keyCode: 1)), atStart: false)
        try await wait { model.sampler.tracks[0].sample != nil }
        #expect(opened == 1)
        if let path = ProcessInfo.processInfo.environment["MAIN_PICTURE"] {
            let content = try #require(window.contentView), picture = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
            content.cacheDisplay(in: content.bounds, to: picture)
            try picture.representation(using: .png, properties: [:])?.write(to: URL(filePath: path))
        }
        #expect(NSApp.windowsMenu?.items.contains { $0.title == "Sampler" } == true)
        // Asks over the window before a sound is replaced.
        model.chooseSamplerTrack(0)
        try await wait { window.attachedSheet != nil }
        model.isConfirmingReplacement = false
        try await wait { window.attachedSheet == nil }
    }
}
