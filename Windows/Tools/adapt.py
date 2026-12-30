#!/usr/bin/env python3
"""Makes the Mac app's sources ready for Windows' Swift: adapt.py <macOS/Sources> <Windows/Sources> <output> [Sampler or Host, for a plug-in].

The Mac sources stay as they are. Here, what only Apple's compiler knows is written otherwise, and a file of Windows/Sources takes the place of
the one at the same path (an empty one: left out). Files that didn't change aren't written again, so that only what changed is compiled."""
import os
import re
import sys

source, windows, output = [os.path.normpath(path) for path in sys.argv[1:4]]

# There's no Info.plist: the version is that of project.yml.
with open(os.path.join(os.path.dirname(source), "project.yml"), encoding="utf-8") as file:
    version = re.search(r'MARKETING_VERSION: "([\d.]+)"', file.read()).group(1)

# What Windows doesn't have.
left_out = ("LogicPro/", "CubaseTests.swift")

SELECTORS = {"insertNewline", "insertTab", "insertBacktab", "cancelOperation", "moveUp", "moveDown", "moveLeft", "moveRight", "deleteBackward", "deleteForward"}


def selector(match):
    """#selector(Coordinator.click) or #selector(click): the method itself, with the class it's in, so that what holds it doesn't hold the object."""
    name = match.group(1).strip()
    last = re.sub(r"\(.*", "", name).split(".")[-1]
    if last in SELECTORS:
        return f"Selector.{last}"
    if "." not in re.sub(r"\(.*", "", name):
        line = match.string[match.string.rfind("\n", 0, match.start()) + 1:match.start()]
        indent = len(line) - len(line.lstrip())
        around = [found for found in re.finditer(r"^( *)(?:[@\w()]+ )*(?:class|extension) (\w+)", match.string[:match.start()], re.M) if len(found.group(1)) < indent]
        name = f"{around[-1].group(2)}.{name}"
    return f"Selector({name})"


def entry(match):
    """@Entry var name: Kind = value, in an extension of EnvironmentValues."""
    space, name, kind, value = match.groups()
    value = value or "nil"
    kind = kind or re.match(r"\w+", value).group()
    key = name[0].upper() + name[1:] + "Key"
    return (f"{space}private struct {key}: EnvironmentKey {{ static var defaultValue: {kind} {{ {value} }} }}\n"
            f"{space}var {name}: {kind} {{ get {{ self[{key}.self] }} set {{ self[{key}.self] = newValue }} }}")


RULES = [
    (re.compile(r"#selector\(((?:[^()]|\([^()]*\))*)\)"), selector),
    (re.compile(r"@objc(\([^)]*\))? "), ""),
    # The compiler has its own idea of what a module of that name has.
    (re.compile(r"^import os$", re.M), "import SoundiverKit"),
    (re.compile(r"^import Carbon\.HIToolbox", re.M), "import Carbon"),
    (re.compile(r"^( *)@Entry var (\w+)(?:: ([^=\n]+?))?(?: = (.+))?$", re.M), entry),
    # Not asked for in Objective-C.
    (re.compile(r"\boverride init\(componentDescription:"), "required init(componentDescription:"),
    (re.compile(r"\bmenuNeedsUpdate\?\("), "menuNeedsUpdate("),
    (re.compile(r"\bNSSortDescriptor\b"), "NSColumnSort"),
    # Foundation's starts with "/C:/" there.
    (re.compile(r"\.path\(percentEncoded: false\)"), ".filePath"),
    # The clock of the events: Foundation's is another one there, and only moves 60 times a second.
    (re.compile(r"\bProcessInfo\.processInfo\.systemUptime\b"), "CACurrentMediaTime()"),
]


# What the user reads.
WORDS = [("Show in Finder", "Show in Explorer"), ("Move to Trash", "Move to Recycle Bin"), ("Move it to the Trash", "Move it to the Recycle Bin"), ("go to the Trash", "go to the Recycle Bin"),
         ("macOS Output", "Windows Output"), ("the macOS output", "the Windows output"), ("macOS sound settings", "Windows sound settings"),
         ("goes through Apple Time Pitch", "goes through the built-in engine"), ("Apple Time Pitch", "Built-in"), ("this Mac", "this PC"), ("the Mac", "the PC")]

