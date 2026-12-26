import Foundation

/// Soundiver's control surface for Ableton Live, a Python script that Live runs: Live has no other way in. It's written into Live's
/// User Library, then the user restarts Live and chooses "Soundiver" in a Control Surface slot (Settings, Link, Tempo & MIDI).
/// It answers `LiveClient` on 127.0.0.1 only.
enum LiveRemoteScript {
    /// Raised when the script changes: an older one, still running in Live, asks for a restart.
    static let version = 1
    static let port = 31417

    /// Writes the script, unless it's already there. Returns whether it was written: Live only reads it when it starts.
    @discardableResult
    static func install() throws -> Bool {
        let file = folder.appending(path: "__init__.py")
        let data = Data(source.utf8)
        if (try? Data(contentsOf: file)) == data { return false }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
        // Live compiles it again from the source.
        try? FileManager.default.removeItem(at: folder.appending(path: "__pycache__"))
        return true
    }

    static var folder: URL { userLibrary.appending(path: "Remote Scripts/Soundiver", directoryHint: .isDirectory) }

    /// Where the User Library is, as the newest Live's Library.cfg says, or else where Live puts it.
    private static var userLibrary: URL {
        let versions = (try? FileManager.default.contentsOfDirectory(atPath: preferences.path(percentEncoded: false))) ?? []
        let newest = versions.filter { $0.hasPrefix("Live ") }.max { $0.compare($1, options: .numeric) == .orderedAscending }
        if let newest, let config = try? String(contentsOf: preferences(of: newest).appending(path: "Library.cfg"), encoding: .utf8),
           let userPart = config.firstRange(of: "<UserLibrary>").map({ config[$0.upperBound...] }),
           let path = userPart.firstMatch(of: #/<ProjectPath Value="([^"]+)"/#)?.1,
           let name = userPart.firstMatch(of: #/<ProjectName Value="([^"]+)"/#)?.1 {
            return URL(filePath: String(path), directoryHint: .isDirectory).appending(path: String(name), directoryHint: .isDirectory)
        }
        return firstUserLibrary
    }

    /// Live calls `update_display` about ten times a second, on its main thread: the socket is read there, without blocking,
    /// so that the Live Set is only touched where Live allows it.
    static let source = #"""
    # Soundiver's control surface: lets Soundiver place sounds on the track selected in Live.
    # Written by Soundiver, which replaces it when it changes. Choose "Soundiver" as a Control Surface in Live's
    # Settings, Link, Tempo & MIDI (Input and Output: None). It only listens on 127.0.0.1.
    # Each request is a line of JSON, and so is each answer.
    import json
    import socket

    from _Framework.ControlSurface import ControlSurface

    VERSION = \#(version)
    PORT = \#(port)


    def create_instance(c_instance):
        return Soundiver(c_instance)


    class Soundiver(ControlSurface):
        def __init__(self, c_instance):
            ControlSurface.__init__(self, c_instance)
            self._server = None
            self._clients = []
            self._ticks = 0
            self._listen()

        def _listen(self):
            try:
                server = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
                server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
                server.bind(("127.0.0.1", PORT))
                server.listen(4)
                server.setblocking(False)
                self._server = server
            except OSError as error:
                self.log_message("Soundiver: can't listen on port %d: %s" % (PORT, error))

        def disconnect(self):
            for connection, _ in self._clients:
                connection.close()
            self._clients = []
            if self._server is not None:
                self._server.close()
                self._server = None
            ControlSurface.disconnect(self)

        def update_display(self):
            ControlSurface.update_display(self)
            try:
                self._poll()
            except Exception as error:
                self.log_message("Soundiver: %s" % error)

        def _poll(self):
            if self._server is None:
                # The port can still be held by the instance before this one: tried again every 2 seconds.
                self._ticks += 1
                if self._ticks % 20 == 0:
                    self._listen()
                return
            while True:
                try:
                    connection, _ = self._server.accept()
                except (BlockingIOError, InterruptedError):
                    break
                connection.setblocking(False)
                self._clients.append([connection, b""])
            for client in list(self._clients):
                connection = client[0]
                try:
                    data = connection.recv(65536)
                except (BlockingIOError, InterruptedError):
                    continue
                except OSError:
                    data = b""
                if not data:
                    connection.close()
                    self._clients.remove(client)
                    continue
                client[1] += data
                while b"\n" in client[1]:
                    line, client[1] = client[1].split(b"\n", 1)
                    answer = json.dumps(self._answer(line)).encode("utf-8") + b"\n"
                    connection.setblocking(True)
                    connection.settimeout(5)
                    try:
                        connection.sendall(answer)
                    finally:
                        connection.setblocking(False)

        def _answer(self, line):
            try:
                request = json.loads(line.decode("utf-8"))
                command = request.get("command")
                if command == "hello":
                    result = {"version": VERSION}
                elif command == "state":
                    result = self._state()
                elif command == "place":
                    result = self._place(request)
                else:
                    raise ValueError("unknown command %s" % command)
                return {"ok": True, "result": result}
            except Exception as error:
                return {"ok": False, "error": str(error)}

        def _state(self):
            song = self.song()
            selected = song.view.selected_track
            track = None
            for index, candidate in enumerate(song.tracks):
                if candidate == selected:
                    track = {
                        "index": index,
                        "name": candidate.name,
                        "audio": bool(candidate.has_audio_input) and not candidate.is_foldable,
                        "frozen": bool(candidate.is_frozen),
                    }
            return {"track": track, "time": song.current_song_time, "tempo": song.tempo}

        def _place(self, request):
            song = self.song()
            tracks = list(song.tracks)
            index = request["track"]
            if index >= len(tracks) or tracks[index].name != request["trackName"]:
                raise ValueError("the tracks changed in Live")
            track = tracks[index]
            path = request["path"]
            position = float(request["position"])
            clip = track.create_audio_clip(path, position)
            if clip is None:
                clip = next(c for c in track.arrangement_clips if c.file_path == path and abs(c.start_time - position) < 0.001)
            # At the speed of the file, whatever the tempo.
            clip.warping = False
            clip.name = request["name"]
            return {"start": clip.start_time, "end": clip.end_time}
    """#
}
