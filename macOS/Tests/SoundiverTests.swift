import AppKit
import AVFoundation
import SwiftUI
import Synchronization
import Testing
import simd
@testable import Soundiver

struct Scratch: ~Copyable {
    let url = URL.temporaryDirectory.appending(path: "SoundiverTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    init() throws { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: url) }

    /// A sine per channel, silent before `onset`.
    func tone(_ name: String, frequencies: [Double], seconds: Double = 1, rate: Double = 48000, level: Float = 0.25, onset: Int = 0,
              encoding: WAVWriter.Encoding = .int24, description: String = "") throws -> URL {
        let file = url.appending(path: name)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let writer = try WAVWriter(url: file, sampleRate: Int(rate), channels: frequencies.count, encoding: encoding, description: description)
        let buffer = AVAudioPCMBuffer(pcmFormat: .float(sampleRate: rate, channels: frequencies.count), frameCapacity: AVAudioFrameCount(seconds * rate))!
        buffer.frameLength = buffer.frameCapacity
        for (channel, frequency) in frequencies.enumerated() {
            for i in 0..<Int(buffer.frameLength) {
                buffer.floatChannelData![channel][i] = i < onset ? 0 : level * Float(sin(2 * .pi * frequency * Double(i - onset) / rate))
            }
        }
        try writer.write(buffer)
        try writer.close()
        return file
    }
}

private func samples(_ url: URL) throws -> (channels: [[Float]], rate: Double) {
    let file = try AVAudioFile(forReading: url)
    let buffer = try file.makeBuffer(AVAudioFrameCount(file.length))
    try buffer.fill(from: file)
    return ((0..<Int(buffer.format.channelCount)).map { Array(UnsafeBufferPointer(start: buffer.floatChannelData![$0], count: Int(buffer.frameLength))) }, file.fileFormat.sampleRate)
}

/// From the zero crossings of the middle of the sound.
func frequency(_ samples: [Float], rate: Double) -> Double {
    let middle = Array(samples[samples.count / 4..<samples.count * 3 / 4])
    let crossings = middle.indices.dropFirst().filter { middle[$0 - 1] < 0 && middle[$0] >= 0 }
    return Double(crossings.count - 1) * rate / Double(crossings.last! - crossings.first!)
}

private func level(_ samples: [Float]) -> Float { samples[samples.count / 4..<samples.count * 3 / 4].map(abs).max()! }

private let session = Renderer.Output(sampleRate: 48000, encoding: .int24)

/// The first channels of the source, in a file of `channels` channels.
private func render(_ source: URL, frames: Range<Int>, settings: AudioSettings, to output: URL, channels: Int = 1, as format: Renderer.Output = session) async throws {
    let available = try Int(AVAudioFile(forReading: source).processingFormat.channelCount)
    try await Renderer.render(source, frames: frames, settings: settings, to: [.init(url: output, sourceChannels: 0..<min(channels, available), channels: channels)], as: format)
}

@Suite struct RendererTests {
    @Test func untouchedPortionIsExact() async throws {
        let scratch = try Scratch()
        let source = try scratch.tone("a.wav", frequencies: [440])
        let output = scratch.url.appending(path: "out.wav")
        try await render(source, frames: 10_000..<30_000, settings: .init(), to: output)
        #expect(try samples(output).channels[0] == Array(samples(source).channels[0][10_000..<30_000]))
    }

    @Test(arguments: [-12.0, 7, 24]) func tapePitchChangesLength(semitones: Double) async throws {
        let scratch = try Scratch()
        let source = try scratch.tone("a.wav", frequencies: [440], seconds: 2)
        let output = scratch.url.appending(path: "out.wav")
        try await render(source, frames: 0..<96_000, settings: .init(semitones: semitones), to: output)
        let result = try samples(output).channels[0], ratio = pow(2, semitones / 12)
        #expect(abs(Double(result.count) - 96_000 / ratio) <= 1)
        #expect(abs(frequency(result, rate: 48000) - 440 * ratio) < 0.5)
        #expect(abs(level(result) - 0.25) < 0.003)
    }

    @Test(arguments: [-12.0, 7]) func keptLengthStaysAligned(semitones: Double) async throws {
        let scratch = try Scratch()
        let source = try scratch.tone("a.wav", frequencies: [1000], seconds: 2, onset: 24_000)
        let output = scratch.url.appending(path: "out.wav")
        try await render(source, frames: 0..<96_000, settings: .init(semitones: semitones, keepsLength: true), to: output)
        let result = try samples(output).channels[0]
        #expect(result.count == 96_000)
        #expect(abs(frequency(Array(result[40_000...]), rate: 48000) - 1000 * pow(2, semitones / 12)) < 5)
        let onset = result.firstIndex { abs($0) > 0.1 }!
        #expect(abs(onset - 24_000) < 600, "starts \(onset - 24_000) samples off")
    }

    @Test func convertsRateAndAppliesGain() async throws {
        let scratch = try Scratch()
        let source = try scratch.tone("a.wav", frequencies: [1000], rate: 96000, onset: 9600)
        let output = scratch.url.appending(path: "out.wav")
        try await render(source, frames: 0..<96_000, settings: .init(gain: 6), to: output)
        let (channels, rate) = try samples(output)
        #expect(rate == 48000 && channels[0].count == 48_000)
        #expect(abs(level(channels[0]) - 0.25 * 1.9953) < 0.005)
        let onset = channels[0].firstIndex { abs($0) > 0.02 }!
        #expect(abs(onset - 4800) < 4, "starts \(onset - 4800) samples off")
    }

    @Test(arguments: [WAVWriter.Encoding.int16, .int24, .float32]) func fitsTheTrack(encoding: WAVWriter.Encoding) async throws {
        let scratch = try Scratch()
        let mono = try scratch.tone("mono.wav", frequencies: [440]), stereo = try scratch.tone("stereo.wav", frequencies: [440, 880])
        let output = scratch.url.appending(path: "out.wav")
        try await render(mono, frames: 0..<48_000, settings: .init(), to: output, channels: 2, as: .init(sampleRate: 48000, encoding: encoding))
        var result = try samples(output).channels
        #expect(result.count == 2)
        #expect(abs(level(result[0]) - 0.25) < 0.001 && abs(level(result[1]) - 0.25) < 0.001)
        try await render(stereo, frames: 0..<48_000, settings: .init(), to: output, channels: 1, as: .init(sampleRate: 48000, encoding: encoding))
        result = try samples(output).channels
        // The first channel, not a mix.
        #expect(result.count == 1 && abs(frequency(result[0], rate: 48000) - 440) < 1 && abs(level(result[0]) - 0.25) < 0.001)
        try await render(stereo, frames: 0..<48_000, settings: .init(semitones: 3, keepsLength: true), to: output, channels: 6, as: .init(sampleRate: 48000, encoding: encoding))
        result = try samples(output).channels
        #expect(result.count == 6 && result[0].count == 48_000)
        #expect(level(result[0]) > 0.2 && level(result[5]) < 0.001)
    }

    @Test func clipsInsteadOfWrapping() async throws {
        let scratch = try Scratch()
        let source = try scratch.tone("a.wav", frequencies: [440], level: 0.9)
        let output = scratch.url.appending(path: "out.wav")
        try await render(source, frames: 0..<48_000, settings: .init(gain: 12), to: output)
        let result = try samples(output).channels[0]
        // A wrapped sample jumps from one end to the other.
        #expect(zip(result, result.dropFirst()).allSatisfy { abs($0 - $1) < 0.5 })
    }
}

@Suite struct StereoPanTests {
    @Test func levelsAndText() {
        #expect(StereoPan().levels == [1, 1] && StereoPan().text == "C")
        #expect(StereoPan(-1).levels == [1, 0] && StereoPan(-1).text == "L 100")
        #expect(StereoPan(1).levels == [0, 1] && StereoPan(1).text == "R 100")
        // -3 dB halfway.
        #expect(abs(StereoPan(0.5).levels[0] - 0.7071) < 0.001 && StereoPan(0.5).levels[1] == 1)
        // On steps of 0.01, never past the ends, and never "L 0".
        #expect(StereoPan(-0.304).position == -0.3 && StereoPan(-0.304).text == "L 30")
        #expect(StereoPan(3).position == 1 && StereoPan(-0.001).isCentered && StereoPan(-0.001).text == "C")
    }

    @Test func onlyTwoChannels() {
        let pan = StereoPan(-1)
        #expect(pan.levels(channels: 1) == [1] && pan.levels(channels: 6) == .init(repeating: 1, count: 6))
        #expect(pan.applied(to: ChannelMap(from: 1, to: 1)) == ChannelMap(from: 1, to: 1))
        #expect(pan.applied(to: ChannelMap(from: 2, to: 2)).gains == [[1, 0], [0, 0]])
    }

    @Test func comesAfterTheConversionAndBeforeTheRouting() {
        var settings = AudioSettings(decodesMS: true)
        settings.pan = StereoPan(1)
        // Only the right side of the decoded sound: M − S.
        #expect(settings.channelMap(from: 2).gains == [[0, 0], [1, -1]])
        settings.spottedChannels = [1]
        #expect(settings.channelMap(from: 2).gains == [[1, -1]])
        // Folded to one output after the pan: the left side alone.
        let heard = HeardChannels(conversion: ChannelMap(from: 2, to: 2), routing: ChannelMap(from: 2, to: 1))
        #expect(heard.map(StereoImage(pan: StereoPan(-1))).gains == [[0.5, 0]] && heard.count == 1)
    }

    @Test func isSpotted() async throws {
        let scratch = try Scratch()
        let source = try scratch.tone("stereo.wav", frequencies: [440, 880])
        let output = scratch.url.appending(path: "out.wav")
        var settings = AudioSettings()
        settings.pan = StereoPan(-0.5)
        try await render(source, frames: 0..<48_000, settings: settings, to: output, channels: 2)
        let result = try samples(output).channels
        #expect(abs(level(result[0]) - 0.25) < 0.001)
        #expect(abs(level(result[1]) - 0.25 * 0.7071) < 0.001)
    }
}

@Suite struct StereoWidthTests {
    @Test func positionsAndText() {
        #expect(StereoWidth().text == "100%" && StereoWidth().position == 0 && StereoWidth().isNormal)
        #expect(StereoWidth(position: -1).text == "Mono" && StereoWidth(position: -0.5).text == "50%")
        #expect(StereoWidth(position: 1).text == "400%" && StereoWidth(position: 3).amount == 4)
        // On steps of 5% over 100%.
        #expect(StereoWidth(position: 0.5).text == "250%" && StereoWidth(1.52).text == "150%")
        for percent in 0...400 {
            let width = StereoWidth(Double(percent) / 100)
            #expect(StereoWidth(position: width.position) == width)
        }
    }

    @Test func onlyTheSidesChange() {
        let stereo = ChannelMap(from: 2, to: 2)
        #expect(StereoWidth(0).applied(to: stereo).gains == [[0.5, 0.5], [0.5, 0.5]])
        #expect(StereoWidth(4).applied(to: stereo).gains == [[2.5, -1.5], [-1.5, 2.5]])
        #expect(StereoWidth(4).applied(to: ChannelMap(from: 6, to: 6)) == ChannelMap(from: 6, to: 6))
        // Decoded MS: M and four times S.
        var settings = AudioSettings(decodesMS: true)
        settings.width = StereoWidth(4)
        #expect(settings.channelMap(from: 2).gains == [[1, 4], [1, -4]])
        // Then the pan, then only the channels to spot.
        settings.pan = StereoPan(-1)
        #expect(settings.channelMap(from: 2).gains == [[1, 4], [0, 0]])
        settings.spottedChannels = [0]
        #expect(settings.channelMap(from: 2).gains == [[1, 4]])
    }

    @Test func soloHearsAChannelOfTheWidenedSound() {
        let heard = HeardChannels(conversion: ChannelMap(from: 2, to: 2), routing: nil, solo: ChannelSolo(channels: [0], outputs: nil))
        #expect(heard.map(StereoImage(width: StereoWidth(0))).gains == [[0.5, 0.5], [0, 0]])
        #expect(heard.map(StereoImage()).gains == [[1, 0], [0, 0]])
    }

    /// The waveform shown at each width against the sound that is spotted at that width.
    @Test func isShownAsSpotted() async throws {
        let scratch = try Scratch()
        let source = try scratch.tone("stereo.wav", frequencies: [440, 560], level: 0.2)
        func load(_ url: URL) async throws -> WaveformData {
            var waveform: WaveformData?
            for try await data in WaveformData.load(url) { waveform = data }
            return try #require(waveform)
        }
        let shown = try await load(source)
        for amount in [0, 0.25, 0.5, 0.8, 1, 1.5, 2, 3, 4] {
            var settings = AudioSettings()
            settings.width = StereoWidth(amount)
            let output = scratch.url.appending(path: "\(amount).wav")
            try await render(source, frames: 0..<48_000, settings: settings, to: output, channels: 2)
            let spotted = try await load(output)
            let samples = try await WaveformDetail.load(source, 1000..<2000)
            let widened = try await WaveformDetail.load(output, 1000..<2000)
            for channel in 0..<2 {
                let bins = shown.bins(of: channel, width: settings.width)
                #expect(bins.count == spotted.channels[channel].count)
                let differences = (0..<bins.count).map { bins[$0].high - spotted.channels[channel][$0].high }
                // Never under, and hardly over.
                #expect(differences.min()! > -0.001 && differences.max()! < 0.03)
                if [0, 0.5, 1, 2, 4].contains(amount) { #expect(differences.max()! < 0.001) }
                let exact = samples.samples(of: channel, width: settings.width)
                #expect((0..<1000).allSatisfy { abs(exact[$0] - widened.channels[channel][$0]) < 0.001 })
            }
        }
    }
}

@MainActor @Suite struct PanKnobTests {
    private final class Receiver: NSObject {
        var changes: [String] = []
        @objc func main(_ knob: KnobNSView) { changes.append("main") }
        @objc func second(_ knob: KnobNSView) { changes.append("second") }
    }

    /// Dragged to the right by `distance` points, from its middle.
    private func drag(_ knob: NSView, by distance: CGFloat, _ flags: NSEvent.ModifierFlags = [], clicks: Int = 1) throws {
        let window = try #require(knob.window)
        let middle = NSPoint(x: knob.frame.midX, y: knob.frame.midY)
        func event(_ type: NSEvent.EventType, _ x: CGFloat) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: NSPoint(x: middle.x + x, y: middle.y), modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1))
        }
        NSApp.postEvent(try event(.leftMouseDragged, distance), atStart: false)
        NSApp.postEvent(try event(.leftMouseUp, distance), atStart: false)
        knob.mouseDown(with: try event(.leftMouseDown, 0))
        // A reset doesn't wait for them.
        while NSApp.nextEvent(matching: [.leftMouseDragged, .leftMouseUp], until: nil, inMode: .eventTracking, dequeue: true) != nil {}
    }

    @Test func commandTurnsTheWidth() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 22, height: 22), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let knob = KnobNSView(frame: NSRect(x: 0, y: 0, width: 22, height: 22)), receiver = Receiver()
        window.contentView = knob
        knob.target = receiver
        knob.action = #selector(Receiver.main)
        knob.secondAction = #selector(Receiver.second)
        var held: [KnobNSView.Hand?] = []
        knob.shownChanged = { held.append($0) }

        try drag(knob, by: 500, .command)
        #expect(knob.secondValue == 1 && knob.doubleValue == 0 && receiver.changes == ["second"] && held == [.second, nil])
        try drag(knob, by: -30)
        #expect(knob.secondValue == 1 && knob.doubleValue == -0.4 && receiver.changes == ["second", "main"])
        // Each is reset on its own.
        try drag(knob, by: 0, [.command, .option])
        #expect(knob.secondValue == 0 && knob.doubleValue == -0.4)
        try drag(knob, by: 0, clicks: 2)
        #expect(knob.doubleValue == 0)
    }

    /// The sampler's knobs: nothing green, and ⌘ turns them as without it.
    @Test func commandDoesNothingWithoutASecondValue() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 22, height: 22), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let knob = KnobNSView(frame: NSRect(x: 0, y: 0, width: 22, height: 22)), receiver = Receiver()
        window.contentView = knob
        knob.target = receiver
        knob.action = #selector(Receiver.main)
        var held: [KnobNSView.Hand?] = []
        knob.shownChanged = { held.append($0) }

        try drag(knob, by: 30, .command)
        #expect(knob.secondValue == 0 && knob.doubleValue == 0.4 && receiver.changes == ["main"] && held == [.main, nil])
        try drag(knob, by: 0, [.command, .option])
        #expect(knob.doubleValue == 0)
    }

    /// The pitch slider: ⌘ drags the speed, ⌃ the pitch ten times slower from where it is.
    @Test func sliderHasOtherHands() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 208, height: 27), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let slider = ResettableNSSlider(frame: NSRect(x: 0, y: 0, width: 208, height: 27)), receiver = Receiver()
        window.contentView = slider
        slider.minValue = -24
        slider.maxValue = 24
        slider.secondValue = 0
        slider.fineScale = 0.1
        slider.target = receiver
        slider.action = #selector(Receiver.main)
        slider.secondAction = #selector(Receiver.second)
        var shown: [ResettableNSSlider.Hand?] = []
        slider.shownChanged = { shown.append($0) }
        // The travel is 208 - 15 - 8 points long.
        try drag(slider, by: 500, .command)
        #expect(slider.secondValue == 1 && slider.doubleValue == 0 && receiver.changes == ["second"] && shown == [.second, nil])
        try drag(slider, by: 92.5, .control)
        #expect(abs(slider.doubleValue - 2.4) < 1e-9 && slider.secondValue == 1 && shown.suffix(2) == [.fine, nil])
        try drag(slider, by: 0, [.command, .option])
        #expect(slider.secondValue == 0 && abs(slider.doubleValue - 2.4) < 1e-9)
        try drag(slider, by: 0, .option)
        #expect(slider.doubleValue == 0)
    }
}

@Suite struct ClippingSafetyTests {
    @Test func gainLeavesHalfADecibelUnderFullScale() {
        // -6.02 dBFS: +5.52 dB would leave 0.5 dB, the slider's step below is +5.5.
        #expect(AudioSettings.gainBelowClipping(peak: 0.5) == 5.5)
        #expect(AudioSettings.gainBelowClipping(peak: 1) == -0.5)
        // A float file over full scale.
        #expect(AudioSettings.gainBelowClipping(peak: 2) == -7)
        #expect(AudioSettings.gainBelowClipping(peak: 0.0001) == 24)
        #expect(AudioSettings.gainBelowClipping(peak: 1000) == -24)
        for peak: Float in [0.1, 0.3, 0.5, 0.7, 0.99, 1.5] {
            var settings = AudioSettings()
            settings.gain = AudioSettings.gainBelowClipping(peak: peak)
            #expect(20 * log10(peak * settings.linearGain) <= -0.5 + 1e-4)
        }
    }
}

@Suite struct PitchProgramTests {
    /// Copies its input: what comes out is exactly what went in.
    private let copy = PitchProgram(executable: "/bin/cp", arguments: "{input} {output}")

    @Test func argumentsAreSplitAndFilledIn() {
        let program = PitchProgram(executable: "/x", arguments: #"{input}  "{output}" --pitch={semitones} 'a b' c\ d {cents} {ratio}"#)
        let arguments = program.arguments(input: URL(filePath: "/tmp/in put.wav"), output: URL(filePath: "/tmp/out.wav"), change: PitchChange(semitones: 12))
        #expect(arguments == ["/tmp/in put.wav", "/tmp/out.wav", "--pitch=12", "a b", "c d", "1200", "2"])
        #expect(program.arguments(input: URL(filePath: "/i"), output: URL(filePath: "/o"), change: PitchChange(semitones: -7))[2] == "--pitch=-7")
        #expect(PitchProgram.split("  ") == [] && PitchProgram.split(#"a "" b"#) == ["a", "", "b"])
    }

    @Test func rendersThroughTheProgram() async throws {
        let scratch = try Scratch()
        let source = try scratch.tone("a.wav", frequencies: [440, 660])
        let output = scratch.url.appending(path: "out.wav")
        // Apple's Time Pitch would change it: the program alone does.
        let settings = AudioSettings(semitones: 7, keepsLength: true, program: copy)
        try await render(source, frames: 10_000..<30_000, settings: settings, to: output, channels: 2)
        let (result, original) = try (samples(output).channels, samples(source).channels)
        #expect(result[0] == Array(original[0][10_000..<30_000]) && result[1] == Array(original[1][10_000..<30_000]))
    }

    @Test func onlyWhenTheLengthIsKept() {
        #expect(AudioSettings(semitones: 7, keepsLength: true, program: copy).usesProgram)
        #expect(!AudioSettings(semitones: 7, keepsLength: false, program: copy).usesProgram)
        #expect(!AudioSettings(semitones: 0, keepsLength: true, program: copy).usesProgram)
        #expect(!AudioSettings(semitones: 7, keepsLength: true).usesProgram)
    }

    @Test func saysWhatWentWrong() async throws {
        let scratch = try Scratch()
        let source = try scratch.tone("a.wav", frequencies: [440])
        let output = scratch.url.appending(path: "out.wav")
        let failing = AudioSettings(semitones: 3, keepsLength: true, program: PitchProgram(executable: "/bin/ls", arguments: "/nothing/here"))
        await #expect(throws: PitchProgramError.self) { try await render(source, frames: 0..<48_000, settings: failing, to: output) }
        let missing = AudioSettings(semitones: 3, keepsLength: true, program: PitchProgram(executable: "/nothing/pitcher", arguments: "{input} {output}"))
        await #expect(throws: PitchProgramError.notFound("pitcher")) { try await render(source, frames: 0..<48_000, settings: missing, to: output) }
        let silent = AudioSettings(semitones: 3, keepsLength: true, program: PitchProgram(executable: "/usr/bin/true", arguments: ""))
        await #expect(throws: PitchProgramError.noOutput("true")) { try await render(source, frames: 0..<48_000, settings: silent, to: output) }
    }

    /// A pitch changed again before the program was launched: the render stops, without stopping a process that never ran.
    @Test func cancelledBeforeItsLaunch() async throws {
        let scratch = try Scratch()
        let input = try scratch.tone("a.wav", frequencies: [440])
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await copy.run(input: input, output: scratch.url.appending(path: "out.wav"), change: PitchChange(semitones: 3))
        }
        await #expect(throws: CancellationError.self) { try await task.value }

        let launcher = ProcessLauncher()
        launcher.cancel()
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/true")
        #expect(throws: CancellationError.self) { try launcher.launch(process) }
        #expect(!process.isRunning)
    }

    @Test func portionsCountFromTheRenderedPart() {
        let portions = Portions([100..<200, 300..<400])
        #expect(portions.relative(to: 100..<350).ranges == [0..<100, 200..<250])
    }

    /// No program follows the pitch line: a sound that has one goes to Time Pitch.
    @Test func leavesThePitchLineToTimePitch() {
        let line = PitchLine([.init(frame: 0, height: 0), .init(frame: 100, height: 0.5)])
        #expect(AudioSettings(semitones: 3, keepsLength: true, program: copy).usesProgram)
        #expect(!AudioSettings(semitones: 3, pitchLine: line, keepsLength: true, program: copy).usesProgram)
        #expect(!AudioSettings(semitones: 3, pitchLine: line, keepsLength: false, program: copy).usesProgram)
    }

    /// ⌘ on the pitch slider: from a quarter of the speed to four times, on steps of 1%, evenly in octaves along the slider.
    @Test func speedChangeSteps() {
        #expect(SpeedChange().text == "0%" && SpeedChange().isNormal && SpeedChange().position == 0)
        #expect(SpeedChange(position: 1).ratio == 4 && SpeedChange(position: 1).text == "+300%")
        #expect(SpeedChange(position: -1).ratio == 0.25 && SpeedChange(position: -1).text == "-75%")
        #expect(SpeedChange(position: 0.5).ratio == 2 && SpeedChange(1.234).text == "+23%" && SpeedChange(9).ratio == 4)
        for percent in -75...300 {
            let speed = SpeedChange(1 + Double(percent) / 100)
            #expect(speed.percent == percent && SpeedChange(position: speed.position) == speed)
        }
        #expect(Portions([100..<200, 300..<400]).scaled(by: 0.5).ranges == [50..<100, 150..<200])
    }

    /// The program changes the speed when it reads `{speed}`, with or without "Keep length"; without it, the pitch is tape's, after it.
    @Test func whoChangesTheSpeed() {
        let speeding = PitchProgram(executable: "/x", arguments: "{input} {output} {speed} {ratio}")
        let fast = SpeedChange(1.5)
        #expect(speeding.followsSpeed && !copy.followsSpeed)
        #expect(PitchProgramPreset.all.allSatisfy { PitchProgram(executable: "/x", arguments: $0.arguments).followsSpeed })
        #expect(speeding.arguments(input: URL(filePath: "/i"), output: URL(filePath: "/o"), change: PitchChange(semitones: 12, speed: 1.5))[2...3] == ["1.5", "2"])
        let kept = AudioSettings(semitones: 3, keepsLength: true, speedChange: fast, program: speeding)
        #expect(kept.programPitches && kept.programSpeeds && kept.programChange == PitchChange(semitones: 3, speed: 1.5))
        let tape = AudioSettings(semitones: 3, keepsLength: false, speedChange: fast, program: speeding)
        #expect(!tape.programPitches && tape.programSpeeds && tape.programChange == PitchChange(speed: 1.5))
        #expect(!AudioSettings(keepsLength: true, program: speeding).usesProgram)
        // Without `{speed}`, Time Pitch does it, after the program's pitch.
        let pitching = AudioSettings(semitones: 3, keepsLength: true, speedChange: fast, program: copy)
        #expect(pitching.programPitches && !pitching.programSpeeds && pitching.programChange == PitchChange(semitones: 3))
        #expect(!AudioSettings(keepsLength: true, speedChange: fast, program: copy).usesProgram)
        // With a pitch line, Time Pitch does both.
        let line = PitchLine([.init(frame: 0, height: 0), .init(frame: 100, height: 0.5)])
        #expect(!AudioSettings(pitchLine: line, keepsLength: true, speedChange: fast, program: speeding).usesProgram)
        #expect(AudioSettings(pitchLine: line, keepsLength: false, speedChange: fast, program: speeding).programSpeeds)
        // What the program wrote is shorter: the lines left to do follow it.
        let clipGain = ClipGain([.init(frame: 1_000, height: 0.5), .init(frame: 4_000, height: 0)])
        let after = AudioSettings(clipGain: clipGain, pitchLine: line, keepsLength: false, speedChange: SpeedChange(2), program: speeding).afterProgram(from: 1_000)
        #expect(after.clipGain.points.map(\.frame) == [0, 1_500] && after.pitchLine.points.map(\.frame) == [-500, -450])
        #expect(after.program == nil && after.speedChange.isNormal)
        // Lengths: like tape, then the speed change.
        #expect(AudioSettings(speedChange: SpeedChange(2)).playedLength(of: 0..<1000) == 500)
        #expect(AudioSettings(semitones: 12, speedChange: SpeedChange(0.5)).playedLength(of: 0..<1000) == 1000)
        #expect(AudioSettings(semitones: 12, keepsLength: true, speedChange: SpeedChange(0.5)).playedLength(of: 0..<1000) == 2000)
    }

    /// A program given the speed writes a shorter or longer file, which is spotted as it is.
    @Test func programWritesAnotherLength() async throws {
        let scratch = try Scratch()
        let source = try scratch.tone("a.wav", frequencies: [440])
        let short = try scratch.tone("short.wav", frequencies: [440], seconds: 0.5, encoding: .float32)
        let told = scratch.url.appending(path: "speed.txt")
        let script = scratch.url.appending(path: "speeder")
        try "#!/bin/sh\necho \"$3\" > '\(told.path)'\ncp '\(short.path)' \"$2\"\n".write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let program = PitchProgram(executable: script.path, arguments: "{input} {output} {speed}")
        let output = scratch.url.appending(path: "out.wav")
        try await render(source, frames: 0..<48_000, settings: AudioSettings(keepsLength: true, speedChange: SpeedChange(2), program: program), to: output)
        #expect(try samples(output).channels[0].count == 24_000)
        #expect(try String(contentsOf: told, encoding: .utf8) == "2\n")
    }

    /// A program only has its own presets, whatever its version is called.
    @Test(arguments: [("rubberband", "Rubber Band", 2), ("rubberband-r3", "Rubber Band", 2), ("sox", "SoX", 1), ("sox_ng", "SoX", 1),
                      ("rubberbander", "", 0), ("my-pitcher", "", 0), ("", "", 0)])
    func presetsOfTheProgram(name: String, prefix: String, count: Int) {
        let presets = PitchProgramPreset.presets(for: name)
        #expect(presets.count == count)
        #expect(presets.allSatisfy { $0.name.hasPrefix(prefix) })
    }

    /// Another program never keeps the arguments of the last one.
    @Test func choosingAProgram() {
        var program = PitchProgram()
        program.choose("/a/sox")
        #expect(program.preset?.name == "SoX")
        program.choose("/a/rubberband-r3")
        #expect(program.preset?.name == "Rubber Band: Finer")
        program.preset = program.presets[1]
        program.choose("/a/rubberband")
        #expect(program.preset?.name == "Rubber Band: Faster")
        program.choose("/a/mine")
        #expect(program.preset == nil && program.arguments == PitchProgramPreset.plainArguments)
        // Arguments written by hand stay, those of another program's preset don't.
        #expect(PitchProgramPreset.arguments("{input} {output} pitch {cents} tempo {speed}", for: "rubberband-r3") == PitchProgramPreset.presets(for: "rubberband")[0].arguments)
        #expect(PitchProgramPreset.arguments("--mine {input}", for: "sox") == "--mine {input}")
    }

    /// A program chosen elsewhere is copied as it is, next to another of the same name, and only once.
    @Test func copiesProgramsToTheFolder() throws {
        let scratch = try Scratch()
        let folder = PitchProgramFolder(url: scratch.url.appending(path: "Programs", directoryHint: .isDirectory))
        func program(_ path: String, _ text: String) throws -> URL {
            let file = scratch.url.appending(path: path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path(percentEncoded: false))
            return file
        }
        let first = try program("a/sox", "1"), second = try program("b/sox", "2"), link = scratch.url.appending(path: "sox")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: first)
        #expect(!folder.contains(first))
        let copy = try folder.copy(link)
        #expect(copy.lastPathComponent == "sox" && folder.contains(copy))
        #expect(try FileManager.default.attributesOfItem(atPath: copy.path(percentEncoded: false))[.type] as? FileAttributeType == .typeRegular)
        #expect(try folder.copy(first) == copy)
        let other = try folder.copy(second)
        #expect(other.lastPathComponent == "sox-2" && PitchProgram(executable: other.path(percentEncoded: false)).exists)
        #expect(try String(contentsOf: copy, encoding: .utf8) == "1" && String(contentsOf: other, encoding: .utf8) == "2")
        #expect(PitchProgram(executable: other.path(percentEncoded: false)).presets.map(\.name) == ["SoX"])
        #expect(try folder.copy(program("c/pitch.sh", "3")).lastPathComponent == "pitch.sh")
    }

    /// While the speed is dragged, what plays goes on, and the program only renders it once it has settled.
    @MainActor @Test func rendersADraggedSpeedOnce() async throws {
        let scratch = try Scratch()
        let source = try scratch.tone("a.wav", frequencies: [440], seconds: 10)
        let log = scratch.url.appending(path: "launches.txt")
        let script = #"-c 'echo x >> "$3"; cp "$0" "$1"' {input} {output} {speed} "#
        let program = PitchProgram(executable: "/bin/sh", arguments: script + "\"\(log.path(percentEncoded: false))\"")
        func launches() -> Int { (try? String(contentsOf: log, encoding: .utf8))?.split(separator: "\n").count ?? 0 }
        func waitUntil(_ condition: () -> Bool) async throws {
            for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        }
        let player = PreviewPlayer(routing: OutputRouting(), effects: EffectChain())
        player.volume = 0
        player.settings = AudioSettings(semitones: 3, keepsLength: true, program: program)
        player.play(source, Portions([0..<480_000]))
        try await waitUntil { player.position != nil }
        #expect(launches() == 1 && player.position != nil)
        for step in 1...20 {
            player.settings.speedChange = SpeedChange(1 + Double(step) / 100)
            #expect(player.position != nil, "silent during the drag")
        }
        try await waitUntil { launches() > 1 }
        try await waitUntil { player.position != nil }
        try await Task.sleep(for: .milliseconds(300))
        #expect(launches() == 2 && player.isPlaying && player.error == nil)
        // Stopped before the speed has settled: nothing starts again.
        player.settings.speedChange = SpeedChange()
        player.stop()
        try await Task.sleep(for: .milliseconds(400))
        #expect(launches() == 2 && !player.isPlaying)
    }
}

@Suite struct MetadataTests {
    @Test func broadcastWAV() throws {
        let scratch = try Scratch()
        let url = try scratch.tone("a.wav", frequencies: [1, 2, 3], seconds: 0.5, rate: 96000, description: "Porte en bois, fermée\r\ndeuxième prise")
        #expect(try AudioMetadata.read(url) == .init(duration: 0.5, channels: 3, sampleRate: 96000, bitDepth: 24, description: "Porte en bois, fermée deuxième prise"))
    }

    /// What a Sound Devices recorder writes: only its note is a description.
    @Test(arguments: [("sNOTE=ambiance parking, vent\r\n", "ambiance parking, vent"), ("sNOTE=\r\n", ""), ("", "")])
    func fieldRecorder(note: String, description: String) throws {
        let scratch = try Scratch()
        let url = try scratch.tone("a.wav", frequencies: [1], description: "sSPEED=024.000-ND\r\nsTAKE=07\r\nsUBITS=$00000000\r\n\(note)sTRK1=Mix L\r\nsTRK7")
        #expect(try AudioMetadata.read(url).description == description)
    }

    /// "1 (MixL)" on the waveform: the names of the recorder's tracks.
    @Test func channelNames() throws {
        let scratch = try Scratch()
        let broadcast = try scratch.tone("a.wav", frequencies: [440, 440, 440], seconds: 0.1, description: "sTAKE=01\r\nsTRK1=MixL\r\nsTRK2=MixR\r\nsTRK3=\r\n")
        #expect(AudioMetadata.channelNames(of: broadcast) == [0: "MixL", 1: "MixR"])
        #expect(AudioMetadata.channelNames(of: try scratch.tone("b.wav", frequencies: [440, 440], seconds: 0.1, description: "Rain")).isEmpty)

        // iXML comes first, at the place of each track in the file.
        let ixml = """
            <?xml version="1.0"?><BWFXML><TRACK_LIST><TRACK_COUNT>2</TRACK_COUNT>
            <TRACK><CHANNEL_INDEX>3</CHANNEL_INDEX><INTERLEAVE_INDEX>2</INTERLEAVE_INDEX><NAME>Boom</NAME></TRACK>
            <TRACK><CHANNEL_INDEX>1</CHANNEL_INDEX><INTERLEAVE_INDEX>1</INTERLEAVE_INDEX><NAME>Lav &amp; Co</NAME></TRACK>
            </TRACK_LIST></BWFXML>
            """
        var data = try Data(contentsOf: broadcast)
        var chunk = Data("iXML".utf8)
        let body = Data(ixml.utf8)
        withUnsafeBytes(of: UInt32(body.count).littleEndian) { chunk.append(contentsOf: $0) }
        chunk.append(body)
        if body.count % 2 == 1 { chunk.append(0) }
        data.append(chunk)
        withUnsafeBytes(of: UInt32(data.count - 8).littleEndian) { data.replaceSubrange(4..<8, with: $0) }
        try data.write(to: broadcast)
        #expect(AudioMetadata.channelNames(of: broadcast) == [0: "Lav & Co", 1: "Boom"])
    }

    @Test func ordinaryDescriptionsAreKept() {
        #expect(RecorderFields("E=mc2, spoken by a child") == nil)
        #expect(RecorderFields("Door, TAKE=2\nRoom tone") == nil)
        #expect(RecorderFields("zSCENE=1\r\nzNOTE=plane at the end")?.note == "plane at the end")
    }

    @Test(arguments: ["aiff", "flac", "m4a", "wav"]) func otherFormats(format: String) throws {
        let scratch = try Scratch()
        let source = try scratch.tone("a.wav", frequencies: [440, 440], rate: 44100), url = scratch.url.appending(path: "b.\(format)")
        let ffmpeg = Process()
        ffmpeg.executableURL = URL(filePath: "/opt/homebrew/bin/ffmpeg")
        ffmpeg.arguments = ["-v", "error", "-i", source.path, "-metadata", "comment=A door", "-metadata", "title=Title", url.path]
        try ffmpeg.run()
        ffmpeg.waitUntilExit()
        let metadata = try AudioMetadata.read(url)
        #expect(abs(metadata.duration - 1) < 0.05 && metadata.channels == 2 && metadata.sampleRate == 44100)
        #expect(!metadata.description.isEmpty, "\(metadata)")
    }