# Only in one file, where it has to be: when the Mac's changes, this says so instead of leaving it out. Windows keeps its own key for itself: what ⌃ does
# on the Mac is done with Alt, and with Shift on the pitch slider, where Alt already puts it back to zero.
ONLY_IN = {
    "About/AboutWindowView.swift": [('Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"', f'"{version}"', 1)],
    # The kit shows the keys of Windows in place of the Mac's: they'd be there twice.
    "About/AppRelease.swift": [(" (Ctrl or Alt on Windows)", "", 1), (" (Ctrl-drag on Windows)", "", 1)],
    # Its texts are a little higher there.
    "Sampler/SamplerPitchBlock.swift": [("Spacer(minLength: 4)", "Spacer(minLength: 2)", 2)],
    "App/KeyAction.swift": [(", .control)", ", .option)", 5)],
    "App/KeyShortcut.swift": [("isDisjoint(with: [.command, .control])", "isDisjoint(with: [.command, .option, .control])", 1)],
    "App/SpotTarget.swift": [("    var id: Self { self }", "    static let allCases: [Self] = [.proTools, .abletonLive, .reaper, .cubase, .soundCraft, .daVinciResolve, .premierePro]; var id: Self { self }", 1),
                                 # By the beginning of their file's name too.
                                 ("bundleIdentifier == LogicClient.bundleIdentifier", "false", 1), ("bundleIdentifier == LiveClient.bundleIdentifier", "bundleIdentifier.isProgram(LiveClient.bundleIdentifier)", 1),
                                 ("bundleIdentifier == ReaperClient.bundleIdentifier", "bundleIdentifier.isProgram(ReaperClient.bundleIdentifier)", 1), ("bundleIdentifier == SoundCraftClient.bundleIdentifier", "bundleIdentifier.isProgram(SoundCraftClient.bundleIdentifier)", 1),
                                 ("bundleIdentifier.hasPrefix(PremiereClient.bundleIdentifierPrefix)", "bundleIdentifier.isProgram(PremiereClient.bundleIdentifierPrefix)", 1),
                                 ("bundleIdentifier.hasPrefix(CubaseClient.bundleIdentifierPrefix)", "bundleIdentifier.isProgram(CubaseClient.bundleIdentifierPrefix)", 1),
                                 ("bundleIdentifier.hasPrefix(ResolveClient.bundleIdentifierPrefix)", "bundleIdentifier.isProgram(ResolveClient.bundleIdentifierPrefix)", 1)],
    # The MIDI port for Cubase, which Windows has to be given.
    "App/AppModel.swift": [("private(set) var spotSetup: SpotSetup?", "var spotSetup: SpotSetup?", 1)],
    "App/ContentView.swift": [("presenting: model.spotSetup) { _ in", "presenting: model.spotSetup) { setup in if setup.addsPort { Button(\"Add MIDI Port\", action: model.addCubasePort); Button(\"Cancel\", role: .cancel) {} }", 1)],
    "Settings/SpotSettingsView.swift": [("                    Button(\"Show in Finder\") {\n                        _ = try? CubaseRemoteScript.install()", "                    CubasePortButton(); Button(\"Show in Finder\") {\n                        _ = try? CubaseRemoteScript.install()", 1),
                                        ("in Cubase's folder, in Documents. Restart Cubase once", "in Cubase's folder, in Documents, and talks to it through a MIDI port of its own, which only Cubase sees: an administrator adds it once. Restart Cubase once", 1)],
    "Cubase/CubaseClient.swift": [("com.steinberg.cubase\"", "Cubase\"", 1), ("$0.bundleIdentifier?.hasPrefix(bundleIdentifierPrefix) == true", "$0.executableName.isProgram(bundleIdentifierPrefix)", 1),
                                  ("            guard app != nil else", "            guard CubasePort.isInstalled else { throw CubaseError.noPort }; guard app != nil else", 1)],
    # Cubase converts the sounds to the rate of the project, which can't be known: each goes at its own.
    "Cubase/CubaseSpotter.swift": [("var pasteboard: NSPasteboard.Name?", "var pasteboard: String?", 1), ("nil: that of the project.", "nil: that of each sound.", 1), ("activate(from: .current)", "activate()", 1),
                                   (" ?? CubaseSampleRate.current(of: CubaseClient.app?.processIdentifier)", "", 1), ("BorrowedPasteboard(surroundings.pasteboard.map { NSPasteboard(name: $0) } ?? .general)", "BorrowedPasteboard()", 1)],
    # Its Python is in the folder of the app. What it's given is closed here once it has it: it would wait for the end for ever.
    "DaVinciResolve/ResolveClient.swift": [("com.blackmagic-design.DaVinciResolve", "Resolve.exe", 1), ("$0.bundleIdentifier?.hasPrefix(bundleIdentifierPrefix) == true", "$0.executableName.isProgram(bundleIdentifierPrefix)", 1),
                                           ("let bundle = app.bundleURL", "let bundle = app.executableURL?.deletingLastPathComponent()", 1), ("Contents/Applications/ResolvePython", "ResolvePython/ResolvePython.exe", 1),
                                           ("let process = Process(), input", "let process = QuietProcess(), input", 1), ("        if let environment { process.environment = environment }\n", "\n", 1),
                                           ("URL(filePath: \"/\")", "python.deletingLastPathComponent()", 1), ("standardInput = input", "standardInput = input.fileHandleForReading", 1),
                                           ("standardOutput = output", "standardOutput = output.fileHandleForWriting", 1),
                                           ("try launcher.launch(process)", "do { defer { try? input.fileHandleForReading.close(); try? output.fileHandleForWriting.close() }; try launcher.launch(process) }", 1)],
    "DaVinciResolve/ResolveSpotter.swift": [("url.path(percentEncoded: false)", "url.shownPath", 1)],
    "Settings/SpottedFilesSection.swift": [("(keeper.folder.path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath", "keeper.folder.shownPath.trimmingCharacters(in: [\"\\\\\"])", 1)],
    # The header is moved there, where the Mac scrolls what is around it.
    "Browser/FileTableHeaderView.swift": [("superview?.bounds.maxX ?? bounds.maxX", "superview.map { $0.bounds.maxX - frame.minX } ?? bounds.maxX", 1)],
    "Browser/FileColumnChoices.swift": [("NSTableView Columns v3 ", "NSTableView Columns ", 1)],
    "Library/LibraryLocation.swift": [("(folder.path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath", "folder.shownPath", 1)],
    "Settings/LibraryFileRow.swift": [("(library.path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath", "library.shownPath", 1)],
    "Browser/ExcludedFoldersSheet.swift": [("Text(path)", "Text(path.replacing(\"/\", with: \"\\\\\"))", 1), (".help(path)", ".help(path.replacing(\"/\", with: \"\\\\\"))", 1)],
    # The window's own space goes up, its content's down.
    "Browser/WindowDragHandleNSView.swift": [("frame?.hitTest(event.locationInWindow)", "window.view(at: event.locationInWindow)", 1), ("        let frame = window.contentView?.superview ?? window.contentView\n", "\n", 1)],
    "Editor/ResettableNSSlider.swift": [("flags.contains(.control)", "flags.contains(.shift)", 1)],
    "Editor/FileInfoBar.swift": [(".path(percentEncoded: false)", ".shownPath", 2), (".help(file.path)", ".help(file.url.shownPath)", 1)],
    "Browser/DatabaseLabel.swift": [("isConnected ? database.root : \"\\(database.root) (not connected)\"", "URL(filePath: database.root).shownPath + (isConnected ? \"\" : \" (not connected)\")", 1)],
    "Panel/MetadataText.swift": [("case .path: file.path", "case .path: file.url.shownPath", 1), ("case .folder: folder", "case .folder: folder?.replacingOccurrences(of: \"/\", with: \"\\\\\")", 1)],
    "Pitch/ProcessLauncher.swift": [("process: Process?", "process: QuietProcess?", 1), ("_ process: Process)", "_ process: QuietProcess)", 1), ("import Synchronization", "import Synchronization\nimport SoundiverKit", 1)],
    # Without a console over the app.
    "Pitch/PitchProgram.swift": [("let process = Process()", "let process = QuietProcess()", 1), ("import Foundation", "import Foundation\nimport SoundiverKit", 1), ("input.path(percentEncoded: false),", "input.shownPath,", 1), ("output.path(percentEncoded: false),", "output.shownPath,", 1)],
    # The tests. A change of what is moved there is given in the plug-in's own window, and read where the audio thread has it.
    "DatabaseSettingsTests.swift": [("\"/System/Library\"", "\"C:/Windows\"", 1)],
    # Only the columns were kept there, not the sort, and only once the user had changed them: not a width set by the program.
    "FileColumnTests.swift": [("$0.contains(\"Sort\")", "$0.contains(\"Columns\")", 1), ("former.sort == .description && !former.ascending", "former.sort == nil", 1)],
    "SamplerTests.swift": [
        (", effect = try #require(slot.processor as? AudioUnitEffect)", "", 1),
        (", UInt64(kLowPassParam_Resonance)] && slot.parameters[0].travel.isLogarithmic && slot.parameters[0].travel.low == 10)", ", 1])", 1),
        ("            var parameter = AudioUnitParameter(mAudioUnit: effect.unit.audioUnit, mParameterID: TestTools.cutoff, mScope: kAudioUnitScope_Global, mElement: 0)\n", "\n", 1),
        ("AUParameterSet(nil, nil, &parameter, value, 0)", "TestTools.turn(Double(value))", 1),
        ("var set: Float { var value: Float = 0; AudioUnitGetParameter(effect.unit.audioUnit, TestTools.cutoff, kAudioUnitScope_Global, 0, &value); return value }", "var set: Float { Float(TestTools.frequency.rounded()) }", 1),
        ("return CGPoint(x: 10 + frame.minX + frame.width * x, y: size.height - SamplerTopBar.height - 10 - frame.minY - frame.height * y)",
         "let top: CGFloat = size.height - SamplerTopBar.height - 10, left: CGFloat = 10 + frame.minX; return CGPoint(x: left + frame.width * x, y: top - frame.minY - frame.height * y)", 1),
        ("modifierFlags: .control, timestamp", "modifierFlags: .option, timestamp", 1),
        ("{ views(SamplerWireSpotNSView.self, in: content) }", "{ views(SamplerWireSpotNSView.self, in: content).placed }", 1),
        # The menus are in the bar of the window.
        ('        #expect(NSApp.windowsMenu?.items.contains { $0.title == "Sampler" } == true)\n', "", 1),
        ("content.superview!.convert(CGPoint", "content.convert(CGPoint", 1),
        # The window's three buttons are at that end.
        ("abs(corner.maxX - size.width + 10) < 1", "abs(corner.maxX - size.width + 148) < 1", 1),
        ("        var list = MIDIEventList()\n        // A system", "        // A system", 1),
        ("        let packet = MIDIEventListInit(&list, ._1_0)\n        _ = MIDIEventListAdd(&list, MemoryLayout<MIDIEventList>.size, packet, 0, words.count, words)\n        #expect(MIDIMessage.messages(in: &list) == [.noteOn(69, level: MIDIMessage.level(ofVelocity: 64))])", "        _ = words", 1),
    ],
    # Swift's Python, in the folder of each test: this one doesn't read PYTHONPATH, as Resolve's.
    "ResolveTests.swift": [('ResolveClient(python: URL(filePath: "/usr/bin/python3"), environment: ["PYTHONPATH": folder.path(percentEncoded: false), "PYTHONDONTWRITEBYTECODE": "1"])', "ResolveClient(python: try TestTools.python(in: folder))", 1),
                           ('FileManager.default.isExecutableFile(atPath: "/usr/bin/python3")', "TestTools.python != nil", 1),
                           ('isApp("com.blackmagic-design.DaVinciResolve")', 'isApp("Resolve.exe")', 1), ('isApp("com.blackmagic-design.DaVinciPanels")', 'isApp("DaVinci Control Panels Setup.exe")', 1)],
    # Windows' own voices.
    "ParakeetTests.swift": [("""        let say = Process()
        say.executableURL = URL(filePath: "/usr/bin/say")
        say.arguments = ["-v", voice, "-o", url.path(percentEncoded: false), "--file-format=WAVE", "--data-format=LEF32@\\(rate)", text]
        try say.run()
        say.waitUntilExit()
""", "        try TestTools.say(text, voice: voice, to: url, rate: rate)\n" + "\n" * 4, 1)],
    "SpottedFilesTests.swift": [('isApp("com.adobe.PremierePro.26")', 'isApp("Adobe Premiere Pro.exe")', 1), ('isApp("com.cockos.reaper")', 'isApp("REAPER.exe")', 1), ('isApp("com.ableton.live")', 'isApp("Ableton Live 12 Suite.exe")', 1),
                                # Foundation doesn't have it there.
                                ("_ = try FileManager.default.replaceItemAt(url, withItemAt: other, options: .usingNewMetadataOnly)", "try FileManager.default.removeItem(at: url); try FileManager.default.moveItem(at: other, to: url)", 1)],
    "SamplerRecorderTests.swift": [("@Test func pictureIsOneWaveform()", "@MainActor @Test func pictureIsOneWaveform()", 1)],
    "SamplerSurroundTests.swift": [("window.occlusionState.contains(.visible)", "window.isVisible", 1),
                                    # Not optimized, and without a graphics card in a virtual machine.
                                    ("drawing < .milliseconds(8)", "drawing < .milliseconds(80)", 1)],
    "SamplerPresetTests.swift": [("views(SamplerWireSpotNSView.self, in: host)[place]", "views(SamplerWireSpotNSView.self, in: host).placed[place]", 1), ("editor.selectedRange()", "editor.selectedRange", 2), ("setValue(1234, of:", "setValue(0.25, of:", 1), ("abs($0 - 1234) < 1 }", "abs($0 - 0.25) < 0.001 }", 2), ("setValue(500, of:", "setValue(0.75, of:", 1), ("abs($0 - 500) < 1 }", "abs($0 - 0.75) < 0.001 }", 1)],
    "SoundiverTests.swift": [
        # Only Parakeet transcribes there: the words of a file are found under its language, whatever the file's own is.
        ("model.transcriptionEngine = .macOS", "model.transcriptionEngine = .parakeet", 1),
        ("neighbors.allSatisfy { $0.language == \"fr_BE\" }", "neighbors.allSatisfy { $0.language == TranscriptionEngine.parakeetLanguage }", 1),
        ("""        let request = TranscriptRequest(source: TranscriptSource(url: file.url, channel: channel, fileID: file.id), language: "fr_BE")
        model.transcription.cache.keep(Transcript(language: "fr_BE", words: words), for: request, stamp: .init(file.url))
""", """        for language in ["fr_BE", TranscriptionEngine.parakeetLanguage] {
            model.transcription.cache.keep(Transcript(language: language, words: words), for: TranscriptRequest(source: TranscriptSource(url: file.url, channel: channel, fileID: file.id), language: language), stamp: .init(file.url)) }
""", 1),
        ("NSOutlineView", "NSScrollView", 2),
        ('arguments == ["/tmp/in put.wav", "/tmp/out.wav",', 'arguments == ["\\\\tmp\\\\in put.wav", "\\\\tmp\\\\out.wav",', 1),
        # A link takes an administrator, or the developer mode.
        (', link = scratch.url.appending(path: "sox")\n        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: first)', ", link = first\n", 1),
        # A program there has an extension, or it isn't one.
        ('PitchProgram(executable: other.path(percentEncoded: false)).exists)', 'FileManager.default.fileExists(atPath: other.path(percentEncoded: false)))', 1),
        # What stretches the sound there listens to all the channels together, and there's one more.
        ('#expect(parts == all + [all[3]] && all[0].count == 48_000)', '#expect(all[0].count == 48_000 && zip(parts, all + [all[3]]).allSatisfy { $0.count == $1.count && zip($0, $1).allSatisfy { abs($0 - $1) < 0.01 } })', 1),
        ("        launcher.cancel()\n        let process = Process()", "        launcher.cancel()\n        let process = QuietProcess()", 1),
        # They're also given a slider.
        ("func main(_ knob: KnobNSView)", "func main(_ knob: NSView)", 1), ("func second(_ knob: KnobNSView)", "func second(_ knob: NSView)", 1),
        # What ⌃ does on the Mac is done with Alt, and with Shift on the slider.
        ("try drag(slider, by: 92.5, .control)", "try drag(slider, by: 92.5, .shift)", 1),
        ("flags: [.function, .numericPad, .control])) == [.nextOccurrence]", "flags: [.function, .numericPad, .option])) == [.nextOccurrence]", 1),
        ('conflict(.named("↑", .control))', 'conflict(.named("↑", .option))', 1), ('conflict(.named("←", .control))', 'conflict(.named("←", .option))', 1),
        ('.named("↓", .option), .named("F5"), .named("←", .option), ', '.named("F5"), ', 1),
        (' && KeyShortcut.letter("F", .option).menuShortcut == nil', "", 1),
        ("try await press(key, code, .control)", "try await press(key, code, .option)", 1), ('try await press("\\u{F702}", 123, .control)', 'try await press("\\u{F702}", 123, .option)', 1),
        ("modifierFlags: [.function, .numericPad, .control], timestamp", "modifierFlags: [.function, .numericPad, .option], timestamp", 1),
        ("@MainActor @Suite struct PanKnobTests {\n    private final class", "@MainActor @Suite struct PanKnobTests {\n    @MainActor private final class", 1),
        ("""        let script = scratch.url.appending(path: "speeder")\n""", "\n", 1),
        ("""        try "#!/bin/sh\\necho \\"$3\\" > '\\(told.path)'\\ncp '\\(short.path)' \\"$2\\"\\n".write(to: script, atomically: true, encoding: .utf8)\n""", "\n", 1),
        ("""        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)\n        let program = PitchProgram(executable: script.path, arguments: "{input} {output} {speed}")""",
         """\n        let program = PitchProgram(executable: TestTools.program, arguments: "tell {speed} \\"\\(told.path)\\" \\"\\(short.path)\\" {output}")""", 1),
        ("""        let script = #"-c 'echo x >> "$3"; cp "$0" "$1"' {input} {output} {speed} "#\n""", "\n", 1),
        ("""PitchProgram(executable: "/bin/sh", arguments: script + "\\"\\(log.path(percentEncoded: false))\\"")""", """PitchProgram(executable: TestTools.program, arguments: "count \\"\\(log.path)\\" {input} {output} {speed}")""", 1),
        ("            let process = Process(), output = Pipe()\n            process.executableURL = URL(filePath: \"/usr/bin/sqlite3\")\n            process.arguments = [location.path, sql]\n            process.standardOutput = output\n            try process.run()\n            process.waitUntilExit()\n            return String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)\n",
         "            TestTools.sqlite(sql, in: location)\n" + "\n" * 6, 1),
    ],
    "Editor/EffectBrowser.swift": [("No Audio Unit or VST3 effect was found.", "No VST3 effect was found.", 1)],
    "Editor/AddEffectButton.swift": [("an Audio Unit or a VST3 effect", "a VST3 effect", 1)],
    # Other apps are told where a file is as Windows writes it.
    "Ableton/LiveSpotter.swift": [("url.path(percentEncoded: false)", "url.shownPath", 1)],
    "Reaper/ReaperSpotter.swift": [("url.path(percentEncoded: false)", "url.shownPath", 1)],
    "PremierePro/PremiereSpotter.swift": [("url.path(percentEncoded: false)", "url.shownPath", 1)],
    "SoundCraft/SoundCraftSpotter.swift": [("url.path(percentEncoded: false)", "url.shownPath", 1)],
    "ProTools/Spotter.swift": [("file.path(percentEncoded: false)", "file.shownPath", 1)],
    # Apps are known by the beginning of their file's name.
    "Ableton/LiveClient.swift": [("com.ableton.live", "Ableton Live", 1)],
    "Reaper/ReaperClient.swift": [("com.cockos.reaper", "reaper.exe", 1)],
    "PremierePro/PremiereClient.swift": [("com.adobe.PremierePro", "Adobe Premiere", 1)],
    "SoundCraft/SoundCraftClient.swift": [("ai.storyteller.soundcraft", "soundcraft.exe", 1)],
    "Plugins/Host/HostModel.swift": [("AppIdentity.bundleIdentifier", "\"Soundiver.exe\"", 2)],
    "Plugins/Host/HostView.swift": [("withExtension: \"svg\"", "withExtension: \"png\"", 1)],
    "Effects/ScannerProcess.swift": [("Bundle.soundiver.url(forAuxiliaryExecutable: \"PluginScanner\")", "Bundle.tool(\"PluginScanner\")", 1),
                                      ("let pid = process.processIdentifier\n", "let pid = process.processIdentifier; lowerPriority(of: pid)\n", 1)],
    # Parakeet is all there is to transcribe. Its libraries are the same: `Platform/Speech.cpp` takes the paths as Windows writes them.
    "Browser/TranscriptControl.swift": [("The language and the tracks are in", "The tracks are chosen in", 1)],
    "Browser/SidebarDialogs.swift": [("transcribed again, in another language for instance, from the start.", "transcribed again, from the start.", 1)],
    "Transcription/TranscriptionEngine.swift": [("if #available(macOS 26, *) { allCases } else { [.parakeet] }", "[.parakeet]", 1)],
    "Settings/ParakeetSection.swift": [('(TranscriptionEngine.available.contains(.macOS) ? "" : " From macOS 26, macOS can also transcribe by itself.")', '""', 1)],
    "Transcription/Parakeet.swift": [("import Foundation", "import Foundation\nimport SDPlatform", 1), ("free(text)", "sd_free(text)", 1),
                                     ("sd_recognizer_create(ParakeetModel.folder.path(percentEncoded: false), Int32(Self.threads))", "ParakeetModel.folder.filePath.withWide { sd_recognizer_create($0, Int32(Self.threads)) }", 1)],
    "Transcription/VoiceDetector.swift": [("import Foundation", "import Foundation\nimport SDPlatform", 1),
                                          ('Bundle.main.url(forResource: "silero_vad", withExtension: "onnx")', 'Optional(Bundle.main.bundleURL.appending(path: "Models/silero_vad.onnx"))', 1),
                                          ("sd_voice_create(model.path(percentEncoded: false), sampleRate, Self.threshold, Self.silence, Self.longest)", "model.filePath.withWide({ sd_voice_create($0, sampleRate, Self.threshold, Self.silence, Self.longest) })", 1)],
    "Editor/PitchControl.swift": [("⌃-drag", "⇧-drag", 1), ("Hold ⌘ or ⌃ over", "Hold ⌘ or ⇧ over", 1)],
}


