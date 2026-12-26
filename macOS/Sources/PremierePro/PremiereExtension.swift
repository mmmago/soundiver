import Foundation

/// Soundiver's CEP extension for Adobe Premiere Pro, written into `~/Library/Application Support/Adobe/CEP/extensions`.
/// Runs a Node.js TCP server inside CEPHtmlEngine on 127.0.0.1:31419 and calls ExtendScript (`host.jsx`) to read the active
/// sequence and spot rendered WAVs onto targeted audio tracks at the playhead.
enum PremiereExtension {
    /// Raised when the extension changes: an older one still running in Premiere Pro asks for a restart.
    static let version = 1
    static let port = 31419
    static let bundleIdentifier = "mago.soundiver.premiere"
    static let panelIdentifier = "mago.soundiver.premiere.panel"

    static var folder: URL { extensions.appending(path: bundleIdentifier, directoryHint: .isDirectory) }

    /// Writes the CEP extension files if missing or changed, and enables Adobe CEP `PlayerDebugMode` so Premiere Pro loads it.
    /// Returns whether anything was written or changed (Premiere Pro scans CEP extensions on launch).
    @discardableResult
    static func install(to targetFolder: URL = folder, enableDebugMode: Bool = true) throws -> Bool {
        var changed = false
        for (relativePath, content) in files {
            let file = targetFolder.appending(path: relativePath)
            let data = Data(content.utf8)
            if (try? Data(contentsOf: file)) == data { continue }
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
            changed = true
        }
        if enableDebugMode {
            // CSXS 9–13 cover Premiere Pro 2019 through 2026+.
            for csxs in 9...13 {
                if Self.enableDebugMode(csxs) { changed = true }
            }
        }
        return changed
    }

    static var files: [(path: String, content: String)] {
        [
            ("CSXS/manifest.xml", manifestSource),
            ("index.html", htmlSource),
            ("client.js", clientSource),
            ("host.jsx", hostSource),
        ]
    }

    static let manifestSource = """
    <?xml version="1.0" encoding="UTF-8"?>
    <ExtensionManifest Version="7.0" ExtensionBundleId="\(bundleIdentifier)" ExtensionBundleVersion="\(version).0.0" ExtensionBundleName="Soundiver" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
      <ExtensionList>
        <Extension Id="\(panelIdentifier)" Version="\(version).0.0"/>
      </ExtensionList>
      <ExecutionEnvironment>
        <HostList>
          <Host Name="PPRO" Version="[12.0,99.9]"/>
        </HostList>
        <LocaleList>
          <Locale Code="All"/>
        </LocaleList>
        <RequiredRuntimeList>
          <RequiredRuntime Name="CSXS" Version="6.0"/>
        </RequiredRuntimeList>
      </ExecutionEnvironment>
      <DispatchInfoList>
        <Extension Id="\(panelIdentifier)">
          <DispatchInfo>
            <Resources>
              <MainPath>./index.html</MainPath>
              <ScriptPath>./host.jsx</ScriptPath>
              <CEFCommandLine>
                <Parameter>--enable-nodejs</Parameter>
                <Parameter>--mixed-context</Parameter>
              </CEFCommandLine>
            </Resources>
            <Lifecycle>
              <AutoVisible>false</AutoVisible>
              <StartOn>
                <Event>applicationActivate</Event>
                <Event>com.adobe.csxs.events.ApplicationActivate</Event>
              </StartOn>
            </Lifecycle>
            <UI>
              <Type>Panel</Type>
              <Menu>Soundiver</Menu>
              <Geometry>
                <Size>
                  <Height>140</Height>
                  <Width>260</Width>
                </Size>
              </Geometry>
            </UI>
          </DispatchInfo>
        </Extension>
      </DispatchInfoList>
    </ExtensionManifest>
    """

    static let htmlSource = """
    <!DOCTYPE html>
    <html>
    <head>
      <meta charset="utf-8">
      <title>Soundiver</title>
      <style>
        body { margin: 0; padding: 14px; background: #232323; color: #d8d8d8; font: 12px/1.4 -apple-system, sans-serif; }
        h1 { margin: 0 0 6px; font-size: 13px; font-weight: 600; color: #fff; }
        #status { color: #9c9c9c; }
      </style>
    </head>
    <body>
      <h1>Soundiver</h1>
      <div id="status">Starting…</div>
      <script src="./client.js"></script>
    </body>
    </html>
    """

