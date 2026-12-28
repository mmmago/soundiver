import AppKit
import AVFoundation
import JavaScriptCore
import Testing
@testable import Soundiver

/// Stands for Cubase: runs Soundiver's own script, with just enough of the MIDI Remote API around it, and pastes what is on the pasteboard.
/// Its time is in seconds, with a "s".
private final class FakeCubase: @unchecked Sendable {
    struct Clip { let url: URL, start: Double, length: Double }

    private let queue = DispatchQueue(label: "FakeCubase")
    private let context = JSContext()!
    private(set) var link: CubaseLink!
    private let pasteboard: NSPasteboard.Name
    private var _clips: [Clip] = [], _wasBroughtForward = false
    private var cursor: Double
    private var selected: Clip?
    /// A window is open: the commands wait.
    private var isBlocked = false, waiting: [String] = [], requests = 0

    var clips: [Clip] { queue.sync { _clips } }
    var position: Double { queue.sync { cursor } }

    init(pasteboard: NSPasteboard.Name, version: Int = CubaseRemoteScript.version, track: String = "Dialogue É", kind: String = "AudioChannel", streams: Int = 2, cursor: Double = 12, playing: Bool = false) {
        self.pasteboard = pasteboard
        self.cursor = cursor
        link = CubaseLink { [weak self] data in
            guard let self else { return }
            queue.async { self.take(data) }
        }
        queue.sync {
            context.exceptionHandler = { _, error in Issue.record("\(error!)") }
            let run: @convention(block) (String) -> Void = { [weak self] in self?.run($0) }
            let locate: @convention(block) (String) -> Void = { [weak self] in self?.move(to: Double($0.dropLast())!) }
            let reply: @convention(block) ([Int]) -> Void = { [weak self] bytes in
                let isSysex = bytes.first == 0xF0 && bytes.last == 0xF7 && bytes.dropFirst().dropLast().allSatisfy { $0 < 0x80 }
                #expect(isSysex)
                self?.link.receive(Data(bytes.dropFirst(2).dropLast().map(UInt8.init)))
            }
            context.setObject(run, forKeyedSubscript: "hostRun" as NSString)
            context.setObject(locate, forKeyedSubscript: "hostLocate" as NSString)
            context.setObject(reply, forKeyedSubscript: "hostReply" as NSString)
            context.evaluateScript(Self.host)
            context.evaluateScript(CubaseRemoteScript.source.replacing("var VERSION = \(CubaseRemoteScript.version)\n", with: "var VERSION = \(version)\n"))
            context.evaluateScript("start").call(withArguments: [track, kind, streams, "\(cursor)s", playing])
        }
    }

    func block(_ isBlocked: Bool) {
        queue.async { [self] in
            self.isBlocked = isBlocked
            guard !isBlocked else { return }
            waiting.forEach(perform)
            waiting = []
        }
    }

    private func take(_ data: Data) {
        #expect(data.allSatisfy { $0 < 0x80 })
        context.evaluateScript("receive").call(withArguments: [[0xF0, 0x7D] + data.map(Int.init) + [0xF7]])
        requests += 1
        if requests % 3 == 0 { context.evaluateScript("look()") }
    }

    private func run(_ command: String) { isBlocked ? waiting.append(command) : perform(command) }

    private func perform(_ command: String) {
        switch command {
        case "Edit/Select None": selected = nil
        case "Edit/Paste":
            guard let url = NSPasteboard(name: pasteboard).readObjects(forClasses: [NSURL.self])?.first as? URL, let file = try? AVAudioFile(forReading: url) else {
                Issue.record("nothing to paste")
                return
            }
            selected = Clip(url: url, start: cursor, length: Double(file.length) / file.processingFormat.sampleRate)
            _clips.append(selected!)
        case "Transport/Locate Selection": if let selected { move(to: selected.start) }
        case "Transport/Locate Selection End": if let selected { move(to: selected.start + selected.length) }
        default: Issue.record("\(command)")
        }
    }

    private func move(to time: Double) {
        guard time != cursor else { return }
        cursor = time
        context.evaluateScript("moved").call(withArguments: ["\(time)s"])
    }