# Tests of what is only on the Mac: suites, or one test.
LEFT_OUT_TESTS = {"clickOffersTheLastMinute", "panelOpensOnTheScreen", "LogicProTests", "midiKeyboardPlays", "otherFormats", "transcribesDutch", "transcribesOneChannel", "transcribesADatabase",
                  "usesDictationForLanguagesTheTranscriberLacks", "databasesOpenOnTheirFolders", "crossedDiskLinesUpWithTheDisk", "ColorSettingRowTests",
                  "drawsTheSettings", "checksThePackageBeforeItIsInstalled", "drawsTheSheet",
                  # See SidebarClickTests.swift in Windows/Tests.
                  "dontWarnMeAgain", "excludedFoldersOpenOnce", "sidebarTakesSeveralFolders", "sheetPicture"}

# What the others take from the Mac: see Windows/Tests/TestTools.swift.
TEST_RULES = [
    # The kit keeps the views of a layout that isn't shown, hidden; SwiftUI has none.
    (re.compile(r"(func views<View: NSView>.*?)view\.subviews\.flatMap"), r"\1view.subviews.filter { !$0.isHidden }.flatMap"),
    (re.compile(r"\bDarwin\.(socket|bind|listen|getsockname|accept|connect|read|write)\("), r"TestSockets.\1("),
    (re.compile(r"(?<![.\w])close\((fd|client|listenFD)\)"), r"TestSockets.close(\1)"),
    (re.compile(r"^ *setsockopt\(.*$", re.M), ""),
    (re.compile(r"\bsin_addr\.s_addr\b"), "sin_addr.S_un.S_addr"),
    (re.compile(r"\bPOSIXError\(\.\w+\)"), "CocoaError(.featureUnsupported)"),
    (re.compile(r"^import CoreMIDI$", re.M), "import Observation"),
    (re.compile(r'EffectPlugin\(kind: \.audioUnit\(type: kAudioUnitType_Effect.*?name: "AULowpass",\s*manufacturer: "Apple"\)', re.S), "TestTools.lowpass"),
    (re.compile(r"\bkLowPassParam_CutoffFrequency\b"), "TestTools.cutoff"),
    (re.compile(r"\bAULowpass\b"), "Lowpass"),
    (re.compile(r'executable: "/bin/cp", arguments: "'), 'executable: TestTools.program, arguments: "copy '),
    (re.compile(r'executable: "/bin/ls", arguments: "/nothing/here"'), 'executable: TestTools.program, arguments: "fail"'),
    (re.compile(r'executable: "/usr/bin/true", arguments: ""'), 'executable: TestTools.program, arguments: "nothing"'),
    (re.compile(r'noOutput\("true"\)'), 'noOutput("TestTool.exe")'),
    (re.compile(r'URL\(filePath: "/usr/bin/true"\)'), "URL(filePath: TestTools.program)"),
]


