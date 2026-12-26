import AppKit
import AVFoundation
import SwiftUI
import Testing
@testable import Soundiver

/// A sound whose level says where it is: 0.1 at its start, 0.9 at its end.
private func ramp(_ frames: Int = 48_000, portions: Portions = Portions()) throws -> SampleData {
    let buffer = AVAudioPCMBuffer(pcmFormat: .float(sampleRate: 48_000, channels: 1), frameCapacity: AVAudioFrameCount(frames))!
    buffer.frameLength = buffer.frameCapacity
    for frame in 0..<frames { buffer.floatChannelData![0][frame] = 0.1 + 0.8 * Float(frame) / Float(frames) }
    return try SampleData(buffer, portions: portions)
}

/// The renderer without the engine, with that sound on some of its tracks.
private final class Bench {
    let renderer: SamplerRenderer
    let sound: SampleData
    private let effects = (0..<SamplerRenderer.stripCount).map { _ in EffectChainRenderer() }
    private var data: [SamplerPortionData] = []

    init() throws {
        sound = try ramp()
        renderer = SamplerRenderer(effects: effects)
        renderer.prepare(sampleRate: 48_000, map: ChannelMap(from: 2, to: 2))
    }

    func set(_ tracks: [(inout SamplerRenderer.Track) -> Void]) {
        _ = renderer.setTracks(tracks.map { change in
            var track = SamplerRenderer.Track(sampleID: 1, channels: sound.channels, sampleRate: 48_000, region: SampleRegion(frames: sound.frames))
            change(&track)
            return track
        })
    }

    func portions(_ ranges: [Range<Int>]) -> SamplerPortionData.Reader {
        data.append(SamplerPortionData(Portions(ranges), id: data.count + 1))
        return data.last!.reader
    }

    func render(_ frames: Int) -> [Float] {
        var result: [Float] = []
        while result.count < frames {
            let count = min(480, frames - result.count), buffer = AVAudioPCMBuffer(pcmFormat: .float(sampleRate: 48_000, channels: 2), frameCapacity: 480)!
            buffer.frameLength = AVAudioFrameCount(count)
            renderer.render(count, UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList))
            result += UnsafeBufferPointer(start: buffer.floatChannelData![0], count: count)
        }
        return result
    }

    /// The frames of the sound that were heard, from the first to the last. A note comes in and goes out over a few frames, so the first is worked out from a later one.
    func heard(_ samples: [Float]) -> (first: Int, last: Int, count: Int)? {
        guard let first = samples.firstIndex(where: { $0 != 0 }), first + 200 < samples.count, let last = samples.max() else { return nil }
        func frame(_ level: Float) -> Int { Int((Double(level - 0.1) / 0.8 * 48_000).rounded()) }
        return (frame(samples[first + 200]) - 200, frame(last), samples.count { $0 != 0 })
    }
}

@Suite struct SamplerRegionTests {
    private let region = SampleRegion(frames: 48_000)

