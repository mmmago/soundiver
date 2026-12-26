import AVFoundation
import Testing
@testable import Soundiver

/// Stand-in for SoundCraft's control server, on a loopback port of its own.
private final class MockSoundCraftServer: @unchecked Sendable {
    let port: Int
    private let lock = NSLock()
    private let state: [String: Any]
    private let refusal: String?
    private var isStopped = false
    private var commands: [(name: String, params: [String: Any])] = []

    /// `refusal`: what the second import is refused with.
    init(formats: [String] = Array(repeating: "Mono", count: 8), kind: String = "audio", selected: [Int], start: Int = 48_000, rate: Int = 48_000, refusal: String? = nil) throws {
        state = ["sample_rate": rate, "selection": ["start": start, "end": start, "tracks": selected, "clips": [Int]()],
                 "tracks": formats.enumerated().map { ["id": $0 + 1, "name": "Audio \($0 + 1)", "kind": kind, "format": $1] as [String: Any] }]
        self.refusal = refusal
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let isListening = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, length) == 0 && Darwin.listen(fd, 8) == 0 && Darwin.getsockname(fd, $0, &length) == 0 }
        }
        guard isListening else { close(fd); throw POSIXError(.EADDRINUSE) }
        port = Int(UInt16(bigEndian: address.sin_port))
        Thread { [self] in
            while case let client = Darwin.accept(fd, nil, nil), client >= 0 {
                if lock.withLock({ isStopped }) { close(client); break }
                var data = Data(), chunk = [UInt8](repeating: 0, count: 65536)
                while case let count = Darwin.read(client, &chunk, chunk.count), count > 0 {
                    data.append(contentsOf: chunk[..<count])
                    guard data.last == 0x0A else { continue }
                    var answer = (try? JSONSerialization.data(withJSONObject: reply(to: data))) ?? Data()
                    answer.append(0x0A)
                    data = Data()
                    _ = answer.withUnsafeBytes { Darwin.write(client, $0.baseAddress!, $0.count) }
                }
                close(client)
            }
            close(fd)
        }.start()
    }

    /// Its thread closes the socket, once woken by a connection: closed from here, its number could go to the next server, whose clients that
    /// thread would then answer.
    func stop() {
        lock.withLock { isStopped = true }
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(UInt16(port).bigEndian)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        _ = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        close(fd)
    }

    func received(_ name: String) -> [[String: Any]] { lock.withLock { commands.filter { $0.name == name }.map(\.params) } }

    private func reply(to line: Data) -> [String: Any] {
        guard let request = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any], let method = request["method"] as? String else {
            return ["ok": false, "error": "not a request"]
        }
        if method == "session.inspect" { return ["id": 1, "ok": true, "result": state] }
        guard method == "engine.execute", let params = request["params"] as? [String: Any], let name = params["command"] as? String else {
            return ["id": 1, "ok": false, "error": "unknown method"]
        }
        lock.withLock { commands.append((name, params["params"] as? [String: Any] ?? [:])) }
        guard name == "file.import_audio" else { return ["id": 1, "ok": true, "result": [String: Any]()] }
        let count = received(name).count
        if let refusal, count == 2 { return ["id": 1, "ok": false, "error": refusal] }
        return ["id": 1, "ok": true, "result": ["imported": [["clip": 100 + count]]]]
    }
}