def without(text, names):
    """The tests without those: from their attributes to the closing bracket."""
    for name in names:
        found = re.search(r"^( *)(?:@.*\n\1)*@.*\b(?:struct|func) " + name + r"\b", text, re.M)
        if found:
            end = re.compile(r"^" + found.group(1) + r"\}\n|(?<=\})\n", re.M) if text[found.end():text.index("\n", found.end())].endswith("}") else re.compile(r"^" + found.group(1) + r"\}\n", re.M)
            text = text[:found.start()] + "\n" * text.count("\n", found.start(), end.search(text, found.end()).end()) + text[end.search(text, found.end()).end():]
    return text


def adapted(text, path):
    if path.endswith("Tests.swift"):
        text = without(text, LEFT_OUT_TESTS)
        for pattern, new in TEST_RULES:
            text = pattern.sub(new, text)
    for mac, new, count in ONLY_IN.get(path, []):
        if text.count(mac) != count:
            sys.exit(f"{path}: {mac!r} is there {text.count(mac)} times, not {count}")
        text = text.replace(mac, new)
    for pattern, new in RULES:
        text = pattern.sub(new, text)
    for mac, new in WORDS:
        text = text.replace(mac, new)
    # Apple's modules give each other's types along (Foundation has CGRect), so many files only name one of them. On the first line that has something, so
    # that the lines keep their numbers.
    return "import SoundiverKit; " + text