    @Test func thumbnail() throws {
        let scratch = try Scratch()
        let quietStart = try scratch.tone("a.wav", frequencies: [440], level: 0.5, onset: 24_000)
        let long = try scratch.tone("long.wav", frequencies: [440], seconds: 400, rate: 8000, level: 0.5)
        let tiny = try scratch.tone("tiny.wav", frequencies: [6000], seconds: 0.001)
        let thumbnail = try Thumbnail(of: quietStart)
        #expect(abs(thumbnail.peak - 0.5) < 0.001)
        #expect(thumbnail.bins[0..<198].allSatisfy { $0 == 0 } && thumbnail.bins[204...].allSatisfy { abs($0) > 100 })
        #expect(Thumbnail(data: thumbnail.data) == thumbnail)
        #expect(try Thumbnail(of: long).bins.allSatisfy { abs($0) > 100 })
        #expect(try Thumbnail(of: tiny).bins.contains { $0 != 0 })
    }

    @Test func trackFormats() {
        let formats = ["TFormat_Mono": 1, "TFormat_Stereo": 2, "TFormat_5_1": 6, "TFormat_7_1_4": 12, "TFormat_7_1_SDDS": 8, "TFormat_3rdOrderAmbisonics": 16]
        for (name, count) in formats { #expect(SpotTrack.channelCount(of: name) == count) }
        #expect(SpotTrack.channelCount(of: "TFormat_None") == nil)
    }
}

/// Adds a chunk at the end of a WAV, after its audio, where recorders and libraries often put theirs.
func append(chunk id: String, _ body: Data, to url: URL) throws {
    var data = try Data(contentsOf: url)
    var chunk = Data(id.utf8)
    withUnsafeBytes(of: UInt32(body.count).littleEndian) { chunk.append(contentsOf: $0) }
    chunk.append(body)
    if body.count % 2 == 1 { chunk.append(0) }
    data.append(chunk)
    withUnsafeBytes(of: UInt32(data.count - 8).littleEndian) { data.replaceSubrange(4..<8, with: $0) }
    try data.write(to: url)
}

/// A RIFF INFO list of these tags.
private func infoList(_ tags: [(String, String)]) -> Data {
    var list = Data("INFO".utf8)
    for (id, text) in tags {
        let body = Data(text.utf8) + Data([0])
        list.append(Data(id.utf8))
        withUnsafeBytes(of: UInt32(body.count).littleEndian) { list.append(contentsOf: $0) }
        list.append(body)
        if body.count % 2 == 1 { list.append(0) }
    }
    return list
}

@Suite struct PanelMetadataTests {
    /// UCS (Soundminer, BaseHead) first, then ASWG, then RIFF INFO's product.
    @Test func libraryFromTheMetadata() throws {
        let scratch = try Scratch()
        let ucs = try scratch.tone("ucs.wav", frequencies: [440], seconds: 0.1, description: "Door")
        try append(chunk: "iXML", Data("<BWFXML><USER><CATEGORY>DOORS</CATEGORY><LIBRARY>Boom &amp; Co</LIBRARY></USER></BWFXML>".utf8), to: ucs)
        try append(chunk: "LIST", infoList([("IPRD", "Product")]), to: ucs)
        #expect(try AudioMetadata.read(ucs).library == "Boom & Co")
        #expect(try AudioMetadata.read(ucs).description == "Door")

        let aswg = try scratch.tone("aswg.wav", frequencies: [440], seconds: 0.1)
        try append(chunk: "iXML", Data("<BWFXML><ASWG><library>Game Kit</library></ASWG></BWFXML>".utf8), to: aswg)
        #expect(try AudioMetadata.read(aswg).library == "Game Kit")

        let info = try scratch.tone("info.wav", frequencies: [440], seconds: 0.1)
        try append(chunk: "LIST", infoList([("IPRD", "Product"), ("ICMT", "A comment")]), to: info)
        #expect(try AudioMetadata.read(info).library == "Product")
        #expect(try AudioMetadata.read(info).description == "A comment")
        #expect(try AudioMetadata.read(scratch.tone("none.wav", frequencies: [440], seconds: 0.1)).library.isEmpty)
    }

    @Test func detailsOfABroadcastWAV() async throws {
        let scratch = try Scratch()
        let url = try scratch.tone("a.wav", frequencies: [440, 440], seconds: 0.5, description: "sSPEED=025.000-ND\r\nsTAKE=07\r\nsSCENE=12A\r\nsNOTE=wind")
        try append(chunk: "iXML", Data("<BWFXML><USER><KEYWORDS>door, wood</KEYWORDS><CATID>DOORWood</CATID></USER></BWFXML>".utf8), to: url)
        let details = await SoundDetails.read(url, name: "a.wav", sampleRate: 48000, duration: 0.5)
        #expect(details.values[.fileType] == "Broadcast WAV (BWF)")
        #expect(details.values[.encoding] == "PCM, integer")
        #expect(details.values[.channels] == "2 · Stereo")
        #expect(details.values[.take] == "07" && details.values[.scene] == "12A" && details.values[.notes] == "wind")
        #expect(details.values[.frameRate] == "25 fps")
        #expect(details.values[.timecode] == "00:00:00:00")
        #expect(details.values[.keywords] == "door, wood" && details.values[.catID] == "DOORWood")
        #expect(details.values[.chunks]?.hasSuffix("data, iXML") == true)
        #expect(details.artwork == nil)
    }

    @Test func timecode() {
        let pal = SoundDetails.FrameRate(fps: 25, dropFrame: false)
        #expect(SoundDetails.timecode(samples: 48000 * 3600 + 48000 / 25 * 3, sampleRate: 48000, rate: pal) == "01:00:00:03")
        // 1800 frames at 29.97 drop frame: the first two numbers of the minute are skipped.
        let ntsc = SoundDetails.FrameRate(fps: 30000.0 / 1001, dropFrame: true)
        #expect(SoundDetails.timecode(samples: 2_882_880, sampleRate: 48000, rate: ntsc) == "00:01:00;02")
        #expect(SoundDetails.timecode(samples: 48000 * 61 + 24000, sampleRate: 48000, rate: nil) == "00:01:01.500")
    }

    @Test func frameRate() {
        let ixml = "<BWFXML><SPEED><TIMECODE_RATE>30000/1001</TIMECODE_RATE><TIMECODE_FLAG>DF</TIMECODE_FLAG></SPEED></BWFXML>"
        let rate = SoundDetails.frameRate(ixml: ixml, recorderSpeed: nil)
        #expect(rate?.dropFrame == true && abs((rate?.fps ?? 0) - 29.97) < 0.001 && rate?.title == "29.97 fps drop frame")
        #expect(SoundDetails.frameRate(ixml: "", recorderSpeed: "023.976-ND") == .init(fps: 23.976, dropFrame: false))
        #expect(SoundDetails.frameRate(ixml: "", recorderSpeed: nil) == nil)
    }

    @Test func fieldsKeepTheirOrderAndChoice() throws {
        let defaults = try #require(UserDefaults(suiteName: "SoundiverTests.metadataFields"))
        defer { defaults.removePersistentDomain(forName: "SoundiverTests.metadataFields") }
        var choices = MetadataFieldChoices.load(from: defaults)
        #expect(choices == MetadataFieldChoices() && choices.order == MetadataField.allCases)
        choices.set(.chunks, shown: true)
        choices.set(.artwork, shown: false)
        choices.move(fromOffsets: [MetadataField.allCases.firstIndex(of: .chunks)!], toOffset: 0)
        choices.save(to: defaults)
        let loaded = MetadataFieldChoices.load(from: defaults)
        #expect(loaded == choices && loaded.shownFields.first == .chunks && !loaded.isShown(.artwork))
        // Saved by an older version, without some fields: they come last.
        #expect(MetadataFieldChoices(order: [.path, .name]).order.prefix(2) == [.path, .name])
        #expect(Set(MetadataFieldChoices(order: [.path, .name]).order) == Set(MetadataField.allCases))
    }
}

@Suite struct TimeTextTests {
    @Test(arguments: [(3.25, 2, "0:03.25"), (0, 3, "0:00.000"), (59.9996, 3, "1:00.000"), (95, 0, "1:35"), (3725, 0, "1:02:05")])
    func formats(seconds: Double, decimals: Int, text: String) { #expect(TimeText.string(seconds, decimals: decimals) == text) }
}

@Suite struct ProToolsTests {
    @Test(.timeLimit(.minutes(1))) func saysWhenNotRunning() async {
        await #expect(throws: SpotError.notRunning) { try await PTSLClient.connect(port: 9) { _ in } }
    }
}

@Suite struct AbletonLiveTests {
    @Test(.timeLimit(.minutes(1))) func saysWhenNotReachable() async {
        let error = await #expect(throws: LiveError.self) { try await LiveClient.connect(port: 9) { _ in } }
        #expect(error == .notRunning || error == .notConnected(installed: false))
    }

    @Test func scriptHasItsVersionAndPort() {
        #expect(LiveRemoteScript.source.contains("VERSION = \(LiveRemoteScript.version)\n"))
        #expect(LiveRemoteScript.source.contains("PORT = \(LiveRemoteScript.port)\n"))
        #expect(LiveRemoteScript.source.hasPrefix("# Soundiver"))
    }
}

/// Stand-in TCP server mimicking REAPER's `reaper_soundiver.dylib` line-JSON protocol on an ephemeral loopback port.
private final class MockReaperServer: @unchecked Sendable {
    let port: Int
    private let listenFD: Int32
    private let lock = NSLock()
    private(set) var placedRequests: [[String: Any]] = []
    private let thread: Thread

    init(version: Int = ReaperPlugin.version,
         tracks: [[String: Any]] = [["index": 0, "name": "SFX 1", "channels": 2], ["index": 1, "name": "SFX 2", "channels": 2]],
         cursor: Double = 10.0,
         sampleRate: Double = 48000) throws {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw POSIXError(.EIO) }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0, Darwin.listen(fd, 8) == 0 else { close(fd); throw POSIXError(.EADDRINUSE) }
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.getsockname(fd, $0, &len) }
        }
        self.listenFD = fd
        self.port = Int(UInt16(bigEndian: addr.sin_port))
        nonisolated(unsafe) let tracksCopy = tracks
        self.thread = Thread()
        let box = Unmanaged.passUnretained(self)
        let worker = Thread {
            let server = box.takeUnretainedValue()
            while true {
                let client = Darwin.accept(fd, nil, nil)
                if client < 0 { break }
                var data = Data()
                var chunk = [UInt8](repeating: 0, count: 65536)
                while true {
                    let count = Darwin.read(client, &chunk, chunk.count)
                    if count <= 0 { break }
                    data.append(contentsOf: chunk[..<count])
                    while let newline = data.firstIndex(of: 0x0A) {
                        let line = data.prefix(upTo: newline)
                        data.removeSubrange(...newline)
                        let reply = server.handle(line: line, version: version, tracks: tracksCopy, cursor: cursor, sampleRate: sampleRate)
                        var out = (try? JSONSerialization.data(withJSONObject: reply)) ?? Data()
                        out.append(0x0A)
                        out.withUnsafeBytes { bytes in
                            _ = Darwin.write(client, bytes.baseAddress!, bytes.count)
                        }
                    }
                }
                close(client)
            }
        }
        worker.start()
    }

    func stop() { close(listenFD) }

    private func handle(line: Data, version: Int, tracks: [[String: Any]], cursor: Double, sampleRate: Double) -> [String: Any] {
        guard let req = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              let command = req["command"] as? String else {
            return ["ok": false, "error": "invalid"]
        }
        switch command {
        case "hello":
            return ["ok": true, "result": ["version": version]]
        case "state":
            return ["ok": true, "result": ["tracks": tracks, "cursor": cursor, "sampleRate": sampleRate]]
        case "place":
            lock.withLock { placedRequests.append(req) }
            let pos = (req["position"] as? Double) ?? 0
            let parts = (req["parts"] as? [[String: Any]]) ?? []
            var maxLength = 0.0
            for part in parts {
                if let path = part["path"] as? String,
                   let file = try? AVAudioFile(forReading: URL(filePath: path)) {
                    maxLength = max(maxLength, Double(file.length) / file.processingFormat.sampleRate)
                }
            }
            return ["ok": true, "result": ["start": pos, "end": pos + maxLength]]
        default:
            return ["ok": false, "error": "unknown"]
        }
    }
}

@Suite struct ReaperTests {
    @Test(.timeLimit(.minutes(1))) func saysWhenNotReachable() async {
        let error = await #expect(throws: ReaperError.self) { try await ReaperClient.connect(port: 9) { _ in } }
        #expect(error == .notRunning || error == .notConnected(installed: false))
    }

    @Test func installsBundledExtensionAtomically() throws {
        let scratch = try Scratch()
        #expect(try ReaperPlugin.install(to: scratch.url) == true)
        #expect(FileManager.default.fileExists(atPath: scratch.url.appending(path: ReaperPlugin.filename).path(percentEncoded: false)))
        #expect(try ReaperPlugin.install(to: scratch.url) == false)
    }

    @Test(.timeLimit(.minutes(1))) func spotsMultiChannelAndPortions() async throws {
        let scratch = try Scratch()
        let spotted = scratch.url.appending(path: "Spotted", directoryHint: .isDirectory)
        let source = try scratch.tone("Quad.wav", frequencies: [300, 400, 500, 600], seconds: 1, rate: 44100)
        let server = try MockReaperServer(cursor: 5.0, sampleRate: 48000)
        defer { server.stop() }

        let tracks = try await ReaperSpotter.selectedTracks(port: server.port)
        #expect(tracks == [SpotTrack(name: "SFX 1", id: "0", channels: 2), SpotTrack(name: "SFX 2", id: "1", channels: 2)])

        let job = SpotJob(file: source, settings: .init(), description: "Quad test")
        let portions = job.split(into: Portions([0..<22_050, 33_075..<44_100]), sampleRate: 44100, placement: .originalSpacing)
        let used = try await ReaperSpotter.spot(portions, port: server.port, folder: spotted)
        #expect(used == tracks)
        #expect(server.placedRequests.count == 2)

        let first = server.placedRequests[0], second = server.placedRequests[1]
        #expect(abs((first["position"] as! Double) - 5.0) < 0.001)
        #expect(first["clearSelection"] as? Bool == true)
        #expect(abs((second["position"] as! Double) - 5.75) < 0.001)
        #expect(second["clearSelection"] as? Bool == false)

        let firstParts = first["parts"] as! [[String: Any]]
        #expect(firstParts.count == 2)
        #expect(firstParts[0]["name"] as? String == "Quad-01_ch1-2")
        #expect(firstParts[1]["name"] as? String == "Quad-01_ch3-4")
        let rendered = try AVAudioFile(forReading: URL(filePath: firstParts[0]["path"] as! String))
        #expect(rendered.fileFormat.sampleRate == 48000 && rendered.processingFormat.channelCount == 2)
    }

    @Test(.timeLimit(.minutes(1))) func rejectsOutdatedAndEmptySelection() async throws {
        let outdated = try MockReaperServer(version: 0)
        defer { outdated.stop() }
        await #expect(throws: ReaperError.outdated) { try await ReaperClient.connect(port: outdated.port) { _ in } }

        let noTracks = try MockReaperServer(tracks: [])
        defer { noTracks.stop() }
        await #expect(throws: ReaperError.noTrack) { _ = try await ReaperSpotter.selectedTracks(port: noTracks.port) }
    }
}

@Suite struct LogicProTests {
    @Test func fourCCAndErrorMapping() {
        #expect(LogicClient.eventClass == 0x61556556)
        #expect(LogicClient.eventID == 0x53707432)
        #expect(LogicClient.error(forStatus: -600) == .notRunning)
        #expect(LogicClient.error(forStatus: -1743) == .notPermitted)
        #expect(LogicClient.error(forStatus: -1744) == .notPermitted)
        #expect(LogicClient.error(forStatus: -38) == .noProject)
        #expect(LogicError.notPermitted.setup != nil)
        #expect(LogicError.noProject.setup == nil)
    }

    @Test func buildsFSRefForExistingFileOnly() throws {
        let scratch = try Scratch()
        let file = try scratch.tone("Beep.wav", frequencies: [440], seconds: 0.1)
        #expect(SDLogicFSRefData(file)?.count == 80)
        #expect(SDLogicFSRefData(scratch.url.appending(path: "Missing.wav")) == nil)
    }

    @Test func spottedFilesAvoidCollisions() throws {
        let scratch = try Scratch()
        let first = SpottedFiles.newFile(named: "Hit:1/2", in: scratch.url)
        #expect(first.lastPathComponent == "Hit-1-2.wav")
        try Data().write(to: first)
        let second = SpottedFiles.newFile(named: "Hit:1/2", in: scratch.url)
        #expect(second.lastPathComponent == "Hit-1-2 2.wav")
    }

    @Test func spotTargetsIncludeAllDAWs() {
        #expect(SpotTarget.allCases == [.proTools, .abletonLive, .logicPro, .reaper, .cubase, .soundCraft, .daVinciResolve, .premierePro])
        #expect(SpotTarget.logicPro.title == "Logic Pro" && SpotTarget.reaper.title == "REAPER" && SpotTarget.cubase.title == "Cubase" && SpotTarget.premierePro.title == "Premiere Pro" && SpotTarget.soundCraft.title == "SoundCraft")
    }
}

/// Stand-in TCP server mimicking Premiere Pro's CEP extension (`PremiereExtension`) line-JSON protocol.
private final class MockPremiereServer: @unchecked Sendable {
    let port: Int
    private let listenFD: Int32
    private let lock = NSLock()
    private(set) var placedRequests: [[String: Any]] = []

    init(version: Int = PremiereExtension.version,
         tracks: [[String: Any]] = [["index": 0, "name": "Audio 1", "channels": 2, "locked": false]],
         cursor: Double = 4.0,
         sampleRate: Double = 48000,
         stateErrorCode: String? = nil) throws {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw POSIXError(.EIO) }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0, Darwin.listen(fd, 8) == 0 else { close(fd); throw POSIXError(.EADDRINUSE) }
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.getsockname(fd, $0, &len) }
        }
        self.listenFD = fd
        self.port = Int(UInt16(bigEndian: addr.sin_port))
        nonisolated(unsafe) let tracksCopy = tracks
        let box = Unmanaged.passUnretained(self)
        let worker = Thread {
            let server = box.takeUnretainedValue()
            while true {
                let client = Darwin.accept(fd, nil, nil)
                if client < 0 { break }
                var data = Data()
                var chunk = [UInt8](repeating: 0, count: 65536)
                while true {
                    let count = Darwin.read(client, &chunk, chunk.count)
                    if count <= 0 { break }
                    data.append(contentsOf: chunk[..<count])
                    while let newline = data.firstIndex(of: 0x0A) {
                        let line = data.prefix(upTo: newline)
                        data.removeSubrange(...newline)
                        let reply = server.handle(line: line, version: version, tracks: tracksCopy, cursor: cursor, sampleRate: sampleRate, stateErrorCode: stateErrorCode)
                        var out = (try? JSONSerialization.data(withJSONObject: reply)) ?? Data()
                        out.append(0x0A)
                        out.withUnsafeBytes { bytes in
                            _ = Darwin.write(client, bytes.baseAddress!, bytes.count)
                        }
                    }
                }
                close(client)
            }
        }
        worker.start()
    }

    func stop() { close(listenFD) }

    private func handle(line: Data, version: Int, tracks: [[String: Any]], cursor: Double, sampleRate: Double, stateErrorCode: String?) -> [String: Any] {
        guard let req = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              let command = req["command"] as? String else {
            return ["ok": false, "error": "invalid"]
        }
        switch command {
        case "hello":
            return ["ok": true, "result": ["version": version]]
        case "state":
            if let stateErrorCode { return ["ok": false, "code": stateErrorCode, "error": stateErrorCode] }
            return ["ok": true, "result": ["tracks": tracks, "cursor": cursor, "sampleRate": sampleRate]]
        case "place":
            lock.withLock { placedRequests.append(req) }
            let pos = (req["position"] as? Double) ?? 0
            let parts = (req["parts"] as? [[String: Any]]) ?? []
            var maxLength = 0.0
            for part in parts {
                if let dur = part["duration"] as? Double { maxLength = max(maxLength, dur) }
            }
            return ["ok": true, "result": ["start": pos, "end": pos + maxLength]]
        default:
            return ["ok": false, "error": "unknown"]
        }
    }
}

@Suite struct PremiereProTests {
    @Test(.timeLimit(.minutes(1))) func saysWhenNotReachable() async {
        let error = await #expect(throws: PremiereError.self) { try await PremiereClient.connect(port: 9) { _ in } }
        #expect(error == .notRunning || error == .notConnected(installed: false))
    }

    @Test func installsCEPExtensionFiles() throws {
        let scratch = try Scratch()
        #expect(try PremiereExtension.install(to: scratch.url, enableDebugMode: false) == true)
        for entry in PremiereExtension.files {
            #expect(FileManager.default.fileExists(atPath: scratch.url.appending(path: entry.path).path(percentEncoded: false)))
        }
        #expect(PremiereExtension.clientSource.contains("VERSION = \(PremiereExtension.version);"))
        #expect(PremiereExtension.clientSource.contains("PORT = \(PremiereExtension.port);"))
        #expect(PremiereExtension.manifestSource.contains(PremiereExtension.bundleIdentifier))
        #expect(try PremiereExtension.install(to: scratch.url, enableDebugMode: false) == false)
    }

    @Test(.timeLimit(.minutes(1))) func spotsToTargetedAudioTracksAndPortions() async throws {
        let scratch = try Scratch()
        let spotted = scratch.url.appending(path: "Spotted", directoryHint: .isDirectory)
        let source = try scratch.tone("Whoosh.wav", frequencies: [440, 880], seconds: 1, rate: 44100)
        let server = try MockPremiereServer(cursor: 8.0, sampleRate: 48000)
        defer { server.stop() }

        let tracks = try await PremiereSpotter.selectedTracks(port: server.port)
        #expect(tracks == [SpotTrack(name: "Audio 1", id: "0", channels: 2)])

        let job = SpotJob(file: source, settings: .init(), description: "Whoosh")
        let portions = job.split(into: Portions([0..<22_050, 33_075..<44_100]), sampleRate: 44100, placement: .originalSpacing)
        let used = try await PremiereSpotter.spot(portions, port: server.port, folder: spotted)
        #expect(used == tracks)
        #expect(server.placedRequests.count == 2)
        #expect(abs((server.placedRequests[0]["position"] as! Double) - 8.0) < 0.001)
        #expect(abs((server.placedRequests[1]["position"] as! Double) - 8.75) < 0.001)

        let firstParts = server.placedRequests[0]["parts"] as! [[String: Any]]
        #expect(firstParts.count == 1 && firstParts[0]["name"] as? String == "Whoosh-01")
        let rendered = try AVAudioFile(forReading: URL(filePath: firstParts[0]["path"] as! String))
        #expect(rendered.fileFormat.sampleRate == 48000 && rendered.processingFormat.channelCount == 2)
    }

    @Test(.timeLimit(.minutes(1))) func rejectsLockedOutdatedAndMissingSequence() async throws {
        let locked = try MockPremiereServer(tracks: [["index": 0, "name": "Audio 1", "channels": 2, "locked": true]])
        defer { locked.stop() }
        await #expect(throws: PremiereError.locked("Audio 1")) { _ = try await PremiereSpotter.selectedTracks(port: locked.port) }

        let outdated = try MockPremiereServer(version: 0)
        defer { outdated.stop() }
        await #expect(throws: PremiereError.outdated) { try await PremiereClient.connect(port: outdated.port) { _ in } }

        let noSeq = try MockPremiereServer(stateErrorCode: "noSequence")
        defer { noSeq.stop() }
        await #expect(throws: PremiereError.noSequence) { _ = try await PremiereSpotter.selectedTracks(port: noSeq.port) }

        let noProj = try MockPremiereServer(stateErrorCode: "noProject")
        defer { noProj.stop() }
        await #expect(throws: PremiereError.noProject) { _ = try await PremiereSpotter.selectedTracks(port: noProj.port) }

        let noTracks = try MockPremiereServer(tracks: [])
        defer { noTracks.stop() }
        await #expect(throws: PremiereError.noTrack) { _ = try await PremiereSpotter.selectedTracks(port: noTracks.port) }
    }
}

@Suite struct PortionTests {
    @Test func staySortedAndMerge() {
        let portions = Portions([100..<200, 10..<20, 150..<300, 5..<5])
        #expect(portions.ranges == [10..<20, 100..<300])
        #expect(portions.length == 210 && portions.start == 10 && portions.end == 300)
        #expect(portions.adding(20..<30).ranges == [10..<30, 100..<300])
        #expect(portions.removing(10..<20).ranges == [100..<300])
        #expect(portions.portion(at: 299) == 100..<300 && portions.portion(at: 300) == nil)
    }

    @Test func playedFramesBecomeFramesOfTheFile() {
        let portions = Portions([10..<20, 100..<300])
        #expect([0, 9, 10, 209, 210, 999].map(portions.frame) == [10, 19, 100, 299, 300, 300])
    }

    @Test func becomeClips() {
        let job = SpotJob(file: URL(filePath: "/a/Door.wav"), settings: .init(semitones: 12), description: "")
        func split(_ ranges: [Range<Int>], _ placement: PortionPlacement) -> [SpotJob] { job.split(into: Portions(ranges), sampleRate: 48000, placement: placement) }
        #expect(split([], .originalSpacing) == [job])
        #expect(split([10..<20], .attached).map(\.name) == ["Door"])
        let attached = split([4800..<9600, 48_000..<96_000], .attached), spaced = split([4800..<9600, 52_800..<96_000], .originalSpacing)
        #expect(attached.map(\.name) == ["Door-01", "Door-02"] && attached.map(\.offset) == [nil, nil])
        // An octave up without keeping the length: everything is twice as short, the gaps too.
        #expect(spaced.map(\.offset) == [0, 0.5] && spaced.map(\.frames) == [4800..<9600, 52_800..<96_000])
    }
}

@Suite struct TrackShareTests {
    private func tracks(_ channels: Int...) -> [SpotTrack] { channels.enumerated().map { SpotTrack(name: "T\($0 + 1)", id: "\($0)", channels: $1) } }

    @Test(arguments: [
        (4, [1, 1, 1, 1], [0..<1, 1..<2, 2..<3, 3..<4]), (4, [2, 1, 1], [0..<2, 2..<3, 3..<4]), (6, [1, 1, 1, 1], [0..<1, 1..<2, 2..<3, 3..<4]),
        (1, [1, 1], [0..<1]), (3, [2, 2], [0..<2, 2..<3]), (6, [2], [0..<2]), (2, [6], [0..<2]),
    ]) func spreadsChannels(channels: Int, widths: [Int], expected: [Range<Int>]) {
        let tracks = widths.enumerated().map { SpotTrack(name: "T\($0)", id: "\($0)", channels: $1) }
        #expect(TrackShare.shares(of: channels, on: tracks).map(\.channels) == expected)
    }

    @Test func saysWhatIsLeftOut() {
        #expect(ChannelShortage(files: [("a.wav", 2)], tracks: tracks(1, 1)) == nil)
        #expect(ChannelShortage(files: [("a.wav", 2)], tracks: tracks(1))?.message == "“a.wav” has 2. Only the first channel will be spotted.")
        let several = ChannelShortage(files: [("a.wav", 6), ("b.wav", 1), ("c.wav", 5)], tracks: tracks(2, 1, 1))
        #expect(several?.title == "The 3 selected tracks only have 4 channels")
        #expect(several?.message == "2 of the sounds have more. Only the first 4 channels of each will be spotted.")
    }

    /// "Only spot soloed channels": those channels alone, once converted. Channels the sound doesn't have spot it whole.
    @Test func spotsSoloedChannelAlone() async throws {
        let scratch = try Scratch()
        let source = try scratch.tone("a.wav", frequencies: [300, 400, 500, 600], rate: 48000)
        var settings = AudioSettings(spottedChannels: [2])
        #expect(settings.channelCount(from: 4) == 1)
        let output = scratch.url.appending(path: "solo.wav")
        try await Renderer.render(source, frames: nil, settings: settings, to: [.init(url: output, sourceChannels: 0..<1, channels: 1)], as: session)
        let solo = try samples(output).channels
        let third = try samples(source).channels[2]
        #expect(solo.count == 1 && solo[0] == third)
        // Multiple soloed channels: only those channels in order.
        let multiSettings = AudioSettings(spottedChannels: [0, 2])
        #expect(multiSettings.channelCount(from: 4) == 2)
        let multiOut = scratch.url.appending(path: "multi_solo.wav")
        try await Renderer.render(source, frames: nil, settings: multiSettings, to: [.init(url: multiOut, sourceChannels: 0..<2, channels: 2)], as: session)
        let multi = try samples(multiOut).channels
        let first = try samples(source).channels[0]
        #expect(multi.count == 2 && multi[0] == first && multi[1] == third)
        // On a stereo track, on both sides.
        let stereo = scratch.url.appending(path: "stereo.wav")
        try await Renderer.render(source, frames: nil, settings: settings, to: [.init(url: stereo, sourceChannels: 0..<1, channels: 2)], as: session)
        let sides = try samples(stereo).channels
        #expect(sides == [solo[0], solo[0]])
        // Among the converted channels: MS decoded, the second is the right side, M − S.
        let ms = try scratch.tone("ms.wav", frequencies: [300, 700], rate: 48000)
        settings = AudioSettings(decodesMS: true, spottedChannels: [1])
        let right = scratch.url.appending(path: "right.wav")
        try await Renderer.render(ms, frames: nil, settings: settings, to: [.init(url: right, sourceChannels: 0..<1, channels: 1)], as: session)
        let original = try samples(ms).channels
        let decoded = try samples(right).channels
        #expect(decoded.count == 1 && zip(decoded[0], zip(original[0], original[1]).map { $0 - $1 }).allSatisfy { abs($0 - $1) < 0.0001 })
        #expect(AudioSettings(spottedChannels: [5]).channelCount(from: 4) == 4)
    }

    /// The clip gain line: straight between its points, level outside them; 0 dB in the middle, +24 dB at the top, silence at the bottom.
    @Test func clipGainLine() {
        #expect(ClipGain().isUnity && ClipGain().level(at: 1000) == 1)
        #expect(abs(ClipGain.decibels(ofHeight: 1) - 24) < 0.001)
        #expect(ClipGain.level(ofHeight: -1) == 0 && ClipGain.text(ofHeight: -1) == "-∞ dB")
        for decibels in [-40.0, -12, -3, 0, 6, 24] {
            #expect(abs(ClipGain.decibels(ofHeight: ClipGain.height(ofDecibels: decibels)) - decibels) < 0.001)
        }
        var line = ClipGain()
        let first = line.insert(at: 1000)
        line.move(first, to: 1000, height: 0.5)
        let second = line.insert(at: 3000)
        line.move(second, to: 3000, height: -0.5)
        #expect(line.points.map(\.frame) == [1000, 3000])
        #expect(line.height(at: 0) == 0.5 && line.height(at: 2000) == 0 && line.height(at: 9000) == -0.5)
        // Added on the line, a point changes nothing until it's moved.
        var added = line
        _ = added.insert(at: 1500)
        #expect(abs(added.height(at: 1500) - 0.25) < 1e-9 && abs(added.height(at: 2500) - line.height(at: 2500)) < 1e-9)
        // Never past its neighbours.
        added.move(1, to: 5000, height: 2)
        #expect(added.points.map(\.frame) == [1000, 2999, 3000] && added.points[1].height == 1)
        #expect(line.peak(in: 1500..<2500) == ClipGain.level(ofHeight: 0.25))
        #expect(line.peaks(count: 4, length: 1000).map { $0 } == [0.5, 0.5, 0, -0.5].map(ClipGain.level(ofHeight:)))
        #expect(line.shifted(by: -1000).points.map(\.frame) == [0, 2000])
        #expect(line.scaled(by: 0.5).points.map(\.frame) == [500, 1500])
    }

