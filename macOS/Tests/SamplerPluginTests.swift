import AVFoundation
import Testing
@testable import Soundiver

/// The sampler as its plug-in plays it: the DAW's blocks and notes.
@Suite struct SamplerHostTests {
    private let host: SamplerHost
    private let sound: SampleData
    private let effects = (0..<SamplerRenderer.stripCount).map { _ in EffectChainRenderer() }

    /// One track with a sound that is always at 0.5, so that where a note starts is seen.
    init() throws {
        let buffer = AVAudioPCMBuffer(pcmFormat: .float(sampleRate: 48000, channels: 1), frameCapacity: 48000)!
        buffer.frameLength = 48000
        for frame in 0..<48000 { buffer.floatChannelData![0][frame] = 0.5 }
        sound = try SampleData(buffer)
        host = SamplerHost(renderer: SamplerRenderer(effects: effects))
    }

    private func start(_ speakers: [Speaker] = [.left, .right], _ change: (inout SamplerHost.Keyboard) -> Void = { _ in }) {
        host.prepare(sampleRate: 48000, speakers: speakers)
        let region = SampleRegion(frames: sound.frames)
        _ = host.renderer.setTracks([SamplerRenderer.Track(sampleID: 1, channels: sound.channels, sampleRate: 48000, region: region)])
        var keyboard = SamplerHost.Keyboard(tracks: 1)
        change(&keyboard)
        host.setKeyboard(keyboard)
    }

    private func render(_ frames: Int, _ messages: [SamplerHost.Message] = [], channels: Int = 2) -> [[Float]] {
        let buffer = AVAudioPCMBuffer(pcmFormat: .float(sampleRate: 48000, channels: channels), frameCapacity: AVAudioFrameCount(frames))!
        buffer.frameLength = buffer.frameCapacity
        messages.withUnsafeBufferPointer { host.render(buffer.floatChannelData!, channels: channels, frames: frames, messages: $0) }
        return (0..<channels).map { Array(UnsafeBufferPointer(start: buffer.floatChannelData![$0], count: frames)) }
    }

    private func on(_ note: UInt8, at frame: Int = 0) -> SamplerHost.Message { .init(frame: frame, status: 0x90, first: note, second: 127) }
    private func off(_ note: UInt8, at frame: Int = 0) -> SamplerHost.Message { .init(frame: frame, status: 0x80, first: note) }

    /// In the very first block of a project that has just been opened too.
    @Test func notesStartOnTheirFrame() throws {
        start()
        let left = render(512, [on(60, at: 200)])[0]
        #expect(left[..<200].allSatisfy { $0 == 0 })
        let first = try #require(left.firstIndex { $0 != 0 })
        #expect((200...202).contains(first))
        #expect(host.pressedNotes == [60])
    }

    @Test func releasedNotesEnd() {
        start()
        _ = render(4800, [on(60)])
        _ = render(4800, [off(60)])
        for _ in 0..<20 { _ = render(4800) }
        #expect(render(480)[0].allSatisfy { $0 == 0 })
        #expect(host.pressedNotes.isEmpty)
    }

    @Test func pedalAndHoldKeepNotes() {
        start()
        _ = render(480, [.init(status: 0xB0, first: 64, second: 127), on(60), off(60, at: 100)])
        #expect(host.pressedNotes == [60])
        _ = render(480, [.init(status: 0xB0, first: 64, second: 0)])
        #expect(host.pressedNotes.isEmpty)
        start { $0.holdsNotes = true }
        _ = render(480, [on(62), off(62, at: 100)])
        #expect(host.pressedNotes == [62])
        _ = render(480, [on(62)])
        #expect(host.pressedNotes.isEmpty)
    }

    @Test func speakersFollowTheTrack() {
        #expect(SamplerHost.format(for: [.left, .right]) == .stereo)
        #expect(SamplerHost.format(for: ChannelFormat.surround51.speakers.reversed()) == .surround51)
        #expect(SamplerHost.format(for: [.center]) == .stereo)
        // Pro Tools and Logic have the center before the right one: each speaker still gets its own.
        let film: [Speaker] = [.left, .center, .right, .leftSurround, .rightSurround, .lfe]
        let gains = SamplerHost.map(.surround51, to: film).gains
        for (output, speaker) in film.enumerated() {
            #expect(gains[output] == ChannelFormat.surround51.speakers.map { $0 == speaker ? 1 : 0 })
        }
    }
}