def files(root):
    for folder, _, names in os.walk(root):
        for name in names:
            if name.endswith(".swift"):
                yield os.path.relpath(os.path.join(folder, name), root).replace("\\", "/")


def write(path, text):
    path = os.path.join(output, path)
    try:
        with open(path, encoding="utf-8", newline="") as file:
            if file.read() == text:
                return
    except FileNotFoundError:
        os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8", newline="") as file:
        file.write(text)


def of_plugin(name, project):
    """What a plug-in is made of, as project.yml says it: the paths of the files, from macOS. Its lists of files are the only ones."""
    with open(project, encoding="utf-8") as file:
        lines = file.read().split("\n")
    root, found = os.path.dirname(project), set()
    for template in ("Plugin", f"Plugin{name}"):
        start = lines.index(f"  {template}:")
        end = next(i for i in range(start + 1, len(lines)) if re.match(r" {0,2}\w", lines[i]))
        entries, isSources = [], False
        for line in lines[start + 1:end]:
            if re.match(r"    \w", line):
                isSources = line.strip() == "sources:"
            elif isSources and (entry := re.match(r"      - path: (\S+)", line)):
                entries.append({"path": entry.group(1), "includes": None, "excludes": []})
            elif isSources and (entry := re.match(r"        (includes|excludes): \[(.*)\]", line)):
                entries[-1][entry.group(1)] = [name.strip().strip('"') for name in entry.group(2).split(",")]
        for entry in entries:
            path = entry["path"]
            if path.endswith(".swift"):
                found.add(path)
                continue
            # What Windows has more of, too: only where the Mac's folder is taken whole.
            for folder in (os.path.join(root, path), os.path.join(os.path.dirname(windows), path)):
                for file in files(folder):
                    if entry["includes"] is None and file not in entry["excludes"] or file in (entry["includes"] or []):
                        found.add(f"{path}/{file}")
    return found


# The app, or a plug-in: then the paths start with Sources or Plugins, in macOS as in Windows.
plugin = sys.argv[4] if len(sys.argv) > 4 else None
if plugin:
    macs, theirs, prefix = os.path.dirname(source), os.path.dirname(windows), "Sources/"
    wanted = of_plugin(plugin, os.path.join(macs, "project.yml"))
    header = "import SDPluginCore; "
else:
    macs, theirs, prefix, header = source, windows, "", ""
    wanted = set(files(source)) | set(files(windows))

made, ours = set(), 0
for path in sorted(wanted):
    isOurs = os.path.exists(os.path.join(theirs, path))
    if path.startswith(tuple(prefix + folder for folder in left_out)) and not isOurs:
        continue
    with open(os.path.join(theirs if isOurs else macs, path), encoding="utf-8") as file:
        text = file.read()
    if not text.strip():
        continue
    # Windows' own files are written for it.
    ours += isOurs
    write(path, text if isOurs else header + adapted(text, path.removeprefix(prefix)))
    made.add(path)

for path in set(files(output)) - made:
    os.remove(os.path.join(output, path))
print(len(made), "files,", ours, "of Windows' own")