    /// The player rewrites what it has queued: from the untouched copy, into the block it plays.
    @Test func clipGainRewritesBlock() {
        let format = AVAudioFormat.float(sampleRate: 48000, channels: 2)
        let source = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1000)!, block = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1000)!
        source.frameLength = 1000
        for channel in 0..<2 { for i in 0..<1000 { source.floatChannelData![channel][i] = 0.5 } }
        let line = ClipGain([.init(frame: 2000, height: -0.5)])
        line.apply(source, into: block, from: 1500)
        #expect(block.frameLength == 1000 && block.floatChannelData![1][10] == 0.5 * 0.25)
        ClipGain().apply(source, into: block, from: 1500)
        #expect(block.floatChannelData![0][999] == 0.5 && source.floatChannelData![0][0] == 0.5)
    }

    /// ⌘Z and ⇧⌘Z, one step per edit of either line; a new edit drops what was undone.
    @MainActor @Test func lineUndo() throws {
        let model = try AppModel()
        #expect(!model.undoEdit())
        let first = ClipGain([.init(frame: 100, height: 0.5)]), second = ClipGain([.init(frame: 100, height: -0.5)])
        for line in [first, second] {
            let before = model.drawnLines
            model.settings.clipGain = line
            model.recordLineEdit(from: before)
        }
        let pitch = PitchLine([.init(frame: 50, height: 0.25)])
        let before = model.drawnLines
        model.settings.pitchLine = pitch
        model.recordLineEdit(from: before)
        #expect(model.undoEdit() && model.settings.pitchLine.isEmpty && model.settings.clipGain == second)
        #expect(model.undoEdit() && model.settings.clipGain == first)
        #expect(model.undoEdit() && model.settings.clipGain.isEmpty && !model.undoEdit())
        #expect(model.redoEdit() && model.settings.clipGain == first)
        model.clearClipGain()
        #expect(model.settings.clipGain.isEmpty && !model.redoEdit())
        #expect(model.undoEdit() && model.settings.clipGain == first)
    }

    /// A control's gesture is one step, from its press to its release; a step only gives back what it changed.
    @MainActor @Test func controlUndo() throws {
        let model = try AppModel()
        let savedVolume = UserDefaults.standard.double(forKey: "volume")
        let startVolume = model.volume
        model.beginEdit()
        for gain in stride(from: 0.5, through: 6, by: 0.5) { model.settings.gain = gain }
        model.endEdit()
        model.edit { model.settings.semitones = 3 }
        model.beginEdit()
        model.edit { model.settings.speedChange = SpeedChange(1.5) }
        model.settings.pan = StereoPan(-0.3)
        model.endEdit()
        model.edit { model.volume = 0.5 }
        // Nothing changed: no step.
        model.edit {}
        let line = ClipGain([.init(frame: 100, height: 0.5)]), before = model.drawnLines
        model.settings.clipGain = line
        model.recordLineEdit(from: before)
        // Not a step of its own (the clipping safety): kept when the others are undone.
        model.settings.width = StereoWidth(2)
        #expect(model.undoEdit() && model.settings.clipGain.isEmpty && model.volume == 0.5)
        // The user's volume isn't touched by the tests, even one that crashes.
        #expect(UserDefaults.standard.double(forKey: "volume") == savedVolume)
        #expect(model.undoEdit() && model.volume == startVolume)
        #expect(model.undoEdit() && model.settings.pan == StereoPan() && model.settings.speedChange.isNormal && model.settings.semitones == 3)
        #expect(model.undoEdit() && model.settings.semitones == 0 && model.settings.gain == 6)
        #expect(model.undoEdit() && model.settings.gain == 0 && !model.undoEdit())
        #expect(model.settings.width == StereoWidth(2))
        #expect(model.redoEdit() && model.redoEdit() && model.settings.gain == 6 && model.settings.semitones == 3)
    }

    /// Delete takes the points of both lines out of the selected portions, in one step to undo; without any there, or while the lines are hidden, it does nothing.
    @MainActor @Test func deletesLinePointsInPortions() throws {
        let model = try AppModel()
        let saved = model.showsLines
        defer { model.showsLines = saved }
        model.showsLines = true
        model.settings.clipGain = ClipGain([.init(frame: 100, height: 0.5), .init(frame: 500, height: -0.5), .init(frame: 900, height: 0)])
        model.settings.pitchLine = PitchLine([.init(frame: 450, height: 0.25), .init(frame: 1200, height: 0.25)])
        #expect(!model.deleteLinePointsInPortions())
        model.portions = Portions([400..<600, 1100..<1300])
        model.showsLines = false
        #expect(!model.deleteLinePointsInPortions())
        model.showsLines = true
        #expect(model.deleteLinePointsInPortions())
        #expect(model.settings.clipGain.points.map(\.frame) == [100, 900] && model.settings.pitchLine.isEmpty)
        #expect(!model.deleteLinePointsInPortions())
        #expect(model.undoEdit() && model.settings.clipGain.points.count == 3 && model.settings.pitchLine.points.count == 2)
    }

    /// The pitch line adds to the slider; like tape, the sound lasts as long as its speed says.
    @Test func pitchLineLength() {
        let up = PitchLine([.init(frame: 0, height: PitchLine.height(ofSemitones: 12))])
        #expect(abs(up.semitones(at: 5000) - 12) < 1e-9 && PitchLine.text(ofHeight: 0.125).hasPrefix("+3") && PitchLine.text(ofHeight: 0.125).hasSuffix(" st"))
        #expect(AudioSettings(semitones: 12).playedLength(of: 0..<1000) == 500)
        #expect(abs(AudioSettings(pitchLine: up).playedLength(of: 0..<1000) - 500) < 1e-6)
        #expect(AudioSettings(pitchLine: up, keepsLength: true).playedLength(of: 0..<1000) == 1000)
        #expect(AudioSettings(semitones: -12, pitchLine: up).semitones(at: 10) == 0 && !AudioSettings().shiftsPitch)
        // No program can follow it.
        let program = PitchProgram(executable: "/usr/bin/true", arguments: "")
        #expect(!AudioSettings(semitones: 3, pitchLine: up, keepsLength: true, program: program).usesProgram)
    }

    /// Spotted with Time Pitch, the speed change keeps the pitch: the slider's, with the length kept or like tape.
    @Test(arguments: [(0.0, true, 0.5, 1000.0), (0, false, 1.5, 1000), (12, true, 2, 2000), (12, false, 0.5, 2000)])
    func rendersSpeedChange(semitones: Double, keepsLength: Bool, ratio: Double, expected: Double) async throws {
        let scratch = try Scratch()
        let source = try scratch.tone("a.wav", frequencies: [1000], seconds: 2)
        let output = scratch.url.appending(path: "out.wav")
        let settings = AudioSettings(semitones: semitones, keepsLength: keepsLength, speedChange: SpeedChange(ratio))
        try await render(source, frames: 0..<96_000, settings: settings, to: output)
        let result = try samples(output).channels[0]
        let length = settings.playedLength(of: 0..<96_000)
        #expect(abs(Double(result.count) - length) < 2, "\(result.count) frames, \(length) expected")
        #expect(abs(frequency(result, rate: 48000) - expected) < expected / 200)
    }

    /// With a line, like tape, then faster: as long as `playedLength` says.
    @Test func rendersSpeedChangeWithPitchLine() async throws {
        let scratch = try Scratch()
        let source = try scratch.tone("a.wav", frequencies: [1000], seconds: 3)
        let output = scratch.url.appending(path: "out.wav")
        let line = PitchLine([.init(frame: 48_000, height: 0), .init(frame: 96_000, height: PitchLine.height(ofSemitones: 12))])
        let settings = AudioSettings(pitchLine: line, speedChange: SpeedChange(1.5))
        try await render(source, frames: 0..<144_000, settings: settings, to: output)
        let result = try samples(output).channels[0]
        let expected = settings.playedLength(of: 0..<144_000)
        #expect(abs(Double(result.count) - expected) < 200, "\(result.count) frames, \(expected) expected")
        #expect(abs(frequency(Array(result[4_000..<28_000]), rate: 48000) - 1000) < 5)
        let end = result.count - 2_000
        #expect(abs(frequency(Array(result[end - 12_000..<end]), rate: 48000) - 2000) < 10)
    }

    /// Spotted, the pitch follows the line: an octave up after a ramp, with the length kept or like tape.
    @Test(arguments: [true, false]) func rendersPitchLine(keepsLength: Bool) async throws {
        let scratch = try Scratch()
        let source = try scratch.tone("a.wav", frequencies: [1000], seconds: 3)
        let output = scratch.url.appending(path: "out.wav")
        let line = PitchLine([.init(frame: 48_000, height: 0), .init(frame: 96_000, height: PitchLine.height(ofSemitones: 12))])
        let settings = AudioSettings(pitchLine: line, keepsLength: keepsLength)
        try await render(source, frames: 0..<144_000, settings: settings, to: output)
        let result = try samples(output).channels[0]
        let expected = settings.playedLength(of: 0..<144_000)
        #expect(abs(Double(result.count) - expected) < 200, "\(result.count) frames, \(expected) expected")
        #expect(abs(frequency(Array(result[4_000..<40_000]), rate: 48000) - 1000) < 5)
        let end = result.count - 2_000
        #expect(abs(frequency(Array(result[end - 20_000..<end]), rate: 48000) - 2000) < 10)
    }

    /// Spotted with the line, part of the sound too, counted in frames of the file.
    @Test func rendersClipGain() async throws {
        let scratch = try Scratch()
        let source = try scratch.tone("a.wav", frequencies: [440], rate: 48000, encoding: .float32)
        let original = try samples(source).channels[0]
        let line = ClipGain([.init(frame: 0, height: 0), .init(frame: 48000, height: -1)])
        let settings = AudioSettings(gain: 6, clipGain: line)
        let whole = scratch.url.appending(path: "whole.wav")
        try await Renderer.render(source, frames: nil, settings: settings, to: [.init(url: whole, sourceChannels: 0..<1, channels: 1)], as: session)
        let rendered = try samples(whole).channels[0]
        let expected = original.indices.map { original[$0] * settings.linearGain * line.level(at: Double($0)) }
        #expect(rendered.count == expected.count && zip(rendered, expected).allSatisfy { abs($0 - $1) < 0.0001 })
        let part = scratch.url.appending(path: "part.wav")
        try await Renderer.render(source, frames: 24000..<36000, settings: settings, to: [.init(url: part, sourceChannels: 0..<1, channels: 1)], as: session)
        let partSamples = try samples(part).channels[0]
        #expect(partSamples.count == 12000 && zip(partSamples, expected[24000..<36000]).allSatisfy { abs($0 - $1) < 0.0001 })
    }

    /// Split over tracks, the channels are the same as together, pitch and conversion included.
    @Test func partsStayInPhase() async throws {
        let scratch = try Scratch()
        let source = try scratch.tone("a.wav", frequencies: [300, 400, 500, 600], rate: 44100)
        let settings = AudioSettings(semitones: 5, keepsLength: true)
        func part(_ name: String, _ channels: Range<Int>, _ count: Int) -> Renderer.Part { .init(url: scratch.url.appending(path: name), sourceChannels: channels, channels: count) }
        try await Renderer.render(source, frames: nil, settings: settings, to: [part("all.wav", 0..<4, 4)], as: session)
        try await Renderer.render(source, frames: nil, settings: settings, to: [part("1.wav", 0..<2, 2), part("2.wav", 2..<3, 1), part("3.wav", 3..<4, 2)], as: session)
        let all = try samples(scratch.url.appending(path: "all.wav")).channels
        let parts = try ["1.wav", "2.wav", "3.wav"].flatMap { try samples(scratch.url.appending(path: $0)).channels }
        // A lone channel goes to both sides of a stereo track.
        #expect(parts == all + [all[3]] && all[0].count == 48_000)
    }
}

@Suite struct ConversionTests {
    private static let half: Float = 0.7071

    @Test(arguments: [
        (1, .stereo, [[1], [1]]), (1, .lrc, [[0], [0], [1]]), (1, .quad, [[1], [1], [0], [0]]), (1, .surround51, [[0], [0], [1], [0], [0], [0]]),
        (2, .mono, [[0.5, 0.5]]), (2, .lrc, [[1, 0], [0, 1], [0, 0]]), (2, .surround50, [[1, 0], [0, 1], [0, 0], [0, 0], [0, 0]]),
        (3, .stereo, [[1, 0, half], [0, 1, half]]), (4, .surround51, [[1, 0, 0, 0], [0, 1, 0, 0], [0, 0, 0, 0], [0, 0, 0, 0], [0, 0, 1, 0], [0, 0, 0, 1]]),
        (6, .mono, [[0.5, 0.5, half, 0, half / 2, half / 2]]), (6, .stereo, [[1, 0, half, 0, half, 0], [0, 1, half, 0, 0, half]]),
        (6, .lrc, [[1, 0, 0, 0, half, 0], [0, 1, 0, 0, 0, half], [0, 0, 1, 0, 0, 0]]),
        (6, .lcr, [[1, 0, 0, 0, half, 0], [0, 0, 1, 0, 0, 0], [0, 1, 0, 0, 0, half]]),
        (6, .quad, [[1, 0, half, 0, 0, 0], [0, 1, half, 0, 0, 0], [0, 0, 0, 0, 1, 0], [0, 0, 0, 0, 0, 1]]),
        (5, .surround51, [[1, 0, 0, 0, 0], [0, 1, 0, 0, 0], [0, 0, 1, 0, 0], [0, 0, 0, 0, 0], [0, 0, 0, 1, 0], [0, 0, 0, 0, 1]]),
        (8, .quad, [[1, 0, half, 0, 0, 0, 0, 0], [0, 1, half, 0, 0, 0, 0, 0], [0, 0, 0, 0, 1, 0, 1, 0], [0, 0, 0, 0, 0, 1, 0, 1]]),
    ] as [(Int, ChannelFormat, [[Float]])]) func placesAndMixesDown(source: Int, format: ChannelFormat, expected: [[Float]]) {
        let gains = ChannelMap(converting: source, to: format).gains
        #expect(gains.map(\.count) == expected.map(\.count))
        #expect(zip(gains.joined(), expected.joined()).allSatisfy { abs($0 - $1) < 0.0001 }, "\(gains)")
    }

    @Test func everyWidthConverts() {
        for source in 1...16 {
            #expect(ChannelMap(converting: source, to: nil).isIdentity)
            for format in ChannelFormat.allCases {
                let map = ChannelMap(converting: source, to: format)
                #expect(map.gains.count == format.channelCount && map.gains.allSatisfy { $0.count == source })
                // A format of the same width only names channels that nothing else says anything about.
                #expect(map.isIdentity == (source == format.channelCount))
            }
        }
    }

    /// Converted to LCR, then spread over a stereo track and a mono one.
    @Test func rendersConverted() async throws {
        let scratch = try Scratch()
        let mono = try scratch.tone("mono.wav", frequencies: [440]), stereo = try scratch.tone("stereo.wav", frequencies: [440, 880])
        let parts = [(0..<2, 2), (2..<3, 1)].map { Renderer.Part(url: scratch.url.appending(path: "\($1).wav"), sourceChannels: $0, channels: $1) }
        func render(_ source: URL) async throws -> [[Float]] {
            try await Renderer.render(source, frames: nil, settings: .init(format: .lrc), to: parts, as: session)
            return try parts.flatMap { try samples($0.url).channels }
        }
        let silence = [Float](repeating: 0, count: 48_000)
        #expect(try await render(mono) == [silence, silence] + samples(mono).channels)
        #expect(try await render(stereo) == samples(stereo).channels + [silence])
    }

    @Test func waveformIsTheConvertedSound() async throws {
        let scratch = try Scratch()
        // The same on both sides: the sum has the same level.
        let source = try scratch.tone("a.wav", frequencies: [440, 440])
        var waveform: WaveformData?
        for try await data in WaveformData.load(source, converting: .init(format: .mono)) { waveform = data }
        #expect(waveform?.channels.count == 1 && waveform?.layout == .mono && abs((waveform?.peak ?? 0) - 0.25) < 0.001)
        let detail = try await WaveformDetail.load(source, 100..<300, converting: .init(format: .lrc))
        let original = try samples(source).channels
        #expect(detail.channels == [Array(original[0][100..<300]), Array(original[1][100..<300]), .init(repeating: 0, count: 200)])
    }

    @Test func warnsAboutTheConvertedChannels() {
        let track = SpotTrack(name: "FX", id: "1", channels: 2)
        #expect(ChannelShortage(files: [("a.wav", 6)], format: .stereo, tracks: [track]) == nil)
        #expect(ChannelShortage(files: [("a.wav", 1)], format: .lrc, tracks: [track])?.message
            == "“a.wav” has 3 once converted to LRC. Only the first 2 channels will be spotted.")
    }

    @Test func formatsAreComplete() {
        #expect(ChannelFormat.sections.joined().sorted { $0.rawValue < $1.rawValue } == ChannelFormat.allCases.sorted { $0.rawValue < $1.rawValue })
        #expect(Set(ChannelFormat.allCases.map(\.title)).count == ChannelFormat.allCases.count)
        let widths: [ChannelFormat: Int] = [.lcrs: 4, .surround61: 7, .sdds71: 8, .cine91: 10, .surround502: 7, .surround716: 14, .surround908: 17,
                                            .surround918: 18, .surround1118: 20, .auro111: 12, .auro131: 14, .sony360: 13, .imax120: 12, .nhk222: 24,
                                            .ambisonics1: 4, .ambisonics3: 16, .ambisonics6: 49]
        for (format, width) in widths { #expect(format.channelCount == width, "\(format.title)") }
        for format in ChannelFormat.allCases {
            #expect(Set(format.speakers).count == format.speakers.count, "\(format.title)")
            // Every speaker ends up somewhere in stereo, but the LFE.
            let stereo = ChannelMap.converting(format, to: .stereo).gains
            for channel in 0..<format.channelCount where format.ambisonicOrder == nil && !format.speakers[channel].isLFE {
                #expect(stereo.contains { $0[channel] != 0 }, "\(format.title) \(channel)")
            }
        }
        #expect(ChannelFormat.surround51.waveMask == 0x3F && ChannelFormat.surround714.waveMask == 0x2D63F)
    }

    @Test func showsChannelsInTheOrderOfFilm() async throws {
        func shown(_ format: ChannelFormat) -> String { format.filmOrder.map(format.shortTitle(ofChannel:)).joined(separator: " ") }
        #expect(shown(.surround51) == "L C R Ls Rs LFE")
        #expect(shown(.lrcs) == "L C R Cs")
        #expect(shown(.surround61) == "L C R Ls Cs Rs LFE")
        #expect(shown(.surround71) == "L C R Lss Rss Lrs Rrs LFE")
        #expect(shown(.sdds71) == "L Lc C Rc R Ls Rs LFE")
        #expect(shown(.surround714) == "L C R Lss Rss Lrs Rrs LFE Ltf Rtf Ltr Rtr")
        #expect(shown(.ambisonics1) == "W Y Z X")
        // Every channel is shown once.
        for format in ChannelFormat.allCases { #expect(format.filmOrder.sorted() == Array(0..<format.channelCount), "\(format.title)") }

        let scratch = try Scratch()
        func order(channels: Int, isNamed: Bool = false, as format: ChannelFormat? = nil) async throws -> [Int]? {
            let url = try scratch.tone("\(channels).wav", frequencies: Array(repeating: 440, count: channels), seconds: 0.1)
            var waveform: WaveformData?
            for try await data in WaveformData.load(url, converting: .init(format: format)) { waveform = data }
            return waveform?.shownOrder(isNamed: isNamed)
        }
        #expect(try await order(channels: 6) == [0, 2, 1, 4, 5, 3])
        #expect(try await order(channels: 2, as: .surround51) == [0, 2, 1, 4, 5, 3])
        // The microphones of a recorder stay in the order of their tracks.
        #expect(try await order(channels: 6, isNamed: true) == Array(0..<6))
        #expect(try await order(channels: 4) == Array(0..<4))
    }

    @Test func mixesHeightsDown() {
        func level(_ source: ChannelFormat, _ speaker: Speaker, _ format: ChannelFormat, _ output: Speaker) -> Float {
            ChannelMap.converting(source, to: format).gains[format.speakers.firstIndex(of: output)!][source.speakers.firstIndex(of: speaker)!]
        }
        #expect(level(.surround714, .topFrontLeft, .surround512, .topSideLeft) == 1)
        #expect(abs(level(.surround714, .topRearRight, .surround71, .rightRearSurround) - Self.half) < 0.0001)
        #expect(abs(level(.surround714, .topFrontLeft, .stereo, .left) - Self.half) < 0.0001)
        #expect(level(.surround51, .leftSurround, .surround71, .leftSideSurround) == 1)
        #expect(abs(level(.surround51, .leftSurround, .lcrs, .centerSurround) - Self.half) < 0.0001)
        #expect(abs(level(.sdds71, .leftCenter, .surround51, .center) - Self.half) < 0.0001)
        // In order: L C R.
        #expect(ChannelMap.converting(.lrc, to: .lcr).gains == [[1, 0, 0], [0, 0, 1], [0, 1, 0]])
    }

    /// What the file says it is counts, even at the same width.
    @Test func convertsAKnownLayout() {
        #expect(ChannelMap(converting: 8, to: .surround512).isIdentity)
        let gains = ChannelMap(converting: 8, layout: .surround512, to: .surround71).gains
        #expect(!ChannelMap(converting: 8, layout: .surround512, to: .surround71).isIdentity)
        // The top side left (7th) goes to the side surround (5th) at -3 dB.
        #expect(abs(gains[4][6] - Self.half) < 0.0001 && gains[4][4] == 1)
        #expect(ChannelConversion(source: .surround512).layout(from: 8) == .surround512 && ChannelConversion().layout(from: 8) == nil)
        #expect(ChannelConversion().likelyLayout(from: 8) == .surround71)
    }

    @Test func encodesAndDecodesAmbisonics() {
        func close(_ a: [Float], _ b: [Float]) -> Bool { a.count == b.count && zip(a, b).allSatisfy { abs($0 - $1) < 0.0001 } }
        #expect(close(Ambisonics.encoding((0, 0), order: 1), [1, 0, 0, 1]))
        #expect(close(Ambisonics.encoding((90, 0), order: 1), [1, 1, 0, 0]))
        #expect(close(Ambisonics.encoding((0, 90), order: 1), [1, 0, 1, 0]))
        for order in 1...6 {
            let direction = (azimuth: 37.0, elevation: 21.0)
            let encoded = Ambisonics.encoding(direction, order: order)
            #expect(encoded.count == (order + 1) * (order + 1))
            // SN3D: each degree has the energy of W.
            for degree in 0...order {
                let energy = encoded[(degree * degree)..<((degree + 1) * (degree + 1))].reduce(0) { $0 + $1 * $1 }
                #expect(abs(energy - 1) < 0.0001, "order \(order) degree \(degree)")
            }
            // A virtual microphone hears a sound from where it points at full level.
            let heard = zip(Ambisonics.decoding(direction, order: order), encoded).reduce(0) { $0 + $1.0 * $1.1 }
            #expect(abs(heard - 1) < 0.0001)
        }
        // A sound on the left speaker, encoded then decoded, is loudest on the left, and the LFE gets nothing.
        let round = ChannelMap.converting(.surround51, to: .ambisonics3).followed(by: ChannelMap.converting(.ambisonics3, to: .surround51)).gains
        #expect((1..<6).allSatisfy { round[$0][0] < round[0][0] } && round[3].allSatisfy { $0 == 0 })
        // Stereo: W, plus or minus Y.
        #expect(ChannelMap.converting(.ambisonics2, to: .stereo).gains.map { Array($0[0..<4]) } == [[0.5, 0.5, 0, 0], [0.5, -0.5, 0, 0]])
        #expect(ChannelMap.converting(.ambisonics1, to: .ambisonics2).gains.count == 9)
        #expect(ChannelMap.converting(.ambisonics3, to: .ambisonics1).gains == (0..<4).map { o in (0..<16).map { $0 == o ? 1 : 0 } })
    }

    @Test func detectsTheLayoutOfAFile() throws {
        let scratch = try Scratch()
        func file(_ name: String, channels: Int, mask: UInt32) throws -> URL {
            let url = scratch.url.appending(path: name)
            let writer = try WAVWriter(url: url, sampleRate: 48000, channels: channels, encoding: .int24, description: "", speakers: mask)
            let buffer = AVAudioPCMBuffer(pcmFormat: .float(sampleRate: 48000, channels: channels), frameCapacity: 480)!
            buffer.frameLength = 480
            try writer.write(buffer)
            try writer.close()
            return url
        }
        #expect(SourceLayout.detect(try file("a.wav", channels: 6, mask: 0x3F), name: "a.wav") == .surround51)
        #expect(SourceLayout.detect(try file("b.wav", channels: 8, mask: 0x63F), name: "b.wav") == .surround71)
        #expect(SourceLayout.detect(try file("c.wav", channels: 8, mask: 0xFF), name: "c.wav") == .sdds71)
        #expect(SourceLayout.detect(try file("d.wav", channels: 12, mask: 0x2D63F), name: "d.wav") == .surround714)
        #expect(SourceLayout.detect(try file("e.wav", channels: 6, mask: 0), name: "e.wav") == nil)
        #expect(SourceLayout.detect(try file("Forest_AmbiX.wav", channels: 4, mask: 0), name: "Forest_AmbiX.wav") == .ambisonics1)
        #expect(AmbisonicsName.order(in: "Crowd 3OA.wav", channels: 16) == 3 && AmbisonicsName.order(in: "Crowd FOA.wav", channels: 6) == nil)
        #expect(AmbisonicsName.order(in: "Foam.wav", channels: 4) == nil)
    }
}

@Suite struct SoloTests {
    private let stereo = ChannelMap(from: 2, to: 2)

    @Test func inPlaceKeepsTheRouting() {
        let solo = ChannelSolo(channels: [1], outputs: nil)
        #expect(solo.isolating(stereo).gains == [[0, 0], [0, 1]])
        let routed = ChannelMap(from: 2, to: 4)
        #expect(solo.routing(routed, channels: 2, outputs: 4) == routed)
        // A 5.1 sound folded to stereo: the center alone is still on both sides.
        let folded = ChannelSolo(channels: [2], outputs: nil).isolating(ChannelMap(from: 6, to: 6)).followed(by: ChannelMap(from: 6, to: 2))
        #expect(folded.gains == [[0, 0, 0.7071, 0, 0, 0], [0, 0, 0.7071, 0, 0, 0]])
        // Multiple soloed channels keep all of them in place and silence the rest.
        let multi = ChannelSolo(channels: [0, 2], outputs: nil).isolating(ChannelMap(from: 4, to: 4))
        #expect(multi.gains == [[1, 0, 0, 0], [0, 0, 0, 0], [0, 0, 1, 0], [0, 0, 0, 0]])
    }

    @Test func elsewhereGoesToTheChosenOutputs() {
        #expect(ChannelSolo(channels: [0], outputs: [0, 1]).routing(stereo, channels: 2, outputs: 2).gains == [[1, 0], [1, 0]])
        #expect(ChannelSolo(channels: [1], outputs: [2]).routing(stereo, channels: 2, outputs: 4).gains == [[0, 0], [0, 0], [0, 1], [0, 0]])
        #expect(ChannelSolo(channels: [0, 2], outputs: [1]).routing(ChannelMap(from: 3, to: 2), channels: 3, outputs: 2).gains == [[0, 0, 0], [1, 0, 1]])
        // An output the interface doesn't have: in place.
        #expect(ChannelSolo(channels: [1], outputs: [7]).routing(stereo, channels: 2, outputs: 2) == stereo)
        #expect(SoloOutput(savedValue: -1) == .stereoPair && SoloOutput(savedValue: 3) == .output(3) && SoloOutput.output(3).savedValue == 3)
        #expect(SoloOutput.stereoPair.outputs(on: OutputDevice(uid: "x", name: "x", outputs: ["1", "2", "3", "4"], stereoPair: [2, 3])) == [2, 3])
    }
}

@MainActor @Suite struct ListeningVolumeTests {
    /// The fader rests where it always did, now at 0 dB, and goes up to +6 dB.
    @Test func restsAtZeroAndGoesToSix() {
        #expect(ListeningVolume.unity == AppModel.defaultVolume)
        #expect(ListeningVolume.decibels(at: ListeningVolume.unity) == 0)
        #expect(abs(ListeningVolume.decibels(at: 1) - 6.02) < 0.01)
        #expect(ListeningVolume.level(at: 0) == 0)
        #expect(ListeningVolume.level(at: 0.5) < ListeningVolume.level(at: 0.6))
    }
}

@Suite struct MidSideTests {
    @Test func decodesBeforeTheConversion() {
        #expect(ChannelConversion(decodesMS: true).map(from: 2).gains == [[1, 1], [1, -1]])
        // Folded to mono, only the middle is left.
        #expect(ChannelConversion(format: .mono, decodesMS: true).map(from: 2).gains == [[1, 0]])
        // Not for other widths.
        #expect(ChannelConversion(decodesMS: true).map(from: 1).isIdentity && ChannelConversion(decodesMS: true).map(from: 6).isIdentity)
    }

    @Test func rendersLeftAndRight() async throws {
        let scratch = try Scratch()
        // The middle at 440 Hz, the sides at 880 Hz.
        let source = try scratch.tone("Forest_MS.wav", frequencies: [440, 880], encoding: .float32)
        let output = scratch.url.appending(path: "out.wav")
        try await Renderer.render(source, frames: nil, settings: .init(decodesMS: true), to: [.init(url: output, sourceChannels: 0..<2, channels: 2)],
                                  as: .init(sampleRate: 48000, encoding: .float32))
        let (m, ms) = (try samples(source).channels, try samples(output).channels)
        #expect(zip(ms[0], zip(m[0], m[1])).allSatisfy { abs($0 - ($1.0 + $1.1)) < 0.0001 })
        #expect(zip(ms[1], zip(m[0], m[1])).allSatisfy { abs($0 - ($1.0 - $1.1)) < 0.0001 })
        var waveform: WaveformData?
        for try await data in WaveformData.load(source, converting: .init(decodesMS: true)) { waveform = data }
        #expect(abs((waveform?.peak ?? 0) - (ms.flatMap { $0 }.map(abs).max() ?? 0)) < 0.001)
    }

    @Test(arguments: [
        ("Forest_MS.wav", true), ("Rain MS 02.wav", true), ("AmbForestMS.wav", true), ("MSForest.wav", true), ("forest_ms.wav", true),
        ("Forest-M-S.wav", false), ("ROOMS.wav", false), ("Rooms.wav", false), ("Delay 120ms.wav", false), ("Delay 120 ms.wav", false),
        ("MSc thesis.wav", false), ("Forest.wav", false),
    ]) func knowsItByItsName(name: String, isMS: Bool) {
        #expect(MidSideName.matches(name) == isMS)
    }
}

@Suite struct MultiMonoTests {
    private func file(_ id: Int64, _ name: String, channels: Int = 1, rate: Double = 48000, folder: URL = URL(filePath: "/tmp")) -> SoundFile {
        SoundFile(id: id, databaseID: 1, name: name, path: folder.appending(path: name).path(percentEncoded: false), duration: 1, channels: channels,
                  sampleRate: rate, bitDepth: 24, description: "", fileDescription: "", isMarked: false, peaksState: .ready, thumbnail: nil)
    }

    @Test func findsTheChannelsOfOneSound() throws {
        let surround = MultiMonoGroup(["Rain.Rs.wav", "Rain.L.wav", "Rain.Sw.wav", "Rain.C.wav", "Rain.R.wav", "Rain.Ls.wav"].enumerated().map { file(Int64($0 + 1), $1) })
        #expect(surround?.name == "Rain" && surround?.format == .surround51)
        #expect(surround?.files.map { $0?.name } == ["Rain.L.wav", "Rain.R.wav", "Rain.C.wav", "Rain.Sw.wav", "Rain.Ls.wav", "Rain.Rs.wav"])
        #expect(MultiMonoGroup([file(1, "Door_L.wav"), file(2, "door_R.wav")])?.format == .stereo)
        #expect(MultiMonoGroup([file(1, "Wind L.wav"), file(2, "Wind C.wav"), file(3, "Wind R.wav")])?.format == .lrc)
        #expect(MultiMonoGroup([file(1, "Wind-L.wav"), file(2, "Wind-R.wav"), file(3, "Wind-LFE.wav")])?.format == .surround51)
        // Not one sound.
        #expect(MultiMonoGroup([file(1, "Rain.L.wav"), file(2, "Wind.R.wav")]) == nil)
        #expect(MultiMonoGroup([file(1, "Rain.L.wav"), file(2, "Rain copy.L.wav")]) == nil)
        #expect(MultiMonoGroup([file(1, "Rain.L.wav"), file(2, "Rain.R.wav", channels: 2)]) == nil)
        #expect(MultiMonoGroup([file(1, "Rain.L.wav"), file(2, "Rain.R.wav", rate: 44100)]) == nil)
        #expect(MultiMonoGroup([file(1, "Rain.L.wav")]) == nil)
        #expect(MultiMonoGroup([file(1, "Glass.wav"), file(2, "Ball.wav")]) == nil)
    }

    @Test func putsThemInOneFile() async throws {
        let scratch = try Scratch()
        let left = try scratch.tone("Rain.L.wav", frequencies: [440]), right = try scratch.tone("Rain.R.wav", frequencies: [660], seconds: 0.5)
        let lfe = try scratch.tone("Rain.LFE.wav", frequencies: [50])
        let group = try #require(MultiMonoGroup([file(1, "Rain.L.wav", folder: scratch.url), file(2, "Rain.R.wav", folder: scratch.url), file(3, "Rain.LFE.wav", folder: scratch.url)]))
        let combined = try await MultiMonoFile.make(group)
        defer { try? FileManager.default.removeItem(at: combined) }
        let channels = try samples(combined).channels
        let silence = [Float](repeating: 0, count: 48_000)
        #expect(channels.count == 6)
        #expect(try channels[0] == samples(left).channels[0] && channels[3] == samples(lfe).channels[0])
        // Shorter: silent after its end.
        #expect(try channels[1] == samples(right).channels[0] + [Float](repeating: 0, count: 24_000))
        #expect(channels[2] == silence && channels[4] == silence && channels[5] == silence)
        // Made once.
        #expect(try await MultiMonoFile.make(group) == combined)
        var waveform: WaveformData?
        for try await data in WaveformData.load(combined, converting: .init(source: group.format)) { waveform = data }
        #expect(waveform?.layout == .surround51)
    }
}

@MainActor @Suite struct RoutingTests {
    private func routing(_ device: OutputDevice?, _ defaults: UserDefaults) -> OutputRouting { OutputRouting(defaults: defaults) { device } }
    private func interface(_ count: Int, uid: String = "A", pair: [Int] = [0, 1]) -> OutputDevice {
        OutputDevice(uid: uid, name: uid, outputs: (1...count).map { "Output \($0)" }, stereoPair: pair)
    }
    private func withDefaults(_ body: (UserDefaults) throws -> Void) rethrows {
        let name = "SoundiverTests-\(UUID().uuidString)", defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        try body(defaults)
    }

    /// Untouched, a file is heard as it is sent to a stereo track.
    @Test(arguments: [1, 2, 3, 5, 6, 8]) func soundsLikeAStereoTrackAtFirst(channels: Int) {
        withDefaults { defaults in
            let gains = routing(interface(2), defaults).channelMap(channels: channels, outputs: 2).gains, expected = ChannelMap(from: channels, to: 2).gains
            #expect(gains.count == 2 && zip(gains.joined(), expected.joined()).allSatisfy { abs($0 - $1) < 0.002 })
        }
    }

    @Test func followsTheStereoPairOfTheInterface() {
        withDefaults { defaults in
            let gains = routing(interface(8, pair: [2, 3]), defaults).channelMap(channels: 2, outputs: 8).gains
            #expect(gains == [[0, 0], [0, 0], [1, 0], [0, 1]])
        }
    }

    @Test func eachInterfaceKeepsItsOwn() {
        withDefaults { defaults in
            let first = routing(interface(6), defaults)
            var changes = 0
            first.changed = { changes += 1 }
            var matrix = RoutingMatrix(oneOutputEach: .surround51)
            matrix[3, 0] = -6
            first.set(matrix, for: .surround51)
            first.set(matrix, for: .surround51)
            #expect(changes == 1)
            // After a restart.
            let again = routing(interface(6), defaults), other = routing(interface(6, uid: "B"), defaults)
            #expect(again.matrix(for: .surround51) == matrix && !again.isFoldedDown(.surround51) && again.isFoldedDown(.stereo))
            #expect(other.isFoldedDown(.surround51))
            let gains = again.channelMap(channels: 6, outputs: 6).gains
            #expect(gains.count == 6 && abs(gains[0][3] - 0.501) < 0.001 && gains[4][4] == 1 && gains[4][0] == 0)
            // The same interface with fewer outputs.
            #expect(again.channelMap(channels: 6, outputs: 4).gains.count == 4)
            again.foldDown(.surround51)
            #expect(routing(interface(6), defaults).isFoldedDown(.surround51))
        }
    }

    /// Saved when the formats were known by their number of channels.
    @Test func keepsWhatWasSavedBefore() throws {
        try withDefaults { defaults in
            let old = #"{"A":[6,{"levels":[{"channel":0,"output":3},-6]}],"B":[3,{"levels":[]}]}"#
            defaults.set(Data(old.utf8), forKey: "routing")
            let again = routing(interface(6), defaults)
            #expect(again.matrix(for: .surround51)[0, 3] == -6 && !again.isFoldedDown(.surround51))
            var matrix = RoutingMatrix(oneOutputEach: .surround714)
            matrix[11, 0] = -3
            again.set(matrix, for: .surround714)
            let reloaded = routing(interface(6), defaults)
            #expect(reloaded.matrix(for: .surround714) == matrix && reloaded.matrix(for: .surround51)[0, 3] == -6)
            let saved = try JSONSerialization.jsonObject(with: defaults.data(forKey: "routing") ?? Data())
            #expect(saved is [String: [String: Any]])
        }
    }

    /// The speakers set up in Audio MIDI Setup: each channel on its own.
    @Test func matchesTheSpeakersOfTheInterface() {
        withDefaults { defaults in
            let speakers: [Speaker?] = [.left, .right, .center, .lfe, .leftSurround, .rightSurround, nil, nil]
            let device = OutputDevice(uid: "S", name: "S", outputs: (1...8).map { "Output \($0)" }, speakers: speakers)
            let routing = routing(device, defaults)
            #expect(routing.channelMap(channels: 6, outputs: 8).gains == ChannelMap(from: 6, to: 6).gains)
            #expect(routing.matrix(for: .quad)[2, 4] == 0 && routing.matrix(for: .surround50)[3, 4] == 0)
            // The rear surrounds and the heights aren't there: mixed to stereo.
            #expect(routing.isFoldedDown(.surround71) && routing.isFoldedDown(.surround714) && routing.isFoldedDown(.stereo))
            routing.foldDown(.surround51)
            #expect(routing.isFoldedDown(.surround51))
        }
    }

    @Test func foldsAmbisonicsWithTheirPolarity() {
        withDefaults { defaults in
            let gains = routing(interface(2), defaults).channelMap(format: .ambisonics1, channels: 4, outputs: 2).gains
            #expect(gains.count == 2 && abs(gains[0][1] - 0.501) < 0.001 && abs(gains[1][1] + 0.501) < 0.001 && gains[0][3] == 0)
        }
    }

    /// Chosen in the settings: whatever macOS's output is, remembered, and back when it's plugged in again.
    @Test func keepsTheOutputChosen() {
        withDefaults { defaults in
            var system = interface(2, uid: "M"), connected = [interface(2, uid: "M"), interface(6, uid: "A")]
            @MainActor func make() -> OutputRouting { OutputRouting(defaults: defaults, currentDevice: { system }, allDevices: { connected }) }
            let routing = make()
            var changes = 0
            routing.deviceChanged = { changes += 1 }
            #expect(routing.device?.uid == "M" && !routing.usesChosenDevice)
            routing.choose("A")
            routing.choose("A")
            #expect(routing.device?.uid == "A" && routing.usesChosenDevice && changes == 1)
            routing.set(RoutingMatrix(oneOutputEach: .surround51), for: .surround51)
            system = interface(8, uid: "N")
            routing.refresh()
            #expect(routing.device?.uid == "A" && routing.systemDevice?.uid == "N")
            // After a restart, then unplugged: macOS's, until it's back with its routing.
            let again = make()
            #expect(again.device?.uid == "A")
            connected.removeLast()
            again.refresh()
            #expect(again.device?.uid == "N" && again.chosenUID == "A" && again.chosenName == "A" && again.isFoldedDown(.surround51))
            #expect(make().device?.uid == "N")
            connected.append(interface(6, uid: "A"))
            again.refresh()
            #expect(again.device?.uid == "A" && !again.isFoldedDown(.surround51))
            again.choose(nil)
            #expect(again.device?.uid == "N" && make().chosenUID == nil)
        }
    }

    /// Virtual devices that aren't macOS's output: nothing is heard from the tests.
    nonisolated static var spareOutputs: [OutputDevice] {
        OutputDevice.all.filter { $0.uid.hasPrefix("Pro Tools Audio Bridge") && $0.uid != OutputDevice.current?.uid }
    }

    /// When macOS's output changes, the engine goes there by itself: it's brought back, and the sound goes on from there.
    @Test(.enabled(if: spareOutputs.count > 1)) func staysOnTheOutputChosen() async throws {
        let scratch = try Scratch()
        let source = try scratch.tone("a.wav", frequencies: [440, 440], seconds: 10)
        let name = "SoundiverTests-\(UUID().uuidString)", defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let devices = Self.spareOutputs, ids = devices.compactMap { OutputDevice.id(forUID: $0.uid) }
        let routing = OutputRouting(defaults: defaults), player = PreviewPlayer(routing: routing, effects: EffectChain())
        func waitUntil(_ condition: () -> Bool) async throws {
            for _ in 0..<300 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        }
        player.volume = 0
        routing.choose(devices[0].uid)
        player.play(source, Portions([0..<480_000]))
        #expect(player.outputID == ids[0] && player.error == nil)
        try await waitUntil { (player.position ?? 0) > 20_000 }
        let before = try #require(player.position)
        #expect(player.setOutputID(ids[1]))
        // The playhead is read every 20 ms. Then the sound goes on.
        try await waitUntil { player.outputID == ids[0] && (player.position ?? 0) > before + 9_600 }
        #expect(player.outputID == ids[0] && player.isPlaying && player.error == nil)
        let after = try #require(player.position)
        #expect(after > before + 9_600 && after < before + 96_000, "from \(before) to \(after)")
        // Chosen while it plays.
        routing.choose(devices[1].uid)
        try await waitUntil { player.outputID == ids[1] && (player.position ?? 0) > after + 9_600 }
        #expect(player.outputID == ids[1] && player.isPlaying && player.error == nil)
        let last = try #require(player.position)
        #expect(last > after + 9_600 && last < after + 96_000, "from \(after) to \(last)")
        player.stop()
    }

    @Test func worksWithOneOutputOrNone() {
        withDefaults { defaults in
            let mono = routing(interface(1, pair: [0, 0]), defaults).channelMap(channels: 2, outputs: 1).gains
            #expect(mono.count == 1 && mono[0].allSatisfy { abs($0 - 0.501) < 0.001 })
            #expect(routing(nil, defaults).channelMap(channels: 2, outputs: 1).gains == [[0, 0]])
        }
    }

    @Test func goesOnFromTheSamePlace() {
        let portions = Portions([10..<20, 100..<300])
        #expect(portions.dropping(0) == portions && portions.dropping(4).ranges == [14..<20, 100..<300])
        #expect(portions.dropping(10).ranges == [100..<300] && portions.dropping(50).ranges == [140..<300] && portions.dropping(210).isEmpty)
    }

    @Test func extendedWhilePlaying() {
        let portions = Portions([10..<20, 100..<300])
        #expect(portions.prefix(0).isEmpty && portions.prefix(15).ranges == [10..<20, 100..<105] && portions.prefix(500) == portions)
        #expect(portions.from(0) == portions && portions.from(15).ranges == [15..<20, 100..<300] && portions.from(150).ranges == [150..<300])
        #expect(portions.from(300).isEmpty)
        // Its end moved further: what was heard and read ahead is still the start of it.
        let extended = Portions([10..<20, 100..<500])
        #expect(extended.prefix(150) == portions.prefix(150) && extended.dropping(150).ranges == [240..<500])
    }
}

@Suite struct FadeTests {
    /// Renders `frames` of a constant 1 through the fade, on one channel.
    private func render(_ fade: FadeRenderer, frames: Int) -> [Float] {
        let buffer = AVAudioPCMBuffer(pcmFormat: .float(sampleRate: 48000, channels: 1), frameCapacity: AVAudioFrameCount(frames))!
        buffer.frameLength = buffer.frameCapacity
        var timestamp = AudioTimeStamp()
        _ = fade.render(AUAudioFrameCount(frames), buffer.mutableAudioBufferList, &timestamp) { _, _, count, _, list in
            for audio in UnsafeMutableAudioBufferListPointer(list) {
                audio.mData!.assumingMemoryBound(to: Float.self).update(repeating: 1, count: Int(count))
            }
            return noErr
        }
        return Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: frames))
    }

    /// Stopping fades out in 10 ms, and starting again fades in: never a jump.
    @Test func fadesOutThenIn() {
        let fade = FadeRenderer()
        fade.prepare(sampleRate: 48000)
        #expect(render(fade, frames: 256).allSatisfy { $0 == 1 })
        fade.close()
        let closing = render(fade, frames: 256) + render(fade, frames: 256)
        #expect(zip(closing, closing.dropFirst()).allSatisfy { $1 <= $0 && $0 - $1 < 0.003 })
        #expect(closing[470] > 0 && closing[480] == 0 && fade.isSilent)
        #expect(render(fade, frames: 64).allSatisfy { $0 == 0 })
        fade.open()
        #expect(!fade.isSilent)
        let opening = render(fade, frames: 512)
        #expect(opening[0] < 0.003 && opening[479] == 1)
    }

    /// In an engine, as the player has it: the sound goes through.
    @Test func passesTheSound() throws {
        FadeUnit.registration
        let engine = AVAudioEngine(), node = AVAudioPlayerNode()
        let fade = AVAudioUnitEffect(audioComponentDescription: FadeUnit.componentDescription)
        let format = AVAudioFormat.float(sampleRate: 48000, channels: 2)
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
        [node, fade].forEach(engine.attach)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        engine.connect(engine.mainMixerNode, to: fade, format: format)
        engine.connect(fade, to: engine.outputNode, format: format)
        let tone = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48000)!
        tone.frameLength = 48000
        for channel in 0..<2 { tone.floatChannelData![channel].update(repeating: 0.5, count: 48000) }
        node.scheduleBuffer(tone)
        try engine.start()
        node.play()
        let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096)!
        #expect(try engine.renderOffline(4096, to: output) == .success)
        #expect(output.floatChannelData![1][4000] == 0.5)
        engine.stop()
    }
}