    static let clientSource = #"""
    // Soundiver's CEP bridge for Premiere Pro: listens on 127.0.0.1 only and forwards JSON-line requests to host.jsx.
    (function () {
      var VERSION = \#(version);
      var PORT = \#(port);
      var PANEL_ID = "\#(panelIdentifier)";
      var net = require("net");
      var statusEl = document.getElementById("status");

      function setStatus(text) {
        if (statusEl) statusEl.textContent = text;
      }

      // Keep the extension running even if the panel window is closed.
      try {
        if (window.__adobe_cep__ && window.__adobe_cep__.dispatchEvent) {
          window.__adobe_cep__.dispatchEvent({
            type: "com.adobe.csxs.events.Persistent",
            scope: "APPLICATION",
            appId: "",
            extensionId: PANEL_ID,
            data: ""
          });
        }
      } catch (_) {}

      function evalHost(expr, callback) {
        if (!window.__adobe_cep__ || !window.__adobe_cep__.evalScript) {
          callback({ ok: false, error: "CEP ExtendScript bridge is unavailable" });
          return;
        }
        window.__adobe_cep__.evalScript(expr, function (raw) {
          if (!raw || raw === "EvalScript error.") {
            callback({ ok: false, error: "Premiere Pro ExtendScript failed" });
            return;
          }
          try {
            callback(JSON.parse(raw));
          } catch (err) {
            callback({ ok: false, error: "invalid response from Premiere Pro: " + raw });
          }
        });
      }

      function handleRequest(line, respond) {
        var req;
        try {
          req = JSON.parse(line);
        } catch (err) {
          respond({ ok: false, error: "invalid JSON" });
          return;
        }
        var command = req.command;
        if (command === "hello") {
          respond({ ok: true, result: { version: VERSION } });
        } else if (command === "state") {
          evalHost("Soundiver.state()", respond);
        } else if (command === "place") {
          setStatus("Spotting…");
          var arg = JSON.stringify(JSON.stringify(req));
          evalHost("Soundiver.place(" + arg + ")", function (answer) {
            setStatus(answer.ok ? "Ready on port " + PORT : "Error: " + (answer.error || "unknown"));
            respond(answer);
          });
        } else {
          respond({ ok: false, error: "unknown command " + command });
        }
      }

      var server = null;
      function listen() {
        var s = net.createServer(function (socket) {
          var buffer = "";
          socket.setEncoding("utf8");
          socket.on("data", function (chunk) {
            buffer += chunk;
            var idx;
            while ((idx = buffer.indexOf("\n")) !== -1) {
              var line = buffer.slice(0, idx);
              buffer = buffer.slice(idx + 1);
              handleRequest(line, function (answer) {
                if (!socket.destroyed) {
                  socket.write(JSON.stringify(answer) + "\n");
                }
              });
            }
          });
          socket.on("error", function () {});
        });

        s.on("error", function () {
          try { s.close(); } catch (_) {}
          setStatus("Waiting for port " + PORT + "…");
          setTimeout(listen, 2000);
        });

        s.listen(PORT, "127.0.0.1", function () {
          server = s;
          setStatus("Ready on port " + PORT);
        });
      }

      window.addEventListener("beforeunload", function () {
        if (server) {
          try { server.close(); } catch (_) {}
        }
      });

      listen();
    })();
    """#

    static let hostSource = #"""
    // Soundiver's ExtendScript (ES3) host for Adobe Premiere Pro.
    var Soundiver = (function () {
      var TICKS_PER_SECOND = 254016000000;

      function escapeString(s) {
        return '"' + String(s)
          .replace(/\\/g, "\\\\")
          .replace(/"/g, '\\"')
          .replace(/\n/g, "\\n")
          .replace(/\r/g, "\\r")
          .replace(/\t/g, "\\t") + '"';
      }

      function toJSON(value) {
        if (value === null || value === undefined) return "null";
        var t = typeof value;
        if (t === "boolean") return value ? "true" : "false";
        if (t === "number") return isFinite(value) ? String(value) : "0";
        if (t === "string") return escapeString(value);
        if (value instanceof Array) {
          var arr = [];
          for (var i = 0; i < value.length; i++) arr.push(toJSON(value[i]));
          return "[" + arr.join(",") + "]";
        }
        var pairs = [];
        for (var k in value) {
          if (value.hasOwnProperty(k) && value[k] !== undefined) {
            pairs.push(escapeString(k) + ":" + toJSON(value[k]));
          }
        }
        return "{" + pairs.join(",") + "}";
      }

      function ok(result) { return toJSON({ ok: true, result: result }); }
      function fail(code, message) { return toJSON({ ok: false, error: message, code: code || "" }); }

      function sampleRateOf(seq) {
        try {
          var settings = seq.getSettings();
          if (settings && settings.audioSampleRate !== undefined) {
            var sr = settings.audioSampleRate;
            if (typeof sr === "number" && sr > 0) return sr;
            if (sr && sr.ticks) {
              var ticks = Number(sr.ticks);
              if (ticks > 0) return Math.round(TICKS_PER_SECOND / ticks);
            }
            if (sr && sr.seconds > 0) return Math.round(1 / sr.seconds);
          }
        } catch (_) {}
        return 0;
      }

      function trackChannelsOf(seq) {
        try {
          var settings = seq.getSettings();
          if (settings && settings.audioChannelCount && settings.audioChannelCount >= 2) {
            return Number(settings.audioChannelCount);
          }
        } catch (_) {}
        return 2;
      }

      function findOrCreateBin(name) {
        var root = app.project.rootItem;
        for (var i = 0; i < root.children.numItems; i++) {
          var child = root.children[i];
          if (child.type === ProjectItemType.BIN && child.name === name) {
            return child;
          }
        }
        return root.createBin(name);
      }

      function normalizePath(p) {
        return String(p || "").replace(/\\/g, "/");
      }

      function findImportedItem(bin, path) {
        var target = normalizePath(path);
        var base = target.split("/").pop();
        var fallback = null;
        for (var i = bin.children.numItems - 1; i >= 0; i--) {
          var item = bin.children[i];
          if (item.type === ProjectItemType.BIN) continue;
          var mediaPath = "";
          try { mediaPath = normalizePath(item.getMediaPath()); } catch (_) {}
          if (mediaPath === target) return item;
          if (!fallback && mediaPath.split("/").pop() === base) fallback = item;
        }
        return fallback;
      }

      function clipEndAt(track, item, position, fallbackDuration) {
        try {
          var clips = track.clips;
          for (var i = clips.numItems - 1; i >= 0; i--) {
            var clip = clips[i];
            if (clip.projectItem && clip.projectItem.nodeId === item.nodeId && Math.abs(clip.start.seconds - position) < 0.02) {
              return clip.end.seconds;
            }
          }
        } catch (_) {}
        return position + (fallbackDuration || 0);
      }

      return {
        state: function () {
          try {
            if (!app.project) return fail("noProject", "No project is open in Premiere Pro.");
            var seq = app.project.activeSequence;
            if (!seq) return fail("noSequence", "Open a sequence in Premiere Pro first.");

            var channelCount = trackChannelsOf(seq);
            var tracks = [];
            for (var i = 0; i < seq.audioTracks.numTracks; i++) {
              var track = seq.audioTracks[i];
              var targeted = false;
              try { targeted = !!track.isTargeted(); } catch (_) {}
              if (!targeted) continue;
              var locked = false;
              try { locked = !!track.isLocked(); } catch (_) {}
              tracks.push({
                index: i,
                name: track.name || ("Audio " + (i + 1)),
                channels: channelCount,
                locked: locked
              });
            }

            var pos = seq.getPlayerPosition();
            return ok({
              tracks: tracks,
              cursor: pos ? pos.seconds : 0,
              sampleRate: sampleRateOf(seq)
            });
          } catch (err) {
            return fail("error", String(err));
          }
        },

        place: function (jsonStr) {
          try {
            if (!app.project) return fail("noProject", "No project is open in Premiere Pro.");
            var seq = app.project.activeSequence;
            if (!seq) return fail("noSequence", "Open a sequence in Premiere Pro first.");

            var req = eval("(" + jsonStr + ")");
            var position = Number(req.position) || 0;
            var parts = req.parts || [];
            if (!parts.length) return fail("error", "no parts to spot");

            var paths = [];
            for (var i = 0; i < parts.length; i++) {
              var idx = Number(parts[i].track);
              if (idx < 0 || idx >= seq.audioTracks.numTracks) {
                return fail("error", "the tracks changed in Premiere Pro");
              }
              var t = seq.audioTracks[idx];
              if (t.isLocked && t.isLocked()) {
                return fail("locked", "“" + (t.name || ("Audio " + (idx + 1))) + "” is locked in Premiere Pro.");
              }
              paths.push(parts[i].path);
            }

            var bin = findOrCreateBin("Soundiver");
            var imported = app.project.importFiles(paths, true, bin, false);
            if (!imported) return fail("error", "Premiere Pro couldn't import the audio file");

            var maxEnd = position;
            for (var j = 0; j < parts.length; j++) {
              var part = parts[j];
              var item = findImportedItem(bin, part.path);
              if (!item) return fail("error", "couldn't find imported clip in Premiere Pro");
              if (part.name) item.name = part.name;
              var audioTrack = seq.audioTracks[Number(part.track)];
              audioTrack.overwriteClip(item, position);
              var end = clipEndAt(audioTrack, item, position, Number(part.duration) || 0);
              if (end > maxEnd) maxEnd = end;
            }

            return ok({ start: position, end: maxEnd });
          } catch (err) {
            return fail("error", String(err));
          }
        }
      };
    })();
    """#
}
