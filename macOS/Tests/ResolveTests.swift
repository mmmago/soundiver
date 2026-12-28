import AVFoundation
import Testing
@testable import Soundiver

/// Stands for DaVinci Resolve: the module that its Python would give to Soundiver's own script, which really runs, with what Resolve was seen
/// to do. It cuts or refuses a clip put over another, moves the playhead after each one, and spreads channels that aren't mapped.
private struct FakeResolve {
    struct Clip: Decodable, Equatable { let name: String, path: String, start: Double, end: Double }
    struct Track: Decodable { let kind: String, clips: [Clip], locked: Bool, enabled: Bool }
    struct Timeline: Decodable { let tracks: [Track], playhead: String, media: [String], folder: String }

    let folder: URL
    let client: ResolveClient

    /// `tracks`: "stereo", "mono locked", "stereo 86400 86500" (a clip from one frame to the other)…
    init(in scratch: borrowing Scratch, tracks: [String], rate: String = "24.0", drops: Bool = false, startFrame: Int = 86400, playhead: String = "01:00:10:00", opened: String = "timeline") throws {
        folder = scratch.url.appending(path: "Resolve", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let parsed: [[String: Any]] = tracks.map { track in
            let words = track.split(separator: " ").map(String.init), frames = words.compactMap(Double.init).filter { $0 > 1000 }
            return ["kind": words[0], "locked": words.contains("locked"), "enabled": !words.contains("off"),
                    "clips": frames.count == 2 ? [["name": "There", "path": "", "start": frames[0], "end": frames[1]]] : []]
        }
        try JSONSerialization.data(withJSONObject: ["tracks": parsed, "playhead": playhead, "media": [String](), "folder": "Mine", "rate": rate, "drops": drops ? "1" : "0",
                                                    "startFrame": startFrame, "opened": opened]).write(to: folder.appending(path: "state.json"))
        try Data(Self.module.utf8).write(to: folder.appending(path: "DaVinciResolveScript.py"))
        client = ResolveClient(python: URL(filePath: "/usr/bin/python3"), environment: ["PYTHONPATH": folder.path(percentEncoded: false), "PYTHONDONTWRITEBYTECODE": "1"])
    }

    var timeline: Timeline {
        get throws { try JSONDecoder().decode(Timeline.self, from: Data(contentsOf: folder.appending(path: "state.json"))) }
    }

    private static let module = #"""
    import json, os, wave, struct
    path = os.path.join(os.path.dirname(__file__), "state.json")
    S = json.load(open(path))
    def save(): json.dump(S, open(path, "w"))
    FPS = {"29.97": 30000 / 1001, "23.976": 24000 / 1001}.get(S["rate"], float(S["rate"]))
    class Clip:
        def __init__(self, track, d): self.track, self.d = track, d
        def GetStart(self, sub=False): return self.d["start"]
        def GetEnd(self, sub=False): return self.d["end"]
        def SetName(self, name): self.d["name"] = name; save(); return True
    class Media:
        def __init__(self, path): self.path, self.mapping = path, None
        def SetAudioMapping(self, text): self.mapping = json.loads(text)["track_mapping"]; return True
    class Folder:
        def __init__(self, name): self.name = name
        def GetName(self): return self.name
        def GetSubFolderList(self): return [Folder("Rushes")] + ([Folder("Soundiver")] if S.get("bin") else [])
    def length(path):
        data = open(path, "rb").read(); f = data.index(b"fmt "); channels, rate, _, align = struct.unpack("<HIIH", data[f + 10:f + 22]); d = data.index(b"data", f)
        return channels, struct.unpack("<I", data[d + 4:d + 8])[0] / align / rate
    class Pool:
        def GetRootFolder(self): return Folder("Master")
        def GetCurrentFolder(self): return Folder(S["folder"])
        def SetCurrentFolder(self, folder): S["folder"] = folder.name; save(); return True
        def AddSubFolder(self, root, name): S["bin"] = True; save(); return Folder(name)
        def ImportMedia(self, paths): assert S["folder"] == "Soundiver"; S["media"] += paths; save(); return [Media(p) for p in paths]
        def DeleteClips(self, media):
            for m in media: S["media"].remove(m.path)
            save(); return True
        def AppendToTimeline(self, infos):
            info = infos[0]; media = info["mediaPoolItem"]; track = S["tracks"][info["trackIndex"] - 1]; channels, seconds = length(media.path)
            assert channels == 1 or list(media.mapping) == ["1"] and media.mapping["1"]["channel_idx"] == list(range(1, channels + 1))
            start = info["recordFrame"]; end = start + seconds * FPS
            if track["locked"] or any(c["start"] < end and c["end"] > start for c in track["clips"]): return [None]
            clip = {"name": os.path.basename(media.path), "path": media.path, "start": start, "end": end}
            track["clips"].append(clip); track["clips"].sort(key=lambda c: c["start"]); S["playhead"] = "09:09:09:09"; save()
            return [Clip(track, clip)]
    class Timeline:
        def GetUniqueId(self): return "T1"
        def GetSetting(self, key): return {"timelineFrameRate": float(S["rate"]), "timelineDropFrameTimecode": S["drops"], "timelineSampleRate": "48000"}[key]
        def GetCurrentTimecode(self): return S["playhead"]
        def SetCurrentTimecode(self, timecode): S["playhead"] = timecode; save(); return True
        def GetStartTimecode(self): return "01:00:00;00" if S["drops"] == "1" else "01:00:00:00"
        def GetStartFrame(self): return S["startFrame"]
        def GetTrackCount(self, kind): return len(S["tracks"])
        def GetTrackSubType(self, kind, i): return S["tracks"][i - 1]["kind"]
        def GetTrackName(self, kind, i): return "Audio %d" % i
        def GetIsTrackEnabled(self, kind, i): return S["tracks"][i - 1]["enabled"]
        def GetIsTrackLocked(self, kind, i): return S["tracks"][i - 1]["locked"]
        def GetItemListInTrack(self, kind, i): return [Clip(S["tracks"][i - 1], c) for c in S["tracks"][i - 1]["clips"]]
        def AddTrack(self, kind, sub): S["tracks"].append({"kind": sub, "clips": [], "locked": False, "enabled": True}); save(); return True
        def DeleteTrack(self, kind, i): S["tracks"].pop(i - 1); save(); return True
    class Project:
        def GetMediaPool(self): return Pool()
        def GetCurrentTimeline(self): return Timeline() if S["opened"] == "timeline" else None
    class Manager:
        def GetCurrentProject(self): return None if S["opened"] == "nothing" else Project()
    class Resolve:
        def GetProjectManager(self): return Manager()
    def scriptapp(name): print("Resolve says something"); return None if S["opened"] == "closed" else Resolve()
    """#
}

@Suite(.enabled(if: FileManager.default.isExecutableFile(atPath: "/usr/bin/python3")), .timeLimit(.minutes(1))) struct ResolveTests {
    /// Two portions as far apart as in the file, then a sound without a track of its own, which gets a new one.
    @Test func spotsOnFreeTracks() async throws {
        let scratch = try Scratch(), spotted = scratch.url.appending(path: "Spotted")
        // At 1:00:10:00 (frame 86640): taken, locked, off, then free.
        let resolve = try FakeResolve(in: scratch, tracks: ["stereo 86650 86700", "stereo locked", "mono", "stereo off", "stereo 86400 86640"])
        let source = try scratch.tone("Rain é.wav", frequencies: [440, 550], seconds: 2)
        #expect(try await ResolveSpotter.selectedTracks(client: resolve.client).map(\.channels) == [36])
        let portions = SpotJob(file: source, settings: .init(), description: "").split(into: Portions([0..<24_000, 36_000..<48_000]), sampleRate: 48_000, placement: .originalSpacing)
        let used = try await ResolveSpotter.spot(portions, client: resolve.client, folder: spotted)
        #expect(used.map(\.name) == ["Audio 5"])
        var timeline = try resolve.timeline
        let clips = timeline.tracks[4].clips.dropFirst()
        #expect(clips.map(\.name) == ["Rain é-01", "Rain é-02"])
        #expect(clips.map(\.start) == [86640, 86658] && clips.map(\.end) == [86652, 86664])
        // As they were: a second spot starts at the same place, on another track.
        #expect(timeline.playhead == "01:00:10:00" && timeline.folder == "Mine" && timeline.media.count == 2)
        #expect(try await ResolveSpotter.spot([portions[0]], client: resolve.client, folder: spotted).map(\.name) == ["Audio 6"])
        timeline = try resolve.timeline
        #expect(timeline.tracks.count == 6 && timeline.tracks[5].kind == "stereo" && timeline.tracks[5].clips.map(\.start) == [86640])
    }

    @Test func keepsTheChannelsTogether() async throws {
        let scratch = try Scratch(), resolve = try FakeResolve(in: scratch, tracks: ["stereo", "5.1"])
        let six = try scratch.tone("Six.wav", frequencies: [100, 200, 300, 400, 500, 600], seconds: 0.5), mono = try scratch.tone("Mono.wav", frequencies: [440], seconds: 0.5)
        var settings = AudioSettings()
        settings.format = .surround51
        let jobs = [SpotJob(file: six, settings: settings, description: ""), SpotJob(file: mono, settings: .init(), description: "")]
        #expect(try await ResolveSpotter.spot(jobs, client: resolve.client, folder: scratch.url).map(\.name) == ["Audio 2", "Audio 1"])
        // One after the other.
        #expect(try resolve.timeline.tracks[0].clips.map(\.start) == [86652])
        #expect(ResolveSpotter.trackKind(of: .ambisonics2, channels: 9) == "adaptive9" && ResolveSpotter.trackKind(of: nil, channels: 6) == "adaptive6")
        #expect(ResolveSpotter.trackKind(of: .lcr, channels: 3) == "lcr" && ResolveSpotter.trackKind(of: .surround71, channels: 8) == "7.1")
    }

    /// Checked on the real one: 01:00:00;00 is the frame 107892, and 01:10:00;05 is 17987 frames later.
    @Test func followsDropFrameTimecode() async throws {
        let scratch = try Scratch(), source = try scratch.tone("Mono.wav", frequencies: [440], seconds: 0.5)
        let resolve = try FakeResolve(in: scratch, tracks: ["mono"], rate: "29.97", drops: true, startFrame: 107_892, playhead: "01:10:00;05")
        _ = try await ResolveSpotter.spot([SpotJob(file: source, settings: .init(), description: "")], client: resolve.client, folder: scratch.url)
        let start = try #require(try resolve.timeline.tracks[0].clips.first?.start)
        #expect(abs(start - 125_879) < 0.001)
    }

    @Test func saysWhatIsMissing() async throws {
        for (opened, expected) in [("closed", ResolveError.noScripting), ("nothing", .noProject), ("project", .noTimeline)] {
            let scratch = try Scratch(), resolve = try FakeResolve(in: scratch, tracks: [], opened: opened)
            await #expect(throws: expected) { _ = try await ResolveSpotter.selectedTracks(client: resolve.client) }
        }
        #expect(ResolveError.noScripting.setup != nil && ResolveError.noTimeline.setup == nil)
        #expect(SpotTarget.daVinciResolve.isApp("com.blackmagic-design.DaVinciResolve") && !SpotTarget.daVinciResolve.isApp("com.blackmagic-design.DaVinciPanels"))
    }

    /// TEST_RUNNER_RESOLVE_LIVE=1: a portion, a mono sound, a 5.1 one and a 12-channel one, in the timeline open in Resolve, of a throwaway project.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["RESOLVE_LIVE"] != nil)) func spotsInResolve() async throws {
        let scratch = try Scratch(), folder = URL.temporaryDirectory.appending(path: "SoundiverResolveLive")
        let wide = try scratch.tone("Wide é.wav", frequencies: (1...12).map { Double($0) * 100 }, seconds: 1.01), stereo = try scratch.tone("It's stereo.wav", frequencies: [440, 550], seconds: 1.01)
        let mono = try scratch.tone("Mono.wav", frequencies: [440], seconds: 1.01)
        var six = AudioSettings()
        six.format = .surround51
        var portion = SpotJob(file: stereo, settings: .init(semitones: -5), description: "")
        portion.frames = 4800..<24_000
        let jobs = [portion, SpotJob(file: mono, settings: .init(), description: ""), SpotJob(file: stereo, settings: six, description: ""), SpotJob(file: wide, settings: .init(), description: "")]
        let start = ContinuousClock.now
        print("Resolve:", try await ResolveSpotter.spot(jobs, folder: folder).map { "\($0.name) \($0.channels)" }, "in", ContinuousClock.now - start)
    }
}