    private static let host = """
    var bound = {}, page, input = {}, locator = {}, channel = {}, start, playingBinding, info
    // As Cubase: a value is only looked at now and then, so that a press can be missed.
    var values = []
    function value() {
        var self = { value: 0, seen: 0, binding: {}, setProcessValue: function (device, x) { self.value = x } }
        values.push(self)
        return self
    }
    function look() {
        values.forEach(function (v) {
            if (v.value === v.seen || !v.command) return
            var isPressed = v.value > v.seen
            v.seen = v.value
            if (isPressed) hostRun(v.command)
            v.binding.mOnValueChange('device', 'mapping', v.seen, 0)
        })
    }
    locator.setTime = function (mapping, time) { if (mapping !== 'mapping') throw new Error('mapping'); hostLocate(time) }
    page = {
        mHostAccess: {
            mTransport: { mValue: { mStart: {} }, mTimeDisplay: { mPrimary: { mTransportLocator: locator } } },
            mTrackSelection: { mMixerChannel: channel },
            makeDirectAccess: function () { return {
                activate: function () {},
                getBaseObjectID: function () { return 7 },
                getObjectTypeName: function () { return info.kind },
                getNumberOfParameters: function () { return 3 },
                getParameterTagByIndex: function (m, id, i) { return 100 + i },
                getParameterTitle: function (m, id, tag) { return ['Volume', 'Streams', 'Mute'][tag - 100] },
                getParameterDisplayValue: function (m, id, tag) { return ['-5.00', String(info.streams), 'Off'][tag - 100] }
            } }
        },
        makeCommandBinding: function (v, category, name) { v.command = category + '/' + name; return v.binding },
        makeValueBinding: function () { return playingBinding = {} }
    }
    var ports = { expectInputNameEquals: function (n) { input.name = n; return ports }, expectOutputNameEquals: function (n) { if (n !== input.name) throw new Error('names'); return ports } }
    function require(name) {
        return { makeDeviceDriver: function () { return {
            mPorts: { makeMidiInput: function () { return input }, makeMidiOutput: function () { return { sendMidi: function (device, bytes) { hostReply(bytes) } } } },
            makeDetectionUnit: function () { return { detectPortPair: function () { return ports } } },
            mSurface: { makeLabelField: function () {}, makeCustomValueVariable: value },
            mMapping: { makePage: function () { return page } }
        } } }
    }
    start = function (track, kind, streams, time, playing) {
        info = { kind: kind, streams: streams }
        page.mOnActivate('device', 'mapping')
        locator.mOnChange('device', 'mapping', time, 'Seconds')
        channel.mOnTitleChange('device', 'mapping', track)
        playingBinding.mOnValueChange('device', 'mapping', playing ? 1 : 0, 0)
    }
    function moved(time) { locator.mOnChange('device', 'mapping', time, 'Seconds') }
    function receive(bytes) { input.mOnSysex('device', bytes) }
    """
}

@MainActor private final class Flag { var isUp = false }

@Suite struct CubaseTests {
    private func pasteboard() -> NSPasteboard {
        let pasteboard = NSPasteboard(name: .init("mago.soundiver.tests.\(UUID().uuidString)"))
        pasteboard.clearContents()
        pasteboard.setString("what was copied", forType: .string)
        return pasteboard
    }

    @Test(.timeLimit(.minutes(1))) func spotsPortionsAndGivesTheClipboardBack() async throws {
        let scratch = try Scratch(), pasteboard = pasteboard()
        defer { pasteboard.releaseGlobally() }
        let source = try scratch.tone("Quad.wav", frequencies: [300, 400, 500, 600], seconds: 1, rate: 44100)
        let cubase = FakeCubase(pasteboard: pasteboard.name)
        let surroundings = CubaseSpotter.Surroundings(link: cubase.link, folder: scratch.url.appending(path: "Spotted"), pasteboard: pasteboard.name, sampleRate: 48000)
        let tracks = try await CubaseSpotter.selectedTracks(in: surroundings)
        #expect(tracks == [SpotTrack(name: "Dialogue É", id: "Dialogue É", channels: 2)])

        // Half a second, then a quarter of silence before the second one: "as in the file".
        let job = SpotJob(file: source, settings: .init(), description: "")
        let used = try await CubaseSpotter.spot(job.split(into: Portions([0..<22_050, 33_075..<44_100]), sampleRate: 44100, placement: .originalSpacing), in: surroundings)
        let clips = cubase.clips
        #expect(used == tracks && clips.map(\.url.lastPathComponent) == ["Quad-01.wav", "Quad-02.wav"])
        try #require(clips.count == 2)
        #expect(clips[0].start == 12 && abs(clips[0].length - 0.5) < 0.001 && abs(clips[1].start - 12.5) < 0.001 && abs(clips[1].length - 0.5) < 0.001)
        let second = try AVAudioFile(forReading: clips[1].url)
        #expect(second.fileFormat.sampleRate == 48000 && second.processingFormat.channelCount == 2)
        let buffer = try second.makeBuffer(24_000)
        try buffer.fill(from: second)
        let samples = UnsafeBufferPointer(start: buffer.floatChannelData![0], count: 24_000)
        #expect(samples[..<11_990].allSatisfy { $0 == 0 } && samples[12_010..<12_400].contains { abs($0) > 0.05 })
        // The cursor is where it was, and so is what had been copied.
        #expect(cubase.position == 12 && pasteboard.string(forType: .string) == "what was copied")

        // One after the other, without the space; a mono sound stays mono.
        let mono = try scratch.tone("Mono.wav", frequencies: [300], seconds: 0.4)
        _ = try await CubaseSpotter.spot([SpotJob(file: mono, settings: .init(), description: ""), SpotJob(file: mono, settings: .init(), description: "")], in: surroundings)
        #expect(cubase.clips.count == 4 && abs(cubase.clips[3].start - 12.4) < 0.001)
        #expect(try AVAudioFile(forReading: cubase.clips[3].url).processingFormat.channelCount == 1)
    }

