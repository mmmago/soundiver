/// What Soundiver asks of DaVinci Resolve, in its own scripting API, run by the Python that comes with it: nothing is installed in it.
/// A request, in JSON, is read from the standard input; the answer is the last line written.
enum ResolveScript {
    /// Where the clips' files are, in the media pool.
    static let bin = "Soundiver"

    static let source = #"""
    import json, sys

    class Refused(Exception):
        def __init__(self, code, text=""):
            super().__init__(text)
            self.code = code

    def is_on(value):
        return str(value) in ("1", "True", "true")

    # Frames per second: "29.97" is 30000/1001.
    def rates(timeline):
        shown = float(str(timeline.GetSetting("timelineFrameRate")).split()[0])
        nominal = round(shown)
        return nominal, nominal if abs(shown - nominal) < 0.001 else nominal * 1000 / 1001

    def frames(timecode, nominal, drops):
        hours, minutes, seconds, rest = [int(part) for part in timecode.replace(";", ":").replace(".", ":").split(":")]
        minutes += hours * 60
        count = (minutes * 60 + seconds) * nominal + rest
        # Drop frame: two numbers (four at 60) are skipped each minute, but the tenth ones.
        return count - (nominal // 15) * (minutes - minutes // 10) if drops else count

    # In frames, from the start of the timeline.
    def playhead(timeline):
        nominal, _ = rates(timeline)
        drops = is_on(timeline.GetSetting("timelineDropFrameTimecode"))
        return frames(timeline.GetCurrentTimecode(), nominal, drops) - frames(timeline.GetStartTimecode(), nominal, drops)

    # The clips of a track follow each other: the first that ends after `start` tells.
    def is_free(timeline, track, start, end):
        clips = timeline.GetItemListInTrack("audio", track) or []
        low, high = 0, len(clips)
        while low < high:
            middle = (low + high) // 2
            if clips[middle].GetEnd(True) > start + 0.001:
                high = middle
            else:
                low = middle + 1
        return low == len(clips) or clips[low].GetStart(True) >= end - 0.001

    def bin_named(pool, name):
        root = pool.GetRootFolder()
        for folder in root.GetSubFolderList() or []:
            if folder.GetName() == name:
                return folder
        return pool.AddSubFolder(root, name)

    def current():
        import DaVinciResolveScript
        resolve = DaVinciResolveScript.scriptapp("Resolve")
        if not resolve:
            raise Refused("noScripting")
        project = resolve.GetProjectManager().GetCurrentProject()
        if not project:
            raise Refused("noProject")
        timeline = project.GetCurrentTimeline()
        if not timeline:
            raise Refused("noTimeline")
        return project, timeline

    def state(request):
        _, timeline = current()
        return {
            "timeline": timeline.GetUniqueId(),
            "playhead": playhead(timeline) / rates(timeline)[1],
            "sampleRate": float(timeline.GetSetting("timelineSampleRate") or 48000),
        }

    # On the first track that can take it and that is free there, or on a new one: Resolve cuts, or refuses, a clip put over another.
    def place(request):
        project, timeline = current()
        if timeline.GetUniqueId() != request["timeline"]:
            raise Refused("error", "another timeline was opened meanwhile")
        pool, rate = project.GetMediaPool(), rates(timeline)[1]
        start = timeline.GetStartFrame() + request["position"] * rate
        end = start + request["duration"] * rate
        kind, channels = request["kind"], request["channels"]

        folder = pool.GetCurrentFolder()
        sounds = bin_named(pool, request["bin"])
        if sounds:
            pool.SetCurrentFolder(sounds)
        try:
            imported = pool.ImportMedia([request["path"]])
        finally:
            if folder:
                pool.SetCurrentFolder(folder)
        if not imported:
            raise Refused("error", "the file couldn't be imported in the media pool")
        media = imported[0]

        # Appending moves the playhead to the end of the clip: a second sound would go after the first.
        timecode = timeline.GetCurrentTimecode()
        try:
            # Without it, more than two channels are spread over as many mono tracks.
            mapping = {"1": {"channel_idx": list(range(1, channels + 1)), "mute": False, "type": kind.replace("adaptive", "adaptive_")}}
            if channels > 1 and not media.SetAudioMapping(json.dumps({"track_mapping": mapping})):
                raise Refused("error", "it doesn't take the channels of this sound")

            def attempt(track):
                clips = pool.AppendToTimeline([{"mediaPoolItem": media, "trackIndex": track, "recordFrame": start, "mediaType": 2}])
                clip = clips[0] if clips else None
                if clip and abs(clip.GetStart(True) - start) > 0.01:
                    timeline.DeleteClips([clip])
                    clip = None
                return clip

            accepted = ("mono", "stereo") if kind == "mono" else (kind,)
            tracks = list(range(1, timeline.GetTrackCount("audio") + 1))
            # The one of the previous clip first: those of one spot stay together.
            tracks.sort(key=lambda track: track != request.get("track"))
            clip = None
            for track in tracks:
                if (timeline.GetTrackSubType("audio", track) in accepted and timeline.GetIsTrackEnabled("audio", track)
                        and not timeline.GetIsTrackLocked("audio", track) and is_free(timeline, track, start, end)):
                    clip = attempt(track)
                    if clip:
                        break
            if not clip:
                if not timeline.AddTrack("audio", kind):
                    raise Refused("error", "a track couldn't be added")
                track = timeline.GetTrackCount("audio")
                clip = attempt(track)
                if not clip:
                    timeline.DeleteTrack("audio", track)
                    raise Refused("error", "the clip couldn't be placed")
            clip.SetName(request["name"])
        except BaseException:
            pool.DeleteClips([media])
            raise
        finally:
            timeline.SetCurrentTimecode(timecode)
        return {"end": (clip.GetEnd(True) - timeline.GetStartFrame()) / rate, "track": track, "trackName": timeline.GetTrackName("audio", track)}

    try:
        # Not as text: Windows would take it for something else than UTF-8.
        request = json.loads(sys.stdin.buffer.read())
        answer = {"ok": True, "result": {"state": state, "place": place}[request["command"]](request)}
    except Refused as error:
        answer = {"ok": False, "code": error.code, "error": str(error)}
    except Exception as error:
        answer = {"ok": False, "code": "error", "error": "%s: %s" % (type(error).__name__, error)}
    print("\n" + json.dumps(answer), flush=True)
    """#
}