@Suite struct LevelMeterTests {
    @Test func risesAtOnceAndFallsSlowly() {
        var meter = LevelMeterState()
        meter.reset(channels: 2)
        meter.update(peaks: [0.5, 1.2], elapsed: 1 / 60)
        #expect(abs(meter.channels[0].level + 6.02) < 0.01 && !meter.channels[0].hasClipped)
        #expect(meter.channels[1].level > 0 && meter.channels[1].hasClipped)
        meter.update(peaks: [0, 0], elapsed: 0.5)
        #expect(abs(meter.channels[0].level + 18.02) < 0.01 && abs(meter.channels[0].held + 6.02) < 0.01)
        for _ in 0..<600 { meter.update(peaks: [], elapsed: 1 / 60) }
        #expect(meter.isSilent && meter.channels[1].hasClipped)
        meter.update(peaks: [0.5, 0.5], elapsed: 1 / 60)
        meter.cut()
        #expect(meter.isSilent && meter.channels[1].hasClipped)
        meter.clearClipping()
        #expect(!meter.channels[1].hasClipped)
    }

    @Test func lampsGlowQuicklyAndDieOutSlowly() {
        var channel = LevelMeterState.Channel()
        channel.level = -31
        channel.held = -14
        channel.hasClipped = true
        // 20 segments of 3 dB: up to -31 dB, the 10th, the held peak in the 16th, and the clip lamp.
        let lit = MeterLamps.lit(channel, segments: 20)
        #expect(lit.count == 21 && lit[0..<10].allSatisfy { $0 } && !lit[10] && lit[15] && !lit[14] && !lit[16] && lit[20])
        #expect(MeterLamps.lit(LevelMeterState.Channel(), segments: 20).allSatisfy { !$0 })

        var lamps = MeterLamps()
        lamps.update(lit: [[true, false]], elapsed: 1 / 60)
        #expect(lamps.brightness[0][0] > 0.7)
        lamps.update(lit: [[true, false]], elapsed: 0.1)
        #expect(lamps.brightness[0][0] == 1)
        lamps.update(lit: [[false, false]], elapsed: 1 / 60)
        #expect(lamps.brightness[0][0] > 0.7 && lamps.brightness[0][0] < 1 && !lamps.areSettled)
        lamps.update(lit: [[false, true]], elapsed: 1)
        #expect(lamps.brightness[0] == [0, 1] && lamps.areSettled)
        // Put out by a click, the clip lamp takes its fade too.
        lamps.update(lit: [[false, false]], elapsed: 1 / 60)
        #expect(!lamps.areSettled)
        lamps.update(lit: [[false, false]], elapsed: 1)
        #expect(lamps.brightness[0] == [0, 0] && lamps.areSettled)
    }
}

@Suite struct LibraryTests {
    @Test func keepsMarksAndEditedDescriptions() async throws {
        let scratch = try Scratch()
        _ = try scratch.tone("Sounds/a.wav", frequencies: [440], seconds: 0.2, description: "Oak")
        _ = try scratch.tone("Sounds/b.wav", frequencies: [440], seconds: 0.2, description: "Pine")
        let store = try LibraryStore(location: scratch.url.appending(path: "Library.sqlite"))
        _ = try store.addDatabase(name: "Test", root: scratch.url.appending(path: "Sounds").path)
        func scan() async throws { try await Indexer.scan(store.databases()[0], in: store) { _, _ in } }
        func find(_ text: String = "", sort: FileSort = .name, ascending: Bool = true) async throws -> [Int64] {
            try await store.search(text, in: .all, sort: sort, ascending: ascending)
        }
        func file(_ id: Int64) throws -> SoundFile { try store.files([id])[0] }
        try await scan()
        let (a, b) = (try await find()[0], try await find()[1])
        try store.setMarked(true, for: [b])
        try store.setDescription("Zinc roof", for: a)
        #expect(try file(a).description == "Zinc roof" && file(a).fileDescription == "Oak" && file(a).hasCustomDescription)
        #expect(try file(b).isMarked && !file(a).isMarked && !file(b).hasCustomDescription)
        #expect(try await find(sort: .marked, ascending: false) == [b, a])
        #expect(try await find(sort: .description) == [b, a])
        #expect(try await find("zinc") == [a])
        #expect(try await find("oak").isEmpty)

        // Both files change on disk.
        _ = try scratch.tone("Sounds/a.wav", frequencies: [440], seconds: 0.3, description: "Maple")
        _ = try scratch.tone("Sounds/b.wav", frequencies: [440], seconds: 0.3, description: "Birch")
        try await scan()
        #expect(try file(a).description == "Zinc roof" && file(a).fileDescription == "Maple")
        #expect(try file(b).description == "Birch" && file(b).isMarked)
        #expect(try await find("zinc") == [a])

        try store.setDescription("", for: a)
        #expect(try file(a).description.isEmpty && file(a).hasCustomDescription)
        try store.setDescription(nil, for: a)
        #expect(try file(a).description == "Maple" && !file(a).hasCustomDescription)
        #expect(try await find("maple") == [a])
    }

    /// The panel's libraries: the manufacturers (first folders) and their libraries (second folders), counted in what the list could
    /// show, and a second filter of it.
    @Test func librariesNarrowTheList() async throws {
        let scratch = try Scratch()
        _ = try scratch.tone("Sounds/Northwind/Quiet Forest/oak.wav", frequencies: [440], seconds: 0.2, description: "Oak door")
        _ = try scratch.tone("Sounds/Northwind/Quiet Forest/Wind/pine.wav", frequencies: [440], seconds: 0.2, description: "Pine door")
        _ = try scratch.tone("Sounds/Northwind/Rain/elm.wav", frequencies: [440], seconds: 0.2, description: "Elm door")
        _ = try scratch.tone("Sounds/Foley/ash.wav", frequencies: [440], seconds: 0.2, description: "Ash step")
        _ = try scratch.tone("Sounds/root.wav", frequencies: [440], seconds: 0.2, description: "Birch door")
        let store = try LibraryStore(location: scratch.url.appending(path: "Library.sqlite"))
        let database = try store.addDatabase(name: "Test", root: scratch.url.appending(path: "Sounds").path)
        try await Indexer.scan(store.databases()[0], in: store) { _, _ in }

        let northwind = LibraryFilter(database: database, path: "Northwind"), forest = LibraryFilter(database: database, path: "Northwind/Quiet Forest")
        let tree = try await LibraryNode.tree(from: store.folderCounts(SearchQuery(""), in: .all))
        #expect(tree[database]?.map(\.name) == ["Foley", "Northwind"])
        #expect(tree[database]?.map(\.count) == [1, 3])
        #expect(tree[database]?[0].children.isEmpty == true)
        #expect(tree[database]?[1].children.map(\.filter) == [forest, LibraryFilter(database: database, path: "Northwind/Rain")])
        #expect(tree[database]?[1].children.map(\.count) == [2, 1])
        let doors = try await LibraryNode.tree(from: store.folderCounts(SearchQuery("door"), in: .all))
        #expect(doors[database]?.map(\.name) == ["Northwind"])

        func names(_ text: String, _ library: LibraryFilter) async throws -> [String] {
            try store.files(await store.search(text, library: library, in: .all, sort: .name, ascending: true)).map(\.name)
        }
        #expect(try await names("", forest) == ["oak.wav", "pine.wav"])
        #expect(try await names("door", northwind) == ["elm.wav", "oak.wav", "pine.wav"])
        #expect(try await names("elm", forest).isEmpty)
        #expect(try await store.categoryMatches(SearchQuery(""), library: forest, in: nil).uncategorized == 2)

        #expect(forest.fits(in: .all) && forest.fits(in: .database(database)) && !forest.fits(in: .database(database + 1)))
        #expect(forest.fits(in: .folder(database: database, path: "Northwind")) && forest.fits(in: .folder(database: database, path: "Northwind/Quiet Forest/Wind")))
        #expect(!forest.fits(in: .folder(database: database, path: "Northwind/Rain")) && !forest.fits(in: .folder(database: database, path: "Northwind/Quiet")))
        #expect(forest.place(from: .database(database + 1)) == .database(database))
        #expect(forest.place(from: .localCategory(3, database: database + 1)) == .localCategory(3, database: database))
        #expect(LibraryScope.folder(database: database, path: "Foley").libraryPlace == .database(database))
        #expect(LibraryScope.localCategory(3, database: database).libraryPlace == .localCategory(3, database: database))
        #expect(LibraryScope.all.libraryPlace == .all)

        let pine = try store.files(await store.search("pine", in: .all, sort: .name, ascending: true))[0]
        let text = try MetadataText(file: pine, details: SoundDetails(), categoryName: nil, database: store.databases()[0])
        #expect(text.value(.manufacturer) == "Northwind" && text.value(.library) == "Quiet Forest")
        #expect(try LibraryFilter.containing(pine, in: store.databases()[0]) == forest)
        let birch = try store.files(await store.search("birch", in: .all, sort: .name, ascending: true))[0]
        #expect(try LibraryFilter.containing(birch, in: store.databases()[0]) == nil)

        // Hidden in "…": left out of the panel, a manufacturer with its libraries, one whose libraries are all hidden too.
        var hidden = HiddenLibraries()
        hidden.set(forest, hidden: true)
        #expect(hidden.hides(forest) && !hidden.hides(northwind))
        #expect(hidden.shown(tree[database]!).flatMap { [$0.name] + $0.children.map(\.name) } == ["Foley", "Northwind", "Rain"])
        hidden.set(LibraryFilter(database: database, path: "Northwind/Rain"), hidden: true)
        #expect(hidden.shown(tree[database]!).map(\.name) == ["Foley"])
        hidden.set(northwind, hidden: true)
        hidden.set(forest, hidden: false)
        #expect(hidden.hides(forest))
        let defaults = try #require(UserDefaults(suiteName: "HiddenLibrariesTest"))
        defer { defaults.removePersistentDomain(forName: "HiddenLibrariesTest") }
        hidden.save(to: defaults)
        #expect(HiddenLibraries.load(from: defaults) == hidden)
    }

    /// The library named in a file's metadata, kept for the panel's "Library" line. Files scanned before it was kept get theirs in
    /// the background, waveforms untouched.
    @Test func librariesFromTheMetadataAreReadAgain() async throws {
        let scratch = try Scratch(), location = scratch.url.appending(path: "Library.sqlite")
        let oak = try scratch.tone("Sounds/oak.wav", frequencies: [440], seconds: 0.2, description: "Oak door")
        let pine = try scratch.tone("Sounds/pine.wav", frequencies: [440], seconds: 0.2, description: "Pine door")
        _ = try scratch.tone("Sounds/plain.wav", frequencies: [440], seconds: 0.2, description: "Elm door")
        try append(chunk: "iXML", Data("<BWFXML><USER><LIBRARY>Woods</LIBRARY></USER></BWFXML>".utf8), to: oak)
        try append(chunk: "LIST", infoList([("IPRD", "Forest")]), to: pine)
        let store = try LibraryStore(location: location)
        let database = try store.addDatabase(name: "Test", root: scratch.url.appending(path: "Sounds").path)
        try await Indexer.scan(store.databases()[0], in: store) { _, _ in }
        let all = try await store.search("", in: .all, sort: .name, ascending: true)
        #expect(try store.files(all).map(\.library).sorted() == ["", "Forest", "Woods"])

        let oakID = try store.files(all).first { $0.name == "oak.wav" }!.id
        try store.savePeaks(Thumbnail(of: oak), for: oakID)
        // As version 9 left them.
        try SQLite(path: location.path).script("UPDATE files SET library = NULL")
        #expect(try store.filesWithoutLibrary(in: database, limit: 10).count == 3)
        let found = try await Indexer.readLibraries(of: store.databases()[0], in: store)
        #expect(try found && store.filesWithoutLibrary(in: database, limit: 10).isEmpty)
        #expect(try store.files(all).map(\.library).sorted() == ["", "Forest", "Woods"])
        #expect(try store.files([oakID])[0].peaksState == .ready)
    }

    /// A disk that comes or goes has to change the databases' value, or the sidebar keeps the old icon.
    @Test func databasesChangeWhenTheirDiskComesOrGoes() throws {
        let scratch = try Scratch()
        let sounds = scratch.url.appending(path: "Sounds")
        try FileManager.default.createDirectory(at: sounds, withIntermediateDirectories: true)
        let store = try LibraryStore(location: scratch.url.appending(path: "Library.sqlite"))
        _ = try store.addDatabase(name: "Test", root: sounds.path)
        let connected = try store.databases()
        #expect(connected[0].isConnected && connected[0].isReachable)
        try FileManager.default.moveItem(at: sounds, to: scratch.url.appending(path: "Elsewhere"))
        #expect(!connected[0].isReachable)
        let disconnected = try store.databases()
        #expect(!disconnected[0].isConnected && disconnected != connected)
    }

    @Test func renamedFilesKeepWhatTheLibrarySaysOfThem() async throws {
        let scratch = try Scratch()
        _ = try scratch.tone("Sounds/a.wav", frequencies: [440], seconds: 0.2, description: "Oak")
        let store = try LibraryStore(location: scratch.url.appending(path: "Library.sqlite"))
        _ = try store.addDatabase(name: "Test", root: scratch.url.appending(path: "Sounds").path)
        func scan() async throws { try await Indexer.scan(store.databases()[0], in: store) { _, _ in } }
        try await scan()
        let id = try await store.search("", in: .all, sort: .name, ascending: true)[0]
        try store.setMarked(true, for: [id])
        try store.setDescription("Zinc roof", for: id)
        try FileManager.default.moveItem(at: scratch.url.appending(path: "Sounds/a.wav"), to: scratch.url.appending(path: "Sounds/Thunder.wav"))
        try store.renameFile(id, to: "Thunder.wav")
        #expect(try await store.search("thunder", in: .all, sort: .name, ascending: true) == [id])
        try await scan()
        let renamed = try store.files([id])[0]
        #expect(renamed.name == "Thunder.wav" && renamed.isMarked && renamed.description == "Zinc roof")
        #expect(renamed.path == scratch.url.appending(path: "Sounds/Thunder.wav").path)
    }

    @Test func readsOldRecorderDescriptionsAgain() async throws {
        let scratch = try Scratch(), location = scratch.url.appending(path: "Library.sqlite")
        _ = try scratch.tone("Sounds/a.wav", frequencies: [440], description: "sTAKE=07\r\nsNOTE=wind\r\nsTRK1=Boom")
        let id = try LibraryStore(location: location).addDatabase(name: "Test", root: scratch.url.appending(path: "Sounds").path)
        do {
            let store = try LibraryStore(location: location)
            try await Indexer.scan(store.databases()[0], in: store) { _, _ in }
        }
        // As the first version left it.
        try SQLite(path: location.path).script("""
            UPDATE files SET description = 'sTAKE=07 sNOTE=wind sTRK1=Boom';
            ALTER TABLE files DROP COLUMN marked; ALTER TABLE files DROP COLUMN custom_description;
            ALTER TABLE files DROP COLUMN category_source; ALTER TABLE categories DROP COLUMN built_in; PRAGMA user_version = 0;
            """)
        let store = try LibraryStore(location: location)
        #expect(try store.databases()[0].indexed == nil)
        try await Indexer.scan(store.databases()[0], in: store) { _, _ in }
        #expect(try await store.files(store.search("wind", in: .database(id), sort: .name, ascending: true)).map(\.description) == ["wind"])
        #expect(try await store.search("boom", in: .all, sort: .name, ascending: true).isEmpty)
    }

    @Test func indexesSearchesAndUpdates() async throws {
        let scratch = try Scratch()
        let sounds = scratch.url.appending(path: "Sounds")
        _ = try scratch.tone("Sounds/Doors/DoorWoodClose01.wav", frequencies: [440], seconds: 0.2, description: "Heavy oak, château")
        _ = try scratch.tone("Sounds/Doors/Metal/gate.wav", frequencies: [440, 440], seconds: 0.4)
        _ = try scratch.tone("Sounds/Doors2/other.wav", frequencies: [440], seconds: 0.3)
        _ = try scratch.tone("Sounds/.hidden/no.wav", frequencies: [440], seconds: 0.1)
        try Data("not audio".utf8).write(to: sounds.appending(path: "broken.wav"))
        let store = try LibraryStore(location: scratch.url.appending(path: "Library.sqlite"))
        let id = try store.addDatabase(name: "Test", root: sounds.path)
        func scan() async throws { try await Indexer.scan(store.databases()[0], in: store) { _, _ in } }
        func names(_ text: String = "", _ scope: LibraryScope = .all, sort: FileSort = .name) async throws -> [String] {
            let ids = try await store.search(text, in: scope, sort: sort, ascending: true)
            let files = try store.files(ids)
            return ids.map { id in files.first { $0.id == id }!.name }
        }
        try await scan()
        #expect(try await names() == ["broken.wav", "DoorWoodClose01.wav", "gate.wav", "other.wav"])
        #expect(try await names(sort: .duration) == ["broken.wav", "DoorWoodClose01.wav", "other.wav", "gate.wav"])
        #expect(try await names("wood") == ["DoorWoodClose01.wav"])
        #expect(try await names("chat oak") == ["DoorWoodClose01.wav"])
        #expect(try await names("metal") == ["gate.wav"])
        #expect(try await names("\"* OR (") == [])
        #expect(try await names("", .folder(database: id, path: "Doors")) == ["DoorWoodClose01.wav", "gate.wav"])
        #expect(try store.subfolders(database: id, path: "").map(\.name) == ["Doors", "Doors2"])
        #expect(try await store.files(store.search("gate", in: .all, sort: .name, ascending: true))[0].path == sounds.path + "/Doors/Metal/gate.wav")

        let kept = try await store.search("gate", in: .all, sort: .name, ascending: true)
        try store.savePeaks(Thumbnail(of: sounds.appending(path: "Doors/Metal/gate.wav")), for: kept[0])
        try FileManager.default.removeItem(at: sounds.appending(path: "Doors2"))
        _ = try scratch.tone("Sounds/Doors/DoorWoodClose01.wav", frequencies: [440], seconds: 0.6, description: "Pine")
        try await scan()
        #expect(try await names() == ["broken.wav", "DoorWoodClose01.wav", "gate.wav"])
        #expect(try await names("pine").count == 1)
        #expect(try await names("oak").isEmpty)
        #expect(try await names("other").isEmpty)
        #expect(try store.subfolders(database: id, path: "").map(\.name) == ["Doors"])
        // The unchanged file kept its waveform.
        #expect(try store.files(kept)[0].thumbnail != nil)

        // An unplugged disk must not empty its database.
        try FileManager.default.moveItem(at: sounds, to: scratch.url.appending(path: "Elsewhere"))
        await #expect(throws: (any Error).self) { try await scan() }
        #expect(try await names().count == 3)

        try await store.removeDatabase(id)
        #expect(try await names().isEmpty)
        #expect(try await names("pine").isEmpty)
        #expect(try store.databases().isEmpty)
    }

    @Test func managesLocalCategoriesAndSurvivesRescan() async throws {
        let scratch = try Scratch()
        let sounds = scratch.url.appending(path: "Sounds")
        _ = try scratch.tone("Sounds/a.wav", frequencies: [440], seconds: 0.2)
        _ = try scratch.tone("Sounds/b.wav", frequencies: [440], seconds: 0.2)
        let store = try LibraryStore(location: scratch.url.appending(path: "Library.sqlite"))
        _ = try store.addDatabase(name: "Test", root: sounds.path)
        func scan() async throws { try await Indexer.scan(store.databases()[0], in: store) { _, _ in } }
        try await scan()

        let all = try await store.search("", in: .all, sort: .name, ascending: true)
        let (a, b) = (all[0], all[1])

        let impacts = try store.addCategory(name: "Impacts")
        let duplicate = try store.addCategory(name: "impacts")
        #expect(impacts == duplicate)
        let foley = try store.addCategory(name: "Foley")

        try store.setCategory(impacts, for: [a])
        try store.setCategory(foley, for: [b])
        #expect(try store.categories().map(\.name) == ["Foley", "Impacts"])
        #expect(try store.categories().map(\.fileCount) == [1, 1])
        #expect(try await store.search("", in: .localCategory(impacts), sort: .name, ascending: true) == [a])
        #expect(try store.files([a])[0].categoryID == impacts)

        // Rescan after modifying file on disk must preserve category assignment.
        _ = try scratch.tone("Sounds/a.wav", frequencies: [440], seconds: 0.35)
        try await scan()
        #expect(try store.files([a])[0].categoryID == impacts)
        #expect(try await store.search("", in: .localCategory(impacts), sort: .name, ascending: true) == [a])

        // Rename and remove category without touching the audio files.
        #expect(try store.categories(in: store.databases()[0].id).map(\.fileCount) == [1, 1])
        try store.renameCategory(impacts, to: "Hits")
        #expect(try store.categories().map(\.name) == ["Foley", "Hits"])
        try store.removeCategory(impacts)
        #expect(try store.files([a])[0].categoryID == nil)
        #expect(try await store.search("", in: .all, sort: .name, ascending: true).count == 2)
    }
}

@Suite struct SearchQueryTests {
    @Test func dashesBeforeAWordLeaveItOut() {
        let query = SearchQuery("  door-slam -car –wood -heavy_rain big - small -")
        #expect(query.included == ["door", "slam", "big", "small"])
        #expect(query.excluded == [["car"], ["wood"], ["heavy", "rain"]])
        #expect(query.includedMatch == "\"door\"* \"slam\"* \"big\"* \"small\"*")
        #expect(query.excludedMatch == "\"car\"* OR \"wood\"* OR \"heavy rain\"*")
        #expect(SearchQuery("door").excludedMatch == nil && SearchQuery("-door").includedMatch == nil)
        #expect(SearchQuery(" - -- ").isEmpty && !SearchQuery("-door").isEmpty)
    }

    @Test func leavesSoundsOutAndCountsTheirCategories() async throws {
        let scratch = try Scratch()
        for name in ["One/CarDoorSlam.wav", "One/DoorWood.wav", "One/rain.wav", "Two/door heavy.wav", "Two/Cars/horn.wav"] {
            _ = try scratch.tone(name, frequencies: [440], seconds: 0.1)
        }
        let store = try LibraryStore(location: scratch.url.appending(path: "Library.sqlite"))
        let one = try store.addDatabase(name: "One", root: scratch.url.appending(path: "One").path)
        let two = try store.addDatabase(name: "Two", root: scratch.url.appending(path: "Two").path)
        for database in try store.databases() { try await Indexer.scan(database, in: store) { _, _ in } }
        func find(_ text: String, in scope: LibraryScope = .all) async throws -> [String] {
            let ids = try await store.search(text, in: scope, sort: .name, ascending: true)
            let files = try store.files(ids)
            return ids.map { id in files.first { $0.id == id }!.name }
        }
        #expect(try await find("door") == ["CarDoorSlam.wav", "door heavy.wav", "DoorWood.wav"])
        #expect(try await find("door -car") == ["door heavy.wav", "DoorWood.wav"])
        #expect(try await find("door -car -wood") == ["door heavy.wav"])
        // Folders and descriptions count too, as when searching.
        #expect(try await find("-car") == ["door heavy.wav", "DoorWood.wav", "rain.wav"])
        #expect(try await find("-door-slam", in: .database(one)) == ["DoorWood.wav", "rain.wav"])
        #expect(try await find("door -").count == 3)

        let all = try await store.search("", in: .all, sort: .name, ascending: true)
        let (doors, weather) = (try store.addCategory(name: "Doors"), try store.addCategory(name: "Weather"))
        // CarDoorSlam and door heavy, then rain.
        try store.setCategory(doors, for: [all[0], all[1]])
        try store.setCategory(weather, for: [all[4]])
        #expect(try await store.categoryMatches(SearchQuery("door"), in: nil) == CategoryMatches(counts: [doors: 2], uncategorized: 1))
        #expect(try await store.categoryMatches(SearchQuery("door -car"), in: nil) == CategoryMatches(counts: [doors: 1], uncategorized: 1))
        #expect(try await store.categoryMatches(SearchQuery("door"), in: two) == CategoryMatches(counts: [doors: 1], uncategorized: 0))

        let matches = try await store.categoryMatches(SearchQuery("door"), in: nil)
        #expect(matches.narrow(try store.categories(), keeping: nil).map(\.name) == ["Doors"])
        #expect(matches.narrow(try store.categories(), keeping: weather).map(\.fileCount) == [2, 0])
    }

    /// The sidebar follows the search, stays the same when one of its categories is chosen, and goes back to all of them.
    @MainActor @Test func sidebarFollowsTheSearch() async throws {
        let scratch = try Scratch()
        for name in ["Sounds/zqdoor one.wav", "Sounds/zqdoor two.wav", "Sounds/zqrain.wav"] { _ = try scratch.tone(name, frequencies: [440], seconds: 0.1) }
        let model = try AppModel(store: LibraryStore(location: scratch.url.appending(path: "Library.sqlite")))
        func wait(until condition: () -> Bool) async throws {
            for _ in 0..<100 where !condition() { try await Task.sleep(for: .milliseconds(50)) }
            try #require(condition())
        }
        model.addDatabase(scratch.url.appending(path: "Sounds"))
        try await wait { model.results.count == 3 && model.scans.isEmpty }
        let ids = model.results
        let (doors, weather) = (try model.store.addCategory(name: "Doors"), try model.store.addCategory(name: "Weather"))
        model.setCategory(doors, for: [ids[0]])
        model.setCategory(weather, for: [ids[2]])
        model.localBrowseMode = .categories
        #expect(model.sidebarCategories.map(\.name) == ["Doors", "Weather"] && model.uncategorizedCount == 1)

        model.searchText = "zqdoor"
        try await wait { model.sidebarCategories.map(\.name) == ["Doors"] && model.uncategorizedCount == 1 }
        model.searchText = "zqdoor -two"
        try await wait { model.uncategorizedCount == 0 && model.results == [ids[0]] }
        model.searchText = "-one"
        try await wait { model.sidebarCategories.map(\.name) == ["Weather"] }
        model.scope = .localCategory(weather, database: model.scope?.categoryDatabase)
        try await wait { model.results == [ids[2]] }
        #expect(model.sidebarCategories.map(\.name) == ["Weather"] && model.uncategorizedCount == 1)
        // Moved to another category while the search is on.
        model.setCategory(doors, for: [ids[1]])
        try await wait { model.sidebarCategories.map(\.fileCount) == [1, 1] && model.uncategorizedCount == 0 }
        model.searchText = ""
        try await wait { model.sidebarCategories.map(\.fileCount) == [2, 1] }
    }
}

@Suite struct DatabaseCategoryTests {
    /// The categories chosen in "Categories" after a database in "Files" are those of its sounds.
    @Test func categoriesOfOneDatabase() async throws {
        let scratch = try Scratch()
        for name in ["One/a.wav", "One/b.wav", "One/c.wav", "Two/d.wav"] { _ = try scratch.tone(name, frequencies: [440], seconds: 0.1) }
        let store = try LibraryStore(location: scratch.url.appending(path: "Library.sqlite"))
        let one = try store.addDatabase(name: "One", root: scratch.url.appending(path: "One").path)
        let two = try store.addDatabase(name: "Two", root: scratch.url.appending(path: "Two").path)
        for database in try store.databases() { try await Indexer.scan(database, in: store) { _, _ in } }
        let ids = try await store.search("", in: .all, sort: .name, ascending: true)
        let (impacts, doors, empty) = (try store.addCategory(name: "Impacts"), try store.addCategory(name: "Doors"), try store.addCategory(name: "Empty"))
        try store.setCategory(impacts, for: [ids[0], ids[3]])
        try store.setCategory(doors, for: [ids[3]])
        try store.setCategory(doors, for: [ids[1]])

        #expect(try store.categories().map(\.name) == ["Doors", "Empty", "Impacts"])
        #expect(try store.categories(in: one).map(\.name) == ["Doors", "Empty", "Impacts"])
        #expect(try store.categories(in: one).map(\.fileCount) == [1, 0, 1])
        // Only what it has, the categories without any sound, and the one selected.
        #expect(try store.categories(in: two).map(\.name) == ["Doors", "Empty"])
        try store.setCategory(impacts, for: [ids[0]])
        #expect(try store.categories(in: two, keeping: impacts).map(\.name) == ["Doors", "Empty", "Impacts"])
        _ = empty

        #expect(try await store.search("", in: .localCategory(doors), sort: .name, ascending: true) == [ids[1], ids[3]])
        #expect(try await store.search("", in: .localCategory(doors, database: two), sort: .name, ascending: true) == [ids[3]])
        #expect(try store.uncategorizedCount() == 1 && store.uncategorizedCount(in: one) == 1 && store.uncategorizedCount(in: two) == 0)
        #expect(try await store.search("", in: .uncategorized(database: one), sort: .name, ascending: true) == [ids[2]])
        #expect(try await store.search("", in: .uncategorized(database: two), sort: .name, ascending: true).isEmpty)
        #expect(LibraryScope.localCategory(doors, database: two).categoryDatabase == two)
        #expect(LibraryScope.folder(database: one, path: "x").categoryDatabase == one)
        #expect(LibraryScope.all.categoryDatabase == nil)
    }
}

@Suite struct CategorizerTests {
    private static let categorizer = Categorizer()

    @Test(arguments: [
        ("Boat, Air - Swamp Air Boat: On Board: Start, Idle, Drive At Medium Speed, Slow To Stop, Shut Off", "a.wav", "", "boats"),
        ("Gun, Foley - .303 caliber shell Shell Drop Single shell on Marble (D)", "a.wav", "", "guns"),
        ("Violin, Comedy - Violin: Quick Accent, Cartoon", "a.wav", "", "cartoon"),
        ("Water runs in sink and drains", "a.wav", "", "water"),
        ("Sci Fi - Rocket By", "a.wav", "", "scifi"),
        // The code in the name.
        ("Packed Snow - Dress shoes - left step, very few dull thuds", "1201_10_2 FOOT PackedSnow.wav", "", "footsteps"),
        // Without a description, the name and the folder.
        ("", "Gorilla Chest Pound.wav", "Northwind/Vol.01/Animals", "animals"),
        ("", "Large 5x.wav", "Northwind/Vol.07/Explosions", "explosions"),
        ("Pluie forte sur un toit", "a.wav", "", "weather"),
        ("", "MET02_31_3.aif", "MET02", nil),
    ] as [(String, String, String, String?)])
    func findsTheCategory(description: String, name: String, folder: String, expected: String?) {
        let found = Self.categorizer.category(description: description, name: name, folder: folder)
        #expect(found.map { BuiltInCategory.all[$0].key } == expected)
    }

