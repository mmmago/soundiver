import AppKit
import AVFoundation
import SwiftUI
import Testing
@testable import Soundiver

/// The recorder in place of the audio thread: blocks written one after the other.
private final class Tape {
    let recorder = SamplerRecorder()
    private var speakers: [Speaker] = [], rate = 0.0
    private let buffers = UnsafeMutablePointer<UnsafeMutablePointer<Float>>.allocate(capacity: 8)

    init(rate: Double = 8000, speakers: [Speaker] = [.left, .right]) {
        for channel in 0..<8 { buffers[channel] = .allocate(capacity: 512) }
        prepare(rate: rate, speakers: speakers)
    }

    deinit {
        for channel in 0..<8 { buffers[channel].deallocate() }
        buffers.deallocate()
    }

    func prepare(rate: Double, speakers: [Speaker]) {
        (self.rate, self.speakers) = (rate, speakers)
        recorder.prepare(sampleRate: rate, speakers: speakers)
    }

    /// Faster than it's played: it's given the time to save.
    func write(_ frames: Int, _ value: (_ frame: Int, _ channel: Int) -> Float) {
        for start in stride(from: 0, to: frames, by: 512) {
            let count = min(512, frames - start)
            var loudest = SIMD8<Float>.zero
            for channel in speakers.indices {
                for frame in 0..<count {
                    buffers[channel][frame] = value(start + frame, channel)
                    loudest[channel] = max(loudest[channel], abs(buffers[channel][frame]))
                }
            }
            recorder.write(buffers, channels: speakers.count, count, loudest: max(loudest[0], loudest[1]), isQuiet: loudest.max() < SamplerRecorder.silence)
            if start % (512 * 200) == 512 * 199 { recorder.prepare(sampleRate: rate, speakers: speakers) }
        }
        recorder.prepare(sampleRate: rate, speakers: speakers)
    }
}

@Suite struct SamplerRecorderTests {
    /// 70 seconds: the last 60 are there, in order, each channel its own.
    @Test func keepsTheLastMinute() async throws {
        let tape = Tape(), total = 560_000
        #expect(tape.recorder.shownPeaks.count == SamplerRecorder.columns && tape.recorder.shownPeaks.allSatisfy { $0 == nil })
        // Exact in a float.
        func value(_ frame: Int, _ channel: Int) -> Float { (channel == 0 ? 1 : -1) * Float(frame + 1000) / 1_048_576 }
        tape.write(total, value)
        let sample = try await tape.recorder.recording()
        #expect(sample.frames == 480_000 && sample.sampleRate == 8000 && sample.speakers == [.left, .right])
        for channel in 0..<2 {
            let samples = sample.samples(of: channel)
            #expect((0..<sample.frames).allSatisfy { samples[$0] == value(total - sample.frames + $0, channel) })
        }
        #expect(tape.recorder.shownPeaks.allSatisfy { $0 != nil })
        // The disk has nothing with a name.
        #expect(try !FileManager.default.contentsOfDirectory(atPath: URL.temporaryDirectory.path(percentEncoded: false)).contains { $0.hasSuffix(".recording") })
    }

    /// The silence around the sound is left out, and a long one inside of it is made shorter: it doesn't push out what was played.
    @Test func standsStillInSilence() async throws {
        let tape = Tape()
        await #expect(throws: SamplerError.nothingRecorded) { try await tape.recorder.recording() }
        tape.write(80_000) { _, _ in 0 }
        await #expect(throws: SamplerError.nothingRecorded) { try await tape.recorder.recording() }
        tape.write(5120) { _, _ in 0.5 }
        tape.write(800_000) { _, _ in 0 }
        #expect(try await tape.recorder.recording().frames == 5120)
        tape.write(5120) { _, _ in 0.25 }
        let sample = try await tape.recorder.recording(), gap = sample.frames - 10_240
        #expect(abs(gap - 40_000) < 1024, "\(gap)")
        #expect(sample.samples(of: 0)[0] == 0.5 && sample.samples(of: 1)[sample.frames - 1] == 0.25)
    }