/// What goes from the app to the Host plug-in.
@Suite struct SamplerLinkTests {
    /// Memory of its own: the user's app may be open, and so may a Host.
    private final class Memory {
        let name = "/mago.Soundiver.t\(UInt32.random(in: 0...UInt32.max))"
        let link: SamplerLink
        init() throws { link = try #require(SamplerLink(name: name)) }
        deinit { SamplerLink.remove(name) }
    }

    /// Both sides, each with its own blocks and clock. What the Host gets.
    private func play(_ link: SamplerLink, seconds: Double, rate: Double = 48000, faster: Double = 1, strip: Int = SamplerRenderer.master, signal: (Int) -> Float) -> [Float] {
        let writer = SamplerLinkWriter(link), reader = SamplerLinkReader(link), written = 512, read = 480
        writer.prepare(sampleRate: 48000, speakers: [.left, .right])
        let source = UnsafeMutablePointer<UnsafeMutablePointer<Float>>.allocate(capacity: 1), target = UnsafeMutablePointer<UnsafeMutablePointer<Float>>.allocate(capacity: 1)
        source[0] = .allocate(capacity: written)
        target[0] = .allocate(capacity: read)
        defer {
            source[0].deallocate()
            target[0].deallocate()
            source.deallocate()
            target.deallocate()
        }
        var result: [Float] = [], frame = 0
        while Double(result.count) < seconds * rate {
            while Double(frame) < Double(result.count) / rate * 48000 * faster {
                for index in 0..<written { source[0][index] = signal(frame + index) }
                writer.begin()
                writer.write(source, channels: 1, strip: strip, written)
                writer.advance(written)
                writer.end(written)
                frame += written
            }
            target[0].update(repeating: 0, count: read)
            reader.read(strip, into: target, channels: 1, frames: read, sampleRate: rate) { _, output, channel in output == channel ? 1 : 0 }
            result += UnsafeBufferPointer(start: target[0], count: read)
        }
        #expect(reader.status == .receiving)
        return result
    }

    @Test func soundIsReceivedSampleForSample() throws {
        let received = try play(Memory().link, seconds: 2) { Float($0) }
        #expect(received[0] == 0)
        #expect(zip(received[48000...], received[48001...]).allSatisfy { $1 - $0 == 1 })
    }

    /// Two clocks that don't agree, and another rate in the DAW: it never stops nor clicks.
    @Test(arguments: [(48000.0, 1.0003), (48000, 0.9997), (44100, 1)]) func clocksThatDriftDontClick(rate: Double, faster: Double) throws {
        let received = try play(Memory().link, seconds: 40, rate: rate, faster: faster) { Float(sin(2 * .pi * 100 * Double($0) / 48000)) }
        let steady = received[Int(rate)...]
        let step = Float(2 * Double.pi * 100 / rate) * 1.05
        #expect(zip(steady, steady.dropFirst()).allSatisfy { abs($1 - $0) < step })
        #expect(steady.suffix(4800).max()! > 0.99)
    }

    /// What its meter shows is what comes from the app, not what the track already has.
    @Test func meterShowsWhatIsReceived() throws {
        let link = try Memory().link, writer = SamplerLinkWriter(link), reader = SamplerLinkReader(link), frames = 256
        let block = UnsafeMutablePointer<UnsafeMutablePointer<Float>>.allocate(capacity: 2)
        for channel in 0..<2 { block[channel] = .allocate(capacity: frames) }
        defer {
            for channel in 0..<2 { block[channel].deallocate() }
            block.deallocate()
        }
        writer.prepare(sampleRate: 48000, speakers: [.left, .right])
        for _ in 0..<40 {
            for (channel, level) in [Float(-0.5), 0.25].enumerated() { block[channel].update(repeating: level, count: frames) }
            writer.begin()
            writer.write(block, channels: 2, strip: SamplerRenderer.master, frames)
            writer.advance(frames)
            writer.end(frames)
            for channel in 0..<2 { block[channel].update(repeating: 0.9, count: frames) }
            reader.read(SamplerRenderer.master, into: block, channels: 2, frames: frames, sampleRate: 48000) { _, output, channel in output == channel ? 1 : 0 }
        }
        #expect(reader.status == .receiving && abs(block[0][0] - 0.4) < 1e-6 && abs(block[1][0] - 1.15) < 1e-6)
        #expect(reader.takePeaks(outputs: 2) == [0.5, 0.25] && reader.takePeaks(outputs: 3) == [0, 0, 0])
    }