@Suite struct SoundCraftTests {
    private func levels(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: buffer)
        return (0..<Int(buffer.format.channelCount)).map { channel in (0..<Int(buffer.frameLength)).reduce(0) { max($0, abs(buffer.floatChannelData![channel][$1])) } }
    }

    @Test(.timeLimit(.minutes(1))) func saysWhenNotReachable() async {
        let error = await #expect(throws: SoundCraftError.self) { try await SoundCraftClient.connect(port: 9) { _ in } }
        #expect(error == .notRunning || error == .notConnected)
        #expect(SoundCraftError.notConnected.setup != nil && SoundCraftError.noTrack.setup == nil)
    }

    @Test(.timeLimit(.minutes(1))) func spreadsChannelsOverMonoTracks() async throws {
        let scratch = try Scratch(), spotted = scratch.url.appending(path: "Spotted", directoryHint: .isDirectory)
        let source = try scratch.tone("Rain.wav", frequencies: [300, 400], seconds: 1, rate: 44100)
        // Selected from the bottom up: the order of the session counts.
        let server = try MockSoundCraftServer(selected: [5, 4, 2])
        defer { server.stop() }
        let tracks = try await SoundCraftSpotter.selectedTracks(port: server.port)
        #expect(tracks == [2, 4, 5].map { SpotTrack(name: "Audio \($0)", id: "\($0)", channels: 1) })

        let jobs = SpotJob(file: source, settings: .init(), description: "").split(into: Portions([0..<22_050, 33_075..<44_100]), sampleRate: 44100, placement: .originalSpacing)
        #expect(try await SoundCraftSpotter.spot(jobs, port: server.port, folder: spotted) == Array(tracks.prefix(2)))
        let imports = server.received("file.import_audio")
        #expect(imports.map { $0["track"] as? Int } == [2, 4, 2, 4])
        #expect(imports.map { $0["at"] as? Int } == [48_000, 48_000, 84_000, 84_000])
        let paths = imports.compactMap { $0["path"] as? String }
        #expect(paths.map { URL(filePath: $0).lastPathComponent } == ["Rain-01_ch1.wav", "Rain-01_ch2.wav", "Rain-02_ch1.wav", "Rain-02_ch2.wav"])
        let file = try AVAudioFile(forReading: URL(filePath: paths[0]))
        #expect(file.fileFormat.sampleRate == 48000 && file.fileFormat.channelCount == 1 && file.length == 24_000)
        #expect(server.received("clip.rename").isEmpty)
        // The same tracks stay selected, over what was spotted.
        let selection = try #require(server.received("edit.select").first)
        #expect(selection["tracks"] as? [Int] == [5, 4, 2] && selection["start"] as? Int == 48_000 && selection["end"] as? Int == 96_000)

        // The file gets a number, not the clip.
        _ = try await SoundCraftSpotter.spot([jobs[0]], port: server.port, folder: spotted)
        #expect(server.received("clip.rename").map { $0["name"] as? String } == ["Rain-01_ch1", "Rain-01_ch2"])
    }

    @Test(.timeLimit(.minutes(1))) func keepsSpeakersOnWideTracks() async throws {
        let scratch = try Scratch(), spotted = scratch.url.appending(path: "Spotted", directoryHint: .isDirectory)
        let server = try MockSoundCraftServer(formats: ["5.1"], selected: [1])
        defer { server.stop() }
        // SoundCraft would repeat a stereo clip over the six channels.
        let stereo = try scratch.tone("Stereo.wav", frequencies: [300, 400])
        _ = try await SoundCraftSpotter.spot([SpotJob(file: stereo, settings: .init(), description: "")], port: server.port, folder: spotted)
        let filled = try levels(URL(filePath: try #require(server.received("file.import_audio").first?["path"] as? String)))
        #expect(filled.count == 6 && filled[0] > 0.2 && filled[1] > 0.2 && filled[2...].allSatisfy { $0 == 0 })

        // 7.1: Lss Rss Lrs Rrs here, Lrs Rrs Lss Rss there. LCR: L R C there.
        #expect(SoundCraftSpotter.channelOrder(of: ChannelFormat.surround71.speakers) == [0, 1, 2, 3, 6, 7, 4, 5])
        #expect(SoundCraftSpotter.channelOrder(of: ChannelFormat.lcr.speakers) == [0, 2, 1])
        for format in [ChannelFormat.mono, .stereo, .quad, .surround51, .surround514, .ambisonics1] { #expect(SoundCraftSpotter.channelOrder(of: format.speakers) == nil) }
    }

    @Test func knowsTheFormatsOfTracks() async throws {
        let formats = ["Mono": 1, "Stereo": 2, "LCR": 3, "Quad": 4, "LCRS": 4, "5.0": 5, "5.1": 6, "7.1 SDDS": 8, "7.1": 8, "7.1.4": 12, "9.1.6": 16, "3rd Order Ambisonics": 16]
        for (format, channels) in formats {
            let server = try MockSoundCraftServer(formats: [format], selected: [1])
            defer { server.stop() }
            #expect(try await SoundCraftSpotter.selectedTracks(port: server.port).map(\.channels) == [channels], "\(format)")
        }
    }

    @Test(.timeLimit(.minutes(1))) func saysWhatIsWrong() async throws {
        let scratch = try Scratch(), spotted = scratch.url.appending(path: "Spotted", directoryHint: .isDirectory)
        for server in [try MockSoundCraftServer(selected: []), try MockSoundCraftServer(kind: "midi", selected: [1])] {
            defer { server.stop() }
            await #expect(throws: SoundCraftError.noTrack) { _ = try await SoundCraftSpotter.selectedTracks(port: server.port) }
        }
        let server = try MockSoundCraftServer(selected: [1, 2], refusal: "stop recording first")
        defer { server.stop() }
        let source = try scratch.tone("Rain.wav", frequencies: [300, 400])
        await #expect(throws: SoundCraftError.refused("stop recording first")) {
            _ = try await SoundCraftSpotter.spot([SpotJob(file: source, settings: .init(), description: "")], port: server.port, folder: spotted)
        }
        // The first clip is in the session: its file stays.
        #expect(try FileManager.default.contentsOfDirectory(atPath: spotted.path(percentEncoded: false)) == ["Rain_ch1.wav"])
    }

    /// In a real SoundCraft, opened aside on a throwaway session of at least 3 mono tracks, never the user's:
    /// SOUNDCRAFT_CONFIG_DIR=<scratch> SoundCraft --no-audio --control 31495 <copy>.scraft, then TEST_RUNNER_SOUNDCRAFT_LIVE_PORT=31495.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SOUNDCRAFT_LIVE_PORT"] != nil), .timeLimit(.minutes(1))) func spotsInSoundCraft() async throws {
        struct Session: Decodable {
            struct Clip: Decodable, Equatable { let name: String, start: Int, length: Int }
            struct Track: Decodable { let id: Int, clips: [Clip] }
            struct Selection: Decodable { let start: Int, end: Int, tracks: [Int] }
            let tracks: [Track], selection: Selection
        }
        struct Done: Decodable {}
        let port = try #require(Int(ProcessInfo.processInfo.environment["SOUNDCRAFT_LIVE_PORT"] ?? ""))
        let scratch = try Scratch(), spotted = scratch.url.appending(path: "Spotted", directoryHint: .isDirectory)
        let source = try scratch.tone("Live.wav", frequencies: [300, 400], seconds: 1, rate: 44100)
        let ids = try await SoundCraftClient.connect(port: port) { soundCraft in
            let ids = (try soundCraft.send("session.inspect") as Session).tracks.prefix(3).map(\.id)
            let _: Done = try soundCraft.execute("edit.select", ["tracks": ids, "start": 480_000])
            return ids
        }
        // Twice: the second one replaces the first.
        for _ in 0..<2 {
            let used = try await SoundCraftSpotter.spot([SpotJob(file: source, settings: .init(), description: "")], port: port, folder: spotted)
            #expect(used.map(\.id) == ids.prefix(2).map(String.init))
        }
        let session: Session = try await SoundCraftClient.connect(port: port) { try $0.send("session.inspect") }
        for (track, name) in zip(session.tracks, ["Live_ch1", "Live_ch2"]) {
            #expect(track.clips.filter { $0.start == 480_000 } == [.init(name: name, start: 480_000, length: 48_000)])
        }
        #expect(session.tracks[2].clips.allSatisfy { $0.start != 480_000 })
        #expect(session.selection.start == 480_000 && session.selection.end == 528_000 && session.selection.tracks == ids)
    }
}