    /// On other speakers, it starts again, but only once something is heard there.
    @Test func startsAgainOnOtherSpeakers() async throws {
        let tape = Tape(), format = ChannelFormat.surround51
        tape.write(4096) { _, _ in 0.5 }
        tape.prepare(rate: 16_000, speakers: format.speakers)
        tape.write(4096) { _, _ in 0 }
        #expect(try await tape.recorder.recording().channelCount == 2)
        tape.write(8192) { _, channel in Float(channel + 1) / 16 }
        let sample = try await tape.recorder.recording()
        #expect(sample.speakers == format.speakers && sample.frames == 8192 && sample.sampleRate == 16_000)
        for channel in 0..<6 { #expect(sample.samples(of: channel)[100] == Float(channel + 1) / 16) }
        #expect(tape.recorder.shownPeaks.compactMap(\.self).count == 2, "a column is 6000 frames")
        // The same again after a stop: it goes on.
        tape.recorder.rest()
        tape.prepare(rate: 16_000, speakers: format.speakers)
        tape.write(8192) { _, _ in 0.5 }
        #expect(try await tape.recorder.recording().frames == 16_384)
        // Not a bounce.
        tape.recorder.setOn(false)
        tape.write(8192) { _, _ in 0.5 }
        #expect(try await tape.recorder.recording().frames == 16_384)
    }

    /// Every format of the sampler can go back on a track.
    @Test(arguments: SurroundLayout.formats) func takesEveryFormat(_ format: ChannelFormat) async throws {
        let tape = Tape(speakers: format.speakers)
        tape.write(1024) { _, _ in 0.5 }
        #expect(try await tape.recorder.recording().speakers == format.speakers)
    }

    /// What the master gives, with its fader, whatever the listening volume. In 5.1, the picture is that of the stereo fold.
    @MainActor @Test func recordsTheMaster() async throws {
        let renderer = SamplerRenderer(), recorder = SamplerRecorder(), format = ChannelFormat.surround51
        renderer.recorder = recorder
        renderer.setVolume(0)
        let buffer = AVAudioPCMBuffer(pcmFormat: .float(sampleRate: 48_000, channels: 6), frameCapacity: 48_000)!
        buffer.frameLength = 48_000
        for channel in 0..<6 { for frame in 0..<48_000 { buffer.floatChannelData![channel][frame] = channel == 2 ? 0.4 : 0 } }
        let sound = try SampleData(buffer)
        renderer.prepare(sampleRate: 48_000, map: ChannelMap(from: 6, to: 6), layout: SurroundLayout(format), speakers: format.speakers)
        _ = renderer.setTracks([SamplerRenderer.Track(sampleID: 1, channels: sound.channels, region: SampleRegion(frames: sound.frames))], master: SamplerRenderer.Track(level: 0.5))
        renderer.send(.press(note: 60, tracks: 1))
        let output = AVAudioPCMBuffer(pcmFormat: .float(sampleRate: 48_000, channels: 6), frameCapacity: 480)!
        output.frameLength = 480
        for _ in 0..<50 { renderer.render(480, UnsafeMutableAudioBufferListPointer(output.mutableAudioBufferList)) }
        #expect(output.floatChannelData![2][400] == 0, "not heard here")
        let sample = try await recorder.recording(), middle = 10_000
        #expect(abs(sample.samples(of: 2)[middle] - 0.2) < 0.001 && sample.samples(of: 0)[middle] == 0)
        let peak = try #require(recorder.shownPeaks.last ?? nil)
        #expect(peak > 0.1 && peak < 0.2, "\(peak)")
    }

    /// One waveform in its frame: it fills it at its loudest, and is a thin line in silence.
    @Test func pictureIsOneWaveform() {
        let width = SamplerRecorderNSView.width, height = SamplerRecorderNSView.height
        let pixels = SamplerRecorderNSView.pixels([Float?](repeating: nil, count: width - 5) + [0, 0.05, 1, 4, 1], isLit: false)
        #expect(pixels.count == width * height && pixels.allSatisfy { $0 & 7 == 0 })
        /// Those over the background, inside of the frame.
        func column(_ x: Int) -> Int { (1..<height - 1).filter { pixels[$0 * width + x] > 16 }.count }
        #expect(column(width - 6) == 1 && column(width - 5) == 1, "nothing yet, then silence")
        #expect((2...6).contains(column(width - 4)), "quiet")
        #expect(column(width - 3) == height - 2 && column(width - 2) == height - 2, "never past the frame")
        #expect(pixels[(height / 2 - 1) * width + width - 3] > pixels[width + width - 3], "shaded")
        #expect(SamplerRecorderNSView.pixels([], isLit: true)[0] > pixels[0])
    }
}

private final class ClickableRecorderView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor @Suite(.serialized) struct SamplerRecorderWindowTests {
    private func views<View: NSView>(_ type: View.Type, in view: NSView) -> [View] { (view as? View).map { [$0] } ?? view.subviews.flatMap { views(type, in: $0) } }

    private func wait(until condition: () -> Bool, at location: SourceLocation = #_sourceLocation) async throws {
        for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        try #require(condition(), sourceLocation: location)
    }

    private func picture(_ name: String, of view: NSView) throws {
        guard let path = ProcessInfo.processInfo.environment[name] else { return }
        let picture = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: picture)
        try picture.representation(using: .png, properties: [:])?.write(to: URL(filePath: path))
    }

    private func sound(_ level: Float) throws -> SampleData {
        let buffer = AVAudioPCMBuffer(pcmFormat: .float(sampleRate: 48_000, channels: 2), frameCapacity: 48_000)!
        buffer.frameLength = 48_000
        for channel in 0..<2 { for frame in 0..<48_000 { buffer.floatChannelData![channel][frame] = level * Float(sin(Double(frame) * 0.05)) * (channel == 0 ? 1 : 0.4) } }
        return try SampleData(buffer)
    }