    /// A window of Cubase asks something: it comes to the front, and the spot goes on once it's closed.
    @Test(.timeLimit(.minutes(1))) func waitsForCubase() async throws {
        let scratch = try Scratch(), pasteboard = pasteboard(), flag = await Flag()
        defer { pasteboard.releaseGlobally() }
        let source = try scratch.tone("Rain.wav", frequencies: [300, 300], seconds: 0.5)
        let cubase = FakeCubase(pasteboard: pasteboard.name)
        cubase.block(true)
        var surroundings = CubaseSpotter.Surroundings(link: cubase.link, folder: scratch.url, pasteboard: pasteboard.name, sampleRate: 48000, bringForward: {
            flag.isUp = true
            cubase.block(false)
        }, patience: .milliseconds(300))
        let job = SpotJob(file: source, settings: .init(), description: "")
        _ = try await CubaseSpotter.spot([job], in: surroundings)
        #expect(await flag.isUp)
        #expect(cubase.clips.count == 1 && cubase.position == 12)

        // Never closed.
        cubase.block(true)
        surroundings.bringForward = {}
        surroundings.limit = .milliseconds(600)
        let blocked = surroundings
        await #expect(throws: CubaseError.notPlaced) { _ = try await CubaseSpotter.spot([job], in: blocked) }
        #expect(pasteboard.string(forType: .string) == "what was copied")
    }

    @Test(.timeLimit(.minutes(1))) func saysWhatIsMissing() async throws {
        let scratch = try Scratch(), source = try scratch.tone("a.wav", frequencies: [300], seconds: 0.1)
        func error(_ cubase: FakeCubase) async -> CubaseError? {
            await #expect(throws: CubaseError.self) {
                try await CubaseSpotter.spot([SpotJob(file: source, settings: .init(), description: "")],
                                             in: .init(link: cubase.link, folder: scratch.url, pasteboard: .init("mago.soundiver.tests.none"), sampleRate: 48000))
            }
        }
        #expect(await error(FakeCubase(pasteboard: .general, version: 0)) == .outdated)
        #expect(await error(FakeCubase(pasteboard: .general, track: "Bass", kind: "Synth")) == .noTrack)
        #expect(await error(FakeCubase(pasteboard: .general, track: "")) == .noTrack)
        #expect(await error(FakeCubase(pasteboard: .general, playing: true)) == .playing)
        await #expect(throws: CubaseError.notConnected(installed: false)) { try await CubaseClient.connect(link: CubaseLink { _ in }, patience: .milliseconds(500)) }
        #expect(CubaseError.notConnected(installed: true).setup != nil && CubaseError.outdated.setup != nil && CubaseError.noTrack.setup == nil)
    }

    /// TEST_RUNNER_CUBASE_LIVE=1: two portions, a mono sound and a 5.1 one, in the project open in Cubase, a throwaway one, which has loaded the script.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CUBASE_LIVE"] != nil), .timeLimit(.minutes(1))) func spotsInCubase() async throws {
        let scratch = try Scratch(), port = CubasePort(name: CubasePort.name)
        try port.open()
        let before = NSPasteboard.general.string(forType: .string)
        // Kept after the test: Cubase plays them where they are.
        let surroundings = CubaseSpotter.Surroundings(link: port.link, folder: URL.temporaryDirectory.appending(path: "SoundiverCubaseLive"), limit: .seconds(8))
        print("Cubase:", try await CubaseSpotter.selectedTracks(in: surroundings), CubaseSampleRate.current(of: CubaseClient.app?.processIdentifier) ?? 0)
        let quad = try scratch.tone("Live.wav", frequencies: [300, 400], seconds: 3), mono = try scratch.tone("Live mono.wav", frequencies: [300], seconds: 1)
        let settings = AudioSettings()
        let start = ContinuousClock.now
        let portions = SpotJob(file: quad, settings: settings, description: "").split(into: Portions([0..<48_000, 96_000..<144_000]), sampleRate: 48000, placement: .originalSpacing)
        _ = try await CubaseSpotter.spot(portions + [SpotJob(file: mono, settings: settings, description: "")], in: surroundings)
        print("Cubase: 3 clips in", ContinuousClock.now - start)
        #expect(NSPasteboard.general.string(forType: .string) == before)
    }

    @Test func installsItsScript() throws {
        let scratch = try Scratch()
        #expect(try CubaseRemoteScript.install(to: scratch.url) && !CubaseRemoteScript.install(to: scratch.url))
        // Cubase asks for these names.
        #expect(CubaseRemoteScript.folder.path(percentEncoded: false).hasSuffix("Local/soundiver/spot/") && CubaseRemoteScript.filename == "soundiver_spot.js")
        #expect(CubaseRemoteScript.source.contains("expectInputNameEquals('Soundiver Spot')"))
        #expect(SpotTarget.cubase.isApp("com.steinberg.cubase16") && !SpotTarget.cubase.isApp("com.steinberg.wavelab13"))
    }
}
