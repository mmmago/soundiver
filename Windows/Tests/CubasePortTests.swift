import AVFoundation
import SDPlatform
import SoundiverKit
import Testing
import WinSDK
@testable import Soundiver

/// Stands for Cubase, at the other end of the pipe: the port's own is the same (`CubasePort/port.cpp`). It pastes what is on the clipboard at once, for as long
/// as the file is.
private final class PipeCubase: @unchecked Sendable {
    private let lock = NSLock()
    private var pasted: [(path: String, start: Double)] = [], cursor = 12.0, end = 12.0, moves = 0, presses: [String: Int] = [:], isStopped = false
    var clips: [(path: String, start: Double)] { lock.withLock { pasted } }
    var position: Double { lock.withLock { cursor } }

    init(port: String) {
        var session: DWORD = 0
        ProcessIdToSessionId(GetCurrentProcessId(), &session)
        let name = "\\\\.\\pipe\\\(port) \(session)"
        Thread { [self] in
            var pipe = INVALID_HANDLE_VALUE
            while pipe == INVALID_HANDLE_VALUE, !lock.withLock({ isStopped }) {
                pipe = name.withCString(encodedAs: UTF16.self) { CreateFileW($0, GENERIC_READ | DWORD(GENERIC_WRITE), 0, nil, DWORD(OPEN_EXISTING), 0, nil) }
                Sleep(20)
            }
            var mode = DWORD(PIPE_READMODE_MESSAGE), bytes = [UInt8](repeating: 0, count: 65536), count: DWORD = 0
            SetNamedPipeHandleState(pipe, &mode, nil, nil)
            while ReadFile(pipe, &bytes, DWORD(bytes.count), &count, nil), !lock.withLock({ isStopped }) {
                guard let answer = answer(Data(bytes[..<Int(count)])) else { continue }
                var written: DWORD = 0
                _ = answer.withUnsafeBytes { WriteFile(pipe, $0.baseAddress, DWORD($0.count), &written, nil) }
            }
            CloseHandle(pipe)
        }.start()
    }

    func stop() { lock.withLock { isStopped = true } }

    private func answer(_ request: Data) -> Data? {
        guard let request = try? JSONSerialization.jsonObject(with: request) as? [String: Any], let id = request["id"] as? Int else { return nil }
        let key = request["key"] as? String ?? ""
        let result: [String: Any] = lock.withLock {
            switch request["command"] as? String {
            case "hello": return ["version": CubaseRemoteScript.version]
            case "state": return ["track": "Audio é", "kind": "AudioChannel", "channels": 1, "time": "\(cursor)s", "moves": moves, "playing": false]
            case "press":
                let before = presses[key, default: 0]
                presses[key] = before + 1
                switch key {
                case "paste": if let path = Self.copiedFile { pasted.append((path, cursor)); end = cursor + Self.length(of: path) }
                case "selectionStart": cursor = pasted.last?.start ?? cursor; moves += 1
                case "selectionEnd": if cursor != end { cursor = end; moves += 1 }
                default: break
                }
                return ["presses": before, "isUp": false]
            case "locate": cursor = Double((request["time"] as? String ?? "").dropLast()) ?? 0; moves += 1; return [:]
            default: return ["presses": presses[key, default: 0], "isUp": true]
            }
        }
        return try? JSONSerialization.data(withJSONObject: ["id": id, "ok": true, "result": result])
    }

    private static func length(of path: String) -> Double { (try? AVAudioFile(forReading: URL(filePath: path))).map { Double($0.length) / $0.processingFormat.sampleRate } ?? 0 }

    /// As Cubase takes it.
    static var copiedFile: String? {
        guard OpenClipboard(nil) else { return nil }
        defer { CloseClipboard() }
        guard let list = GetClipboardData(UINT(CF_HDROP)) else { return nil }
        var path = [WCHAR](repeating: 0, count: 1024)
        guard DragQueryFileW(unsafeBitCast(list, to: HDROP.self), 0, &path, 1024) > 0 else { return nil }
        return String(decodingCString: path, as: UTF16.self)
    }
}