    /// The engine records by itself what is played, unheard here, and what was recorded is still there once it has stopped.
    @Test func engineRecords() async throws {
        let scratch = try Scratch(), model = try AppModel(store: LibraryStore(location: scratch.url.appending(path: "Library.sqlite"))), sampler = model.sampler
        sampler.player.volume = 0
        sampler.put(try sound(0.5), named: "Sine", on: 0)
        sampler.togglePlayback()
        try await wait { sampler.player.recorder.shownPeaks.compactMap(\.self).count >= 2 }
        sampler.releaseAll()
        try await wait { !sampler.player.isSounding }
        sampler.player.outputChanged()
        let sample = try await sampler.player.recorder.recording()
        #expect(sample.channelCount == 2 && Double(sample.frames) / sample.sampleRate > 0.3)
        let peak = (0..<sample.frames).reduce(Float(0)) { max($0, abs(sample.samples(of: 0)[$1])) }
        #expect(abs(peak - 0.5) < 0.02, "\(peak)")
    }

    /// A click on the last minute asks, then puts it on the first free track, as a step to undo.
    @Test func clickOffersTheLastMinute() async throws {
        let scratch = try Scratch(), model = try AppModel(store: LibraryStore(location: scratch.url.appending(path: "Library.sqlite"))), sampler = model.sampler
        sampler.put(try sound(0.5), named: "Sine", on: 0)
        // Without the engine: a whole minute of it, louder and louder, then again.
        let recorder = sampler.player.recorder, buffers = UnsafeMutablePointer<UnsafeMutablePointer<Float>>.allocate(capacity: 2)
        for channel in 0..<2 { buffers[channel] = .allocate(capacity: 512) }
        defer {
            for channel in 0..<2 { buffers[channel].deallocate() }
            buffers.deallocate()
        }
        recorder.prepare(sampleRate: 8000, speakers: [.left, .right])
        for block in 0..<800 {
            let level = Float(block % 160) / 160
            for frame in 0..<512 { (buffers[0][frame], buffers[1][frame]) = (level * Float(sin(Double(frame))), level * level * Float(cos(Double(frame)))) }
            recorder.write(buffers, channels: 2, 512, loudest: level, isQuiet: level == 0)
            if block % 200 == 199 { recorder.prepare(sampleRate: 8000, speakers: [.left, .right]) }
        }
        let window = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: 1220, height: 864), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        (window.titlebarAppearsTransparent, window.titleVisibility) = (true, .hidden)
        window.contentView = ClickableRecorderView(rootView: SamplerView(model: model))
        window.orderFrontRegardless()
        defer { window.close() }
        let content = try #require(window.contentView)
        try await wait { model.window.sampler === window && !views(SamplerRecorderNSView.self, in: content).isEmpty }
        try await Task.sleep(for: .milliseconds(300))
        try picture("RECORDER_PICTURE", of: content.superview ?? content)
        let view = try #require(views(SamplerRecorderNSView.self, in: content).first), place = view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        #expect(view.bounds.size == SamplerRecorderPicture.size)
        func click() async throws {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                NSApp.postEvent(try #require(NSEvent.mouseEvent(with: type, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                                context: nil, eventNumber: 0, clickCount: 1, pressure: 1)), atStart: false)
                try await Task.sleep(for: .milliseconds(25))
            }
        }
        func button(_ title: String) -> NSButton? { window.attachedSheet?.contentView.flatMap { views(NSButton.self, in: $0).first { $0.title == title } } }
        try await click()
        try await wait { button("Import") != nil }
        button("Cancel")?.performClick(nil)
        try await wait { window.attachedSheet == nil && sampler.offer == nil }
        #expect(sampler.tracks[1].isFree && sampler.playsAllTracks)
        try await click()
        try await wait { button("Import") != nil }
        button("Import")?.performClick(nil)
        try await wait { sampler.tracks[1].sample != nil && window.attachedSheet == nil }
        let sample = try #require(sampler.tracks[1].sample)
        #expect(sampler.selection == 1 && sampler.tracks[1].name == "Resample 1" && abs(sample.frames - 409_600) < 1200, "\(sample.frames)")
        #expect(!sampler.playsAllTracks, "the keys only play what was imported")
        #expect(sampler.undo() && sampler.tracks[1].isFree)
        #expect(sampler.redo() && sampler.tracks[1].sample === sample)
        // Without a free one, in place of the one selected.
        for strip in sampler.freeTracks { sampler.put(try sound(0.1), named: "Full", on: strip) }
        sampler.selection = 3
        try await click()
        try await wait { button("Replace") != nil }
        button("Replace")?.performClick(nil)
        try await wait { sampler.tracks[3].name == "Resample 2" }
        #expect(sampler.undo() && sampler.tracks[3].name == "Full")
    }
}