    @Test func builtInCategoriesAreSound() {
        #expect(Set(BuiltInCategory.all.map(\.key)).count == BuiltInCategory.all.count)
        #expect(Set(BuiltInCategory.all.map(\.name)).count == BuiltInCategory.all.count)
        for category in BuiltInCategory.all {
            #expect(NSImage(systemSymbolName: category.symbolName, accessibilityDescription: nil) != nil, "\(category.symbolName)")
        }
    }

    @Test func keepsTheUsersChoicesAndCanBeUndone() async throws {
        let scratch = try Scratch()
        for (name, description) in [("a", "Boat, Outboard - Start"), ("b", "Boat, Inboard - Idle"), ("c", "Dog - Bark"), ("d", "Dog - Growl"), ("e", "")] {
            _ = try scratch.tone("Sounds/\(name).wav", frequencies: [440], seconds: 0.1, description: description)
        }
        let store = try LibraryStore(location: scratch.url.appending(path: "Library.sqlite"))
        _ = try store.addDatabase(name: "Test", root: scratch.url.appending(path: "Sounds").path)
        try await Indexer.scan(store.databases()[0], in: store) { _, _ in }
        let ids = try await store.search("", in: .all, sort: .name, ascending: true)
        let mine = try store.addCategory(name: "Mine")
        try store.setCategory(mine, for: [ids[1]])
        try store.setCategory(nil, for: [ids[3]])
        func names() throws -> [String?] {
            let names = try Dictionary(uniqueKeysWithValues: store.categories().map { ($0.id, $0.name) })
            let files = try Dictionary(uniqueKeysWithValues: store.files(ids).map { ($0.id, $0) })
            return ids.map { files[$0]!.categoryID.map { names[$0]! } }
        }

        #expect(try await store.categorizeAutomatically() == AutoCategorization(categorized: 2, left: 1))
        #expect(try names() == ["Boats", "Mine", "Animals", nil, nil])
        #expect(try await store.search("", in: .uncategorized(), sort: .name, ascending: true) == [ids[3], ids[4]])
        #expect(try store.uncategorizedCount() == 2)

        // A renamed category is still the one for boats.
        let boats = try #require(try store.categories().first { $0.name == "Boats" })
        try store.renameCategory(boats.id, to: "Ships")
        _ = try scratch.tone("Sounds/f.wav", frequencies: [440], seconds: 0.1, description: "Boat, Canoe - Paddle")
        try await Indexer.scan(store.databases()[0], in: store) { _, _ in }
        #expect(try await store.categorizeAutomatically().categorized == 1)
        #expect(try store.categories().map(\.name) == ["Animals", "Mine", "Ships"])
        #expect(try store.categories().map(\.fileCount) == [1, 1, 2])

        try await store.removeAutomaticCategories()
        #expect(try names() == [nil, "Mine", nil, nil, nil])
        #expect(try store.categories().map(\.name) == ["Mine"])
    }
}

/// Says it has the keyboard without taking it from the app in front.
final class KeyWindow: NSWindow {
    override var isKeyWindow: Bool { true }
}

@MainActor @Suite struct WaveformClickTests {
    /// 5.1 is shown as in film, the LFE at the bottom, and its badge solos the LFE, the fourth channel of the file.
    @Test func lastBadgeOfASurroundSoundSolosItsLFE() async throws {
        let scratch = try Scratch()
        let source = try scratch.tone("a.wav", frequencies: [100, 200, 300, 400, 500, 600], seconds: 0.1)
        var waveform: WaveformData?
        for try await data in WaveformData.load(source, converting: .init()) { waveform = data }
        let model = try AppModel()
        let window = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = WaveformNSView(model: model)
        window.contentView = view
        view.update(url: source, waveform: waveform, portions: Portions(), cursor: 0, gain: 1, clipGain: ClipGain(), pitchLine: PitchLine(),
                    isPlaying: false, waveColor: nil, highlightColor: nil, channelNames: [:], solo: [], transcript: nil)
        // From the top: L C R Ls Rs LFE.
        let height = (view.bounds.height - 18) / 6
        func clickBadge(lane: Int, shift: Bool = false) {
            let event = NSEvent.mouseEvent(with: .leftMouseDown, location: CGPoint(x: 986, y: view.bounds.height - 18 - (CGFloat(lane) + 0.5) * height),
                                           modifierFlags: shift ? .shift : [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                           context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            view.mouseDown(with: event)
        }
        for (lane, channel) in [0, 2, 1, 4, 5, 3].enumerated() {
            model.soloChannels = []
            clickBadge(lane: lane)
            #expect(model.soloChannels == [channel])
        }
        // Shift-click adds and removes channels without clearing the others; plain click solos only that channel (or clears if it's the only one).
        model.soloChannels = []
        clickBadge(lane: 0) // L (0)
        #expect(model.soloChannels == [0])
        clickBadge(lane: 5, shift: true) // + LFE (3)
        #expect(model.soloChannels == [0, 3])
        clickBadge(lane: 1, shift: true) // + C (2)
        #expect(model.soloChannels == [0, 2, 3])
        clickBadge(lane: 5, shift: true) // - LFE (3)
        #expect(model.soloChannels == [0, 2])
        clickBadge(lane: 0) // plain click switches to soloing only L (0)
        #expect(model.soloChannels == [0])
        clickBadge(lane: 0) // plain click again clears solo
        #expect(model.soloChannels.isEmpty)
    }

    /// Back from Pro Tools, the click that brings the window forward keeps the portion, so that S doesn't spot the whole sound.
    @Test func clickBringingTheWindowForwardKeepsThePortion() async throws {
        let scratch = try Scratch()
        let source = try scratch.tone("a.wav", frequencies: [440])
        var waveform: WaveformData?
        for try await data in WaveformData.load(source, converting: .init()) { waveform = data }
        let model = try AppModel()
        let window = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = WaveformNSView(model: model)
        window.contentView = view
        func show() {
            view.update(url: source, waveform: waveform, portions: model.portions, cursor: model.cursor, gain: 1, clipGain: ClipGain(), pitchLine: PitchLine(),
                        isPlaying: false, waveColor: nil, highlightColor: nil, channelNames: [:], solo: [], transcript: nil)
        }
        func press(from start: CGFloat, to end: CGFloat, at time: TimeInterval) {
            for (type, x) in [(NSEvent.EventType.leftMouseDown, start), (.leftMouseDragged, end), (.leftMouseUp, end)] where type != .leftMouseDragged || start != end {
                let event = NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: 60), modifierFlags: [], timestamp: time, windowNumber: window.windowNumber,
                                               context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
                switch type {
                case .leftMouseDown: view.mouseDown(with: event)
                case .leftMouseDragged: view.mouseDragged(with: event)
                default: view.mouseUp(with: event)
                }
            }
            show()
        }
        let portion = Portions([10_000..<20_000])
        model.portions = portion
        show()

        // The mouse goes down, then the window comes forward, then it gets the click.
        let down = ProcessInfo.processInfo.systemUptime
        try await Task.sleep(for: .milliseconds(20))
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
        for x in [300, 700] as [CGFloat] {
            press(from: x, to: x, at: down)
            #expect(model.portions == portion)
        }
        // A drag selects, even then.
        press(from: 500, to: 700, at: down)
        #expect(model.portions.count == 1 && model.portions != portion)

        // In a window already in front, a click clears the portion and places the playhead.
        press(from: 300, to: 300, at: ProcessInfo.processInfo.systemUptime)
        #expect(model.portions.isEmpty && model.cursor > 0)
    }
}

/// The clip gain and pitch lines over the waveform, with the mouse.
@MainActor @Suite struct WaveformLineTests {
    @Test func linesAreBentAndMoved() async throws {
        let scratch = try Scratch()
        let source = try scratch.tone("a.wav", frequencies: [440], seconds: 1)
        var waveform: WaveformData?
        for try await data in WaveformData.load(source, converting: .init()) { waveform = data }
        let model = try AppModel(), frames = Double(try #require(waveform).frames)
        let window = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 230), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = WaveformNSView(model: model)
        window.contentView = view
        func show() {
            view.update(url: source, waveform: waveform, portions: model.portions, cursor: model.cursor, gain: 1, clipGain: model.settings.clipGain, pitchLine: model.settings.pitchLine,
                        isPlaying: false, waveColor: nil, highlightColor: nil, channelNames: [:], solo: [], transcript: nil)
        }
        // `x` from 0 to 1 along the sound, `height` as that of a line.
        func place(_ x: Double, _ height: Double) -> CGPoint { CGPoint(x: x * 1000, y: 100 + 100 * height + 6) }
        func drag(_ start: CGPoint, _ end: CGPoint? = nil, _ flags: NSEvent.ModifierFlags) {
            func event(_ type: NSEvent.EventType, _ point: CGPoint) -> NSEvent {
                NSEvent.mouseEvent(with: type, location: point, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                   clickCount: 1, pressure: 1)!
            }
            view.mouseDown(with: event(.leftMouseDown, start))
            if let end { view.mouseDragged(with: event(.leftMouseDragged, end)) }
            view.mouseUp(with: event(.leftMouseUp, end ?? start))
            show()
        }
        func points(_ line: Envelope) -> [Envelope.Point] { line.points }
        var gain: Envelope { model.settings.clipGain.envelope }
        var pitch: Envelope { model.settings.pitchLine.envelope }
        func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.02 }
        func isAt(_ point: Envelope.Point, _ x: Double, _ height: Double) -> Bool { near(Double(point.frame) / frames, x) && near(point.height, height) }
        show()

        // ⌘-drag on a level line adds a point and moves it; between two of them, it bends the line, one step to undo.
        drag(place(0.2, 0), place(0.2, -0.6), .command)
        #expect(gain.points.count == 1 && isAt(gain.points[0], 0.2, -0.6))
        drag(place(0.8, -0.6), place(0.8, 0.6), .command)
        #expect(gain.points.count == 2 && isAt(gain.points[1], 0.8, 0.6) && gain.points[0].bend == 0)
        drag(place(0.5, 0), place(0.5, 0.4), .command)
        #expect(gain.points.count == 2 && gain.points[0].bend < 0 && near(gain.height(at: frames / 2), 0.4))
        #expect(model.undoEdit() && gain.points.count == 2 && gain.points[0].bend == 0)
        #expect(model.redoEdit() && gain.points[0].bend < 0)
        show()
        // ⌥-click puts it back straight; a ⌘-click without a drag still adds a point, on the curve too.
        drag(place(0.5, 0.4), nil, .option)
        #expect(gain.points.count == 2 && gain.points[0].bend == 0 && pitch.isEmpty)
        #expect(model.undoEdit())
        show()
        drag(place(0.5, 0.4), nil, .command)
        #expect(gain.points.count == 3 && isAt(gain.points[1], 0.5, 0.4) && near(gain.height(at: frames * 0.5), 0.4))
        #expect(model.undoEdit())
        show()

        // ⇧-drag moves the part between two points, or all of it past the ends. Two points: the same.
        drag(place(0.5, 0.4), place(0.55, 0.6), .shift)
        #expect(isAt(gain.points[0], 0.25, -0.4) && isAt(gain.points[1], 0.85, 0.8) && gain.points[0].bend < 0)
        drag(place(0.95, 0.8), place(0.95, 0.5), .shift)
        #expect(isAt(gain.points[0], 0.25, -0.7) && isAt(gain.points[1], 0.85, 0.5) && model.portions.isEmpty)

        // The pitch line, dotted: with ⌘ too once it's shown.
        drag(place(0.1, 0), nil, .command)
        #expect(pitch.isEmpty)
        model.settings.clipGain = ClipGain([.init(frame: 0, height: 0.95)])
        model.settings.pitchLine = PitchLine([.init(frame: Int(frames * 0.2), height: -0.5), .init(frame: Int(frames * 0.6), height: 0.5), .init(frame: Int(frames * 0.9), height: 0)])
        show()
        drag(place(0.4, 0), place(0.4, -0.3), .command)
        #expect(pitch.points.count == 3 && pitch.points[0].bend > 0 && near(pitch.height(at: frames * 0.4), -0.3) && gain.points.count == 1)
        drag(place(0.75, 0.25), place(0.75, 0.05), .shift)
        #expect(isAt(pitch.points[0], 0.2, -0.5) && isAt(pitch.points[1], 0.6, 0.3) && isAt(pitch.points[2], 0.9, -0.2))
        #expect(PitchLine(pitch).semitones(at: frames * 0.6) > 7)

        // Without any point, ⇧ lifts the clip gain line; sideways, or for a click, it extends the selection as before.
        model.settings.clipGain = ClipGain()
        model.settings.pitchLine = PitchLine()
        model.portions = Portions([Int(frames * 0.1)..<Int(frames * 0.2)])
        show()
        drag(place(0.3, 0), place(0.4, 0), .shift)
        #expect(gain.isEmpty && model.portions.ranges.count == 1 && near(Double(model.portions.ranges[0].upperBound) / frames, 0.4))
        drag(place(0.6, 0), nil, .shift)
        #expect(gain.isEmpty && near(Double(model.portions.ranges[0].upperBound) / frames, 0.6))
        drag(place(0.7, 0), place(0.7, 0.5), .shift)
        #expect(gain.points.count == 1 && near(gain.points[0].height, 0.5) && near(Double(model.portions.ranges[0].upperBound) / frames, 0.6))
        if let path = ProcessInfo.processInfo.environment["LINES_PICTURE"] {
            model.settings.clipGain = ClipGain([.init(frame: Int(frames * 0.1), height: -0.7, bend: -4), .init(frame: Int(frames * 0.6), height: 0.6, bend: 3), .init(frame: Int(frames * 0.9), height: -0.2)])
            model.settings.pitchLine = PitchLine([.init(frame: Int(frames * 0.2), height: 0.7, bend: 5), .init(frame: Int(frames * 0.8), height: -0.6)])
            show()
            let point = place(0.35, gain.height(at: frames * 0.35))
            view.mouseMoved(with: NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: .command, timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!)
            let picture = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2000, pixelsHigh: 460, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                                        bytesPerRow: 0, bitsPerPixel: 0)), context = try #require(NSGraphicsContext(bitmapImageRep: picture)).cgContext
            view.displayIfNeeded()
            context.scaleBy(x: 2, y: 2)
            view.layer?.render(in: context)
            try picture.representation(using: .png, properties: [:])?.write(to: URL(filePath: path))
        }
    }

    /// The parts of the sound follow a bent line as it's drawn: loudest at one of its ends, longer or shorter like tape.
    @Test func bentLinesAreHeardAsDrawn() {
        var line = Envelope([.init(frame: 0, height: -0.5), .init(frame: 1000, height: 0.5)])
        line.bend(0, through: 0.4, at: 300)
        let gain = ClipGain(line)
        #expect(abs(gain.level(at: 300) - ClipGain.level(ofHeight: 0.4)) < 0.001)
        #expect(gain.peak(in: 200..<301) == ClipGain.level(ofHeight: line.height(at: 300)))
        // A point taken out with a portion leaves the rest of the curve bent.
        var added = line
        _ = added.insert(at: 500)
        #expect(abs(added.removing(in: Portions([400..<600])).height(at: 300) - 0.4) < 0.001)
        var settings = AudioSettings()
        settings.keepsLength = false
        settings.pitchLine = PitchLine(line)
        // Mostly high, so shorter than along the straight line.
        #expect(settings.playedLength(of: 0..<1000) < 900)
    }
}

/// A click on the clip lamps of a meter puts them out, wherever it is; anywhere else, it's for what is behind.
@MainActor @Suite struct ClipLampTests {
    @Test(arguments: [false, true], MeterStyle.allCases) func clickPutsThemOut(isHorizontal: Bool, style: MeterStyle) async throws {
        let window = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = LevelMeterNSView(isHorizontal: isHorizontal), content = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 200))
        view.frame = isHorizontal ? NSRect(x: 20, y: 20, width: 150, height: 20) : NSRect(x: 20, y: 20, width: 40, height: 150)
        content.addSubview(view)
        window.contentView = content
        window.orderBack(nil)
        let lamps = isHorizontal ? CGPoint(x: 167, y: 30) : CGPoint(x: 30, y: 167), bars = CGPoint(x: 30, y: 30)
        view.levels = { [0.5, 1.5] }
        view.update(channels: 2, order: [], isPlaying: true, style: style, solo: [])
        #expect(view.hitTest(lamps) == nil)
        for _ in 0..<100 where !view.hasClipped { try await Task.sleep(for: .milliseconds(20)) }
        try #require(view.hasClipped)
        view.update(channels: 2, order: [], isPlaying: false, style: style, solo: [])
        #expect(view.hitTest(bars) == nil && view.hitTest(lamps) === view)
        view.mouseDown(with: NSEvent.mouseEvent(with: .leftMouseDown, location: lamps, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        #expect(!view.hasClipped && view.hitTest(lamps) == nil)
    }
}

/// "X sounds have been added": what scans found, and the answers.
@MainActor @Suite struct SoundAdditionTests {
    private func wait(until condition: () -> Bool) async throws {
        for _ in 0..<100 where !condition() { try await Task.sleep(for: .milliseconds(50)) }
        try #require(condition())
    }

    @Test func scansReturnTheNewSounds() async throws {
        let scratch = try Scratch()
        for name in ["a", "b"] { _ = try scratch.tone("Sounds/\(name).wav", frequencies: [440], seconds: 0.1) }
        let store = try LibraryStore(location: scratch.url.appending(path: "Library.sqlite"))
        let root = scratch.url.appending(path: "Sounds").path
        let id = try store.addDatabase(name: "Test", root: root)
        // A first scan that stopped after one sound.
        _ = try store.save([.init(path: "a.wav", size: 0, modified: 0, metadata: AudioMetadata())], in: id)
        func scan() async throws -> [Int64] { try await Indexer.scan(store.databases()[0], in: store) { _, _ in } }
        #expect(try await scan().count == 2)
        #expect(try await scan().isEmpty)
        // One changes, one is new.
        _ = try scratch.tone("Sounds/a.wav", frequencies: [440], seconds: 0.2)
        _ = try scratch.tone("Sounds/c.wav", frequencies: [440], seconds: 0.1)
        let added = try await scan()
        #expect(try store.files(added).map(\.name) == ["c.wav"])
    }

    @Test func asksForEachDatabaseAndOnlyCategorizesItsSounds() async throws {
        let scratch = try Scratch()
        for name in ["One/a.wav", "One/b.wav", "Two/c.wav"] { _ = try scratch.tone(name, frequencies: [440], seconds: 0.1, description: "Dog - Bark") }
        let model = try AppModel(store: LibraryStore(location: scratch.url.appending(path: "Library.sqlite")))
        model.addDatabase(scratch.url.appending(path: "One"))
        try await wait { model.scans.isEmpty && model.soundAddition != nil }
        model.addDatabase(scratch.url.appending(path: "Two"))
        try await wait { model.scans.isEmpty && model.databases.allSatisfy { $0.fileCount > 0 } }
        let first = try #require(model.soundAddition)
        #expect(first.title(database: "One") == "2 sounds have been added to the “One” database.")
        model.dismiss(first)
        let second = try #require(model.soundAddition)
        #expect(second.title(database: "Two") == "1 sound has been added to the “Two” database.")
        model.categorize(second)
        #expect(model.soundAddition == nil)
        try await wait { model.isShowingCategorization }
        #expect(model.categorization == AutoCategorization(categorized: 1, left: 0))
        #expect(try model.store.uncategorizedCount() == 2)
        // Nothing new: nothing to ask.
        model.isShowingCategorization = false
        model.scan(first.databaseID)
        try await wait { model.scans.isEmpty }
        #expect(model.soundAddition == nil)
    }

    @Test func opensOverTheWindow() async throws {
        let scratch = try Scratch()
        for name in ["One/a.wav", "Two/b.wav"] { _ = try scratch.tone(name, frequencies: [440], seconds: 0.1, description: "Dog - Bark") }
        let model = try AppModel(store: LibraryStore(location: scratch.url.appending(path: "Library.sqlite")))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ContentView(model: model))
        window.orderBack(nil)
        defer { window.close() }
        for name in ["One", "Two"] { model.addDatabase(scratch.url.appending(path: name)) }
        try await wait { model.scans.isEmpty && window.attachedSheet != nil }
        let first = try #require(model.soundAddition)
        model.dismiss(first)
        try await wait { model.soundAddition != nil && model.soundAddition != first && window.attachedSheet != nil }
        model.dismiss(try #require(model.soundAddition))
        try await wait { window.attachedSheet == nil }
    }

    @Test func symbolsExist() { #expect(CategorySymbolCarousel.symbols.count == 8) }
}

@MainActor @Suite struct BrowserTabTests {
    /// Each tab keeps its search, its place in the sidebar and its sounds selected; a new one is named after its search.
    @Test func tabsKeepTheirSearchAndSelection() async throws {
        let scratch = try Scratch()
        for name in ["One/door.wav", "One/car.wav", "Two/rain.wav"] { _ = try scratch.tone(name, frequencies: [440], seconds: 0.05) }
        let model = try AppModel(store: LibraryStore(location: scratch.url.appending(path: "Library.sqlite")))
        func wait(until condition: () -> Bool) async throws {
            for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(50)) }
            try #require(condition())
        }
        // Nothing heard: only the user's choice is put back.
        let autoplays = model.autoplays
        model.autoplays = false
        defer { model.autoplays = autoplays }
        for name in ["One", "Two"] { model.addDatabase(scratch.url.appending(path: name)) }
        try await wait { model.scans.isEmpty && model.databases.count == 2 && model.databases.allSatisfy { $0.fileCount > 0 } }
        let one = try #require(model.databases.first { $0.name == "One" })
        model.scope = .database(one.id)
        model.searchText = "door"
        try await wait { model.results.count == 1 }
        let door = try #require(model.file(at: 0))
        model.select([door.id], showing: door)
        let first = model.currentTabID
        #expect(model.title(of: model.tabs[0]) == "door")

        model.openTab()
        #expect(model.tabs.count == 2)
        #expect(model.title(of: model.tabs[1]) == "New tab")
        #expect(model.scope == .database(one.id))
        #expect(model.searchText.isEmpty)
        #expect(model.selectedIDs.isEmpty)
        #expect(model.file == nil)
        model.scope = .all
        model.searchText = "rain"
        try await wait { model.results.count == 1 }
        #expect(model.title(of: model.tabs[1]) == "rain")

        // At once, from what the tab had found, and not played.
        model.player.volume = 0
        model.autoplays = true
        model.selectTab(first)
        #expect(model.results == [door.id])
        #expect(!model.player.isPlaying)
        model.autoplays = false
        #expect(model.scope == .database(one.id))
        #expect(model.searchText == "door")
        #expect(model.selectedIDs == [door.id])
        #expect(model.file?.id == door.id)
        #expect(model.title(of: model.tabs[1]) == "rain")

        #expect(model.closeCurrentTab())
        #expect(model.tabs.count == 1)
        #expect(model.searchText == "rain")
        #expect(model.scope == .all)
        #expect(!model.closeCurrentTab())
    }

    /// ⇧-click selects from the tab in front, ⌘-click one more or one less; their cross or ⌘W closes them together, and the one after comes in front.
    @Test func selectedTabsCloseTogether() throws {
        let scratch = try Scratch()
        let model = try AppModel(store: LibraryStore(location: scratch.url.appending(path: "Library.sqlite")))
        for _ in 0..<4 { model.openTab() }
        let ids = model.tabs.map(\.id)
        model.selectTab(ids[1])
        model.extendTabSelection(to: ids[3])
        #expect(model.selectedTabIDs == [ids[2], ids[3]])
        model.toggleTabSelection(ids[2])
        #expect(model.selectedTabIDs == [ids[3]])
        #expect(model.closingCount(of: ids[3]) == 2)
        #expect(model.closingCount(of: ids[2]) == 1)
        // Not selected: only that one.
        model.closeTab(ids[2])
        #expect(model.tabs.map(\.id) == [ids[0], ids[1], ids[3], ids[4]])
        model.closeTab(ids[3])
        #expect(model.tabs.map(\.id) == [ids[0], ids[4]])
        #expect(model.currentTabID == ids[4])
        #expect(model.selectedTabIDs.isEmpty)
        // All of them: the one in front stays.
        model.extendTabSelection(to: ids[0])
        #expect(model.closeCurrentTab())
        #expect(model.tabs.map(\.id) == [ids[4]])
        // A plain click leaves only one selected.
        model.openTab()
        model.extendTabSelection(to: ids[4])
        model.selectTab(model.currentTabID)
        #expect(model.selectedTabIDs.isEmpty)
    }

    /// Each tab keeps what was done to its sound (gain, pitch, pan, portions) and its own plugins; a new tab gets a copy of the chain.
    @Test func tabsKeepTheirSoundAndEffects() async throws {
        let scratch = try Scratch()
        for name in ["Sounds/a.wav", "Sounds/b.wav"] { _ = try scratch.tone(name, frequencies: [440], seconds: 0.5) }
        let model = try AppModel(store: LibraryStore(location: scratch.url.appending(path: "Library.sqlite")))
        func wait(until condition: () -> Bool) async throws {
            for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(50)) }
            try #require(condition())
        }
        let autoplays = model.autoplays
        model.autoplays = false
        defer { model.autoplays = autoplays }
        model.addDatabase(scratch.url.appending(path: "Sounds"))
        try await wait { model.results.count == 2 && model.scans.isEmpty }
        let (a, b) = (try #require(model.file(at: 0)), try #require(model.file(at: 1)))
        model.select([a.id], showing: a)
        model.settings.gain = 6
        model.settings.semitones = 3
        model.settings.pan = StereoPan(-0.3)
        model.portions = Portions([1000..<2000])
        let lowpass = EffectPlugin(kind: .audioUnit(type: kAudioUnitType_Effect, subtype: fourCC("lpas"), manufacturer: fourCC("appl")), name: "AULowpass", manufacturer: "Apple")
        let slot = try await model.effects.add(lowpass)
        let first = model.currentTabID

        model.openTab()
        #expect(model.portions.isEmpty)
        try await wait { model.effects.slots.count == 1 }
        let copy = try #require(model.effects.slots.first)
        #expect(copy !== slot)
        model.select([b.id], showing: b)
        model.settings.gain = -3
        model.settings.pan = StereoPan()
        let second = model.currentTabID

        model.selectTab(first)
        #expect(model.file?.id == a.id)
        #expect(model.settings.gain == 6)
        #expect(model.settings.semitones == 3)
        #expect(model.settings.pan == StereoPan(-0.3))
        #expect(model.portions == Portions([1000..<2000]))
        #expect(model.effects.slots.count == 1 && model.effects.slots.first === slot)

        model.selectTab(second)
        #expect(model.file?.id == b.id)
        #expect(model.settings.gain == -3)
        #expect(model.portions.isEmpty)
        #expect(model.effects.slots.first === copy)

        // Closed with its tab; the other's are back.
        model.closeTab(second)
        #expect(model.effects.slots.count == 1 && model.effects.slots.first === slot)
        model.effects.removeAll()
    }

    /// Back in a tab, the list is where it was scrolled in it; a new tab starts at the top.
    @Test func tabsKeepTheirScroll() async throws {
        let scratch = try Scratch()
        for index in 10..<90 { _ = try scratch.tone("Sounds/\(index).wav", frequencies: [440], seconds: 0.02) }
        let model = try AppModel(store: LibraryStore(location: scratch.url.appending(path: "Library.sqlite")))
        func wait(until condition: () -> Bool) async throws {
            for _ in 0..<100 where !condition() { try await Task.sleep(for: .milliseconds(50)) }
            try #require(condition())
        }
        model.addDatabase(scratch.url.appending(path: "Sounds"))
        try await wait { model.results.count == 80 && model.scans.isEmpty }
        let coordinator = FileTable.Coordinator(model: model)
        let table = NSTableView()
        table.rowHeight = FileTable.rowHeight
        table.addTableColumn(NSTableColumn(identifier: .init(FileColumn.name.rawValue)))
        table.dataSource = coordinator
        table.delegate = coordinator
        coordinator.table = table
        model.window.fileTable = table
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        scrollView.documentView = table
        coordinator.update(to: model.resultsVersion, accentColor: nil, waveColor: nil)
        scrollView.layoutSubtreeIfNeeded()
        var top: CGFloat { scrollView.contentView.bounds.minY }

        table.scroll(NSPoint(x: 0, y: table.rect(ofRow: 30).minY + 7))
        let scrolled = top
        #expect(scrolled > 100)
        let first = model.currentTabID
        // Both at once: without a search, the new tab has the same sounds.
        model.openTab()
        #expect(model.results.count == 80)
        coordinator.update(to: model.resultsVersion, accentColor: nil, waveColor: nil)
        #expect(top == -scrollView.contentView.contentInsets.top)
        model.selectTab(first)
        coordinator.update(to: model.resultsVersion, accentColor: nil, waveColor: nil)
        #expect(abs(top - scrolled) < 1)
    }
}

@MainActor @Suite struct FileRowHeightTests {
    /// Taller rows, with the one at the top still at the top.
    @Test func rowsGrowInPlace() async throws {
        let scratch = try Scratch()
        for index in 10..<70 { _ = try scratch.tone("Sounds/\(index).wav", frequencies: [440], seconds: 0.02) }
        let model = try AppModel(store: LibraryStore(location: scratch.url.appending(path: "Library.sqlite")))
        model.addDatabase(scratch.url.appending(path: "Sounds"))
        func wait(until condition: () -> Bool) async throws {
            for _ in 0..<100 where !condition() { try await Task.sleep(for: .milliseconds(50)) }
            try #require(condition())
        }
        try await wait { model.results.count == 60 && model.scans.isEmpty }
        let coordinator = FileTable.Coordinator(model: model)
        let table = NSTableView()
        table.rowHeight = FileTable.rowHeight
        table.addTableColumn(NSTableColumn(identifier: .init(FileColumn.name.rawValue)))
        table.dataSource = coordinator
        table.delegate = coordinator
        coordinator.table = table
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        scrollView.documentView = table
        table.reloadData()
        scrollView.layoutSubtreeIfNeeded()
        func distance(_ row: Int) -> CGFloat { table.rect(ofRow: row).minY - scrollView.contentView.bounds.minY }

        table.scroll(NSPoint(x: 0, y: table.rect(ofRow: 20).minY))
        let top = table.rows(in: table.visibleRect).location
        let before = distance(top)
        coordinator.setRowHeight(48)
        #expect(table.rowHeight == 48 && abs(distance(top) - before) < 1)
        table.selectRowIndexes([top + 3], byExtendingSelection: false)
        let selected = distance(top + 3)
        coordinator.setRowHeight(24)
        #expect(table.rowHeight == 24 && abs(distance(top + 3) - selected) < 1)
    }
}

@MainActor @Suite struct SidebarTests {
    /// The cross comes over the drive, which stays where it is.
    @Test func crossedDiskLinesUpWithTheDisk() throws {
        func alpha(_ presence: Double) throws -> [[CGFloat]] {
            let renderer = ImageRenderer(content: DatabaseIcon(presence: presence).padding(4).foregroundStyle(.black))
            renderer.scale = 8
            let bitmap = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
            return (0..<bitmap.pixelsHigh).map { y in (0..<bitmap.pixelsWide).map { bitmap.colorAt(x: $0, y: y)!.alphaComponent } }
        }
        let (connected, fading, crossed) = (try alpha(1), try alpha(0.5), try alpha(0))
        #expect(connected != crossed)
        var ink = 0
        for y in connected.indices {
            for x in connected[y].indices {
                // Outside the cutout (4.15 points around the badge's center, after the padding), with half a point to spare.
                guard hypot((Double(x) + 0.5) / 8 - 4 - 2.075, (Double(y) + 0.5) / 8 - 4 - 11.3) > 4.65 else { continue }
                if connected[y][x] > 0.5 { ink += 1 }
                try #require(abs(connected[y][x] - crossed[y][x]) < 0.02 && abs(connected[y][x] - fading[y][x]) < 0.02)
            }
        }
        #expect(ink > 1000)
    }

    /// Opens every arrow of the sidebar, as clicks would, until the whole tree shows.
    @Test func databasesOpenOnTheirFolders() async throws {
        let scratch = try Scratch()
        _ = try scratch.tone("Session/Audio Files/a.wav", frequencies: [440], seconds: 0.1)
        _ = try scratch.tone("Exports/b.wav", frequencies: [440], seconds: 0.1)
        // Its own: another database would have rows of its own to open.
        let library = try Scratch(), model = try AppModel(store: LibraryStore(location: library.url.appending(path: "Library.sqlite")))
        model.addDatabase(scratch.url)
        let id = try #require(model.databases.first { scratch.url.path(percentEncoded: false).hasPrefix($0.root) }?.id)
        try await wait { model.databases.first { $0.id == id }?.fileCount == 2 && model.scans.isEmpty }

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 267, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SidebarView(model: model))
        window.orderBack(nil)
        defer { window.close() }
        try await wait { outline(in: window.contentView!) != nil }
        let outline = try #require(outline(in: window.contentView!))
        try await wait { (0..<outline.numberOfRows).contains { outline.isExpandable(outline.item(atRow: $0)) } }
        let rows = outline.numberOfRows
        // "Session" and "Exports", then "Audio Files".
        for added in [2, 3] {
            for row in (0..<outline.numberOfRows).reversed() { outline.expandItem(outline.item(atRow: row)) }
            try? await wait { outline.numberOfRows == rows + added }
            #expect(outline.numberOfRows == rows + added)
        }
        model.remove(try #require(model.databases.first { $0.id == id }))
        try await wait { !model.databases.contains { $0.id == id } }
    }

    private func outline(in view: NSView) -> NSOutlineView? {
        view as? NSOutlineView ?? view.subviews.lazy.compactMap { outline(in: $0) }.first
    }

    private func wait(until condition: () -> Bool) async throws {
        for _ in 0..<100 where !condition() { try await Task.sleep(for: .milliseconds(50)) }
        try #require(condition())
    }
}

/// A slider's drag only reads the mouse, in its own loop.
@MainActor @Suite struct SliderTests {
    @Test func keysWorkWhileDragging() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 60), styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.orderBack(nil)
        defer { window.close() }
        var log: [String] = []
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { _ in
            MainActor.assumeIsolated { log.append("space") }
            return nil
        }
        defer { monitor.map(NSEvent.removeMonitor) }
        let number = window.windowNumber
        var step = 0
        // Space while the button is held, then a move, then the release.
        let hand = Timer(timeInterval: 0.05, repeats: true) { _ in
            MainActor.assumeIsolated {
                step += 1
                NSApp.postEvent(step == 1 ? Self.space(number) : Self.mouse(step == 2 ? .leftMouseDragged : .leftMouseUp, number), atStart: false)
            }
        }
        RunLoop.main.add(hand, forMode: .common)
        defer { hand.invalidate() }
        ResettableNSSlider.passingKeys {
            while let event = NSApp.nextEvent(matching: [.leftMouseDragged, .leftMouseUp], until: .now + 3, inMode: .eventTracking, dequeue: true) {
                log.append(event.type == .leftMouseUp ? "up" : "drag")
                if event.type == .leftMouseUp { break }
            }
        }
        #expect(log == ["space", "drag", "up"])
    }

    @Test func verticalFaderMapsCoordinatesAndAccessibility() {
        let fader = ResettableNSSlider(frame: CGRect(x: 0, y: 0, width: 52, height: 150))
        fader.isVertical = true
        fader.minValue = -24
        fader.maxValue = 24
        fader.step = 0.5
        fader.doubleValue = 0

        let travel = FaderDrawing.verticalTravelRange(in: fader.bounds)
        #expect(abs(fader.value(for: CGPoint(x: 26, y: travel.lowerBound)) - 24) < 0.001)
        #expect(abs(fader.value(for: CGPoint(x: 26, y: travel.upperBound)) - (-24)) < 0.001)
        #expect(abs(fader.value(for: CGPoint(x: 26, y: (travel.lowerBound + travel.upperBound) / 2))) < 0.001)
        #expect(fader.value(for: CGPoint(x: 26, y: -50)) == 24)
        #expect(fader.value(for: CGPoint(x: 26, y: 500)) == -24)

        #expect(fader.accessibilityRole() == .slider)
        #expect(fader.accessibilityOrientation() == .vertical)
        #expect(fader.accessibilityPerformIncrement())
        #expect(fader.doubleValue == 0.5)
        #expect(fader.accessibilityPerformDecrement())
        #expect(fader.doubleValue == 0)
    }

    @Test func horizontalSliderMapsCoordinates() {
        let slider = ResettableNSSlider(frame: CGRect(x: 0, y: 0, width: 200, height: 27))
        slider.isVertical = false
        slider.minValue = -24
        slider.maxValue = 24
        slider.step = 1
        slider.doubleValue = 0

        let travel = FaderDrawing.horizontalTravelRange(in: slider.bounds)
        #expect(abs(slider.value(for: CGPoint(x: travel.lowerBound, y: 13)) - (-24)) < 0.001)
        #expect(abs(slider.value(for: CGPoint(x: travel.upperBound, y: 13)) - 24) < 0.001)
        #expect(abs(slider.value(for: CGPoint(x: (travel.lowerBound + travel.upperBound) / 2, y: 13))) < 0.001)
        #expect(slider.accessibilityOrientation() == .horizontal)
    }

    private static func mouse(_ type: NSEvent.EventType, _ window: Int) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    private static func space(_ window: Int) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window, context: nil,
                         characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49)!
    }
}