@Suite(.timeLimit(.minutes(1))) struct CubasePortTests {
    /// All the way but for Cubase and its driver: the requests go through the pipe, the files by the clipboard, which is given back.
    @MainActor @Test func spotsThroughThePipe() async throws {
        let scratch = try Scratch(), name = "Soundiver Test \(UUID().uuidString)", cubase = PipeCubase(port: name), port = CubasePort(name: name)
        defer { cubase.stop() }
        try port.open()
        let before = NSPasteboard.general.string(forType: .string)
        NSPasteboard.general.setString("Copied é", forType: .string)
        defer { if let before { NSPasteboard.general.setString(before, forType: .string) } }
        let surroundings = CubaseSpotter.Surroundings(link: port.link, folder: scratch.url.appending(path: "Spotted é"), limit: .seconds(8))
        #expect(try await CubaseSpotter.selectedTracks(in: surroundings).map(\.name) == ["Audio é"])
        // At another rate than Cubase's own: it isn't changed.
        let rain = try scratch.tone("Rain é.wav", frequencies: [300, 400], seconds: 2, rate: 44_100), door = try scratch.tone("Door.wav", frequencies: [300], seconds: 1, rate: 96_000)
        let jobs = [rain, door].map { SpotJob(file: $0, settings: .init(), description: "") }
        #expect(try await CubaseSpotter.spot(jobs, in: surroundings).map(\.channels) == [1])
        let clips = cubase.clips
        #expect(clips.map { URL(filePath: $0.path).lastPathComponent } == ["Rain é.wav", "Door.wav"] && clips.map(\.start) == [12, 14] && cubase.position == 12)
        #expect(try clips.map { try AVAudioFile(forReading: URL(filePath: $0.path)).processingFormat.sampleRate } == [44_100, 96_000])
        #expect(NSPasteboard.general.string(forType: .string) == "Copied é" && PipeCubase.copiedFile == nil)
    }

    /// Cubase is closed, then opened again.
    @Test func takesTheOtherEndAgain() async throws {
        let name = "Soundiver Test \(UUID().uuidString)", port = CubasePort(name: name)
        try port.open()
        for _ in 0..<2 {
            let cubase = PipeCubase(port: name)
            let client = try await CubaseClient.connect(link: port.link)
            #expect(try await client.state()?.track == "Audio é")
            cubase.stop()
            // It's told by the next message.
            _ = try await client.state()
        }
    }

    @MainActor @Test func keepsWhatIsCopiedMeanwhile() throws {
        let before = NSPasteboard.general.string(forType: .string)
        defer { if let before { NSPasteboard.general.setString(before, forType: .string) } }
        let clipboard = BorrowedPasteboard()
        clipboard.put(URL(filePath: "C:/Windows/notepad.exe"))
        #expect(PipeCubase.copiedFile == "C:\\Windows\\notepad.exe")
        NSPasteboard.general.setString("Something else", forType: .string)
        clipboard.giveBack()
        #expect(NSPasteboard.general.string(forType: .string) == "Something else")
    }

    @Test func saysWhatToSetUp() throws {
        #expect(CubaseError.noPort.setup?.addsPort == true && CubaseError.outdated.setup?.addsPort == false && CubaseError.noTrack.setup == nil)
        #expect(SpotTarget.cubase.isApp("Cubase15.exe") && SpotTarget.cubase.isApp("Cubase LE AI Elements 14.exe") && !SpotTarget.cubase.isApp("Nuendo14.exe"))
        let scratch = try Scratch()
        #expect(try CubaseRemoteScript.install(to: scratch.url) && !CubaseRemoteScript.install(to: scratch.url))
    }

    /// CUBASE_LIVE=1, once the port is there: two portions and a mono sound, in the project open in Cubase, a throwaway one.
    @MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["CUBASE_LIVE"] != nil)) func spotsInCubase() async throws {
        let scratch = try Scratch(), port = CubasePort(name: CubasePort.name)
        try port.open()
        // Kept after the test: Cubase plays them where they are.
        let surroundings = CubaseSpotter.Surroundings(link: port.link, folder: URL.temporaryDirectory.appending(path: "SoundiverCubaseLive"), limit: .seconds(8))
        print("Cubase:", try await CubaseSpotter.selectedTracks(in: surroundings))
        let stereo = try scratch.tone("Live é.wav", frequencies: [300, 400], seconds: 3), mono = try scratch.tone("Live mono.wav", frequencies: [300], seconds: 1, rate: 44_100)
        let start = ContinuousClock.now
        let portions = SpotJob(file: stereo, settings: .init(), description: "").split(into: Portions([0..<48_000, 96_000..<144_000]), sampleRate: 48_000, placement: .originalSpacing)
        _ = try await CubaseSpotter.spot(portions + [SpotJob(file: mono, settings: .init(), description: "")], in: surroundings)
        print("Cubase: 3 clips in", ContinuousClock.now - start)
    }
}