    /// "Track 1" is the first of the mixer, once tracks were moved too.
    @Test func tracksAreInTheOrderOfTheMixer() throws {
        let memory = try Memory(), writer = SamplerLinkWriter(memory.link), block = UnsafeMutablePointer<UnsafeMutablePointer<Float>>.allocate(capacity: 1)
        block[0] = .allocate(capacity: 1)
        defer {
            block[0].deallocate()
            block.deallocate()
        }
        writer.setOrder([2, 0, 1, 3, 4, 5, 6, 7])
        memory.link[.readTime] = SamplerLink.now
        writer.begin()
        for strip in 0..<SamplerRenderer.stripCount {
            block[0][0] = Float(strip + 1)
            writer.write(block, channels: 1, strip: strip, 1)
        }
        #expect((0..<SamplerRenderer.stripCount).map { memory.link.buffer($0, 0)[0] } == [3, 1, 2, 4, 5, 6, 7, 8, 9])
    }

    @Test func nothingIsReceivedOnceTheAppHasStopped() throws {
        let link = try Memory().link
        _ = play(link, seconds: 1) { _ in 1 }
        Thread.sleep(forTimeInterval: 0.3)
        let output = UnsafeMutablePointer<UnsafeMutablePointer<Float>>.allocate(capacity: 1), reader = SamplerLinkReader(link)
        output[0] = .allocate(capacity: 480)
        output[0].update(repeating: 0, count: 480)
        defer {
            output[0].deallocate()
            output.deallocate()
        }
        reader.read(SamplerRenderer.master, into: output, channels: 1, frames: 480, sampleRate: 48000) { _, _, _ in 1 }
        #expect(reader.status == .silent)
        #expect((0..<480).allSatisfy { output[0][$0] == 0 })
    }

    @Test func namesAreCutBetweenLetters() throws {
        let link = try Memory().link
        link.setName("Pluie d’été", of: 3)
        #expect(link.name(of: 3) == "Pluie d’été")
        link.setName(String(repeating: "é", count: 32) + "x", of: 3)
        #expect(link.name(of: 3) == String(repeating: "é", count: 32))
        link.setName("a" + String(repeating: "é", count: 40), of: 3)
        #expect(link.name(of: 3) == "a" + String(repeating: "é", count: 31))
        #expect(link.name(of: 2).isEmpty)
    }

    private func gains(_ format: ChannelFormat, on track: [Speaker]) -> [[Float]] {
        let levels = HostLevels(), packed = SamplerLink.packed(format.speakers)
        levels.setSpeakers(track)
        return track.indices.map { output in format.speakers.indices.map { levels.level(packed, output, $0) } }
    }

    @Test func trackOnlyGetsItsOwnSpeakers() {
        // L R C LFE Ls Rs on a stereo track: L and R as they are, nothing of the others.
        #expect(gains(.surround51, on: [.left, .right]) == [[1, 0, 0, 0, 0, 0], [0, 1, 0, 0, 0, 0]])
        #expect(gains(.stereo, on: ChannelFormat.surround51.speakers) == [[1, 0], [0, 1], [0, 0], [0, 0], [0, 0], [0, 0]])
        // The rears of 7.1 are the corners of 5.1.
        let folded = gains(.surround71, on: ChannelFormat.surround51.speakers)
        #expect(folded[4][ChannelFormat.surround71.speakers.firstIndex(of: .leftRearSurround)!] == 1)
        #expect(folded[4].reduce(0, +) == 1)
        // Mono gets both sides.
        #expect(gains(.stereo, on: [.center]) == [[0.5, 0.5]])
    }
}