@Suite struct AppearanceTests {
    @Test func clampsAndRoundTripsColor() {
        let clamped = RGBColor(red: -0.5, green: 0.5, blue: 1.5)
        #expect(clamped == RGBColor(red: 0, green: 0.5, blue: 1))
        let roundTripped = RGBColor(nsColor: clamped.nsColor)
        #expect(roundTripped != nil)
        #expect(abs((roundTripped?.red ?? -1) - 0) < 0.001)
        #expect(abs((roundTripped?.green ?? -1) - 0.5) < 0.001)
        #expect(abs((roundTripped?.blue ?? -1) - 1) < 0.001)
    }

    @Test func savesLoadsAndResetsInUserDefaults() {
        let suiteName = "SoundiverTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        #expect(RGBColor.load(forKey: "accentColor", from: defaults) == nil)
        let orange = RGBColor(red: 1, green: 0.5, blue: 0.1)
        RGBColor.save(orange, forKey: "accentColor", to: defaults)
        #expect(RGBColor.load(forKey: "accentColor", from: defaults) == orange)
        RGBColor.save(nil, forKey: "accentColor", to: defaults)
        #expect(RGBColor.load(forKey: "accentColor", from: defaults) == nil)
    }
}

/// A row of the Appearance settings, with its real color well and the color panel.
@MainActor @Suite(.serialized) struct ColorSettingRowTests {
    @Observable final class Choice {
        var color: Soundiver.RGBColor?
        var fallback = Soundiver.RGBColor(red: 0.6, green: 0.3, blue: 0.9)
    }

    struct Host: View {
        @Bindable var choice: Choice
        var body: some View {
            ColorSettingRow(title: "Waveforms", color: $choice.color, fallback: choice.fallback)
        }
    }

    private func settle() async throws { try await Task.sleep(for: .milliseconds(300)) }

    private func well(in view: NSView) -> NSColorWell? {
        view as? NSColorWell ?? view.subviews.lazy.compactMap { well(in: $0) }.first
    }

    @Test func followsTheFallbackUntilAColorIsPicked() async throws {
        let choice = Choice()
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 400, height: 60), styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Host(choice: choice))
        window.orderFront(nil)
        defer {
            NSColorPanel.shared.close()
            window.close()
        }
        try await settle()
        let well = try #require(window.contentView.flatMap { self.well(in: $0) })
        well.activate(true)
        try await settle()
        #expect(choice.color == nil)

        choice.fallback = RGBColor(red: 0.1, green: 0.5, blue: 0.7)
        try await settle()
        #expect(choice.color == nil)

        let green = RGBColor(red: 0.2, green: 0.8, blue: 0.4)
        NSColorPanel.shared.color = green.nsColor
        try await settle()
        #expect(choice.color?.isClose(to: green) == true)

        // With the panel still open.
        choice.color = nil
        try await settle()
        #expect(choice.color == nil)
        #expect(RGBColor(nsColor: well.color)?.isClose(to: choice.fallback) == true)
    }
}

private func fourCC(_ code: String) -> UInt32 { code.utf8.reduce(0) { $0 << 8 | UInt32($1) } }

/// Not in an async function, where only the asynchronous variant is offered.
private func schedule(_ buffer: AVAudioPCMBuffer, on player: AVAudioPlayerNode) {
    player.scheduleBuffer(buffer, completionHandler: nil)
}

@MainActor @Suite(.serialized) struct EffectTests {
    /// Apple's low-pass filter: at 6.9 kHz, it takes away much of a 12 kHz tone.
    let lowpass = EffectPlugin(kind: .audioUnit(type: kAudioUnitType_Effect, subtype: fourCC("lpas"), manufacturer: fourCC("appl")), name: "AULowpass", manufacturer: "Apple")

    private func state(of plugin: EffectPlugin) async throws -> EffectState {
        let (processor, plugin) = try await EffectChain.instantiate(plugin)
        defer { processor.close() }
        return EffectState(plugin: plugin, state: try processor.state())
    }

    @Test func rendersThroughAnAudioUnit() async throws {
        let scratch = try Scratch()
        let source = try scratch.tone("a.wav", frequencies: [12000])
        var settings = AudioSettings()
        settings.effects = [try await state(of: lowpass)]
        let (dry, wet) = (scratch.url.appending(path: "dry.wav"), scratch.url.appending(path: "wet.wav"))
        try await render(source, frames: 0..<48000, settings: .init(), to: dry)
        try await render(source, frames: 0..<48000, settings: settings, to: wet)
        let (drySamples, wetSamples) = (try samples(dry).channels[0], try samples(wet).channels[0])
        #expect(wetSamples.count >= drySamples.count)
        #expect(level(wetSamples) < level(drySamples) * 0.5)
    }

    @Test func bypassedEffectsAreLeftOut() async throws {
        let scratch = try Scratch()
        let source = try scratch.tone("a.wav", frequencies: [12000])
        var settings = AudioSettings()
        var effect = try await state(of: lowpass)
        effect.isBypassed = true
        settings.effects = [effect]
        let (dry, wet) = (scratch.url.appending(path: "dry.wav"), scratch.url.appending(path: "wet.wav"))
        try await render(source, frames: 0..<48000, settings: .init(), to: dry)
        try await render(source, frames: 0..<48000, settings: settings, to: wet)
        #expect(try samples(wet).channels == samples(dry).channels)
    }

    @Test func effectsComeBeforeTheTracks() async throws {
        // A mono sound on a stereo track: filtered once, then on both sides.
        let scratch = try Scratch()
        let source = try scratch.tone("a.wav", frequencies: [12000])
        var settings = AudioSettings()
        settings.effects = [try await state(of: lowpass)]
        let output = scratch.url.appending(path: "wet.wav")
        try await render(source, frames: 0..<48000, settings: settings, to: output, channels: 2)
        let channels = try samples(output).channels
        #expect(channels.count == 2 && channels[0] == channels[1])
        #expect(level(channels[0]) < 0.25 * 0.5)
    }

    @Test func liveChainFiltersAndRoutes() async throws {
        let chain = EffectChain()
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let mono = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
        let stereo = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
        try engine.enableManualRenderingMode(.offline, format: stereo, maximumFrameCount: 4096)
        engine.attach(player)
        engine.attach(chain.node)
        let slot = try await chain.add(lowpass)
        chain.prepare(sampleRate: 48000, channels: 1)
        engine.connect(player, to: chain.node, format: mono)
        engine.connect(chain.node, to: engine.mainMixerNode, format: stereo)
        chain.route(ChannelMap(from: 1, to: 2))
        try engine.start()
        let tone = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: 48000)!
        tone.frameLength = 48000
        for i in 0..<48000 { tone.floatChannelData![0][i] = 0.25 * Float(sin(2 * .pi * 12000 * Double(i) / 48000)) }
        schedule(tone, on: player)
        player.play()

        func heard() throws -> [[Float]] {
            let output = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 4096)!
            var heard: [[Float]] = [[], []]
            for _ in 0..<5 {
                #expect(try engine.renderOffline(4096, to: output) == .success)
                for side in 0..<2 { heard[side] += UnsafeBufferPointer(start: output.floatChannelData![side], count: Int(output.frameLength)) }
            }
            return heard
        }
        let filtered = try heard()
        #expect(filtered[0] == filtered[1])
        #expect(level(filtered[0]) > 0.01 && level(filtered[0]) < 0.25 * 0.5)

        chain.setBypassed(true, for: slot)
        let bypassed = try heard()
        #expect(level(bypassed[0]) > 0.24)
        engine.stop()
        chain.removeAll()
    }

    /// On the audio thread of the interface, silently: the chain renders there, and playback stops once the tail is over.
    @Test func playsThroughTheChain() async throws {
        let scratch = try Scratch()
        let source = try scratch.tone("a.wav", frequencies: [12000], seconds: 0.5)
        let effects = EffectChain()
        let player = PreviewPlayer(routing: OutputRouting(), effects: effects)
        player.volume = 0
        try await effects.add(lowpass)
        player.play(source, Portions([0..<24000]))
        try await Task.sleep(for: .milliseconds(250))
        #expect(player.isPlaying && player.error == nil)
        #expect(effects.quietTime < 0.1)
        try await Task.sleep(for: .seconds(1.5))
        #expect(!player.isPlaying)
        effects.removeAll()
    }

    @Test func presetsAreKept() throws {
        let scratch = try Scratch()
        let location = scratch.url.appending(path: "FX Presets.json")
        let presets = EffectPresets(location: location)
        let effect = EffectState(plugin: lowpass, isBypassed: true, state: Data([1, 2, 3]))
        try presets.save(EffectPreset(name: "Radio", effects: [effect]))
        try presets.save(EffectPreset(name: "Big Hall", effects: []))
        // The same name, whatever its case, is replaced.
        try presets.save(EffectPreset(name: "radio", effects: [effect, effect]))
        let reloaded = EffectPresets(location: location)
        #expect(reloaded.presets.map(\.name) == ["Big Hall", "radio"])
        #expect(reloaded.presets[1].effects == [effect, effect])
        try reloaded.delete(reloaded.presets[0])
        #expect(EffectPresets(location: location).presets.map(\.name) == ["radio"])
    }

    @Test func readsModuleInfo() throws {
        let json = """
        { "Name": "Thing", "Factory Info": { "Vendor": "Maker", },
          "Classes": [
            { "CID": "AB", "Category": "Audio Module Class", "Name": "Thing", "Sub Categories": [ "Fx", "Reverb", ], },
            { "CID": "CD", "Category": "Component Controller Class", "Name": "Thing", },
            { "CID": "EF", "Category": "Audio Module Class", "Name": "Synth", "Vendor": "Other", "Sub Categories": [ "Instrument", "Synth" ], },
          ], }
        """
        let classes = try #require(VST3Class.moduleInfo(Data(json.utf8)))
        #expect(classes.map(\.isEffect) == [true, false, false])
        #expect(classes[0].vendor == "Maker" && classes[2].vendor == "Other")
        #expect(classes[0].plugin(in: URL(filePath: "/Thing.vst3")).category == "Reverb")
    }

    @Test func speakerArrangements() {
        #expect(VST3Effect.arrangement(channels: 1) == 1 << 19)
        #expect(VST3Effect.arrangement(channels: 2) == 0b11)
        #expect(VST3Effect.arrangement(channels: 4) == 0b110011)
        #expect(VST3Effect.arrangement(channels: 6) == 0b111111)
        #expect(VST3Effect.arrangement(channels: 8) == 0b1111_1111)
    }
}

@Suite struct TranscriptionTests {
    private func word(_ text: String, _ start: Double, _ end: Double) -> TranscriptWord { TranscriptWord(text: text, start: start, end: end) }

    /// As if it had been transcribed, in French.
    @MainActor private func keep(_ words: [TranscriptWord], of file: SoundFile, channel: Int, in model: AppModel) {
        let request = TranscriptRequest(source: TranscriptSource(url: file.url, channel: channel, fileID: file.id), language: "fr_BE")
        model.transcription.cache.keep(Transcript(language: "fr_BE", words: words), for: request, stamp: .init(file.url))
    }

    @Test func joinsPiecesIntoWords() {
        let words = TranscriptWord.words(from: [("Bonjour,", 0.2, 0.9), (" ce", 1.0, 1.2), ("ci", 1.2, 1.5), (" ", 1.5, 1.5), (" est", 1.5, 1.7)])
        #expect(words == [word("Bonjour,", 0.2, 0.9), word("ceci", 1.0, 1.5), word("est", 1.5, 1.7)])
    }

    /// Dictation puts the space after each piece, and gives punctuation a time of its own.
    @Test func joinsDictationPieces() {
        let words = TranscriptWord.words(from: [("Zijn ", 1.38, 1.74), ("12 ", 1.74, 2.34), ("gister", 6.03, 6.2), ("avond", 6.2, 6.48), ("?", 7.1, 7.1)])
        #expect(words == [word("Zijn", 1.38, 1.74), word("12", 1.74, 2.34), word("gisteravond?", 6.03, 6.48)])
    }

    @available(macOS 26, *)
    @Test func usesDictationForLanguagesTheTranscriberLacks() async throws {
        guard case .transcriber = try #require(await TranscriptionModule.make(for: "fr_BE")) else { Issue.record("French: not the transcriber"); return }
        let dutch = try #require(await TranscriptionModule.make(for: "nl_BE"))
        guard case .dictation = dutch else { Issue.record("Dutch: not dictation"); return }
        #expect(dutch.locale.identifier == "nl_BE")
        let languages = await TranscriptionModule.languages()
        #expect(languages.supported.contains("nl_NL") && languages.dictationOnly.contains("nl_BE") && !languages.dictationOnly.contains("fr_BE"))
    }

    @Test func groupsPhrases() {
        // A sentence ends, then a pause.
        let words = [word("Scene", 0, 0.3), word("twelve.", 0.3, 0.8), word("Take", 0.9, 1.1), word("three", 1.1, 1.4), word("Action", 2.5, 3)]
        let phrases = TranscriptPhrase.group(words)
        #expect(phrases.map(\.words) == [0..<2, 2..<4, 4..<5])
        #expect(phrases[1].start == 0.9 && phrases[1].end == 1.4)
        let long = (0..<30).map { word("w\($0)", Double($0) * 0.2, Double($0) * 0.2 + 0.15) }
        #expect(TranscriptPhrase.group(long).map(\.words.count) == [14, 14, 2])
    }

    @Test func findsThePhraseAndWordBeingSaid() {
        let transcript = Transcript(language: "en_US", words: [word("Where", 1, 1.2), word("were", 1.2, 1.5), word("you?", 1.5, 2)])
        #expect(transcript.phrase(at: 0.5) == nil)
        #expect(transcript.phrase(at: 1.3) == 0)
        #expect(transcript.word(at: 1.3, in: transcript.phrases[0]) == 1)
        #expect(transcript.text(of: transcript.phrases[0]) == "Where were you?")
    }

    @Test func laysOutWordsWhereTheyAreSaid() {
        // Two phrases, 10 s apart; each word is 20 points wide.
        let transcript = Transcript(language: "en_US", words: [word("aa", 0, 0.5), word("bb", 0.5, 1), word("cc", 1, 1.5), word("dd", 10, 10.5)])
        func layout(pointsPerSecond: CGFloat, active: Int? = nil) -> TranscriptLayout {
            TranscriptLayout(transcript, width: 2000, active: active, x: { CGFloat($0) * pointsPerSecond }, measure: { _ in 20 }, space: 4, ellipsis: 10)
        }
        // Zoomed in: each word is where it's said.
        let close = layout(pointsPerSecond: 100)
        #expect(close.words.map(\.x) == [0, 50, 100, 1000] && close.ellipses.isEmpty)
        // Zoomed out: what doesn't fit in its phrase is cut.
        let far = layout(pointsPerSecond: 20)
        #expect(far.words.map(\.index) == [0, 1, 3] && far.words.map(\.x) == [0, 24, 200])
        #expect(far.ellipses == [48])
        #expect(far.word(at: 30) == 1 && far.word(at: 100) == nil)
        // The phrase being heard is whole, on top.
        let heard = layout(pointsPerSecond: 20, active: 0)
        #expect(heard.subtitle?.words.map(\.x) == [2, 26, 50])
        #expect(heard.words.map(\.index) == [3])
    }

    @Test func searchesWhatIsSaid() {
        let said = ["Moteur!", "Où", "est", "l'Œuvre,", "le", "moteur", "est", "où?", "Est-ce", "là"]
        let transcript = Transcript(language: "fr_BE", words: said.enumerated().map { word($1, Double($0), Double($0) + 0.5) })
        func find(_ text: String) -> [Int] { TranscriptSearch.matches(of: text, in: transcript) }
        #expect(find("mot") == [0, 5])
        #expect(find("oeuvre") == [3] && find("l’œu") == [3])
        // Several words, in a row: only the last one may be started.
        #expect(find("ou est") == [1, 7] && find("OÙ EST L") == [1])
        #expect(find("mot est") == [])
        #expect(find("eur") == [] && find("") == [] && find(" ?") == [])

        var search = TranscriptSearch()
        let nothing = search.step(forward: true)
        #expect(!nothing)
        search.text = "est"
        search.update(in: transcript)
        #expect(search.matches == [2, 6, 8] && search.word == nil)
        for (forward, word) in [(true, 2), (false, 8), (true, 2)] {
            let isFound = search.step(forward: forward)
            #expect(isFound && search.word == word)
        }
        // More words are found while it's transcribed: the place stays.
        search.update(in: Transcript(language: "fr_BE", words: transcript.words + [word("est", 20, 21)]))
        #expect(search.matches.count == 4 && search.word == 2)
        search.update(in: nil)
        #expect(search.matches.isEmpty && search.word == nil)
    }

    @MainActor @Test func searchBringsThePlayheadToTheWord() async throws {
        let scratch = try Scratch()
        // Silent: it may play once selected.
        _ = try scratch.tone("Sounds/a.wav", frequencies: [440, 440], seconds: 2, level: 0)
        let model = try AppModel(store: LibraryStore(location: scratch.url.appending(path: "Library.sqlite")))
        model.addDatabase(scratch.url.appending(path: "Sounds"))
        for _ in 0..<100 where model.results.isEmpty || !model.scans.isEmpty { try await Task.sleep(for: .milliseconds(50)) }
        let file = try #require(try model.store.files(model.results).first)
        keep([word("Moteur", 0.1, 0.5), word("et", 0.7, 0.8), word("moteur.", 1.00001, 1.4)], of: file, channel: 1, in: model)
        model.select([file.id], showing: file)
        model.player.stop()
        model.transcription.show(TranscriptSource(url: file.url, channel: 1, fileID: file.id), language: "fr_BE")
        model.portions = Portions([100..<200])
        model.searchTranscript("mo")
        #expect(model.cursor == 4800 && model.portions.isEmpty)
        #expect(model.stepTranscriptSearch(forward: true))
        // Never before the word, or the one before would be lit.
        #expect(model.cursor == 48001)
        #expect(model.stepTranscriptSearch(forward: true) && model.cursor == 4800)
        // Nothing found: the playhead stays, and the arrows are left to others.
        model.searchTranscript("moz")
        #expect(model.cursor == 4800 && !model.stepTranscriptSearch(forward: false))
        // Another sound: the text stays, without moving the playhead.
        model.searchTranscript("mo")
        model.cursor = 10
        model.transcription.show(nil, language: "fr_BE")
        model.transcription.show(TranscriptSource(url: file.url, channel: 1, fileID: file.id), language: "fr_BE")
        #expect(model.transcription.search.matches == [0, 2] && model.transcription.search.current == nil && model.cursor == 10)
    }

