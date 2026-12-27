import AppKit
import AVFoundation
import simd
import SwiftUI
import Testing
@testable import Soundiver

private func flat(_ levels: Float..., frames: Int = 96_000, rate: Double = 48_000) throws -> SampleData {
    let buffer = AVAudioPCMBuffer(pcmFormat: .float(sampleRate: rate, channels: levels.count), frameCapacity: AVAudioFrameCount(frames))!
    buffer.frameLength = buffer.frameCapacity
    for (channel, level) in levels.enumerated() { for frame in 0..<frames { buffer.floatChannelData![channel][frame] = level } }
    return try SampleData(buffer)
}

@MainActor private func put(_ sounds: [SampleData], in sampler: SamplerModel) {
    for (index, sound) in sounds.enumerated() {
        sampler.edit(index) { track in
            track.name = "Sound \(index + 1)"
            track.content = .ready(sound)
            track.loadID = UUID()
            track.region = SampleRegion(frames: sound.frames)
        }
    }
}

@MainActor private func render(_ renderer: SamplerRenderer, _ frames: Int, outputs: Int) -> [[Float]] {
    var result = [[Float]](repeating: [], count: outputs), left = frames
    while left > 0 {
        let count = min(left, 480), buffer = AVAudioPCMBuffer(pcmFormat: .float(sampleRate: 48_000, channels: outputs), frameCapacity: AVAudioFrameCount(count))!
        buffer.frameLength = buffer.frameCapacity
        renderer.render(count, UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList))
        for output in 0..<outputs { result[output] += UnsafeBufferPointer(start: buffer.floatChannelData![output], count: count) }
        left -= count
    }
    return result
}

private func id(_ track: Int, _ side: SurroundSourceID.Side) -> SurroundSourceID { SurroundSourceID(track: track, side: side) }

private func row(_ source: SamplerSource, _ target: SamplerTarget, _ range: ClosedRange<Double> = 0...1, amount: Double = 1) -> SamplerModulation {
    var row = SamplerModulation(source: source, target: target)
    row.range.moveHigh(to: range.upperBound)
    row.range.moveLow(to: range.lowerBound)
    row.amount = amount
    return row
}

@MainActor @Suite struct SurroundModulationTests {
    private func sampler(_ format: ChannelFormat, _ sounds: [SampleData]) -> SamplerModel {
        let sampler = SamplerModel(routing: OutputRouting(), defaults: nil)
        put(sounds, in: sampler)
        sampler.editRoom { $0.format = format }
        sampler.player.renderer.prepare(sampleRate: 48_000, map: ChannelMap(from: format.channelCount, to: format.channelCount), layout: SurroundLayout(format))
        return sampler
    }

    /// Each one goes to both ends, from the model to what is heard and shown, then back.
    @Test(arguments: SurroundParameter.allCases) func eachOneIsMoved(parameter: SurroundParameter) throws {
        let sampler = sampler(.surround51, [try flat(0.5)]), renderer = sampler.player.renderer, source = id(0, .mono)
        renderer.send(.press(note: 60, tracks: 1))
        for (place, range) in [(0.0, 0.0...0.0), (1.0, 1.0...1.0)] {
            sampler.edit(0) { $0.modulations = [row(.constant, .source(parameter, source), range)] }
            _ = render(renderer, 960, outputs: 6)
            #expect(abs(renderer.clocks[0, parameter.rawValue] - place) < 0.001, "\(parameter)")
            #expect(renderer.clocks.isMoved(0) && !renderer.clocks.isMoved(1))
            #expect(sampler.sources(moving: .source(parameter, source)) == [.constant])
        }
        sampler.edit(0) { $0.modulations = [] }
        _ = render(renderer, 960, outputs: 6)
        #expect(!renderer.clocks.isMoved(0))
        #expect(!parameter.title.isEmpty && !parameter.text(at: 0).isEmpty && parameter.text(at: 0) != parameter.text(at: 1))
    }