    @Test(arguments: 1...8) func eachPlaysOnceBeforeAnyComesBack(count: Int) {
        let data = SamplerPortionData(Portions((0..<count).map { $0 * 5000..<$0 * 5000 + 4000 }), id: 1)
        var orders: Set<[Int]> = []
        for seed in 1...40 {
            var draw = SamplerPortionDraw(seed: UInt64(seed) &* 0x9E37_79B9_7F4A_7C15)
            let drawn = (0..<count * 20).map { _ in draw.next(data.reader, in: region)!.lowerBound / 5000 }
            for round in 0..<20 { #expect(Set(drawn[round * count..<(round + 1) * count]).count == count) }
            if count > 1 { #expect(zip(drawn, drawn.dropFirst()).allSatisfy { $0 != $1 }, "\(drawn)") }
            orders.insert(Array(drawn.prefix(count)))
        }
        // By chance.
        #expect(count == 1 || orders.count > 1)
    }

    /// Changed between two notes, the one that was just played still isn't the next one. Only what is between S and E counts.
    @Test func changesAndEdges() {
        var draw = SamplerPortionDraw(seed: 77), last: Range<Int>?
        for turn in 0..<200 {
            let data = SamplerPortionData(Portions([turn..<4000 + turn, 10_000 + turn..<14_000, 20_000..<24_000 + turn]), id: turn + 1)
            let next = draw.next(data.reader, in: region)!
            if let last { #expect(!next.overlaps(last)) }
            last = next
        }
        var narrow = region
        narrow.moveStart(to: 12_000)
        narrow.moveEnd(to: 20_030)
        let data = SamplerPortionData(Portions([0..<4000, 10_000..<14_000, 20_000..<24_000]), id: 1000)
        for _ in 0..<5 { #expect(draw.next(data.reader, in: narrow) == 12_000..<14_000, "too short at the end") }
        narrow.moveEnd(to: 48_000)
        narrow.moveStart(to: 30_000)
        #expect(draw.next(data.reader, in: narrow) == nil)
        // More than there is room for.
        #expect(SamplerPortionData(Portions((0..<100).map { $0 * 200..<$0 * 200 + 100 }), id: 1).reader.count == SamplerPortionDraw.most)
    }

    @Test func partsHaveTheirFades() {
        var region = region
        region.setFadeIn(1000)
        region.setFadeOut(2000)
        region.moveLoopStart(to: 30_000)
        region.isLooping = true
        let part = region.part(10_000..<20_000), short = region.part(10_000..<11_500)
        #expect(part.start == 10_000 && part.end == 20_000 && part.loopStart == 10_000 && part.loopEnd == 20_000 && part.fadeIn == 1000 && part.fadeOut == 2000 && part.isLooping)
        #expect(part.level(at: 10_500) == 0.5 && part.level(at: 19_000) == 0.5 && part.level(at: 9999) == 0)
        #expect(short.fadeIn == 1000 && short.fadeOut == 500)
    }

    // MARK: Heard

    @Test func notesPlayTheRegions() throws {
        let bench = try Bench(), ranges = [2000..<6000, 12_000..<15_000, 30_000..<35_000]
        let portions = bench.portions(ranges)
        bench.set([{ $0.portions = portions }])
        var last: Int?
        for _ in 0..<12 {
            bench.renderer.send(.press(note: 60, tracks: 1))
            let heard = try #require(bench.heard(bench.render(9600)))
            bench.renderer.send(.release(note: 60))
            _ = bench.render(4800)
            let index = try #require(ranges.firstIndex { abs($0.lowerBound - heard.first) < 30 }, "\(heard)")
            #expect(abs(heard.last - ranges[index].upperBound) < 60 && abs(heard.count - ranges[index].count) < 10, "\(heard)")
            #expect(index != last)
            last = index
        }
        // Without any between S and E, the whole.
        bench.set([{ $0.portions = portions; $0.region.moveStart(to: 40_000) }])
        bench.renderer.send(.press(note: 60, tracks: 1))
        #expect(abs(try #require(bench.heard(bench.render(9600))).first - 40_000) < 30)
    }

    /// Each region loops as a whole, wherever the loop was.
    @Test func regionsLoop() throws {
        let bench = try Bench(), portions = bench.portions([10_000..<12_000])
        bench.set([{ track in
            track.portions = portions
            track.region.moveLoopStart(to: 40_000)
            track.region.isLooping = true
        }])
        bench.renderer.send(.press(note: 60, tracks: 1))
        let samples = bench.render(24_000), low: Float = 0.1 + 0.8 * 10_000 / 48_000, high: Float = 0.1 + 0.8 * 12_000 / 48_000
        // The crossfade is of equal power: louder where both are alike.
        #expect(samples.suffix(12_000).allSatisfy { $0 > low * 0.98 && $0 < high * 1.45 })
        #expect(bench.renderer.hasNotes)
    }

    /// Two tracks each draw their own.
    @Test func tracksAreApart() throws {
        let bench = try Bench(), first = bench.portions([1000..<3000, 5000..<7000]), second = bench.portions([1000..<3000, 5000..<7000])
        bench.set([{ $0.portions = first }, { $0.portions = second; $0.level = 0 }])
        for _ in 0..<6 {
            bench.renderer.send(.press(note: 60, tracks: 3))
            _ = bench.render(480)
            for output in bench.renderer.outputs.prefix(2) { #expect([1000..<3000, 5000..<7000].contains { $0.contains(output.position ?? 0) }) }
            _ = bench.render(4800)
        }
    }

    // MARK: Release trigger

    @Test func notesStartWhenTheKeyGoesUp() throws {
        let bench = try Bench()
        // One of each: only the second waits.
        bench.set([{ $0.level = 0 }, { $0.triggersOnRelease = true }])
        bench.renderer.send(.press(note: 60, tracks: 2, velocity: 0.5))
        #expect(bench.render(9600).allSatisfy { $0 == 0 })
        #expect(bench.renderer.hasNotes, "the key is down")
        bench.renderer.send(.release(note: 60))
        let samples = bench.render(60_000)
        // As hard as it was hit, whole, then nothing.
        #expect(samples[0..<200].contains { $0 != 0 } && abs(samples[200] - 0.05) < 0.003 && abs(samples.max()! - 0.45) < 0.001 && abs(samples.count { $0 != 0 } - 48_000) < 10)
        #expect(!bench.renderer.hasNotes)
        // Another key goes up: nothing.
        bench.renderer.send(.release(note: 62))
        #expect(bench.render(4800).allSatisfy { $0 == 0 })
    }

    @Test func nothingStartsWhenAllIsStopped() throws {
        let bench = try Bench()
        bench.set([{ $0.triggersOnRelease = true }])
        for note in 60..<64 { bench.renderer.send(.press(note: note, tracks: 1)) }
        _ = bench.render(480)
        bench.renderer.send(.releaseAll)
        bench.renderer.send(.release(note: 60))
        #expect(bench.render(4800).allSatisfy { $0 == 0 } && !bench.renderer.hasNotes)
        // Turned off while the key is down.
        bench.renderer.send(.press(note: 60, tracks: 1))
        _ = bench.render(480)
        bench.set([{ _ in }])
        bench.renderer.send(.release(note: 60))
        #expect(bench.render(4800).allSatisfy { $0 == 0 } && !bench.renderer.hasNotes)
        // Heard at once with Space.
        bench.set([{ $0.triggersOnRelease = true }])
        bench.renderer.send(.press(note: 60, tracks: 1, isAudition: true))
        #expect(bench.render(4800).contains { $0 > 0.1 })
        bench.renderer.send(.release(note: 60))
        _ = bench.render(4800)
        #expect(!bench.renderer.hasNotes)
    }

    /// No key will be released any more: neither a loop nor grains that stand still go on for ever.
    @Test func releasedNotesAlwaysEnd() throws {
        let bench = try Bench(), portions = bench.portions([4000..<8000, 20_000..<24_000])
        bench.set([{ track in
            track.triggersOnRelease = true
            track.region.isLooping = true
            track.portions = portions
        }])
        bench.renderer.send(.press(note: 60, tracks: 1))
        _ = bench.render(480)
        bench.renderer.send(.release(note: 60))
        #expect(abs(bench.render(9600).count { $0 != 0 } - 4000) < 10 && !bench.renderer.hasNotes)
        bench.set([{ track in
            track.triggersOnRelease = true
            track.grain = SamplerGrain(isOn: true, start: 0.5, density: 40, length: 0.05, smooth: 1, detune: 0, spray: 0, speed: 0, spread: 0)
            track.envelope = SamplerEnvelope(attack: 0.1, decay: 0.2, sustain: 1, release: 0.1)
        }])
        bench.renderer.send(.press(note: 60, tracks: 1))
        _ = bench.render(480)
        bench.renderer.send(.release(note: 60))
        #expect(bench.render(9600).contains { $0 > 0.1 } && bench.renderer.hasNotes)
        _ = bench.render(24_000)
        #expect(!bench.renderer.hasNotes)
    }

    /// The same through the notes of a DAW.
    @Test func worksInAPlugin() throws {
        let sound = try ramp(), effects = (0..<SamplerRenderer.stripCount).map { _ in EffectChainRenderer() }, host = SamplerHost(renderer: SamplerRenderer(effects: effects))
        host.prepare(sampleRate: 48_000, speakers: [.left, .right])
        _ = host.renderer.setTracks([SamplerRenderer.Track(sampleID: 1, channels: sound.channels, sampleRate: 48_000, region: SampleRegion(frames: sound.frames), triggersOnRelease: true)])
        host.setKeyboard(SamplerHost.Keyboard(tracks: 1))
        func render(_ messages: [SamplerHost.Message]) -> [Float] {
            let buffer = AVAudioPCMBuffer(pcmFormat: .float(sampleRate: 48_000, channels: 2), frameCapacity: 512)!
            buffer.frameLength = 512
            messages.withUnsafeBufferPointer { host.render(buffer.floatChannelData!, channels: 2, frames: 512, messages: $0) }
            return Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: 512))
        }
        #expect(render([.init(frame: 0, status: 0x90, first: 60, second: 127)]).allSatisfy { $0 == 0 })
        let first = try #require(render([.init(frame: 200, status: 0x80, first: 60)]).firstIndex { $0 != 0 })
        #expect((200...202).contains(first))
    }
}

/// From the main window to the sampler's.
@MainActor @Suite(.serialized) struct SamplerRegionModelTests {
    private func wait(until condition: () -> Bool, at location: SourceLocation = #_sourceLocation) async throws {
        for _ in 0..<1000 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        try #require(condition(), sourceLocation: location)
    }

    private func model(_ scratch: borrowing Scratch, seconds: Double = 1, level: Float = 0) async throws -> AppModel {
        _ = try scratch.tone("Sounds/Door.wav", frequencies: [440, 440], seconds: seconds, level: level)
        let model = try AppModel(store: LibraryStore(location: scratch.url.appending(path: "Library.sqlite")))
        model.addDatabase(scratch.url.appending(path: "Sounds"))
        try await wait { model.results.count == 1 && model.scans.isEmpty }
        if let addition = model.soundAddition { model.dismiss(addition) }
        model.window.openSampler = {}
        let id = model.results[0]
        model.select([id], showing: try #require(try model.store.files([id]).first), autoplay: false)
        try await wait { model.waveform?.channels.first?.isEmpty == false }
        return model
    }

    @Test func portionsBecomeRegions() async throws {
        let scratch = try Scratch(), model = try await model(scratch), sampler = model.sampler, portions = Portions([4800..<9600, 24_000..<28_800])
        #expect(sampler.sendsRegions)
        model.portions = portions
        model.sendToSampler()
        try await wait { sampler.tracks[0].sample != nil }
        #expect(sampler.tracks[0].sample!.frames == 48_000 && sampler.tracks[0].name == "Door" && sampler.freeTracks.count == 7)
        #expect(sampler.tracks[0].portions == portions && sampler.tracks[0].playsPortions && sampler.tracks[0].region == SampleRegion(frames: 48_000))
        // Only one: it's all that goes.
        model.portions = Portions([4800..<9600])
        model.sendToSampler()
        try await wait { sampler.tracks[1].sample != nil }
        #expect(sampler.tracks[1].sample!.frames == 4800 && sampler.tracks[1].portions.isEmpty && !sampler.tracks[1].playsPortions)
        // Twice as fast, like tape.
        let keepsLength = model.settings.keepsLength
        defer { model.settings.keepsLength = keepsLength }
        (model.settings.keepsLength, model.settings.semitones) = (false, 12)
        model.portions = portions
        model.sendToSampler()
        try await wait { sampler.tracks[2].sample != nil }
        #expect(abs(sampler.tracks[2].sample!.frames - 24_000) <= 1 && sampler.tracks[2].portions == Portions([2400..<4800, 12_000..<14_400]))
        // Taken out and back.
        sampler.clear(2)
        #expect(sampler.tracks[2].portions.isEmpty && sampler.undo() && sampler.tracks[2].portions.count == 2 && sampler.tracks[2].playsPortions)
    }

    /// Too long for a track: from the first portion to the last one. Too far apart: each on its own.
    @Test func longSounds() async throws {
        let scratch = try Scratch(), model = try await model(scratch, seconds: 320), sampler = model.sampler, second = 48_000
        model.portions = Portions([10 * second..<11 * second, 20 * second..<22 * second])
        model.sendToSampler()
        try await wait { sampler.tracks[0].sample != nil }
        #expect(sampler.tracks[0].sample!.frames == 12 * second && sampler.tracks[0].portions == Portions([0..<second, 10 * second..<12 * second]))
        model.portions = Portions([second..<2 * second, 310 * second..<311 * second])
        model.sendToSampler()
        try await wait { sampler.tracks[1].sample != nil && sampler.tracks[2].sample != nil }
        #expect(sampler.tracks[1...2].allSatisfy { $0.sample!.frames == second && !$0.playsPortions })
    }

    private func track(_ sound: SampleData) -> SamplerTrack {
        var track = SamplerTrack(id: 0)
        (track.content, track.loadID) = (.loading, UUID())
        track.load(.ready(sound), track.loadID)
        return track
    }

    @Test func presetsKeepThem() throws {
        var first = track(try ramp(portions: Portions([4800..<9600, 24_000..<28_800])))
        first.triggersOnRelease = true
        var preset = SamplerPreset()
        preset.strips[0] = SamplerPreset.Strip()
        preset.strips[0]!.settings = SamplerTrackSettings(first)
        let settings = try #require(try SamplerPreset.decode(preset.encoded()).strips[0]?.settings)
        #expect(settings == SamplerTrackSettings(first).limited() && settings.portions == first.portions && settings.playsPortions && settings.triggersOnRelease)
        // As far along another sound.
        var second = track(try ramp(24_000))
        settings.apply(to: &second)
        #expect(second.portions == Portions([2400..<4800, 12_000..<14_400]) && second.playsPortions && second.triggersOnRelease)
        // One without any leaves those that are there.
        SamplerTrackSettings().apply(to: &second)
        #expect(second.portions.count == 2 && !second.playsPortions && !second.triggersOnRelease)
        // Those that a sound comes with, rather than those of the preset that waited for it.
        var third = SamplerTrack(id: 0)
        (third.content, third.loadID, third.waiting) = (.loading, UUID(), settings)
        third.load(.ready(try ramp(portions: Portions([100..<1000]))), third.loadID)
        #expect(third.portions == Portions([100..<1000]) && third.playsPortions && third.triggersOnRelease)
        // A file that was changed by hand.
        var broken = settings
        broken.portions = Portions([-500..<100, 40_000..<90_000, 95_000..<99_000])
        #expect(broken.limited().portions == Portions([0..<100, 40_000..<48_000]))
    }

    private func picture(_ name: String, of window: NSWindow) throws {
        guard let path = ProcessInfo.processInfo.environment[name] else { return }
        let content = try #require(window.contentView), picture = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
        content.cacheDisplay(in: content.bounds, to: picture)
        try picture.representation(using: .png, properties: [:])?.write(to: URL(filePath: path))
    }

    /// On the waveform of the sampler, silently.
    @Test func regionsAreDrawn() async throws {
        let scratch = try Scratch(), model = try await model(scratch, seconds: 4, level: 0.4), sampler = model.sampler
        model.portions = Portions([19_200..<48_000, 96_000..<115_200])
        model.sendToSampler()
        try await wait { sampler.tracks[0].sample != nil }
        let window = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: 1220, height: 860), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SamplerView(model: model))
        window.orderBack(nil)
        defer { window.close() }
        try await wait { (sampler.viewport.waveform?.bounds.width ?? 0) > 100 }
        try await Task.sleep(for: .milliseconds(300))
        let view = try #require(sampler.viewport.waveform), width = view.bounds.width, y = view.lanes.minY + view.lanes.height * 0.3
        func mouse(_ type: NSEvent.EventType, _ x: Double, _ y: CGFloat, _ flags: NSEvent.ModifierFlags) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: view.convert(CGPoint(x: x * width, y: y), to: nil), modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                               context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        func drag(_ from: Double, _ to: Double, _ flags: NSEvent.ModifierFlags = [], y: CGFloat) {
            view.mouseDown(with: mouse(.leftMouseDown, from, y, flags))
            if from != to { for part in 1...4 { view.mouseDragged(with: mouse(.leftMouseDragged, from + (to - from) * Double(part) / 4, y, flags)) } }
            view.mouseUp(with: mouse(.leftMouseUp, to, y, flags))
        }
        /// In hundredths of the sound.
        func places() -> [ClosedRange<Int>] { sampler.track.portions.ranges.map { Int((Double($0.lowerBound) / 1920).rounded())...Int((Double($0.upperBound) / 1920).rounded()) } }
        #expect(places() == [10...25, 50...60])
        try picture("REGION_PICTURE", of: window)
        // One more, without a key, in one step.
        drag(0.7, 0.8, y: y)
        #expect(places() == [10...25, 50...60, 70...80] && sampler.undo() && places() == [10...25, 50...60] && sampler.redo())
        // An end of one, then over the next one.
        drag(0.6, 0.65, y: y)
        #expect(places() == [10...25, 50...65, 70...80])
        drag(0.65, 0.75, y: y)
        #expect(places() == [10...25, 50...80] && sampler.undo() && places().count == 3)
        // The view is only told about it with the next update of the window.
        try await Task.sleep(for: .milliseconds(100))
        // A click changes nothing, but to remove one.
        drag(0.55, 0.55, y: y)
        #expect(places().count == 3)
        drag(0.55, 0.55, .command, y: y)
        #expect(places() == [10...25, 70...80])
        drag(0.75, 0.75, .option, y: y)
        #expect(places() == [10...25])
        // As with a real mouse, the window is updated in between.
        try await Task.sleep(for: .milliseconds(100))
        #expect(sampler.undo() && sampler.undo() && places().count == 3)
        try await Task.sleep(for: .milliseconds(100))
        // The fades are those of each: pulled on the second one.
        let top = view.lanes.minY + 7
        drag(0.5, 0.52, y: top)
        #expect(abs(sampler.track.region.fadeIn - 3840) < 400 && places().count == 3, "\(sampler.track.region.fadeIn)")
        #expect(view.handle(at: CGPoint(x: width * 0.11, y: y), flags: .command) == .fadeInLine && view.handle(at: CGPoint(x: width * 0.03, y: y), flags: .command) == nil)
        view.mouseDown(with: mouse(.leftMouseDown, 0.71, y, .command))
        view.mouseUp(with: mouse(.leftMouseUp, 0.71, y, .command))
        #expect(sampler.track.region.fadeInCurve != 0 && places().count == 3)
        // Each loops whole: no handles for the loop.
        sampler.track.region.isLooping = true
        sampler.track.triggersOnRelease = true
        try await Task.sleep(for: .milliseconds(200))
        #expect(view.handle(at: CGPoint(x: 6, y: view.bounds.height - 8), flags: []) != .loopStart)
        try picture("REGION_EDITED_PICTURE", of: window)
        // Off, they're kept, and a drag does nothing.
        sampler.track.playsPortions = false
        try await Task.sleep(for: .milliseconds(200))
        #expect(!view.showsParts && view.handle(at: CGPoint(x: 6, y: view.bounds.height - 8), flags: []) == .loopStart)
        drag(0.3, 0.4, y: y)
        #expect(places().count == 3)
        sampler.track.playsPortions = true
        sampler.track.portions = Portions()
        try await Task.sleep(for: .milliseconds(200))
        try picture("REGION_NONE_PICTURE", of: window)
        drag(0.3, 0.4, y: y)
        #expect(places() == [30...40])
        window.setContentSize(NSSize(width: 960, height: 860))
        try await Task.sleep(for: .milliseconds(400))
        try picture("REGION_NARROW_PICTURE", of: window)
    }

    /// The key that goes up plays, also with "HOLD": when it's pressed again. Space doesn't wait.
    @Test func keysTriggerWhenReleased() async throws {
        let scratch = try Scratch(), model = try await model(scratch), sampler = model.sampler
        model.sendToSampler()
        try await wait { sampler.tracks[0].sample != nil }
        sampler.track.triggersOnRelease = true
        let output = sampler.player.renderer.outputs[0]
        sampler.press(60)
        try await Task.sleep(for: .milliseconds(150))
        #expect(sampler.player.hasNotes && output.position == nil)
        sampler.release(60)
        try await wait { output.position ?? 0 > 0 }
        try await wait { !sampler.player.hasNotes }
        sampler.holdsNotes = true
        sampler.press(60)
        sampler.release(60)
        try await Task.sleep(for: .milliseconds(150))
        #expect(sampler.pressedNotes == [60] && output.position == nil)
        sampler.press(60)
        try await wait { output.position ?? 0 > 0 }
        sampler.holdsNotes = false
        try await wait { !sampler.player.hasNotes }
        sampler.togglePlayback()
        try await wait { output.position ?? 0 > 0 }
        sampler.togglePlayback()
        try await wait { !sampler.player.hasNotes }
        // Esc, or another window: nothing starts.
        sampler.press(60)
        sampler.releaseAll()
        try await wait { !sampler.player.hasNotes }
        #expect(output.position == nil)
    }
}