    /// Return or ⌃ with an arrow in the search gives the keyboard to the waveform, without selecting the first file of the list
    /// (a table that gets it from a key does, when nothing is selected in it).
    @MainActor @Test func leavingTheSearchSelectsNoFile() async throws {
        let scratch = try Scratch()
        for name in ["a", "b"] { _ = try scratch.tone("Sounds/\(name).wav", frequencies: [440, 440], seconds: 2, level: 0) }
        let model = try AppModel(store: LibraryStore(location: scratch.url.appending(path: "Library.sqlite")))
        func wait(until condition: () -> Bool) async throws {
            for _ in 0..<100 where !condition() { try await Task.sleep(for: .milliseconds(50)) }
            try #require(condition())
        }
        model.addDatabase(scratch.url.appending(path: "Sounds"))
        try await wait { model.results.count == 2 && model.scans.isEmpty }
        if let addition = model.soundAddition { model.dismiss(addition) }
        let file = try #require(try model.store.files([model.results[1]]).first)
        keep([word("Moteur", 0.1, 0.5), word("moteur", 1, 1.4)], of: file, channel: 1, in: model)
        let window = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ContentView(model: model))
        window.orderBack(nil)
        defer { window.close() }
        try await wait { model.window.fileTable?.numberOfRows == 2 }
        let table = try #require(model.window.fileTable)
        // The list is read once more after the scan: that would select the file.
        var version = -1
        while version != model.resultsVersion {
            version = model.resultsVersion
            try await Task.sleep(for: .milliseconds(500))
        }
        // Heard, but not selected in the list: as once the list shows something else.
        model.select([file.id], showing: file)
        model.player.stop()
        try await wait { model.waveform != nil }
        model.transcription.show(TranscriptSource(url: file.url, channel: 1, fileID: file.id), language: "fr_BE")
        // Always there, but it only takes the keyboard once there's something to search.
        func find(_ view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.isEditable, field.isEnabled, field.placeholderString == "Search transcript" || field.stringValue == "mot" { return field }
            return view.subviews.lazy.compactMap(find).first
        }
        try await wait { window.contentView.flatMap(find) != nil }
        model.searchTranscript("mot")
        #expect(model.cursor == 4800)
        // Through the app's own queue: the table looks at the event being handled.
        func press(_ key: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = [], type: NSEvent.EventType = .keyDown) async throws {
            let event = try #require(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: code == 36 ? [] : flags.union([.function, .numericPad]), timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                      context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code))
            NSApp.postEvent(event, atStart: false)
            try await Task.sleep(for: .milliseconds(300))
        }
        for (key, code, cursor) in [("\r", 36, 4800), ("\u{F703}", 124, 48000)] as [(String, UInt16, Int)] {
            window.makeFirstResponder(find(window.contentView!))
            try await wait { model.window.isSearchingTranscript }
            // Alone, an arrow stays in the text.
            try await press("\u{F702}", 123)
            #expect(model.window.isSearchingTranscript && !model.player.isShuttling)
            try await press(key, code, .control)
            #expect(table.selectedRowIndexes.isEmpty && model.file?.id == file.id && model.cursor == cursor)
            #expect(window.firstResponder === model.window.waveform)
        }
        // Then ⌃← goes on, ← alone is the tape's even with something found, and ↓ is for the list again.
        try await press("\u{F702}", 123, .control)
        #expect(model.cursor == 4800 && !model.player.isShuttling)
        try await press("\u{F703}", 124)
        #expect(model.player.isShuttling)
        try await press("\u{F703}", 124, type: .keyUp)
        #expect(!model.player.isShuttling && model.cursor > 4800 && model.cursor != 48000)
        try await press("\u{F701}", 125)
        // The list then gets the key from macOS, which only gives it to the window in front: not checked here.
        #expect(window.firstResponder === table)
        model.player.stop()
    }

    /// The sound shown first, then the next ones, one at a time; what was started for a file goes on when it's shown.
    @MainActor @Test func transcribesTheNextFilesInAdvance() async throws {
        let scratch = try Scratch()
        for name in ["a", "b", "c", "d"] { _ = try scratch.tone("Sounds/\(name).wav", frequencies: [440, 440], seconds: 0.1) }
        let store = try LibraryStore(location: scratch.url.appending(path: "Library.sqlite"))
        _ = try store.addDatabase(name: "Test", root: scratch.url.appending(path: "Sounds").path)
        try await Indexer.scan(store.databases()[0], in: store) { _, _ in }
        let files = try store.files(try await store.search("", in: .all, sort: .name, ascending: true)).sorted { $0.name < $1.name }
        let sources = files.map { TranscriptSource(url: $0.url, channel: 1, fileID: $0.id) }
        let requests = sources.map { TranscriptRequest(source: $0, language: "fr_BE") }
        // Stands in for macOS's: the test says what is heard, and when.
        var started: [String] = [], streams: [String: AsyncThrowingStream<TranscriptionUpdate, Error>.Continuation] = [:]
        let model = TranscriptionModel { url, _, _ in
            let (stream, continuation) = AsyncThrowingStream<TranscriptionUpdate, Error>.makeStream()
            started.append(url.lastPathComponent)
            streams[url.lastPathComponent] = continuation
            return stream
        }
        func wait(until condition: () -> Bool) async throws {
            for _ in 0..<100 where !condition() { try await Task.sleep(for: .milliseconds(20)) }
            try #require(condition())
        }
        model.show(sources[1], language: "fr_BE")
        model.prepare([requests[2], requests[0]])
        try await wait { started == ["b.wav"] }
        try await Task.sleep(for: .milliseconds(250))
        #expect(started == ["b.wav"])
        streams["b.wav"]?.yield(.words([word("un", 0, 0.1)]))
        streams["b.wav"]?.finish()
        try await wait { model.state == .done && started == ["b.wav", "c.wav"] }

        // c is selected while it's being transcribed: not started again, and what it has is shown.
        streams["c.wav"]?.yield(.words([word("deux", 0, 0.1)]))
        try await Task.sleep(for: .milliseconds(50))
        model.show(nil, language: "fr_BE")
        model.show(sources[2], language: "fr_BE")
        #expect(model.transcript?.words.map(\.text) == ["deux"])
        model.prepare([requests[3], requests[1]])
        streams["c.wav"]?.yield(.words([word("trois", 0.2, 0.3)]))
        streams["c.wav"]?.finish()
        // b is already done.
        try await wait { model.state == .done && started == ["b.wav", "c.wav", "d.wav"] }
        #expect(model.transcript?.words.map(\.text) == ["deux", "trois"])

        // Back to b, then nothing: d is stopped, and not kept.
        model.show(sources[1], language: "fr_BE")
        #expect(model.state == .done && model.transcript?.words.map(\.text) == ["un"])
        model.prepare([requests[2], requests[0]])
        try await wait { started.last == "a.wav" }
        streams["d.wav"]?.finish()
        streams["a.wav"]?.finish()
        try await wait { model.cache.transcript(for: requests[0]) != nil }
        #expect(model.cache.transcript(for: requests[3]) == nil)
        #expect(model.transcript?.words.map(\.text) == ["un"])
    }

    /// The soloed track and the search go from file to file, by the track's name first.
    @MainActor @Test func soloAndSearchFollowTheFiles() async throws {
        let scratch = try Scratch()
        let tracks = ["a": ["Mix", "Boom", "Lav"], "b": ["Mix", "Lav", "Boom"], "c": ["Mono"], "d": ["x", "y", "z"]]
        for (name, tracks) in tracks {
            let fields = tracks.enumerated().map { "sTRK\($0 + 1)=\($1)" }.joined(separator: "\r\n")
            _ = try scratch.tone("Sounds/\(name).wav", frequencies: tracks.map { _ in 440 }, seconds: 2, level: 0, description: "sTAKE=01\r\n\(fields)\r\n")
        }
        let model = try AppModel(store: LibraryStore(location: scratch.url.appending(path: "Library.sqlite")))
        let transcribed = model.transcribesSolo
        if !transcribed { model.transcribesSolo = true }
        defer { if !transcribed { model.transcribesSolo = false } }
        let putBack = useMacOSRecognizer(in: model)
        defer { putBack() }
        func wait(until condition: () -> Bool) async throws {
            for _ in 0..<100 where !condition() { try await Task.sleep(for: .milliseconds(50)) }
            try #require(condition())
        }
        model.addDatabase(scratch.url.appending(path: "Sounds"))
        try await wait { model.results.count == 4 && model.scans.isEmpty }
        let files = try model.store.files(model.results).sorted { $0.name < $1.name }
        for file in files {
            try model.store.setTranscriptLanguage("fr_BE", of: file.id)
            for channel in 0..<file.channels {
                keep([word("Moteur", 0.5, 0.8), word("\(file.name)\(channel)", 1, 1.2)], of: file, channel: channel, in: model)
            }
        }
        func select(_ index: Int) {
            model.select([files[index].id], showing: files[index])
            model.player.stop()
        }
        select(0)
        try await wait { !model.channelNames.isEmpty }
        model.toggleSolo(1)
        model.searchTranscript("moteur")
        #expect(model.cursor == 24000)
        // Those next to it in the list, whichever way it's sorted.
        let row = try #require(model.results.firstIndex(of: files[0].id))
        let neighbors = await model.transcriptNeighbors()
        #expect(neighbors.map(\.source.fileID) == [row + 1, row - 1].filter(model.results.indices.contains).map { model.results[$0] })
        #expect(neighbors.allSatisfy { $0.language == "fr_BE" })

        // "Boom" is the third track there. The playhead waits for an arrow.
        select(1)
        #expect(model.soloChannels == [2] && model.transcription.source?.channel == 2)
        #expect(model.transcription.search.text == "moteur" && model.transcription.search.matches == [0] && model.cursor == 0)
        #expect(model.stepTranscriptSearch(forward: true) && model.cursor == 24000)
        // Mono: nothing to solo, but it's not forgotten.
        select(2)
        #expect(model.soloChannels.isEmpty && model.transcription.source == nil)
        // No "Boom": the track with the same number.
        select(3)
        #expect(model.soloChannels == [1])
        // No longer soloed: it stays so.
        model.toggleSolo(1)
        select(0)
        #expect(model.soloChannels.isEmpty)
    }

    /// Converted, a soloed channel is transcribed when it's a single one of the file's, as both sides of a mono sound in stereo are.
    /// The "M" of a mono sound transcribes it, and the mono sounds after it: nothing that is heard nor spotted changes, and a sound with more channels isn't soloed.
    /// TEST_RUNNER_MONO_PICTURE=<file.png> draws the window.
    @MainActor @Test func theBadgeOfAMonoSoundTranscribesIt() async throws {
        let scratch = try Scratch()
        for (name, channels) in [("a", 1), ("b", 2), ("c", 1)] { _ = try scratch.tone("Sounds/\(name).wav", frequencies: .init(repeating: 440, count: channels), seconds: 2, level: 0.1) }
        let model = try AppModel(store: LibraryStore(location: scratch.url.appending(path: "Library.sqlite")))
        let saved = (model.transcribesSolo, model.autoplays, model.soloesInPlace)
        let putBack = useMacOSRecognizer(in: model)
        defer { putBack(); (model.transcribesSolo, model.autoplays, model.soloesInPlace) = saved }
        (model.transcribesSolo, model.autoplays, model.soloesInPlace) = (true, false, false)
        func wait(until condition: () -> Bool) async throws {
            for _ in 0..<100 where !condition() { try await Task.sleep(for: .milliseconds(50)) }
            try #require(condition())
        }
        model.addDatabase(scratch.url.appending(path: "Sounds"))
        try await wait { model.results.count == 3 && model.scans.isEmpty }
        if let addition = model.soundAddition { model.dismiss(addition) }
        let files = try model.store.files(model.results).sorted { $0.name < $1.name }
        for file in files {
            try model.store.setTranscriptLanguage("fr_BE", of: file.id)
            keep([word("Moteur", 0.5, 0.8), word("moteur", 1, 1.4)], of: file, channel: 0, in: model)
        }
        let window = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = NSHostingView(rootView: ContentView(model: model))
        window.orderBack(nil)
        defer { window.close() }
        func searches(_ view: NSView) -> Bool { (view as? NSTextField)?.placeholderString == "Search transcript" || view.subviews.contains(where: searches) }
        model.select([files[0].id], showing: files[0])
        try await wait { model.waveform != nil && model.window.waveform?.window === window }
        try await Task.sleep(for: .milliseconds(300))
        let content = try #require(window.contentView), view = try #require(model.window.waveform)
        #expect(model.showsMonoBadge && model.transcription.source == nil && !searches(content))
        // In the middle of the only lane, under the ruler.
        func click() throws {
            let place = view.convert(CGPoint(x: view.bounds.maxX - 12, y: (18 + view.bounds.height) / 2), to: nil)
            view.mouseDown(with: try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                                 context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
        }
        // The line above the waveform, up to the place kept for the search.
        func line() throws -> Data {
            let waveform = view.convert(view.bounds, to: content)
            let top = content.isFlipped ? waveform.minY - 8 - FileInfoBar.height : waveform.maxY + 8
            let area = NSRect(x: 0, y: top, width: waveform.maxX - FileInfoBar.transcriptWidth, height: FileInfoBar.height)
            let picture = try #require(content.bitmapImageRepForCachingDisplay(in: area))
            content.cacheDisplay(in: area, to: picture)
            return try #require(picture.representation(using: .png, properties: [:]))
        }
        let place = view.convert(view.bounds, to: nil), before = try line()
        try click()
        #expect(model.soloChannels == [0] && model.transcription.source?.fileID == files[0].id && model.player.solo.isEmpty)
        try await wait { searches(content) }
        // The search takes a place that was empty: nothing else moves, nor when a text is typed.
        for text in ["", "mot"] {
            model.searchTranscript(text)
            try await Task.sleep(for: .milliseconds(300))
            #expect(view.convert(view.bounds, to: nil) == place)
            #expect(try line() == before)
        }
        model.searchTranscript("")
        if let path = ProcessInfo.processInfo.environment["MONO_PICTURE"] {
            try before.write(to: URL(filePath: path + ".line.png"))
            for (text, suffix) in [("", ""), ("mot", ".typed.png")] {
                model.searchTranscript(text)
                try await Task.sleep(for: .milliseconds(500))
                let picture = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
                content.cacheDisplay(in: content.bounds, to: picture)
                try picture.representation(using: .png, properties: [:])?.write(to: URL(filePath: path + suffix))
            }
        }
        model.select([files[1].id], showing: files[1])
        #expect(model.soloChannels.isEmpty && !model.showsMonoBadge && model.transcription.source == nil)
        try await wait { !searches(content) }
        model.select([files[2].id], showing: files[2])
        #expect(model.soloChannels == [0] && model.transcription.source?.fileID == files[2].id && model.player.solo.isEmpty)
        try await wait { model.waveform != nil }
        try await Task.sleep(for: .milliseconds(300))
        try click()
        #expect(model.soloChannels.isEmpty && model.transcription.source == nil)
        // Without the transcription, it would do nothing.
        model.transcribesSolo = false
        #expect(!model.showsMonoBadge)
    }

    @MainActor @Test func transcribesTheSoloedSideOfAMonoSound() async throws {
        #expect(ChannelMap(converting: 1, to: .stereo).onlySource(of: 1) == 0)
        #expect(ChannelMap(converting: 6, to: .stereo).onlySource(of: 0) == nil)
        #expect(ChannelMap.midSideDecoding.onlySource(of: 0) == nil && ChannelMap(converting: 1, to: .surround51).onlySource(of: 3) == nil)

        let scratch = try Scratch()
        _ = try scratch.tone("Sounds/a.wav", frequencies: [440], seconds: 2, level: 0)
        _ = try scratch.tone("Sounds/b.wav", frequencies: [440], seconds: 2, level: 0)
        _ = try scratch.tone("Sounds/c.wav", frequencies: .init(repeating: 440, count: 6), seconds: 2, level: 0)
        let model = try AppModel(store: LibraryStore(location: scratch.url.appending(path: "Library.sqlite")))
        let transcribed = model.transcribesSolo
        if !transcribed { model.transcribesSolo = true }
        defer { if !transcribed { model.transcribesSolo = false } }
        let putBack = useMacOSRecognizer(in: model)
        defer { putBack() }
        model.addDatabase(scratch.url.appending(path: "Sounds"))
        for _ in 0..<100 where model.results.count != 3 || !model.scans.isEmpty { try await Task.sleep(for: .milliseconds(50)) }
        let files = try model.store.files(model.results).sorted { $0.name < $1.name }
        try #require(files.count == 3)
        for file in files {
            try model.store.setTranscriptLanguage("fr_BE", of: file.id)
            keep([word("Moteur", 0.5, 0.8)], of: file, channel: 0, in: model)
        }
        func select(_ index: Int) {
            model.select([files[index].id], showing: files[index])
            model.player.stop()
        }
        select(0)
        model.settings.format = .stereo
        #expect(model.transcription.source == nil)
        model.toggleSolo(1)
        #expect(model.transcription.source?.fileID == files[0].id && model.transcription.source?.channel == 0)
        #expect(model.transcription.transcript?.words.map(\.text) == ["Moteur"])
        // The same side in the next one, but a mix isn't a channel of the file.
        select(1)
        #expect(model.soloChannels == [1] && model.transcription.source?.fileID == files[1].id)
        select(2)
        #expect(model.soloChannels.isEmpty && model.transcription.source == nil)
        select(0)
        #expect(model.soloChannels == [1] && model.transcription.source?.channel == 0)
    }

    @Test func keepsTranscriptsUntilTheFileChanges() throws {
        let scratch = try Scratch()
        let url = try scratch.tone("a.wav", frequencies: [440, 440], seconds: 0.2)
        func request(_ channel: Int, _ language: String = "fr_BE") -> TranscriptRequest {
            TranscriptRequest(source: TranscriptSource(url: url, channel: channel, fileID: 1), language: language)
        }
        let transcript = Transcript(language: "fr_BE", words: [word("Moteur", 0.1, 0.5)])
        var cache = TranscriptCache()
        cache.keep(transcript, for: request(1), stamp: .init(url))
        #expect(cache.transcript(for: request(1)) == transcript)
        #expect(cache.transcript(for: request(0)) == nil && cache.transcript(for: request(1, "en_GB")) == nil)
        // Another recording in the same file, then no file.
        _ = try scratch.tone("a.wav", frequencies: [440, 440], seconds: 0.3)
        #expect(cache.transcript(for: request(1)) == nil)
        try FileManager.default.removeItem(at: url)
        #expect(cache.transcript(for: request(1)) == nil && TranscriptCache.Stamp(url) == nil)
    }

    /// The library had other transcripts before: they're removed, the languages chosen stay.
    @Test func libraryDropsItsOldTranscripts() async throws {
        let scratch = try Scratch()
        _ = try scratch.tone("Sounds/a.wav", frequencies: [440], seconds: 0.1)
        let location = scratch.url.appending(path: "Library.sqlite")
        var id: Int64 = 0
        do {
            let store = try LibraryStore(location: location)
            _ = try store.addDatabase(name: "Test", root: scratch.url.appending(path: "Sounds").path)
            try await Indexer.scan(store.databases()[0], in: store) { _, _ in }
            id = try await store.search("", in: .all, sort: .name, ascending: true)[0]
            try store.setTranscriptLanguage("en_GB", of: id)
        }
        func sqlite(_ sql: String) throws -> String {
            let process = Process(), output = Pipe()
            process.executableURL = URL(filePath: "/usr/bin/sqlite3")
            process.arguments = [location.path, sql]
            process.standardOutput = output
            try process.run()
            process.waitUntilExit()
            return String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        _ = try sqlite("DROP TABLE transcripts; DROP TABLE transcribed; DROP TABLE transcripts_search; ALTER TABLE databases DROP COLUMN transcription; CREATE TABLE transcripts(file_id INTEGER NOT NULL REFERENCES files(id) ON DELETE CASCADE, words TEXT); INSERT INTO transcripts VALUES(\(id), '[]'); PRAGMA user_version = 7;")
        let store = try LibraryStore(location: location)
        #expect(try sqlite("SELECT count(*) FROM transcripts; PRAGMA user_version;") == "0\n11")
        #expect(try store.transcriptLanguage(of: id) == "en_GB")
        #expect(try store.files([id]).count == 1)
    }

    @available(macOS 26, *)
    @Test func transcribesDutch() async throws {
        let scratch = try Scratch()
        let url = scratch.url.appending(path: "dutch.wav")
        let say = Process()
        say.executableURL = URL(filePath: "/usr/bin/say")
        say.arguments = ["-v", "Ellen", "-o", url.path(percentEncoded: false), "--file-format=WAVE", "--data-format=LEF32@48000",
                         "[[slnc 1000]] Scène twaalf, opname drie. [[slnc 2000]] Waar was je gisteravond?"]
        try say.run()
        say.waitUntilExit()
        var words: [TranscriptWord] = []
        do {
            for try await update in Transcriber.transcribe(url, channel: 0, language: "nl_BE") {
                if case .words(let found) = update { words += found }
            }
        } catch TranscriptionError.notDownloaded {
            // Dutch isn't on this Mac: nothing to check.
            return
        }
        let text = words.map(\.text).joined(separator: " ").lowercased()
        #expect(text.contains("drie") && text.contains("gisteravond"), "\(text)")
        let three = try #require(words.firstIndex { $0.text.lowercased().hasPrefix("drie") }, "\(words)")
        try #require(three + 1 < words.count)
        #expect(words[three + 1].start - words[three].end > 1.5, "\(words)")
    }

    /// Speech on the second channel only, the first a tone.
    @available(macOS 26, *)
    @Test func transcribesOneChannel() async throws {
        let scratch = try Scratch()
        let speech = scratch.url.appending(path: "speech.wav")
        let say = Process()
        say.executableURL = URL(filePath: "/usr/bin/say")
        say.arguments = ["-o", speech.path(percentEncoded: false), "--file-format=WAVE", "--data-format=LEF32@48000", "Scene twelve, take three. [[slnc 2000]] Where were you last night?"]
        try say.run()
        say.waitUntilExit()
        let (voice, rate) = try samples(speech)
        let url = scratch.url.appending(path: "rush.wav")
        let writer = try WAVWriter(url: url, sampleRate: Int(rate), channels: 2, encoding: .int24, description: "")
        let buffer = AVAudioPCMBuffer(pcmFormat: .float(sampleRate: rate, channels: 2), frameCapacity: AVAudioFrameCount(voice[0].count))!
        buffer.frameLength = buffer.frameCapacity
        for i in 0..<voice[0].count {
            buffer.floatChannelData![0][i] = 0.1 * Float(sin(2 * .pi * 1000 * Double(i) / rate))
            buffer.floatChannelData![1][i] = voice[0][i]
        }
        try writer.write(buffer)
        try writer.close()

        func transcribe(_ channel: Int) async throws -> [TranscriptWord] {
            var words: [TranscriptWord] = []
            for try await update in Transcriber.transcribe(url, channel: channel, language: "en_US") {
                if case .words(let found) = update { words += found }
            }
            return words
        }
        let words: [TranscriptWord]
        do { words = try await transcribe(1) } catch TranscriptionError.notDownloaded {
            // English isn't on this Mac: nothing to check.
            return
        }
        let text = words.map(\.text).joined(separator: " ").lowercased()
        #expect(text.contains("take") && text.contains("night"), "\(text)")
        #expect(words.allSatisfy { $0.start <= $0.end && $0.end <= Double(voice[0].count) / rate + 0.5 })
        #expect(zip(words, words.dropFirst()).allSatisfy { $0.start <= $1.start })
        // The pause is where it is in the sound, not in a word.
        let three = try #require(words.firstIndex { $0.text.lowercased().hasPrefix("three") }, "\(words)")
        try #require(three + 1 < words.count)
        #expect(words[three + 1].start - words[three].end > 1.5, "\(words)")
        #expect(try await transcribe(0).isEmpty)
        await #expect(throws: TranscriptionError.noChannel(2)) { try await transcribe(2) }
    }
}

@Suite struct DatabaseTranscriptionTests {
    private func word(_ text: String, _ start: Double, _ end: Double) -> TranscriptWord { TranscriptWord(text: text, start: start, end: end) }

    /// A library with one database, "Sounds", of these files.
    private func library(_ scratch: borrowing Scratch) async throws -> (store: LibraryStore, files: [String: PendingTranscription]) {
        let store = try LibraryStore(location: scratch.url.appending(path: "Library.sqlite"))
        let id = try store.addDatabase(name: "Test", root: scratch.url.appending(path: "Sounds").path)
        try await Indexer.scan(store.databases()[0], in: store) { _, _ in }
        let files = try store.filesToTranscribe(in: id)
        return (store, Dictionary(uniqueKeysWithValues: files.map { ($0.url.deletingPathExtension().lastPathComponent, $0) }))
    }

    @MainActor private func wait(_ tries: Int = 200, at location: SourceLocation = #_sourceLocation, until condition: () -> Bool) async throws {
        for _ in 0..<tries where !condition() { try await Task.sleep(for: .milliseconds(25)) }
        try #require(condition(), sourceLocation: location)
    }

    @Test func wordsAreKeptAsTheyAre() {
        let words = [word("L'Œuvre,", 0.123, 0.5), word("été", 3600.001, 3601), word("", 3602, 3602)]
        #expect(TranscriptWord.words(from: TranscriptWord.data(words)) == words)
        #expect(TranscriptWord.words(from: TranscriptWord.data([])).isEmpty && TranscriptWord.words(from: Data([9, 0, 0, 0, 1])).isEmpty)
    }

    @Test func placesGoToTheLastWord() {
        let words = [word("Moteur", 0, 1), word("ça", 1, 2), word("tourne.", 2, 3), word("Ça", 4, 5), word("tournera", 5, 6)]
        #expect(TranscriptSearch.places(of: "ca tourn", in: words) == [1...2, 3...4])
        #expect(TranscriptSearch.places(of: "MOTEUR", in: words) == [0...0])
        #expect(TranscriptSearch.places(of: " ?", in: words).isEmpty)
    }

    @Test func passagesAreJoined() {
        #expect(SpeechDetector.join([10..<11.5, 3..<4.5, 30..<31.5], duration: 32) == [1..<13.5, 28..<32])
        #expect(SpeechDetector.join([], duration: 5).isEmpty)
    }

    /// "Mixdowns only": never past the first two tracks, and without the ISO that follows a mix on one track.
    @Test func mixdownsComeFirst() {
        let mixdowns = TranscribedTracks.mixdowns
        #expect(mixdowns.channels(of: 8, names: [:]) == [0, 1] && mixdowns.channels(of: 1, names: [:]) == [0])
        #expect(mixdowns.channels(of: 4, names: [0: "Mix L", 1: "Mix R", 2: "Boom"]) == [0, 1])
        #expect(mixdowns.channels(of: 4, names: [0: "MixL", 1: "MixR", 2: "Boom"]) == [0, 1])
        #expect(mixdowns.channels(of: 4, names: [0: "MIX", 1: "Boom", 2: "Lav"]) == [0])
        #expect(mixdowns.channels(of: 4, names: [0: "Boom", 1: "Lav", 2: "MixL"]) == [0, 1])
        #expect(TranscribedTracks.all.channels(of: 3, names: [0: "MIX"]) == [0, 1, 2])
    }

    /// The bar follows the tracks that are listened to.
    @Test func mixdownsWeighLess() async throws {
        let scratch = try Scratch()
        _ = try scratch.tone("Sounds/mono.wav", frequencies: [440], seconds: 1)
        _ = try scratch.tone("Sounds/poly.wav", frequencies: [440, 440, 440, 440], seconds: 1)
        let (store, _) = try await library(scratch)
        let database = try store.databases()[0].id
        #expect(try store.filesToTranscribe(in: database).map(\.weight) == [44, 11])
        #expect(try store.filesToTranscribe(in: database, tracks: .mixdowns).map(\.weight) == [22, 11])
        #expect(try store.transcriptionWeight(in: database, tracks: .mixdowns) == 33)
    }

    /// The words are found on any track, in a row, in the folder chosen, until the file changes.
    @Test func searchesWhatIsSaid() async throws {
        let scratch = try Scratch()
        for name in ["a", "b", "Day 2/c"] { _ = try scratch.tone("Sounds/\(name).wav", frequencies: [440, 440], seconds: 0.1) }
        let (store, files) = try await library(scratch)
        let a = try #require(files["a"]), b = try #require(files["b"]), c = try #require(files["c"])
        let database = try store.databases()[0].id
        try store.saveTranscripts([1: [word("L'été", 0, 0.5), word("dernier,", 0.5, 1)]], language: "fr_FR", of: a)
        try store.saveTranscripts([:], language: "fr_FR", of: b)
        try store.saveTranscripts([0: [word("dernier", 0, 0.5), word("été", 0.5, 1)]], language: "fr_FR", of: c)
        func find(_ text: String, in scope: LibraryScope = .all, name: String = "") async throws -> [Int64] {
            try await store.search(name, transcript: text, in: scope, sort: .name, ascending: true)
        }
        #expect(try store.filesToTranscribe(in: database).isEmpty)
        #expect(try await find("dernier") == [a.id, c.id])
        #expect(try await find("ete dern") == [a.id])
        #expect(try await find("dernier l").isEmpty)
        #expect(try await find("dernier", in: .folder(database: database, path: "Day 2")) == [c.id])
        #expect(try await find("dernier", name: "a") == [a.id])
        #expect(try await store.categoryMatches(SearchQuery(""), transcript: "dernier", in: nil).uncategorized == 2)
        #expect(try store.transcripts(of: a.id, matching: "été").keys.sorted() == [1] && store.transcripts(of: b.id, matching: "été").isEmpty)
        // For the soloed channel too, only in that language.
        func transcript(_ channel: Int, _ language: String) throws -> Transcript? {
            try store.transcript(for: TranscriptRequest(source: TranscriptSource(url: a.url, channel: channel, fileID: a.id), language: language))
        }
        #expect(try transcript(1, "fr_FR")?.words.map(\.text) == ["L'été", "dernier,"])
        #expect(try transcript(0, "fr_FR") == nil && transcript(1, "en_US") == nil)

        // Changed on disk: at once for the channel, with the next scan for the search.
        _ = try scratch.tone("Sounds/a.wav", frequencies: [440, 440], seconds: 0.2)
        #expect(try transcript(1, "fr_FR") == nil)
        try await Indexer.scan(store.databases()[0], in: store) { _, _ in }
        #expect(try await find("dernier") == [c.id])
        #expect(try store.filesToTranscribe(in: database).map(\.id) == [a.id])
        // What was read before the change isn't kept.
        try store.saveTranscripts([0: [word("dernier", 0, 1)]], language: "fr_FR", of: a)
        #expect(try await find("dernier") == [c.id])
        // Nothing is left in the index of what is removed.
        try await store.removeTranscripts(in: database)
        #expect(try await find("dernier").isEmpty && store.filesToTranscribe(in: database).count == 3)
        try store.saveTranscripts([0: [word("dernier", 0, 1)]], language: "fr_FR", of: b)
        try await store.removeDatabase(database)
        #expect(try await find("dernier").isEmpty)
    }

    /// What is done when it's stopped isn't done again; what fails is told, and tried again the next time.
    @MainActor @Test func goesOnFromWhereItWasStopped() async throws {
        let scratch = try Scratch()
        for index in 0..<8 { _ = try scratch.tone("Sounds/\(index).wav", frequencies: [440], seconds: 0.1) }
        let (store, _) = try await library(scratch)
        let database = try store.databases()[0]
        let heard = Mutex<[String]>([]), holds = Mutex(true), fails = Mutex(true)
        let transcription = DatabaseTranscription(store: store) { file, language, progress in
            let name = file.url.deletingPathExtension().lastPathComponent
            heard.withLock { $0.append(name) }
            progress(0.5)
            // Four at once: the last four wait.
            while holds.withLock({ $0 }), heard.withLock({ $0.count }) > 4 { try await Task.sleep(for: .milliseconds(5)) }
            if name == "7", fails.withLock({ $0 }) { throw TranscriptionError.unavailable }
            return [0: [TranscriptWord(text: "mot\(name)", start: 0, end: 0.1)]]
        }
        var finished: [Int] = []
        transcription.finished = { finished.append($1) }
        transcription.start(database, language: "fr_FR")
        #expect(transcription.progress[database.id] == 0)
        try await wait { heard.withLock { $0.count } >= 8 || ((try? store.filesToTranscribe(in: database.id).count) ?? 8) <= 4 && transcription.progress[database.id] ?? 0 > 0.3 }
        await transcription.stop(database.id)
        #expect(transcription.progress.isEmpty && finished.isEmpty)
        let left = try store.filesToTranscribe(in: database.id).count
        #expect((1..<8).contains(left))

        holds.withLock { $0 = false }
        heard.withLock { $0 = [] }
        transcription.start(database, language: "fr_FR")
        try await wait { !finished.isEmpty && transcription.progress.isEmpty }
        #expect(heard.withLock { $0.count } == left)
        #expect(finished == [1])
        #expect(try store.filesToTranscribe(in: database.id).map(\.url.lastPathComponent) == ["7.wav"])
        fails.withLock { $0 = false }
        transcription.start(database, language: "fr_FR")
        try await wait { finished.count == 2 }
        #expect(finished == [1, 0])
        #expect(try await store.search("", transcript: "mot7", in: .all, sort: .name, ascending: true).count == 1)
    }

    /// A file says itself that its last channel is done: it only counts once, so that the bar isn't full before the end.
    @MainActor @Test func barIsFullAtTheEndOnly() async throws {
        let scratch = try Scratch()
        for index in 0..<4 { _ = try scratch.tone("Sounds/\(index).wav", frequencies: [440], seconds: 0.1) }
        let (store, _) = try await library(scratch)
        let database = try store.databases()[0]
        let holds = Mutex(true)
        let transcription = DatabaseTranscription(store: store) { file, _, progress in
            progress(0.5)
            while file.url.lastPathComponent > "1.wav", holds.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(5)) }
            progress(1)
            return [:]
        }
        var isFinished = false
        transcription.finished = { _, _ in isFinished = true }
        transcription.start(database, language: "fr_FR")
        try await wait { (try? store.filesToTranscribe(in: database.id).count) == 2 }
        // Two done, two halfway.
        try await Task.sleep(for: .milliseconds(700))
        #expect(abs((transcription.progress[database.id] ?? 0) - 0.75) < 0.01)
        holds.withLock { $0 = false }
        try await wait { isFinished }
    }

    /// In a small window, the search field has the same width whatever the database chosen, and the number of its sounds.
    @MainActor @Test func searchFieldKeepsItsWidth() async throws {
        let scratch = try Scratch()
        for index in 0..<12 { _ = try scratch.tone("Sounds/\(index).wav", frequencies: [440], seconds: 0.1) }
        _ = try scratch.tone("Other/a.wav", frequencies: [440], seconds: 0.1)
        let (store, _) = try await library(scratch)
        let done = try store.databases()[0].id
        try store.setTranscription(.done, of: done)
        let other = try store.addDatabase(name: "Other", root: scratch.url.appending(path: "Other").path)
        try await Indexer.scan(#require(store.databases().first { $0.id == other }), in: store) { _, _ in }
        let model = try AppModel(store: store)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: 60), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: FileListBar(model: model).frame(width: 540))
        window.orderBack(nil)
        defer { window.close() }
        func find(_ view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.placeholderString?.hasPrefix("Search names") == true { return field }
            return view.subviews.lazy.compactMap(find).first
        }
        var frames: [NSRect] = []
        for (scope, bar, count) in [(.database(done), .searchable, 12), (.database(other), .ready, 1), (.all, .searchable, 13)] as [(LibraryScope, TranscriptBar, Int)] {
            model.scope = scope
            try await wait { model.transcriptBar == bar && model.results.count == count }
            try await Task.sleep(for: .milliseconds(200))
            let field = try #require(window.contentView.flatMap(find))
            frames.append(field.convert(field.bounds, to: nil))
        }
        #expect(Set(frames.map(\.width)).count == 1 && Set(frames.map(\.minX)).count == 1, "\(frames)")
        // Several selected: said shorter when there isn't the room.
        model.scope = .database(done)
        try await wait { model.results.count == 12 }
        model.select(model.results, showing: try store.files([model.results[0]]).first)
        model.player.stop()
        try await Task.sleep(for: .milliseconds(200))
        #expect(window.contentView.flatMap(find)?.frame.width == frames[0].width)
    }

    /// The list, the playhead and the waveform follow "Search transcript"; its field and its text stay out of the way elsewhere.
    @MainActor @Test func selectsWhereItIsSaid() async throws {
        let scratch = try Scratch()
        for name in ["a", "b"] { _ = try scratch.tone("Sounds/\(name).wav", frequencies: [440, 440], seconds: 2, level: 0.25) }
        let (store, files) = try await library(scratch)
        let database = try store.databases()[0].id
        try store.saveTranscripts([0: [word("Moteur", 1, 1.4)], 1: [word("moteur", 0.5, 0.8), word("demandé", 0.8, 1), word("moteur", 1.5, 1.8)]],
                                  language: "fr_FR", of: #require(files["a"]))
        try store.saveTranscripts([:], language: "fr_FR", of: #require(files["b"]))
        let model = try AppModel(store: store)
        try await wait { model.results.count == 2 }
        #expect(model.transcriptBar == .unavailable)
        model.scope = .database(database)
        #expect(model.transcriptBar == .ready)
        // Typed for another database: nothing is hidden here.
        model.transcriptText = "moteur"
        try await Task.sleep(for: .milliseconds(300))
        #expect(model.results.count == 2 && model.activeTranscriptText.isEmpty)

        try store.setTranscription(.done, of: database)
        let done = try AppModel(store: store)
        done.scope = .database(database)
        #expect(done.transcriptBar == .searchable)
        try await wait { done.results.count == 2 }
        let a = try #require(store.files([files["a"]!.id]).first), b = try #require(store.files([files["b"]!.id]).first)
        // As it's heard at once, or not, in the user's settings: nothing plays here. With "Skip silence at the start", it would only play a moment later.
        func select(_ file: SoundFile) { done.select([file.id], showing: file, autoplay: false) }
        select(a)
        #expect(done.cursor == 0 && done.foundPassages.isEmpty)
        done.transcriptText = "moteur"
        try await wait { done.results == [a.id] }
        // The sound shown follows, then each one selected: at the first place on any track, or else at the start.
        #expect(done.cursor == 24000)
        select(b)
        #expect(done.cursor == 0 && done.foundPassages.isEmpty)
        select(a)
        #expect(done.cursor == 24000)
        #expect(done.foundPassages == [0: Portions([48000..<67200]), 1: Portions([24000..<38400, 72000..<86400])])
        done.placePlayhead(at: 10)
        done.goToFirstPassage()
        done.player.stop()
        #expect(done.cursor == 24000)
        // ⌃→ and ⌃←, on every track, around the ends, and from wherever the playhead is.
        for place in [48000, 72000, 24000] { #expect(done.stepOccurrence(forward: true) && done.cursor == place) }
        for place in [72000, 48000] { #expect(done.stepOccurrence(forward: false) && done.cursor == place) }
        done.placePlayhead(at: 50000)
        #expect(done.stepOccurrence(forward: false) && done.cursor == 48000)
        try await wait { done.waveform != nil }
        #expect(done.shownPassages == done.foundPassages)
        done.settings.format = .mono
        try await wait { done.waveform?.channels.count == 1 }
        #expect(done.shownPassages == [0: Portions([24000..<38400, 48000..<67200, 72000..<86400])])
        done.transcriptText = ""
        try await wait { done.results.count == 2 }
        #expect(done.foundPassages.isEmpty)
        done.player.stop()
    }

    /// ⌃→ and ⌃← from the field above the list, then from the waveform, which gets the keyboard; nothing is left to beep.
    @available(macOS 26, *)
    @MainActor @Test func keysGoThroughTheDatabaseSearch() async throws {
        let scratch = try Scratch()
        for name in ["a", "b"] { _ = try scratch.tone("Sounds/\(name).wav", frequencies: [440, 440], seconds: 2, level: 0) }
        let (store, files) = try await library(scratch)
        let a = try #require(files["a"]), database = try store.databases()[0].id
        try store.saveTranscripts([0: [word("Moteur", 0.5, 0.8)], 1: [word("moteur", 1, 1.4)]], language: "fr_FR", of: a)
        try store.setTranscription(.done, of: database)
        let model = try AppModel(store: store)
        model.scope = .database(database)
        let window = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ContentView(model: model))
        window.orderBack(nil)
        defer { window.close() }
        try await wait { model.window.fileTable?.numberOfRows == 2 }
        model.select([a.id], showing: try store.files([a.id]).first, autoplay: false)
        model.transcriptText = "moteur"
        try await wait { model.results == [a.id] && model.cursor == 24000 && model.waveform != nil }
        func find(_ view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.isEditable, field.stringValue == "moteur" { return field }
            return view.subviews.lazy.compactMap(find).first
        }
        func press(_ key: String, _ code: UInt16) async throws {
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.function, .numericPad, .control], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                      context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code))
            NSApp.postEvent(event, atStart: false)
            try await Task.sleep(for: .milliseconds(300))
        }
        try await wait { window.contentView.flatMap(find) != nil }
        window.makeFirstResponder(find(window.contentView!))
        try await wait { model.window.isSearchingDatabase }
        try await press("\u{F703}", 124)
        #expect(model.cursor == 48000 && window.firstResponder === model.window.waveform && !model.window.isSearchingDatabase)
        try await press("\u{F702}", 123)
        #expect(model.cursor == 24000)
        // From the list too, where it was clicked.
        window.makeFirstResponder(model.window.fileTable)
        try await press("\u{F702}", 123)
        #expect(model.cursor == 48000)
        // The search of the sound shown has no words without a solo: the keys stay with the other one.
        model.searchTranscript("rien")
        #expect(model.stepOccurrence(forward: true) && model.cursor == 24000)
        // Without any search, the keys are for something else.
        model.searchTranscript("")
        model.transcriptText = ""
        #expect(!model.stepOccurrence(forward: true))
        model.player.stop()
    }

    /// Only the places of the search used last are colored, and the list's again with each sound.
    @MainActor @Test func colorsOneSearchAtATime() async throws {
        let scratch = try Scratch()
        for name in ["a", "b"] { _ = try scratch.tone("Sounds/\(name).wav", frequencies: [440, 440], seconds: 2, level: 0) }
        let (store, files) = try await library(scratch)
        let words = [word("Moteur", 0.5, 0.8), word("ça", 1, 1.2), word("tourne", 1.2, 1.5)]
        for file in files.values { try store.saveTranscripts([0: [words[0]], 1: words], language: "fr_FR", of: file) }
        try store.setTranscription(.done, of: store.databases()[0].id)
        let model = try AppModel(store: store)
        model.scope = .database(try store.databases()[0].id)
        func select(_ name: String) throws {
            let id = try #require(files[name]).id
            model.select([id], showing: try store.files([id]).first)
            model.player.stop()
        }
        func solo() { model.transcription.show(TranscriptSource(url: model.file!.url, channel: 1, fileID: model.file!.id), language: "fr_FR") }
        try await wait { model.results.count == 2 }
        try select("a")
        model.transcriptText = "moteur"
        try await wait { !model.foundPassages.isEmpty && model.waveform != nil }
        let motors = [0: Portions([24000..<38400]), 1: Portions([24000..<38400])]
        #expect(model.shownPassages == motors)
        model.soloChannels = [1]
        solo()
        #expect(model.shownPassages == motors)
        model.searchTranscript("ca tourne")
        #expect(model.shownPassages == [1: Portions([48000..<72000])] && model.cursor == 48000)
        // Even when nothing is found, and the keys don't go elsewhere.
        model.searchTranscript("ca tourne pas")
        #expect(model.shownPassages.isEmpty && model.stepOccurrence(forward: true) && model.cursor == 48000)
        // Emptied, the list's comes back.
        model.searchTranscript("")
        #expect(model.shownPassages == motors)
        // Another sound: the text stays, the list's search comes first, until the other one is gone through.
        model.searchTranscript("ca")
        try select("b")
        try await wait { model.waveform != nil }
        model.soloChannels = [1]
        solo()
        #expect(model.transcription.search.text == "ca" && model.shownPassages == motors && model.cursor == 24000)
        model.stepTranscriptSearch(forward: true)
        #expect(model.shownPassages == [1: Portions([48000..<57600])])
        // Without any text in the list's, that of the sound shown is colored in each sound.
        model.transcriptText = ""
        try await wait { model.foundPassages.isEmpty }
        #expect(model.shownPassages == [1: Portions([48000..<57600])])
        // Not without its channel.
        model.transcription.show(nil, language: "fr_FR")
        #expect(model.shownPassages.isEmpty)
        model.player.stop()
    }

    /// With macOS's own classifier and recognizer: speech on one track of a sound, none in the other sound, and the button until the search.
    @available(macOS 26, *)
    @MainActor @Test func transcribesADatabase() async throws {
        guard await TranscriptionModule.languages().installed.contains("en_US") else { return }
        let scratch = try Scratch()
        let speech = scratch.url.appending(path: "speech.wav")
        let say = Process()
        say.executableURL = URL(filePath: "/usr/bin/say")
        say.arguments = ["-o", speech.path(percentEncoded: false), "--file-format=WAVE", "--data-format=LEF32@48000",
                         "[[slnc 12000]] Where were you last night? [[slnc 14000]] Nobody came to the station."]
        try say.run()
        say.waitUntilExit()
        let (voice, rate) = try samples(speech)
        _ = try scratch.tone("Sounds/tone.wav", frequencies: [440], seconds: 1)
        let writer = try WAVWriter(url: scratch.url.appending(path: "Sounds/rush.wav"), sampleRate: Int(rate), channels: 2, encoding: .int24, description: "")
        let buffer = AVAudioPCMBuffer(pcmFormat: .float(sampleRate: rate, channels: 2), frameCapacity: AVAudioFrameCount(voice[0].count))!
        buffer.frameLength = buffer.frameCapacity
        for i in 0..<voice[0].count {
            buffer.floatChannelData![0][i] = 0
            buffer.floatChannelData![1][i] = voice[0][i]
        }
        try writer.write(buffer)
        try writer.close()
        let detected = try SpeechDetector.detect(in: scratch.url.appending(path: "Sounds/rush.wav"))
        #expect(detected.silentChannels == [0] && detected.passages.count == 2, "\(detected)")
        #expect(try SpeechDetector.detect(in: scratch.url.appending(path: "Sounds/tone.wav")).passages.isEmpty)
        // Only the channels asked for, under their own numbers.
        let second = try SpeechDetector.detect(in: scratch.url.appending(path: "Sounds/rush.wav"), channels: [1])
        #expect(second.silentChannels.isEmpty && second.passages == detected.passages, "\(second)")
        #expect(try SpeechDetector.detect(in: scratch.url.appending(path: "Sounds/rush.wav"), channels: [0]) == .init(silentChannels: [0]))

        // A recorder's file with the voice on its ISO only, then on its mix too.
        func rushes(_ name: String, voiceOn voiced: Set<Int>, tracks: TranscribedTracks) async throws -> [Int] {
            let url = scratch.url.appending(path: name)
            let writer = try WAVWriter(url: url, sampleRate: Int(rate), channels: 3, encoding: .int24,
                                       description: "sTAKE=01\r\nsTRK1=MIX\r\nsTRK2=Boom\r\nsTRK3=Lav\r\n")
            let buffer = AVAudioPCMBuffer(pcmFormat: .float(sampleRate: rate, channels: 3), frameCapacity: AVAudioFrameCount(voice[0].count))!
            buffer.frameLength = buffer.frameCapacity
            for channel in 0..<3 { for i in 0..<voice[0].count { buffer.floatChannelData![channel][i] = voiced.contains(channel) ? voice[0][i] : 0 } }
            try writer.write(buffer)
            try writer.close()
            let file = PendingTranscription(id: 1, path: url.path(percentEncoded: false), channels: 3, language: nil, size: 0, modified: 0, tracks: tracks, weight: 1)
            return try await DatabaseTranscription.words(of: file, language: "en_US") { _ in }.keys.sorted()
        }
        #expect(try await rushes("iso.wav", voiceOn: [1], tracks: .mixdowns).isEmpty)
        #expect(try await rushes("mix.wav", voiceOn: [0, 1], tracks: .mixdowns) == [0])
        #expect(try await rushes("all.wav", voiceOn: [0, 1], tracks: .all) == [0, 1])

        let (store, files) = try await library(scratch)
        let rush = try #require(files["rush"])
        for file in files.values { try store.setTranscriptLanguage("en_US", of: file.id) }
        let model = try AppModel(store: store)
        let putBack = useMacOSRecognizer(in: model)
        defer { putBack() }
        let database = try store.databases()[0].id
        model.scope = .database(database)
        model.toggleTranscription()
        // Nothing starts before it's confirmed.
        try await wait { model.isConfirmingTranscription }
        #expect(model.transcriptBar == .ready)
        model.confirmTranscription(try #require(model.transcriptionRequest))
        try await wait { model.transcriptBar == .transcribing }
        #expect(try store.databases()[0].transcription == .started)
        try await wait(1200) { model.transcriptBar == .searchable }
        model.transcriptText = "the station"
        try await wait { model.results == [rush.id] }
        let words = try #require(store.transcripts(of: rush.id, matching: "last night")[1])
        // Where it's said, in spite of what was skipped before.
        let station = try #require(words.first { $0.text.lowercased().hasPrefix("station") })
        let onset = try #require(voice[0].indices.last { abs(voice[0][$0]) > 0.02 })
        #expect(abs(station.end - Double(onset) / rate) < 0.5, "\(words)")
        let first = try #require(words.first)
        let start = try #require(voice[0].firstIndex { abs($0) > 0.02 })
        #expect(abs(first.start - Double(start) / rate) < 0.5, "\(words)")
    }
}

@Suite struct SpeechEnvelopeTests {
    /// Room tone, then sound from 1 to 1.5 s and from 3 to 3.3 s, at 1 kHz.
    private func envelope() -> SpeechEnvelope {
        let envelope = SpeechEnvelope(sampleRate: 1000)
        let samples = (0..<4000).map { i -> Float in
            let isSound = (1000..<1500).contains(i) || (3000..<3300).contains(i)
            return (isSound ? 0.5 : 0.002) * (i.isMultiple(of: 2) ? 1 : -1)
        }
        samples.withUnsafeBufferPointer { envelope.append($0.baseAddress!, count: $0.count) }
        return envelope
    }

    @Test func bringsWordsBackToTheirSound() {
        // As the recognizer gives them: "mon" takes in the silence after it, "bien" the one before.
        let words = envelope().refine([TranscriptWord(text: "mon", start: 0.9, end: 2.5), TranscriptWord(text: "bien", start: 2.5, end: 3.4)])
        #expect(abs(words[0].start - 0.99) < 0.02 && abs(words[0].end - 1.51) < 0.02)
        #expect(abs(words[1].start - 2.99) < 0.02 && abs(words[1].end - 3.31) < 0.02)
        // The pause between them is seen: two phrases.
        #expect(TranscriptPhrase.group(words).count == 2)
    }

    @Test func keepsWordsWithoutSound() {
        let word = TranscriptWord(text: "chut", start: 2, end: 2.5)
        #expect(envelope().refine([word]) == [word])
    }
}

@MainActor @Suite struct KeyBindingsTests {
    private func key(_ characters: String, code: UInt16, flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                         characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
    }

    private func menu() -> NSMenu {
        let menu = NSMenu()
        let edit = NSMenu()
        menu.addItem(withTitle: "Edit", action: nil, keyEquivalent: "").submenu = edit
        edit.addItem(withTitle: "Search", action: nil, keyEquivalent: "f")
        edit.addItem(withTitle: "Select All", action: nil, keyEquivalent: "a")
        edit.addItem(withTitle: "Copy", action: nil, keyEquivalent: "c")
        edit.addItem(withTitle: "Tab Left", action: nil, keyEquivalent: "\u{F702}").keyEquivalentModifierMask = [.control, .option]
        return menu
    }

    @Test func standardShortcuts() {
        let keys = KeyBindings(defaults: nil)
        #expect(keys.actions(for: key("s", code: 1)) == [.spot])
        #expect(keys.actions(for: key("s", code: 1, flags: .command)) == [])
        // Wherever the layout has the letter: A is on the Q key in AZERTY.
        #expect(keys.actions(for: key("a", code: 12, flags: .command)) == [.selectAll])
        #expect(keys.actions(for: key("a", code: 0, flags: .command)) == [.selectAll])
        #expect(keys.actions(for: key("Z", code: 13, flags: [.command, .shift])) == [.redoLineEdit])
        #expect(keys.actions(for: key("\u{F703}", code: 124, flags: [.function, .numericPad])) == [.tapeForward])
        #expect(keys.actions(for: key("\u{F703}", code: 124, flags: [.function, .numericPad, .control])) == [.nextOccurrence])
        #expect(keys.actions(for: key("\u{F700}", code: 126, flags: [.shift, .function])) == [.soloPrevious])
        #expect(keys.actions(for: key("\u{F700}", code: 126, flags: [.function])) == [])
        // The keypad's Enter, forward delete, and Shift where it never mattered.
        #expect(keys.actions(for: key("\u{3}", code: 76)) == [.playFromStart])
        #expect(keys.actions(for: key("\u{F728}", code: 117)) == [.deletePoints])
        #expect(keys.actions(for: key("R", code: 15, flags: .shift)) == [.zoomOut])
        #expect(keys.actions(for: key("S", code: 1, flags: .shift)) == [.soloUnderMouse])
        #expect(keys.actions(for: key("\u{F703}", code: 124, flags: .shift)) == [.jumpForward])
    }