    @Test func placesAreThoseOfTheKnobs() {
        var source = SurroundSource(.left)
        #expect(source.position(of: .x) == 0 && source.position(of: .y) == 1 && source.position(of: .line) == 0 && source.position(of: .spin) == 0.5 && source.position(of: .angle) == 0.5)
        source.follow(.preset(.lorenz))
        (source.size, source.seconds, source.mode, source.isReversed) = (1.5, 120, .backAndForth, true)
        for parameter in [SurroundParameter.line, .size, .seconds, .mode, .reverse, .notes] { #expect(abs(source.position(of: parameter) - 1) < 0.0001, "\(parameter)") }
        // There and back: the source as it is, set by each of its own places.
        source.follow(.preset(.circle))
        (source.size, source.angle, source.spin, source.start, source.acceleration, source.center) = (0.7, 30, 0.5, 0.2, 0.3, SIMD2(0.1, -0.2))
        var mover = SurroundMover(source)
        for parameter in SurroundParameter.allCases { mover.move(parameter, to: source.position(of: parameter) + (parameter == .line || parameter == .mode ? 0.0001 : 0)) }
        let clock = SurroundMover.Clock(cycles: 0.37, turns: 0.1)
        #expect(distance(mover.place(at: clock), SurroundMover(source).place(at: clock)) < 0.001)
    }

    @Test func sourcesAreHeardWhereTheyAreMoved() throws {
        let sampler = sampler(.quad, [try flat(0.5, 0.5)]), renderer = sampler.player.renderer
        renderer.send(.press(note: 60, tracks: 1))
        #expect(render(renderer, 960, outputs: 4).map { $0.last! }.enumerated().allSatisfy { abs($1 - ($0 < 2 ? 0.5 : 0)) < 0.001 })
        // The whole track: both sides go behind, each on its own side.
        sampler.edit(0) { $0.modulations = [row(.constant, .source(.y, id(0, .mono)), 0...0)] }
        #expect(render(renderer, 1920, outputs: 4).map { $0.last! }.enumerated().allSatisfy { abs($1 - ($0 < 2 ? 0 : 0.5)) < 0.001 })
        // Only its right side.
        sampler.edit(0) { $0.modulations = [row(.constant, .source(.y, id(0, .right)), 0...0)] }
        let levels = render(renderer, 1920, outputs: 4).map { $0.last! }
        #expect(abs(levels[0] - 0.5) < 0.001 && abs(levels[1]) < 0.001 && abs(levels[3] - 0.5) < 0.001, "\(levels)")
    }

    /// Without a line of its own: the one it's given. And the two sides stay as far from each other along it.
    @Test func linesAreGiven() throws {
        let sampler = sampler(.quad, [try flat(0.5, 0.5)]), renderer = sampler.player.renderer, whole = id(0, .mono)
        let circle = (Double(SurroundPreset.allCases.firstIndex(of: .circle)!) + 1.5) / Double(SurroundPreset.allCases.count + 1)
        sampler.edit(0) { $0.modulations = [row(.constant, .source(.line, whole), circle...circle), row(.constant, .source(.start, whole), 0.25...0.25)] }
        sampler.editRoom { $0[id(0, .right)].start = 0.5 }
        renderer.send(.press(note: 60, tracks: 1))
        _ = render(renderer, 4800, outputs: 4)
        #expect(renderer.clocks[id(0, .left).index].cycles > 0.02)
        let right = SurroundParameter.start.rawValue
        #expect(abs(renderer.clocks[id(0, .left).index, right] - 0.25) < 0.001 && abs(renderer.clocks[id(0, .right).index, right] - 0.75) < 0.001)
        #expect(renderer.clocks.table(of: sampler.surround.state[id(0, .left)], at: id(0, .left).index) === SurroundPreset.circle.table)
        // Around the middle of the room, not around the corner it was in.
        let mover = renderer.clocks.mover(of: sampler.surround.state[id(0, .left)], at: id(0, .left).index)
        #expect(mover.isMoving && mover.place == .zero)
        #expect(sampler.selectedSources.isEmpty)
        sampler.selectSources(sampler.shownSources)
        #expect(sampler.hasLine)
    }

    /// A source that moves controls, moved or not; what is dragged is followed.
    @Test func placesMoveControls() throws {
        let sampler = sampler(.stereo, [try flat(0.5), try flat(0.5, 0.5)]), renderer = sampler.player.renderer
        sampler.edit(0) { $0.modulations = [row(.setting(.source(.y, id(1, .mono))), .parameter(.ampLine, strip: 0), 0...0.5)] }
        renderer.send(.press(note: 60, tracks: 1))
        #expect(abs(render(renderer, 9600, outputs: 2)[0].last! - 0.5) < 0.01)
        sampler.editRoom { $0[id(1, .left)].position.y = -1 }
        #expect(abs(render(renderer, 9600, outputs: 2)[0].last!) < 0.001)
    }

    @Test func fastOnesDontClick() throws {
        let sampler = sampler(.surround71, [try flat(0.5), try flat(0.5, 0.5)]), renderer = sampler.player.renderer
        sampler.edit(0) { track in
            for index in 0..<3 {
                track.lfos[index].isAdded = true
                (track.lfos[index].rate, track.lfos[index].shape) = ([7.0, 11, 13][index], [.square, .glitch, .saw][index])
            }
            for (place, parameter) in SurroundParameter.allCases.enumerated() where parameter != .lfe { track.modulations.append(row(.lfo(place % 3), .source(parameter, id(0, .mono)))) }
        }
        renderer.send(.press(note: 60, tracks: 1))
        _ = render(renderer, 960, outputs: 8)
        // Before the end of the sounds, where they fade in no time.
        let output = render(renderer, 90_000, outputs: 8)
        let farthest = output.map { channel in zip(channel, channel.dropFirst()).map { abs($0 - $1) }.max()! }.max()!
        #expect(farthest < 0.5 / 200 && output.allSatisfy { $0.allSatisfy(\.isFinite) }, "\(farthest)")
        #expect(output.filter { $0.contains { abs($0) > 0.05 } }.count >= 6, "it goes around")
    }

    /// The list has them all, for the track and the others. A click in the panel wires both sides of a sound at once, or every source selected.
    @Test func listAndClicks() throws {
        let sampler = sampler(.surround51, [try flat(0.5, 0.5), try flat(0.5)])
        let targets = Set(sampler.targetGroups(movedBy: .lfo(0)).flatMap(\.items).map(\.id)), sources = Set(sampler.sourceGroups(moving: .parameter(.pan, strip: 0)).flatMap(\.items).map(\.id))
        for parameter in SurroundParameter.allCases {
            for source in [id(0, .mono), id(0, .left), id(0, .right), id(1, .mono)] { #expect(targets.contains(.source(parameter, source)) && sources.contains(.setting(.source(parameter, source))), "\(parameter) \(source)") }
        }
        // As sources, the others' are only shown by their place, but searched they're all there.
        let shown = Set(sampler.sourceGroups(moving: nil).compactMap { $0.shown { $0 == .setting(.source(.angle, id(1, .mono))) } }.flatMap(\.items).map(\.id))
        #expect(shown.contains(.setting(.source(.x, id(1, .mono)))) && shown.contains(.setting(.source(.angle, id(1, .mono)))) && !shown.contains(.setting(.source(.size, id(1, .mono)))) && shown.contains(.setting(.source(.size, id(0, .left)))))
        #expect(sampler.title(of: .source(.size, id(0, .left))) == "Surround L Size" && sampler.title(of: .source(.size, id(1, .mono))) == "Track 2 Surround Size")
        sampler.selectSources(sampler.shownSources)
        #expect(sampler.selectedTargets(.size) == [.source(.size, id(0, .mono)), .source(.size, id(1, .mono))])
        sampler.selection = 0
        sampler.shownSource = .lfo(0)
        sampler.startWiring()
        sampler.wire(sampler.selectedTargets(.size))
        #expect(!sampler.isWiring && sampler.track.modulations.map(\.target) == [.source(.size, id(0, .mono)), .source(.size, id(1, .mono))])
        #expect(sampler.sources(moving: .source(.size, id(0, .right))) == [.lfo(0)])
        sampler.startWiring()
        sampler.wire(sampler.selectedTargets(.size))
        #expect(sampler.track.modulations.isEmpty && sampler.undo() && sampler.track.modulations.count == 2)
        // For a row of the list: another one for each of the others.
        sampler.edit(0) { $0.modulations = [SamplerModulation(source: .note(.velocity))] }
        sampler.startWiring(for: .target(sampler.track.modulations[0].id))
        sampler.wire(sampler.selectedTargets(.angle))
        #expect(sampler.track.modulations.map(\.target) == [.source(.angle, id(0, .mono)), .source(.angle, id(1, .mono))] && sampler.track.modulations.allSatisfy { $0.source == .note(.velocity) })
        // One side alone.
        sampler.selectSources([id(0, .left)])
        #expect(sampler.selectedTargets(.x) == [.source(.x, id(0, .left))])
    }
}

@MainActor @Suite struct SamplerPresetTests {
    private static let plugin = EffectPlugin(kind: .audioUnit(type: kAudioUnitType_Effect, subtype: kAudioUnitSubType_LowPassFilter, manufacturer: kAudioUnitManufacturer_Apple), name: "AULowpass", manufacturer: "Apple")

    /// Everything that can be set isn't as at first.
    private func sampler() async throws -> SamplerModel {
        let sampler = SamplerModel(routing: OutputRouting(), defaults: nil)
        put([try flat(0.5, 0.5), try flat(0.4)], in: sampler)
        let slot = try await sampler.player.effects[1].add(Self.plugin)
        slot.processor.setValue(1234, of: UInt64(kLowPassParam_CutoffFrequency))
        sampler.edit(0) { track in
            track.region.moveStart(to: 9600)
            track.region.moveEnd(to: 86_400)
            track.region.isLooping = true
            track.region.moveLoopStart(to: 24_000)
            track.region.moveLoopEnd(to: 48_000)
            track.region.setFadeIn(2400)
            track.region.setFadeOut(4800)
            track.region.bendFadeIn(through: 0.8, at: 10_800)
            track.region.setCrossfade(1000)
            track.gain = -6
            track.envelope = SamplerEnvelope(attack: 0.1, decay: 1, sustain: 0.5, release: 2)
            track.tuning = SamplerTuning(octave: 1, semitones: -3, cents: 12)
            track.grain = SamplerGrain(isOn: true, start: 0.25, density: 50, length: 0.2, smooth: 0.5, detune: 3, spray: .infinity, speed: 0, spread: 0.75)
            track.lines[.amp] = Envelope([.init(frame: 0, height: -1, bend: 3), .init(frame: 48_000, height: 0.5)])
            track.lines[.lowPass] = Envelope([.init(frame: 1000, height: 0)])
            track.envs[3].isAdded = true
            track.envs[3].line = Envelope([.init(frame: 96_000, height: 1)])
            track.lfos[0].rate = nil
            (track.lfos[5].isAdded, track.lfos[5].shape, track.lfos[5].rate) = (true, .glitch, 12)
            track.lfos[5].range.moveLow(to: 0.25)
            track.voices = 8
            (track.volume, track.pan, track.isMuted) = (0.4, StereoPan(-0.3), true)
            track.modulations = [
                row(.lfo(5), .source(.angle, id(0, .left)), 0.25...1, amount: 2.5), row(.env(3), .plugin(slot: slot.id, strip: 1, parameter: UInt64(kLowPassParam_CutoffFrequency)), 0.1...0.9),
                row(.midi(.controller(74)), .lfo(0, .lfoShape, strip: 0)), row(.note(.random2), .parameter(.grainSpray, strip: 0)), row(.setting(.parameter(.volume, strip: 1)), .parameter(.pan, strip: SamplerRenderer.master)),
                row(.level(strip: 1), .parameter(.volume, strip: 1)), row(.remote(2, track: 1), .parameter(.gain, strip: 0)), row(.mouseX, .parameter(.cents, strip: 0)),
            ]
            track.modulations[2].isOn = false
        }
        sampler.edit(SamplerRenderer.master) { ($0.volume, $0.pan, $0.isMuted) = (0.6, StereoPan(0.2), true) }
        sampler.editRoom { room in
            room.format = .surround71
            room[id(0, .left)].follow(.preset(.heart))
            (room[id(0, .left)].seconds, room[id(0, .left)].mode, room[id(0, .left)].isReversed, room[id(0, .left)].startsWithNotes, room[id(0, .left)].lfe) = (9, .once, true, false, 0.5)
            room[id(1, .mono)].position = SIMD2(-0.5, -0.25)
        }
        sampler.selectSources([id(0, .right)])
        sampler.followLine((0...40).map { SIMD2(Double($0) / 60, sin(Double($0) / 6) / 2) })
        sampler.keyboard = .init(velocityCurve: VelocityCurve(low: 0.1, high: 0.9, bend: 2), keyVelocity: 90, transposition: -5, holdsNotes: true, usesPedal: false, playsAllTracks: false, baseNote: 48)
        return sampler
    }

    /// Without what isn't the same from one sampler to another: the rows and the lines that were drawn are known by what they are.
    private func isSame(_ a: SamplerPreset, _ b: SamplerPreset) throws -> Bool {
        func text(_ preset: SamplerPreset) throws -> String {
            var preset = preset, ids: [UUID: String] = [:]
            for (place, strip) in (preset.strips + [preset.master]).enumerated() { for (index, effect) in (strip?.effects ?? []).enumerated() { ids[effect.id] = "\(place)-\(index)" } }
            preset.strips = preset.strips.map { strip in strip.map { strip in var strip = strip; for index in strip.effects.indices { strip.effects[index].state = EffectState(plugin: strip.effects[index].state.plugin, state: Data()) }; return strip } }
            var text = String(decoding: try preset.encoded(), as: UTF8.self)
            for (id, name) in ids { text = text.replacing(id.uuidString, with: name) }
            return text
        }
        let (first, second) = (try text(a), try text(b))
        if first != second {
            let place = zip(first, second).prefix { $0 == $1 }.count
            print("DIFFERENCE:", first.dropFirst(max(0, place - 80)).prefix(240), "\nAND:", second.dropFirst(max(0, place - 80)).prefix(240))
        }
        return first == second
    }

    @Test func everythingComesBack() async throws {
        let first = try await sampler(), preset = try first.preset(), data = try preset.encoded(), read = try SamplerPreset.decode(data)
        #expect(try isSame(preset, read))
        #expect(preset.strips.map { $0 != nil } == [true, true, false, false, false, false, false, false])
        // No sound, nor its name.
        #expect(data.count < 200_000 && data.range(of: Data("Sound 1".utf8)) == nil, "\(data.count)")
        let second = SamplerModel(routing: OutputRouting(), defaults: nil)
        put([try flat(0.1, 0.1), try flat(0.2)], in: second)
        let sounds = second.tracks.map(\.sample)
        #expect(await second.load(read) == [])
        #expect(second.tracks.map(\.sample) == sounds && second.tracks[0].name == "Sound 1")
        #expect(try isSame(second.preset(), preset))
        for path in [\SamplerTrack.region] { #expect(second.tracks[0][keyPath: path] == first.tracks[0][keyPath: path]) }
        #expect(second.tracks[0].lines == first.tracks[0].lines && second.tracks[0].lfos == first.tracks[0].lfos && second.tracks[0].grain == first.tracks[0].grain && second.keyboard == first.keyboard)
        // Its plugin, known by the row that moves it.
        let slot = try #require(second.player.effects[1].slots.first)
        #expect(second.tracks[0].modulations[1].target == .plugin(slot: slot.id, strip: 1, parameter: UInt64(kLowPassParam_CutoffFrequency)) && second.player.restingPosition(of: second.tracks[0].modulations[1].target!) != nil)
        #expect(second.player.restingValues(of: slot.id).values.first.map { abs($0 - 1234) < 1 } == true)
    }

    /// One step, the plugins too: the same ones come back.
    @Test func oneStepToUndo() async throws {
        let preset = try await sampler().preset(), sampler = SamplerModel(routing: OutputRouting(), defaults: nil)
        put([try flat(0.1, 0.1), try flat(0.2)], in: sampler)
        let own = try await sampler.player.effects[0].add(Self.plugin)
        own.processor.setValue(500, of: UInt64(kLowPassParam_CutoffFrequency))
        sampler.edit(0) { $0.modulations = [row(.lfo(0), .plugin(slot: own.id, strip: 0, parameter: UInt64(kLowPassParam_CutoffFrequency)))] }
        let before = (tracks: sampler.tracks, master: sampler.master, room: sampler.surround.state, keyboard: sampler.keyboard)
        _ = await sampler.load(preset)
        let after = (tracks: sampler.tracks, room: sampler.surround.state), loaded = sampler.player.effects[1].slots
        #expect(sampler.player.effects[0].slots.isEmpty && loaded.count == 1 && after.tracks != before.tracks)
        #expect(sampler.undo())
        #expect(sampler.tracks == before.tracks && sampler.master == before.master && sampler.surround.state == before.room && sampler.keyboard == before.keyboard)
        #expect(sampler.player.effects[0].slots.first === own && sampler.player.effects[1].slots.isEmpty && !sampler.surround.isShown)
        #expect(own.processor.value(of: UInt64(kLowPassParam_CutoffFrequency)).map { abs($0 - 500) < 1 } == true)
        #expect(sampler.redo() && sampler.tracks == after.tracks && sampler.surround.state == after.room && sampler.player.effects[1].slots.first === loaded.first && sampler.player.effects[0].slots.isEmpty)
        // Many of them: the plugins of the first ones are let go of, not those that are heard.
        for _ in 0..<12 { _ = await sampler.load(preset) }
        #expect(sampler.player.effects[1].slots.count == 1 && sampler.undo())
    }

    /// The tracks are those of the mixer from the left, whatever they are here.
    @Test func followsTheOrderOfTheMixer() async throws {
        let preset = try await sampler().preset(), sampler = SamplerModel(routing: OutputRouting(), defaults: nil)
        put([try flat(0.1, 0.1), try flat(0.2), try flat(0.3, 0.3)], in: sampler)
        sampler.moveTrack(2, to: 0)
        // 3 1 2.
        _ = await sampler.load(preset)
        #expect(sampler.order.prefix(3) == [2, 0, 1] && sampler.tracks[2].gain == -6 && sampler.tracks[0].gain == 0 && sampler.tracks[1].gain == 0)
        #expect(sampler.tracks[2].modulations[0].target == .source(.angle, id(2, .left)) && sampler.tracks[2].modulations[5].target == .parameter(.volume, strip: 0) && sampler.player.effects[0].slots.count == 1)
        #expect(sampler.surround.state[id(2, .left)].path == .preset(.heart) && sampler.surround.state[id(0, .mono)].position == SIMD2(-0.5, -0.25))
        // The third one had a sound of its own: it's as it was.
        var saved = try sampler.preset()
        #expect(saved.strips[2]?.settings?.gain == 0)
        saved.strips[2] = nil
        #expect(try isSame(saved, preset))
    }

    /// An empty track keeps its settings for the next sound, as far along it whatever its length, and lets the others be heard meanwhile.
    @Test func waitsForASound() async throws {
        var preset = try await sampler().preset()
        preset.strips[1]!.settings!.isSoloed = true
        let sampler = SamplerModel(routing: OutputRouting(), defaults: nil)
        _ = await sampler.load(preset)
        #expect(sampler.tracks[0].waiting != nil && sampler.tracks[0].volume == 0.4 && !sampler.tracks[1].isSoloed && sampler.tracks[0].isFree)
        // Saved again, it's all still there. Nothing moves its plugin as long as the track is empty: it's already where it goes back to.
        #expect(sampler.player.effects[1].slots.first?.processor.value(of: UInt64(kLowPassParam_CutoffFrequency)).map { abs($0 - 1234) < 1 } == true)
        preset.strips[1]!.effects[0].resting = []
        #expect(try isSame(sampler.preset(), preset))
        var track = sampler.tracks[0]
        (track.content, track.loadID) = (.loading, UUID())
        // Half as long, at twice the rate.
        track.load(.ready(try flat(0.5, 0.5, frames: 96_000, rate: 96_000)), track.loadID)
        #expect(track.waiting == nil && track.gain == -6 && track.region.start == 9600 && track.region.end == 86_400 && track.region.fadeIn == 4800 && track.region.isLooping)
        (track.waiting, track.content) = (sampler.tracks[0].waiting, .loading)
        track.load(.ready(try flat(0.5, 0.5, frames: 48_000)), track.loadID)
        #expect(track.region.start == 4800 && track.region.end == 43_200 && track.region.loopStart == 12_000 && track.region.loopEnd == 24_000 && track.region.fadeIn == 2400 && track.lines[.amp].points.map(\.frame) == [0, 24_000])
        #expect(sampler.undo() && sampler.tracks[0].waiting == nil && sampler.tracks[0].volume == ListeningVolume.unity)
    }

    /// What was made before a setting existed, or by something else than the app.
    @Test func anyFileIsRead() async throws {
        let bare = try SamplerPreset.decode(Data(#"{"version":1,"strips":[{"settings":{"gain":3}},null,{"volume":0.5}]}"#.utf8))
        #expect(bare.strips[0]?.settings?.gain == 3 && bare.strips[0]?.settings?.lfos == SamplerLFO.atFirst && bare.strips[1] == nil && bare.strips[2]?.volume == 0.5 && bare.strips.count == 8)
        #expect(throws: SamplerPresetError.self) { try SamplerPreset.decode(Data(#"{"version":99}"#.utf8)) }
        for text in ["", "hello", "{}", "[1]", #"{"version":1,"strips":4}"#, ##"{"version":1,"master":{"pan":"#nan"}}"##] { #expect(throws: SamplerPresetError.self, "\(text)") { try SamplerPreset.decode(Data(text.utf8)) } }
        let wild = try SamplerPreset.decode(Data(#"""
        {"version":1,"format":"stereo","strips":[{"volume":9,"pan":-7,"settings":{"gain":1e300,"voices":-5,"sampleRate":0,"region":{"frames":100,"start":-50,"end":999999999999,"loopStart":5000,"loopEnd":-3,"fadeIn":100000,"fadeOut":-1,"wantedCrossfade":-9,"fadeInCurve":40},
        "grain":{"density":0,"length":-1,"spray":-4,"speed":900},"envelope":{"attack":-1},"lfos":[{"rate":0}],"envs":[],
        "lines":{"amp":[{"frame":90,"height":50,"bend":900},{"frame":-9000000000000000000,"height":0,"bend":0}]},
        "modulations":[{"isOn":true,"amount":-5,"range":{"low":9,"high":0.5},"source":{"lfo":{"_0":70}},"target":{"parameter":{"_0":"pan","strip":55}}},{"isOn":true,"amount":1,"range":{"low":0,"high":1},"source":{"later":{}},"target":{"parameter":{"_0":"pan","strip":2}}}]},
        "sources":[{"seconds":0,"size":-4,"start":40,"position":[99,99]}]}]}
        """#.utf8)), settings = try #require(wild.strips[0]?.settings)
        #expect(settings.gain == 24 && settings.voices == 1 && settings.sampleRate == 8000 && settings.region.start == 0 && settings.region.end == 100 && settings.region.fadeIn <= 100 && settings.region.crossfade >= 0)
        #expect(settings.grain.density == 1 && settings.grain.spray == 0 && settings.lfos.count == 8 && settings.lfos[0].rate == 0.01 && settings.envs == SamplerENV.atFirst && settings.lines[.amp].points.last?.height == 1)
        #expect(settings.modulations.map(\.source) == [nil, nil] && settings.modulations.map(\.target) == [nil, .parameter(.pan, strip: 2)] && settings.modulations[0].amount == 0)
        #expect(wild.strips[0]?.volume == 1 && wild.strips[0]?.sources.count == SurroundSourceID.Side.count && wild.strips[0]?.sources[0].seconds == 0.1 && wild.strips[0]?.sources[0].position == SIMD2(1, 1))
        // Heard, it does no harm.
        let sampler = SamplerModel(routing: OutputRouting(), defaults: nil)
        put([try flat(0.5, 0.5)], in: sampler)
        _ = await sampler.load(wild)
        sampler.player.renderer.prepare(sampleRate: 48_000, map: ChannelMap(from: 2, to: 2))
        sampler.player.renderer.send(.press(note: 60, tracks: 1))
        #expect(render(sampler.player.renderer, 9600, outputs: 2).allSatisfy { $0.allSatisfy(\.isFinite) })
    }

    @Test func pluginsOfTheUserAreFoundElsewhere() throws {
        let home = FileManager.default.homeDirectoryForCurrentUser.path(percentEncoded: false)
        var preset = SamplerPreset()
        let path = home + (home.hasSuffix("/") ? "" : "/") + "Library/Audio/Plug-Ins/VST3/Some.vst3"
        preset.master.effects = [.init(id: UUID(), state: EffectState(plugin: EffectPlugin(kind: .vst3(path: path, classID: "A"), name: "Some", manufacturer: ""), state: Data()))]
        let data = try preset.encoded(), text = String(decoding: data, as: UTF8.self).replacing("\\/", with: "/")
        #expect(text.contains("~/Library/Audio") && !text.contains(home))
        #expect(try SamplerPreset.decode(data).master.effects[0].state.plugin.kind == .vst3(path: path, classID: "A"))
    }

    /// What can't be loaded is said, and the rest is there.
    @Test func missingPluginsAreSaid() async throws {
        var preset = try await sampler().preset()
        let gone = EffectPlugin(kind: .vst3(path: "/nowhere/Gone.vst3", classID: nil), name: "Gone", manufacturer: "")
        preset.strips[1]!.effects[0].state = EffectState(plugin: gone, state: Data())
        let sampler = SamplerModel(routing: OutputRouting(), defaults: nil)
        put([try flat(0.1, 0.1), try flat(0.2)], in: sampler)
        let failures = await sampler.load(preset)
        #expect(failures.count == 1 && failures[0].contains("Gone") && sampler.tracks[0].gain == -6 && sampler.tracks[0].modulations[1].target == nil)
    }

    @Test func filesAreKept() async throws {
        let scratch = try Scratch(), presets = SamplerPresets(folder: scratch.url.appending(path: "Presets")), preset = try await sampler().preset()
        #expect(presets.names.isEmpty)
        try presets.save(preset, as: " Pads / 1 ")
        try presets.save(SamplerPreset(), as: "Drums")
        #expect(presets.names == ["Drums", "Pads - 1"] && presets.current == "Drums")
        // The same name, whatever its case, is the same preset.
        try presets.save(preset, as: "DRUMS")
        #expect(presets.names == ["Drums", "Pads - 1"])
        #expect(try isSame(presets.load("Drums"), preset))
        #expect(throws: (any Error).self) { try presets.save(preset, as: " .. ") }
        #expect(throws: (any Error).self) { try presets.rename("Drums", to: "Pads - 1") }
        try presets.rename("Drums", to: "Kit")
        #expect(presets.names == ["Kit", "Pads - 1"] && presets.current == "Kit")
        // Shared: the file itself. The same one again isn't added twice, another one of that name is.
        let shared = scratch.url.appending(path: "Kit.soundiverpreset")
        try FileManager.default.copyItem(at: presets.url(of: "Kit"), to: shared)
        #expect(try presets.add(shared) == "Kit" && presets.names.count == 2)
        try SamplerPreset().encoded().write(to: shared)
        #expect(try presets.add(shared) == "Kit 2" && presets.names == ["Kit", "Kit 2", "Pads - 1"])
        try Data("no".utf8).write(to: shared)
        #expect(throws: SamplerPresetError.self) { try presets.add(shared) }
        #expect(SamplerPresets(folder: presets.folder).names == presets.names)
    }
}

private final class ClickableView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor @Suite(.serialized) struct TitleBarTests {
    private func views<View: NSView>(_ type: View.Type, in view: NSView) -> [View] { (view as? View).map { [$0] } ?? view.subviews.flatMap { views(type, in: $0) } }

    private func picture(_ name: String, of view: NSView) throws {
        guard let path = ProcessInfo.processInfo.environment[name] else { return }
        let picture = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: picture)
        // What is under a title bar or a popover isn't drawn by it.
        let context = try #require(NSGraphicsContext(bitmapImageRep: picture))
        context.cgContext.setBlendMode(.destinationOver)
        context.cgContext.setFillColor(gray: 0.16, alpha: 1)
        context.cgContext.fill(CGRect(origin: .zero, size: CGSize(width: picture.pixelsWide, height: picture.pixelsHigh)))
        context.flushGraphics()
        try picture.representation(using: .png, properties: [:])?.write(to: URL(filePath: path))
    }

    private func wait(until condition: () -> Bool, at location: SourceLocation = #_sourceLocation) async throws {
        for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        try #require(condition(), sourceLocation: location)
    }

    private func send(_ type: NSEvent.EventType, _ point: CGPoint, to window: NSWindow) async throws {
        NSApp.postEvent(try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                        context: nil, eventNumber: 0, clickCount: 1, pressure: 1)), atStart: false)
        try await Task.sleep(for: .milliseconds(25))
    }

    /// A drag in the search field selects its text, up to the top of the window, where the title bar was: it doesn't move the window.
    @Test func searchFieldSelectsItsText() async throws {
        let scratch = try Scratch(), model = try AppModel(store: LibraryStore(location: scratch.url.appending(path: "Library.sqlite")))
        model.searchText = "wooden door slam"
        let window = KeyWindow(contentRect: NSRect(x: 200, y: 200, width: 1000, height: 300), styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.titlebarAppearsTransparent = true
        window.contentView = ClickableView(rootView: VStack(spacing: 0) { FileListBar(model: model); Spacer() }.ignoresSafeArea())
        window.orderFrontRegardless()
        defer { window.close() }
        let content = try #require(window.contentView)
        try await wait { views(NSTextField.self, in: content).contains { $0.stringValue == "wooden door slam" } }
        let field = try #require(views(NSTextField.self, in: content).first { $0.stringValue == "wooden door slam" }), frame = field.convert(field.bounds, to: nil), origin = window.frame.origin
        #expect(!field.mouseDownCanMoveWindow)
        try await send(.leftMouseDown, CGPoint(x: frame.minX + 3, y: frame.midY), to: window)
        for part in 1...8 { try await send(.leftMouseDragged, CGPoint(x: frame.minX + 3 + CGFloat(part) * 9, y: frame.midY), to: window) }
        try await send(.leftMouseUp, CGPoint(x: frame.minX + 75, y: frame.midY), to: window)
        let editor = try #require(window.firstResponder as? NSTextView)
        #expect(editor.selectedRange().length > 3, "\(editor.selectedRange())")
        #expect(window.frame.origin == origin)
        #expect(!editor.mouseDownCanMoveWindow)
    }

    /// In the title bar's strip, macOS moves the window by itself, before any event: it can't be moved while the mouse is over a search field, and only then.
    @Test func searchFieldsHoldTheWindow() async throws {
        let scratch = try Scratch(), model = try AppModel(store: LibraryStore(location: scratch.url.appending(path: "Library.sqlite")))
        let window = KeyWindow(contentRect: NSRect(x: 200, y: 200, width: 1000, height: 300), styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        func field(_ text: String) -> some View { SearchField(text: .constant(text), prompt: "", help: "", leave: {}) }
        window.contentView = ClickableView(rootView: VStack { FileListBar(model: model); field("a"); Spacer() }.ignoresSafeArea())
        window.orderFrontRegardless()
        defer { window.close() }
        let content = try #require(window.contentView)
        // Search, New Tab, Transcript and Universe, then the other field.
        try await wait { views(WindowDragHandleNSView.self, in: content).count == 5 }
        let blockers = views(WindowDragHandleNSView.self, in: content)
        #expect(blockers.allSatisfy { $0.bounds.height == SearchField.height })
        // Only the field with a text keeps the drags.
        #expect(blockers.count { !$0.movesWindow } == 1)
        func hover(_ type: NSEvent.EventType, _ view: NSView) throws {
            let event = try #require(NSEvent.enterExitEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil))
            if type == .mouseEntered { view.mouseEntered(with: event) } else { view.mouseExited(with: event) }
        }
        for blocker in blockers { try hover(.mouseExited, blocker) }
        #expect(window.isMovable)
        try hover(.mouseEntered, blockers[0])
        #expect(!window.isMovable)
        // Into the next one before it leaves the first.
        try hover(.mouseEntered, blockers[1])
        try hover(.mouseExited, blockers[0])
        #expect(!window.isMovable)
        // A field that goes away gives the window back.
        blockers[1].removeFromSuperview()
        #expect(window.isMovable)
    }

    /// Dragged, the empty search field and the buttons next to it move the window, and aren't clicked. Clicked, they still do what they do.
    @Test func controlsMoveTheWindow() async throws {
        let scratch = try Scratch(), model = try AppModel(store: LibraryStore(location: scratch.url.appending(path: "Library.sqlite")))
        let pane = UserDefaults.standard.object(forKey: "panelPane")
        defer { UserDefaults.standard.set(pane, forKey: "panelPane") }
        model.panelPane = .metadata
        let window = KeyWindow(contentRect: NSRect(x: 200, y: 200, width: 1300, height: 300), styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.titlebarAppearsTransparent = true
        window.contentView = ClickableView(rootView: HStack(alignment: .top, spacing: 0) {
            VStack(spacing: 0) { FileListBar(model: model); Spacer() }
            InfoPanel(model: model).frame(width: 260)
        }.ignoresSafeArea())
        window.orderFrontRegardless()
        defer { window.close() }
        let content = try #require(window.contentView)
        try await wait { views(WindowDragHandleNSView.self, in: content).count == 5 }
        var drags: [Int] = []
        let handles = views(WindowDragHandleNSView.self, in: content).sorted { $0.convert(CGPoint.zero, to: nil).x < $1.convert(CGPoint.zero, to: nil).x }
        for (index, handle) in handles.enumerated() { handle.drag = { _, _ in drags.append(index) } }
        func press(_ handle: NSView, at part: CGFloat = 0.5, moving distance: CGFloat) async throws {
            let start = handle.convert(CGPoint(x: handle.bounds.width * part, y: handle.bounds.midY), to: nil)
            try await send(.leftMouseDown, start, to: window)
            if distance > 0 { for step in 1...4 { try await send(.leftMouseDragged, CGPoint(x: start.x + distance * CGFloat(step) / 4, y: start.y), to: window) } }
            try await send(.leftMouseUp, CGPoint(x: start.x + distance, y: start.y), to: window)
            try await Task.sleep(for: .milliseconds(100))
        }
        let (search, newTab, universe, panel) = (handles[0], handles[1], handles[3], handles[4])
        // The transcript's is off without a database: it moves the window all the same.
        for (index, handle) in handles.enumerated() {
            try await press(handle, at: index == 4 ? 0.6 : 0.5, moving: 40)
            #expect(drags == Array(0...index))
        }
        #expect(model.tabs.count == 1 && !model.universe.isShown && model.panelPane == .metadata)
        #expect(!(window.firstResponder is NSTextView))
        // A hand that shakes still clicks.
        try await press(newTab, moving: 2)
        #expect(model.tabs.count == 2)
        try await press(universe, moving: 0)
        #expect(model.universe.isShown)
        model.toggleUniverse()
        try await press(panel, at: 0.6, moving: 0)
        #expect(model.panelPane == .libraries)
        window.makeFirstResponder(nil)
        try await press(search, moving: 0)
        #expect(window.firstResponder is NSTextView)
        #expect(drags.count == 5)
        // With a text, a drag is the field's.
        model.searchText = "wooden door slam"
        try await wait { (search as? WindowDragHandleNSView)?.movesWindow == false }
        try await press(search, at: 0.1, moving: 60)
        #expect(drags.count == 5)
    }

    /// "Presets", at the right of "Layout": saves, loads, and the keys play meanwhile.
    @Test func presetsAreInTheTopBar() async throws {
        let scratch = try Scratch(), model = try AppModel(store: LibraryStore(location: scratch.url.appending(path: "Library.sqlite"))), sampler = model.sampler
        put([try flat(0.3, 0.3), try flat(0.3)], in: sampler)
        let names = ["Test Pads \(UUID().uuidString)", "Test Drums \(UUID().uuidString)"]
        defer { for name in names { try? FileManager.default.removeItem(at: model.samplerPresets.url(of: name)) } }
        #expect(model.samplerPresets.folder.path().contains("SoundiverTests"), "never the user's")
        let window = KeyWindow(contentRect: NSRect(x: 100, y: 0, width: 1220, height: 820), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = ClickableView(rootView: SamplerView(model: model))
        window.orderFrontRegardless()
        defer { window.close() }
        let content = try #require(window.contentView)
        try await wait { model.window.sampler === window && !views(SamplerRecorderNSView.self, in: content).isEmpty }
        try await Task.sleep(for: .milliseconds(300))
        let recorder = try #require(views(SamplerRecorderNSView.self, in: content).first), button = recorder.convert(CGPoint(x: -42, y: recorder.bounds.midY), to: nil)
        try picture("PRESETS_BAR_PICTURE", of: content)
        sampler.edit(0) { $0.gain = 5 }
        model.saveSamplerPreset(as: names[0])
        sampler.edit(0) { $0.gain = -5 }
        model.saveSamplerPreset(as: names[1])
        #expect(model.samplerPresetError == nil)
        let known = Set(NSApp.windows.map(ObjectIdentifier.init))
        window.makeKey()
        try await send(.leftMouseDown, button, to: window)
        try await send(.leftMouseUp, button, to: window)
        func popover() -> NSWindow? { NSApp.windows.first { !known.contains(ObjectIdentifier($0)) && $0.isVisible && $0.className.contains("Popover") } }
        try await wait { popover() != nil }
        try await Task.sleep(for: .milliseconds(500))
        let panel = try #require(popover()?.contentView)
        #expect(!sampler.layout.isArranging)
        try picture("PRESETS_PICTURE", of: panel)
        #expect(views(NSTextField.self, in: panel).contains { $0.stringValue == names[1] }, "the last one saved")
        model.loadSamplerPreset(names[0])
        try await wait { sampler.tracks[0].gain == 5 }
        #expect(sampler.undo() && sampler.tracks[0].gain == -5)
        popover()?.close()
    }

    /// Every control of the panel is clicked, one after the other: all of the parameters are wired. Then they move there, and nothing else has moved.
    @Test func surroundControlsAreWiredWithAClick() async throws {
        let scratch = try Scratch(), model = try AppModel(store: LibraryStore(location: scratch.url.appending(path: "Library.sqlite"))), sampler = model.sampler
        put([try flat(0.3, 0.3), try flat(0.3)], in: sampler)
        let window = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: 1220, height: 827), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = ClickableView(rootView: SamplerView(model: model))
        window.orderFrontRegardless()
        defer { window.close() }
        let content = try #require(window.contentView)
        try await wait { model.window.sampler === window && sampler.surround.masterFrame != nil }
        sampler.editRoom { $0.format = .surround51 }
        sampler.selectSources(sampler.sources(ofTrack: 0))
        sampler.surround.isShown = true
        sampler.shownSource = .lfo(0)
        try await wait { views(SurroundPanelHostView.self, in: content).count == 1 }
        try await Task.sleep(for: .milliseconds(300))
        let host = views(SurroundPanelHostView.self, in: content)[0]
        let stage = try #require(views(SurroundStageNSView.self, in: host).first), frame = stage.convert(stage.bounds, to: nil)
        sampler.startWiring()
        try await wait { views(SamplerWireSpotNSView.self, in: host).count == SurroundParameter.count }
        try await Task.sleep(for: .milliseconds(200))
        try picture("SURROUND_WIRING_PICTURE", of: content)
        #expect(stage.convert(stage.bounds, to: nil) == frame)
        for place in 0..<SurroundParameter.count {
            if !sampler.isWiring { sampler.startWiring() }
            try await wait { views(SamplerWireSpotNSView.self, in: host).count == SurroundParameter.count }
            try await Task.sleep(for: .milliseconds(60))
            let spot = views(SamplerWireSpotNSView.self, in: host)[place], frame = spot.convert(spot.bounds, to: nil), point = CGPoint(x: frame.midX, y: frame.midY)
            try await send(.leftMouseDown, point, to: window)
            try await send(.leftMouseUp, point, to: window)
            try await wait { sampler.track.modulations.count == place + 1 }
        }
        #expect(Set(sampler.track.modulations.compactMap(\.target)) == Set(SurroundParameter.allCases.map { .source($0, id(0, .mono)) }) && sampler.surround.isShown)
        // The slow ones first, for the picture.
        sampler.edit(0) { track in
            track.modulations.removeAll { if case .source(let parameter, _)? = $0.target { ![.x, .y, .size, .angle, .line].contains(parameter) } else { true } }
            track.lfos[0].rate = 0.5
        }
        try await Task.sleep(for: .milliseconds(700))
        #expect(sampler.player.renderer.clocks.isMoved(id(0, .left).index))
        #expect(stage.convert(stage.bounds, to: nil) == frame)
        try picture("SURROUND_MOVED_PICTURE", of: content)
    }
}