    @Test func standardShortcutsDontConflict() {
        let keys = KeyBindings(defaults: nil)
        for action in KeyAction.allCases { #expect(keys.conflict(of: action.standard, for: action, in: NSApp?.mainMenu) == nil, "\(action)") }
        #expect(Set(KeyActionGroup.allCases.flatMap(\.actions)) == Set(KeyAction.allCases))
        #expect(KeyActionGroup.allCases.flatMap(\.actions).count == KeyAction.allCases.count)
    }

    @Test func titleHasModifiersInMenuOrder() {
        let shortcut = KeyShortcut(keyCode: 96, modifiers: [.command, .option, .shift, .control], key: "F5")
        #expect(shortcut.title == "⌃⌥⇧⌘F5")
        #expect(shortcut.matches(key("\u{F708}", code: 96, flags: [.command, .option, .shift, .control, .function])))
    }

    @Test func warnsAboutConflicts() {
        let keys = KeyBindings(defaults: nil), menu = menu()
        func conflict(_ shortcut: KeyShortcut, _ action: KeyAction = .spot) -> KeyConflict? { keys.conflict(of: shortcut, for: action, in: menu) }
        #expect(conflict(.named("Space")) == .used(by: [.play]))
        // Recorded on the key itself.
        #expect(conflict(KeyShortcut(keyCode: 15, key: "R")) == .used(by: [.zoomOut]))
        #expect(conflict(.letter("F", .command)) == .used(by: [.search]))
        #expect(conflict(.named("→")) == .used(by: [.tapeForward]))
        #expect(conflict(.named("↑", .control)) == .used(by: [.maximizeWaveform]))
        #expect(conflict(.named("←"), .previousOccurrence) == .used(by: [.tapeBackward]))
        #expect(conflict(.named("←", .control)) == .used(by: [.previousOccurrence]))
        #expect(conflict(.named("←"), .tapeForward) == .used(by: [.tapeBackward]))
        // Never given: the list's keys, and the menus' shortcuts.
        for reserved: KeyShortcut in [.named("↓"), .named("⇥"), .named("⇟", .shift), .letter("C", .command), .letter("A", .command), .named("←", [.control, .option])] {
            guard case .reserved = conflict(reserved) else { Issue.record("\(reserved.title) isn't reserved"); continue }
        }
        // But ⌘A can come back.
        #expect(conflict(.letter("A", .command), .selectAll) == nil)
        for free: KeyShortcut in [.letter("F", [.command, .shift]), .letter("R", .shift), .named("↓", .option), .named("F5"), .named("←", .option), .letter("S")] {
            #expect(conflict(free) == nil, "\(free.title)")
        }
    }

    @Test func replacingLeavesTheOtherWithout() {
        let keys = KeyBindings(defaults: nil)
        let recorder = KeyRecorder(keys: keys)
        recorder.propose(.letter("R"), for: .spot)
        #expect(recorder.problem?.conflict == .used(by: [.zoomOut]) && keys[.spot]?.title == "S" && keys[.zoomOut]?.title == "R")
        recorder.cancel()
        #expect(recorder.problem == nil && !keys.hasCustom)
        recorder.propose(.letter("R"), for: .spot)
        recorder.replace()
        #expect(keys[.spot]?.title == "R" && keys[.zoomOut] == nil && recorder.problem == nil)
        #expect(keys.actions(for: key("r", code: 15)) == [.spot])
        #expect(keys.hint("Zoom Out", .zoomOut) == "Zoom Out" && keys.hint("Spot", .spot) == "Spot (R)")
        // Its own shortcut is taken now: asked again.
        recorder.propose(KeyAction.zoomOut.standard, for: .zoomOut)
        #expect(recorder.problem?.conflict == .used(by: [.spot]))
        recorder.cancel()
        // ⇧R is for something else: no longer like R.
        keys.resetAll()
        keys.set(.letter("R", .shift), for: .spot)
        #expect(keys.actions(for: key("R", code: 15, flags: .shift)) == [.spot] && keys.actions(for: key("r", code: 15)) == [.zoomOut])
        // Back to the standard one, recorded: no longer the user's.
        keys.set(KeyShortcut(keyCode: 1, key: "S"), for: .spot)
        #expect(!keys.hasCustom)
    }

    @Test func recordsTheNextKey() {
        let keys = KeyBindings(defaults: nil)
        let recorder = KeyRecorder(keys: keys)
        recorder.toggle(.zoomIn)
        recorder.toggle(.search)
        #expect(recorder.recording == .search)
        recorder.record(key("\u{1B}", code: 53))
        #expect(recorder.recording == nil && !keys.hasCustom)
        recorder.toggle(.search)
        recorder.record(key("\u{F708}", code: 96, flags: .function))
        #expect(recorder.recording == nil && keys[.search]?.title == "F5")
        recorder.remove(.search)
        #expect(keys[.search] == nil && keys.isCustom(.search))
        recorder.resetAll()
        #expect(keys[.search]?.title == "⌘F")
    }

    @Test func survivesSaving() throws {
        let name = "SoundiverTests-\(UUID().uuidString)", defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        // As it was saved by the versions where only the spot shortcut could be chosen.
        defaults.set(Data(#"{"modifiers":524288,"keyCode":2,"key":"D"}"#.utf8), forKey: "spotShortcut")
        let keys = KeyBindings(defaults: defaults)
        #expect(keys[.spot] == KeyShortcut(keyCode: 2, modifiers: .option, key: "D"))
        keys.set(.letter("T"), for: .play)
        let again = KeyBindings(defaults: defaults)
        #expect(again[.spot]?.title == "⌥D" && again[.play]?.title == "T" && again[.zoomIn] == nil && again[.zoomOut]?.title == "R")
        again.resetAll()
        #expect(!KeyBindings(defaults: defaults).hasCustom)
    }

    /// Saved before ⇧→ was a standard shortcut: it stays the user's.
    @Test func savedShortcutsComeBeforeNewStandardOnes() throws {
        let name = "SoundiverTests-\(UUID().uuidString)", defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(Data(#"{"zoomIn":{"modifiers":131072,"keyCode":124,"key":"→"}}"#.utf8), forKey: "keyShortcuts")
        let keys = KeyBindings(defaults: defaults)
        #expect(keys[.zoomIn]?.title == "⇧→" && keys[.jumpForward] == nil && keys[.jumpBackward]?.title == "⇧←")
    }

    @Test func readsSecondsWithAPointOrAComma() throws {
        let french = SecondsFormat(locale: Locale(identifier: "fr_BE"))
        #expect(french.format(0.5) == "0,5" && french.format(1200) == "1200")
        #expect(try ["0,5", "0.5", " 10 "].map(french.parseStrategy.parse) == [0.5, 0.5, 10])
        #expect(throws: (any Error).self) { try french.parseStrategy.parse("abc") }
    }

    /// As a menu shortcut, a key alone would also work while typing.
    @Test func onlySafeShortcutsGoInTheMenus() {
        #expect(KeyShortcut.letter("F", .command).menuShortcut == KeyboardShortcut("f", modifiers: .command, localization: .custom))
        #expect(KeyShortcut.named("↑", .control).menuShortcut?.key == .upArrow)
        #expect(KeyShortcut.named("F5").menuShortcut != nil)
        #expect(KeyShortcut.letter("F").menuShortcut == nil && KeyShortcut.letter("F", .option).menuShortcut == nil)
        #expect(KeyShortcut(keyCode: 83, modifiers: .command, key: "1 (keypad)").menuShortcut == nil)
    }
}

@Suite struct UniverseTests {
    /// White noise, or noise smoothed into a rumble.
    private func noise(_ scratch: borrowing Scratch, _ name: String, seconds: Double = 2, level: Float = 0.2, smoothing: Float = 0, seed: UInt64) throws -> URL {
        let rate = 48000.0
        let file = scratch.url.appending(path: name)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let writer = try WAVWriter(url: file, sampleRate: Int(rate), channels: 1, encoding: .int24, description: "")
        let buffer = AVAudioPCMBuffer(pcmFormat: .float(sampleRate: rate, channels: 1), frameCapacity: AVAudioFrameCount(seconds * rate))!
        buffer.frameLength = buffer.frameCapacity
        var random = SeededRandom(seed: seed)
        var previous: Float = 0
        for i in 0..<Int(buffer.frameLength) {
            let white = Float.random(in: -1...1, using: &random)
            previous = previous * smoothing + white * (1 - smoothing)
            buffer.floatChannelData![0][i] = previous * level / max(1 - smoothing, 0.05)
        }
        try writer.write(buffer)
        try writer.close()
        return file
    }

    private func features(_ url: URL) throws -> [Float] {
        var analyzers: [Int: SpectralAnalyzer] = [:]
        return try #require(try SoundFeatures.analyze(url, thumbnail: try? Thumbnail(of: url), analyzers: &analyzers)).values
    }

    @Test func soundsThatSoundAlikeAreNeighbors() throws {
        let scratch = try Scratch()
        var set = FeatureSet()
        var id: Int64 = 1
        // Three families: tones around 440 Hz, hiss, rumble.
        for (index, frequency) in [420.0, 435, 440, 450, 460, 475].enumerated() {
            let url = try scratch.tone("tone\(index).wav", frequencies: [frequency], seconds: 1.5 + Double(index) * 0.1, level: 0.1 + Float(index) * 0.05)
            set.append(id: id, category: nil, values: try features(url)); id += 1
        }
        for index in 0..<6 {
            let url = try noise(scratch, "hiss\(index).wav", level: 0.1 + Float(index) * 0.04, seed: UInt64(index))
            set.append(id: id, category: nil, values: try features(url)); id += 1
        }
        for index in 0..<6 {
            let url = try noise(scratch, "rumble\(index).wav", level: 0.1 + Float(index) * 0.04, smoothing: 0.995, seed: UInt64(100 + index))
            set.append(id: id, category: nil, values: try features(url)); id += 1
        }
        let map = UniverseMap.build(set)
        #expect(map.count == 18)
        for (first, family) in [(Int64(1), 1...6), (7, 7...12), (13, 13...18)] {
            let nearest = map.nearest(to: first, count: 5).map(\.id)
            #expect(nearest.allSatisfy { family.contains(Int($0)) }, "nearest to \(first): \(nearest)")
        }
    }

    @Test func silenceHasNoFeatures() throws {
        let scratch = try Scratch()
        let url = try scratch.tone("silence.wav", frequencies: [440], level: 0)
        var analyzers: [Int: SpectralAnalyzer] = [:]
        #expect(try SoundFeatures.analyze(url, thumbnail: nil, analyzers: &analyzers) == nil)
    }

    @Test func longSoundsAreListenedToWhereTheyAreLoud() {
        var bins = [Int8](repeating: 0, count: Thumbnail.binCount * 2)
        for bin in [20, 21, 150] { bins[bin * 2] = -100; bins[bin * 2 + 1] = 100 }
        var data = withUnsafeBytes(of: Float(0.5).bitPattern.littleEndian) { Data($0) }
        data += bins.map { UInt8(bitPattern: $0) }
        let places = SoundFeatures.loudestPlaces(Thumbnail(data: data), count: 4)
        #expect(places.count == 4)
        #expect(places.contains { abs($0 - 20.5 / 200) < 0.001 })
        #expect(places.contains { abs($0 - 150.5 / 200) < 0.001 })
        // Not twice the same burst.
        #expect(!places.contains { abs($0 - 21.5 / 200) < 0.001 })
    }

    @Test func layoutKeepsGroupsApart() {
        var set = FeatureSet()
        var random = SeededRandom(seed: 7)
        let centers = (0..<3).map { group in (0..<SoundFeatures.count).map { _ in Float(group) * 3 + random.gaussian() } }
        for index in 0..<450 {
            let group = index % 3
            set.append(id: Int64(index + 1), category: Int64(group), values: centers[group].map { $0 + random.gaussian() * 0.3 })
        }
        let map = UniverseMap.build(set)
        func centroid(_ group: Int) -> SIMD2<Float> {
            let points = map.ids.indices.filter { map.categories[$0] == Int64(group) }.map { map.positions[$0] }
            return points.reduce(.zero, +) / Float(points.count)
        }
        let spread = map.ids.indices.map { simd_distance(map.positions[$0], centroid(Int(map.categories[$0]!))) }.reduce(0, +) / Float(map.count)
        for a in 0..<3 {
            for b in a + 1..<3 { #expect(simd_distance(centroid(a), centroid(b)) > spread * 3) }
        }
        // Same sounds, same universe.
        #expect(UniverseMap.build(set).positions == map.positions)
        // A sound added later goes with its own.
        var later = FeatureSet()
        later.append(id: 1000, category: 1, values: centers[1])
        let grown = map.adding(later)
        #expect(grown.count == map.count + 1)
        #expect(simd_distance(grown.positions[grown.index[1000]!], centroid(1)) < spread * 2)
    }

    @Test func featuresAreKeptUntilTheFileChanges() throws {
        let scratch = try Scratch()
        let store = try LibraryStore(location: scratch.url.appending(path: "Library.sqlite"))
        let database = try store.addDatabase(name: "Test", root: scratch.url.path(percentEncoded: false))
        let metadata = AudioMetadata(duration: 1, channels: 1, sampleRate: 48000, bitDepth: 24)
        try store.save([.init(path: "a.wav", size: 10, modified: 1, metadata: metadata), .init(path: "b.wav", size: 10, modified: 1, metadata: metadata)], in: database)
        // a.wav, then b.wav.
        let ids = try store.filesWithoutFeatures(in: [database], excluding: [], limit: 10).sorted()
        #expect(ids.count == 2)
        let values = (0..<SoundFeatures.count).map(Float.init)
        try store.saveFeatures(SoundFeatures(values: values), for: ids[0])
        try store.saveFeatures(nil, for: ids[1])
        #expect(try store.filesWithoutFeatures(in: [database], excluding: [], limit: 10).isEmpty)
        #expect(try store.featureProgress(in: [database]) == (done: 2, total: 2))
        let set = try store.featureSet(in: [database])
        #expect(set.ids == [ids[0]])
        #expect(set.values == values)
        #expect(try store.featureSet(in: nil, only: [ids[1]]).isEmpty)
        // The file changed: it's listened to again.
        try store.save([.init(path: "a.wav", size: 11, modified: 2, metadata: metadata)], in: database)
        #expect(try store.filesWithoutFeatures(in: [database], excluding: [], limit: 10) == [ids[0]])
        #expect(try store.featureSet(in: [database]).isEmpty)
        #expect(try store.filesWithoutFeatures(in: [database], excluding: [ids[0]], limit: 10).isEmpty)
    }

    /// Universe from the app's model: the sounds are listened to, laid out, and the selected one shows those like it.
    @MainActor private func waitFor(_ condition: () -> Bool) async throws {
        for _ in 0..<600 where !condition() { try await Task.sleep(for: .milliseconds(50)) }
        try #require(condition())
    }

    @MainActor @Test func universeShowsSimilarSounds() async throws {
        let scratch = try Scratch()
        for index in 0..<5 { _ = try scratch.tone("Tones/tone\(index).wav", frequencies: [430 + Double(index) * 10], seconds: 1.2, level: 0.1 + Float(index) * 0.05) }
        for index in 0..<5 { _ = try noise(scratch, "Hiss/hiss\(index).wav", seconds: 1.2, level: 0.1 + Float(index) * 0.05, seed: UInt64(index)) }
        let model = try AppModel()
        model.addDatabase(scratch.url)
        let id = try #require(model.databases.first { scratch.url.path(percentEncoded: false).hasPrefix($0.root) }?.id)
        try await waitFor { model.databases.first { $0.id == id }?.fileCount == 10 && model.scans.isEmpty }
        defer { model.remove(model.databases.first { $0.id == id }!) }

        #expect(!model.universe.isShown)
        model.toggleUniverse()
        #expect(model.universe.isShown)
        #expect(model.universe.databases == [id])
        try await waitFor { model.universe.map?.count == 10 && !model.universe.isListening }
        #expect(model.universe.progress == FeatureProgress(done: 10, total: 10))

        let files = try model.store.files(model.universe.map!.ids)
        let tone = try #require(files.first { $0.name == "tone2.wav" })
        model.selectFromUniverse(tone.id)
        #expect(model.file?.id == tone.id)
        #expect(model.universe.selectedID == tone.id)
        #expect(model.universe.similar.count == 9)
        #expect(model.universe.similar.prefix(4).allSatisfy { $0.name.hasPrefix("tone") })

        // Back and forward through the sounds selected before, without adding to the history.
        let hiss = try #require(files.first { $0.name == "hiss1.wav" })
        model.selectFromUniverse(hiss.id)
        #expect(model.universe.canGoBack && !model.universe.canGoForward)
        let back = try #require(model.universe.step(-1))
        model.selectFromUniverse(back)
        #expect(model.file?.id == tone.id)
        #expect(model.universe.canGoForward)
        let forward = try #require(model.universe.step(1))
        model.selectFromUniverse(forward)
        #expect(model.file?.id == hiss.id)
        #expect(!model.universe.canGoForward)
        #expect(model.universe.history.suffix(2) == [tone.id, hiss.id])

        // The categories color the universe.
        model.setCategory(try model.store.addCategory(name: "Tones"), for: files.filter { $0.name.hasPrefix("tone") }.map(\.id))
        try await waitFor { model.universe.legend.count == 2 }

        // Back to the list.
        model.toggleUniverse()
        #expect(!model.universe.isShown)
    }
}

@Suite @MainActor struct WaveformSplitTests {
    private func findVerticalSplit(in view: NSView) -> NSSplitView? {
        if let split = view as? NSSplitView, !split.isVertical { return split }
        for child in view.subviews {
            if let found = findVerticalSplit(in: child) { return found }
        }
        return nil
    }

    @Test(arguments: [CGFloat(540), 800, 1200])
    func maximizesAndMinimizesWaveformPanel(windowHeight: CGFloat) throws {
        let host = NSHostingView(rootView: VSplitView {
            Color.clear
                .frame(minHeight: 220, idealHeight: 520, maxHeight: .infinity)
                .layoutPriority(1)
            Color.clear
                .frame(minHeight: EditorView.minHeight, idealHeight: EditorView.idealHeight, maxHeight: EditorView.maxHeight)
        })
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: windowHeight),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        window.layoutIfNeeded()

        let splitView = try #require(findVerticalSplit(in: host))
        let commands = WindowCommands()
        let divider = splitView.dividerThickness

        commands.setWaveformHeight(EditorView.maxHeight, in: splitView)
        splitView.layoutSubtreeIfNeeded()
        let expectedMax = min(EditorView.maxHeight, windowHeight - divider - 220)
        #expect(abs(splitView.arrangedSubviews[1].frame.height - expectedMax) <= 2)
        #expect(splitView.arrangedSubviews[0].frame.height >= 220 - 1)
        #expect(abs(window.frame.height - windowHeight) <= 1)

        commands.setWaveformHeight(EditorView.minHeight, in: splitView)
        splitView.layoutSubtreeIfNeeded()
        #expect(abs(splitView.arrangedSubviews[1].frame.height - EditorView.minHeight) <= 2)
        #expect(abs(window.frame.height - windowHeight) <= 1)
    }
}

@Suite struct TapeTests {
    /// The tape of `portions`, at `position`.
    private func reader(_ source: URL, _ portions: Portions, from position: Int, speed: Double = 0, forward: Bool, channels: Int = 1) throws -> TapeReader {
        TapeReader(file: try AVAudioFile(forReading: source), portions: portions,
                   channels: HeardChannels(conversion: ChannelMap(from: channels, to: channels), routing: nil), image: StereoImage(),
                   format: .float(sampleRate: 48000, channels: channels), clipGain: ClipGain(), position: position, speed: speed, forward: forward)
    }

    private func heard(_ reader: TapeReader, seconds: Double) throws -> [Float] {
        try (0..<Int(seconds * 100)).flatMap { _ in
            let block = try #require(reader.next(480))
            return Array(UnsafeBufferPointer(start: block.floatChannelData![0], count: Int(block.frameLength)))
        }
    }

    /// The pitch follows the speed, both ways: twice the sound's own after a moment, up to 8 times if the key stays down.
    @Test(arguments: [true, false]) func windsFasterWhileHeld(forward: Bool) throws {
        let scratch = try Scratch()
        let source = try scratch.tone("a.wav", frequencies: [440], seconds: 30)
        let tape = try reader(source, Portions([0..<1_440_000]), from: 720_000, forward: forward)
        let direction = forward ? 1.0 : -1.0
        _ = try heard(tape, seconds: 0.3)
        #expect(tape.speed == 2 * direction)
        let cue = try heard(tape, seconds: 0.4)
        #expect(abs(frequency(cue, rate: 48000) - 880) < 5)
        #expect(level(cue) > 0.15 && level(cue) < 0.25)
        _ = try heard(tape, seconds: 2.3)
        #expect(tape.speed == 8 * direction)
        #expect(abs(frequency(try heard(tape, seconds: 0.3), rate: 48000) - 3520) < 20)
        #expect((tape.position - 720_000) * direction > 300_000)
    }

    /// Turned back while it plays: it slows down, stops, then goes the other way, without a jump.
    @Test func turnsBackWithoutAJump() throws {
        let scratch = try Scratch()
        let source = try scratch.tone("a.wav", frequencies: [100], seconds: 5)
        let tape = try reader(source, Portions([0..<240_000]), from: 120_000, speed: 1, forward: true)
        var sound = try heard(tape, seconds: 0.5)
        tape.forward = false
        let turned = tape.position
        sound += try heard(tape, seconds: 0.5)
        #expect(tape.position < turned && tape.speed == -2)
        // 100 Hz at twice the speed, at 0.25: at most 0.0066 from one sample to the next.
        #expect(zip(sound, sound.dropFirst()).allSatisfy { abs($0 - $1) < 0.008 })
    }

    /// At its ends the tape stops, silent, and only the portions are on it.
    @Test func staysOnTheTape() throws {
        let scratch = try Scratch()
        let source = try scratch.tone("a.wav", frequencies: [440], seconds: 3)
        let portions = Portions([4800..<24_000, 96_000..<100_000])
        let tape = try reader(source, portions, from: 100, forward: false)
        #expect(try heard(tape, seconds: 0.3).suffix(4800).allSatisfy { $0 == 0 })
        #expect(tape.position == 0 && portions.frame(after: 0) == 4800)
        tape.forward = true
        let sound = try heard(tape, seconds: 1)
        #expect(tape.position == 23_200 && sound.suffix(4800).allSatisfy { $0 == 0 })
        #expect(portions.offset(of: 96_010) == 19_210 && portions.offset(of: 50_000) == 19_200 && portions.offset(of: 0) == 0)
        // Each portion fades at its ends: the splice doesn't click.
        #expect(zip(sound, sound.dropFirst()).allSatisfy { abs($0 - $1) < 0.04 })
    }

    @MainActor private func model(_ scratch: borrowing Scratch, files names: [String] = ["a"], channels: Int, seconds: Double) async throws -> AppModel {
        for name in names { _ = try scratch.tone("Sounds/\(name).wav", frequencies: .init(repeating: 440, count: channels), seconds: seconds, level: 0) }
        let model = try AppModel(store: LibraryStore(location: scratch.url.appending(path: "Library.sqlite")))
        model.addDatabase(scratch.url.appending(path: "Sounds"))
        try await wait { model.results.count == names.count && model.scans.isEmpty }
        if let addition = model.soundAddition { model.dismiss(addition) }
        let file = try #require(try model.store.files([model.results[0]]).first)
        model.select([file.id], showing: file, autoplay: false)
        try await wait { model.waveform?.channels.first?.isEmpty == false }
        return model
    }

    @MainActor private func wait(until condition: () -> Bool) async throws {
        for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        try #require(condition())
    }

    /// Stopped, the playhead stays where the tape was released; playing, it goes on from there.
    @MainActor @Test func playheadStaysWhereItWasWound() async throws {
        let scratch = try Scratch()
        let model = try await model(scratch, channels: 2, seconds: 20)
        model.cursor = 240_000
        #expect(model.pressTapeKey(forward: true) && model.player.isShuttling)
        try await wait { (model.player.position ?? 0) > 264_000 }
        model.releaseTapeKey(forward: true)
        #expect(!model.player.isPlaying && model.cursor > 264_000 && model.cursor < 400_000)

        let start = model.cursor
        model.play()
        try await wait { (model.player.position ?? 0) > start + 2400 }
        // Both held: the last one pressed, then the one still held.
        _ = model.pressTapeKey(forward: false)
        try await wait { (model.player.position ?? .max) < start - 9600 }
        _ = model.pressTapeKey(forward: true)
        try await wait { (model.player.position ?? 0) > start }
        model.releaseTapeKey(forward: true)
        try await wait { (model.player.position ?? .max) < start - 9600 }
        // Another channel meanwhile: it goes on from the same place.
        model.stepSolo(down: true)
        #expect(model.player.isShuttling)
        try await wait { (model.player.position ?? .max) < start - 48_000 }
        model.releaseTapeKey(forward: false)
        #expect(model.player.isPlaying && !model.player.isShuttling && model.cursor < start - 48_000)
        let resumed = model.cursor
        try await wait { (model.player.position ?? 0) > resumed + 2400 }
        // Space stops it there, with the key still down.
        _ = model.pressTapeKey(forward: true)
        model.togglePlayback()
        #expect(!model.player.isPlaying)
        model.releaseTapeKey(forward: true)
        #expect(!model.player.isPlaying && model.player.error == nil)
    }

    /// The selection is kept, to be spotted: the tape is what it selects.
    @MainActor @Test func windsThroughTheSelection() async throws {
        let scratch = try Scratch()
        let model = try await model(scratch, channels: 1, seconds: 10)
        let portions = Portions([48_000..<96_000, 240_000..<288_000])
        model.portions = portions
        #expect(model.restingPlayhead == 48_000)
        _ = model.pressTapeKey(forward: true)
        try await wait { (model.player.position ?? 0) > 242_000 }
        model.releaseTapeKey(forward: true)
        #expect(model.portions == portions && portions.portion(at: model.restingPlayhead)?.lowerBound == 240_000)
        // Space plays from there, Return from the start of the selection.
        model.play()
        try await wait { (model.player.position ?? 0) > 242_000 }
        model.playFromStart()
        #expect(model.restingPlayhead == 48_000)
        // To the end while playing: it stops there.
        _ = model.pressTapeKey(forward: true)
        try await wait { model.player.position == 288_000 }
        model.releaseTapeKeys()
        #expect(!model.player.isPlaying && model.restingPlayhead == 288_000)
        model.play()
        try await wait { (48_000..<96_000).contains(model.player.position ?? 0) }
        model.portions = Portions([0..<9600])
        #expect(model.restingPlayhead == 0)
        model.player.stop()
    }

    /// As shown: L C R Ls Rs LFE, then all of them again.
    @MainActor @Test func solosTheChannelsOneByOne() async throws {
        let scratch = try Scratch()
        let model = try await model(scratch, channels: 6, seconds: 0.5)
        func steps(_ count: Int, down: Bool) -> [Set<Int>] {
            (0..<count).map { _ in
                model.stepSolo(down: down)
                return model.soloChannels
            }
        }
        #expect(steps(8, down: true) == [[0], [2], [1], [4], [5], [3], [], [0]])
        model.soloChannels = []
        #expect(steps(8, down: false) == [[3], [5], [4], [1], [2], [0], [], [3]])
        // From several: next to them.
        model.soloChannels = [2, 1]
        #expect(steps(1, down: true) == [[4]])
        model.soloChannels = [2, 1]
        #expect(steps(1, down: false) == [[0]])
    }

    /// The keys themselves, in the app's window.
    @MainActor @Test func keysWindAndSolo() async throws {
        let scratch = try Scratch()
        let model = try await model(scratch, files: ["a", "b"], channels: 2, seconds: 20)
        let window = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ContentView(model: model))
        window.orderBack(nil)
        defer { window.close() }
        // Its list can be read before it's in the window.
        try await wait { model.window.fileTable?.numberOfRows == 2 && model.window.fileTable?.window === window }
        func send(_ type: NSEvent.EventType, _ key: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = [], repeats: Bool = false) async throws {
            let event = try #require(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags.union([.function, .numericPad]), timestamp: ProcessInfo.processInfo.systemUptime,
                                                      windowNumber: window.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: repeats, keyCode: code))
            NSApp.postEvent(event, atStart: false)
            try await Task.sleep(for: .milliseconds(100))
        }
        let table = try #require(model.window.fileTable)
        window.makeFirstResponder(table)
        table.selectRowIndexes([0], byExtendingSelection: false)
        model.player.stop()
        model.cursor = 480_000
        try await send(.keyDown, "\u{F702}", 123)
        #expect(model.player.isShuttling)
        try await send(.keyDown, "\u{F702}", 123, repeats: true)
        try await wait { (model.player.position ?? .max) < 470_000 }
        // ⇧ pressed meanwhile doesn't keep it from stopping.
        try await send(.keyDown, "\u{F701}", 125, .shift)
        #expect(model.soloChannels == [0] && model.player.isShuttling)
        try await send(.keyUp, "\u{F702}", 123, .shift)
        #expect(!model.player.isPlaying && model.cursor < 470_000)
        // Held, ⇧↓ only goes to one.
        try await send(.keyDown, "\u{F701}", 125, .shift)
        try await send(.keyDown, "\u{F701}", 125, .shift, repeats: true)
        #expect(model.soloChannels == [1])
        try await send(.keyDown, "\u{F700}", 126, .shift)
        #expect(model.soloChannels == [0])
        // Not extended in the list.
        #expect(table.selectedRowIndexes == [0])
        // Another app comes in front: the release would go there.
        try await send(.keyDown, "\u{F703}", 124)
        #expect(model.player.isShuttling)
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
        try await wait { !model.player.isShuttling }
        #expect(!model.player.isPlaying)
    }

    @MainActor @Test func jumpsThroughTheSound() async throws {
        let scratch = try Scratch()
        let model = try await model(scratch, channels: 2, seconds: 20)
        let saved = model.jumpSeconds
        defer { model.jumpSeconds = saved }
        model.jumpSeconds = -3
        #expect(model.jumpSeconds == 0.01)
        model.jumpSeconds = 2.5
        func jumps(_ count: Int, forward: Bool) -> Int {
            for _ in 0..<count { #expect(model.jump(forward: forward)) }
            return model.restingPlayhead
        }
        model.cursor = 48_000
        #expect(jumps(1, forward: true) == 168_000 && !model.player.isPlaying)
        #expect(jumps(2, forward: false) == 0)
        #expect(jumps(9, forward: true) == 960_000)
        // The portions are kept, and what is between them is passed.
        let portions = Portions([48_000..<144_000, 480_000..<720_000])
        model.portions = portions
        #expect(jumps(1, forward: true) == 504_000 && model.portions == portions)
        #expect(jumps(1, forward: false) == 48_000)
        #expect(jumps(5, forward: true) == 720_000)
        // Playing, it goes on from there, also pressed twice at once; at the end it stops.
        model.portions = Portions()
        model.cursor = 0
        model.play()
        _ = jumps(2, forward: true)
        try await wait { (240_000..<300_000).contains(model.player.position ?? 0) }
        #expect(model.player.isPlaying)
        _ = jumps(8, forward: true)
        #expect(!model.player.isPlaying && model.restingPlayhead == 960_000)
    }

    /// The user's keys, in the app's window: they work in place of the standard ones, and not while typing when they'd type something.
    @MainActor @Test func customKeysWork() async throws {
        let scratch = try Scratch()
        let model = try await model(scratch, files: ["a", "b"], channels: 2, seconds: 20)
        let window = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ContentView(model: model))
        window.orderBack(nil)
        defer { window.close() }
        try await wait { model.window.fileTable?.numberOfRows == 2 && model.window.fileTable?.window === window }
        func send(_ key: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = [], type: NSEvent.EventType = .keyDown) async throws {
            let event = try #require(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                                      windowNumber: window.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code))
            NSApp.postEvent(event, atStart: false)
            try await Task.sleep(for: .milliseconds(100))
        }
        let table = try #require(model.window.fileTable)
        window.makeFirstResponder(table)
        table.selectRowIndexes([0], byExtendingSelection: false)
        model.player.stop()
        model.cursor = 480_000
        model.keys.set(KeyShortcut(keyCode: 38, key: "J"), for: .tapeBackward)
        model.keys.set(KeyShortcut(keyCode: 45, key: "N"), for: .soloNext)
        // Given to the zoom: Space doesn't play any more.
        model.keys.set(.named("Space"), for: .zoomIn)
        try await send("j", 38)
        #expect(model.player.isShuttling)
        // The output takes a moment to start.
        try await wait { (model.player.position ?? 480_000) < 480_000 }
        try await send("j", 38, type: .keyUp)
        #expect(!model.player.isPlaying && model.cursor < 480_000)
        try await send("\u{F702}", 123, [.function, .numericPad])
        #expect(!model.player.isShuttling)
        try await send("n", 45)
        #expect(model.soloChannels == [0])
        try await send(" ", 49)
        #expect(!model.player.isPlaying)
        model.cursor = 0
        try await send("\u{F703}", 124, [.shift, .function, .numericPad])
        #expect(model.cursor == min(960_000, Int((model.jumpSeconds * 48_000).rounded())) && !model.player.isShuttling)
        // Typed in the search field, it's only a letter.
        model.window.focusSearch()
        try await wait { window.firstResponder is NSText }
        try await send("n", 45)
        #expect(model.soloChannels == [0])
        model.player.stop()
    }
}

@Test func spectrogramFindsEachChannelsTone() async throws {
    let scratch = try Scratch()
    // Silent for the first half second, then 1 kHz on the left and 5 kHz on the right, at full scale.
    let url = try scratch.tone("tones.wav", frequencies: [1000, 5000], seconds: 2, level: 1, onset: 48000, encoding: .float32)
    let spectrogram = try await Spectrogram.load(url, 0..<96000, columns: 100)
    #expect(spectrogram.levels.count == 2)
    #expect(spectrogram.columns == 100)
    #expect(abs(spectrogram.peak) < 1.5)
    func loudestRow(_ channel: Int, column: Int) -> Int {
        (0..<Spectrogram.rows).max { spectrogram.levels[channel][$0 * 100 + column] < spectrogram.levels[channel][$1 * 100 + column] }!
    }
    // On the mel scale from 20 Hz to 24 kHz: 1 kHz about a quarter of the way up, 5 kHz past the middle.
    let mel = { (hertz: Double) in 2595 * log10(1 + hertz / 700) }
    let row = { (hertz: Double) in Int((mel(hertz) - mel(20)) / (mel(24000) - mel(20)) * Double(Spectrogram.rows)) }
    #expect(abs(loudestRow(0, column: 75) - row(1000)) <= 1)
    #expect(abs(loudestRow(1, column: 75) - row(5000)) <= 1)
    #expect(spectrogram.levels[0][row(1000) * 100 + 75] > -3)
    // Silence before the tone.
    #expect(spectrogram.levels[0][row(1000) * 100 + 10] < -150)
}

@Test func spectrogramOfAPartIsCloser() async throws {
    let scratch = try Scratch()
    let url = try scratch.tone("tone.wav", frequencies: [440], seconds: 4)
    let spectrogram = try await Spectrogram.load(url, 48000..<96000, columns: 500)
    #expect(spectrogram.range == 48000..<96000)
    #expect(spectrogram.framesPerColumn == 96)
    // A quarter of full scale: 12 dB under.
    #expect(abs(spectrogram.peak + 12) < 1.5)
}

@Test func spectrogramPaletteIsClearWhenSilentAndOpaqueWhenLoud() throws {
    let palette = SpectrogramPalette(tint: RGBColor(red: 1, green: 0.5, blue: 0.1))
    let image = try #require(palette.image(columns: 2, rows: 1, ceiling: 0) { _, column in column == 0 ? -120 : 0 })
    let bytes = try #require(image.dataProvider?.data as Data?)
    #expect(bytes[3] == 0)
    #expect(bytes[7] == 255)
    // Loudest: pale, a yellow from the orange.
    #expect(bytes[4] == 255 && bytes[5] > 200 && bytes[6] < bytes[5])
}

/// The user may have chosen Parakeet, and the tests have the real preferences. Returns what puts that choice back.
@MainActor private func useMacOSRecognizer(in model: AppModel) -> @MainActor () -> Void {
    let saved = UserDefaults.standard.object(forKey: "transcriptionEngine")
    model.transcriptionEngine = .macOS
    return { UserDefaults.standard.set(saved, forKey: "transcriptionEngine") }
}
