# Soundiver for Windows

Notes for whoever works on the code, people and coding agents. Read `../macOS/AGENTS.md` first: each part works as it says, and only what differs is here. Paths are from this folder. When a change makes one of these notes wrong, correct it in the same change.

## Rules

- New features are made on the Mac first. Don't bring them here, nor test them on Windows, until the owner of the project says so: the Mac's sources can be ahead for a while, and `Tools/adapt.py` stopping is then to be expected.
- There is one version for Windows, the public one.
- The Mac's behaviour never changes for Windows. When a file mixes what is shared with what is Apple's, split it: what is Apple's goes in a file of its own, which Windows replaces.

## How it's made

Three layers, all built by `Tools/build.ps1`:

1. `Platform`: C++ with a C interface (`include/SDPlatform.h`, `include/SDAccelerate.h`), the only code that talks to Windows: windows and drawing (Direct2D, DirectWrite), sound (WASAPI), sound files (Media Foundation, dr_libs, our own reader for WAV, W64, RF64, AIFF and CAF), MIDI, VST3, speech, downloads.
2. `Kit`: the module `SoundiverKit`, in Swift: as much of SwiftUI, AppKit, AVFoundation, Core Audio and Accelerate as Soundiver uses, under their names, on the platform layer. Modules named after Apple's ("SwiftUI", "AppKit"…) only give it back, so that the Mac's `import`s work. What isn't used isn't there: a new API in the Mac's sources has to be added here. Small types that go together share a file, unlike in the rest of the repository; no two files have the same name.
3. The app: the Mac's `Sources`, through `Tools/adapt.py`.

`Tools/adapt.py`:

- a file at the same path in `Sources` replaces the Mac's, and isn't adapted; an empty one leaves it out;
- `RULES`: what Swift on Windows writes in another way; `WORDS`: what users read ("Finder" is "Explorer");
- `ONLY_IN`: replacements in one file, each with how many times it has to be there. When the Mac's file has changed, it stops and says so: look at the change, then correct the rule.

## To know

- Coordinates: up from the bottom in windows and AppKit views, as on the Mac; down from the top in `Platform`.
- Keys: `NSEvent.keyCode` is the Mac's code of that place on the keyboard. Ctrl is `.command`, Alt `.option`, the Windows key `.control`.
- `NSView.updateTrackingAreas` is only called as a view comes in a window, and again with its size for an area that isn't `.inVisibleRect`: the Mac's views make their areas there.
- A `List` whose selection is a `Set` takes several lines (`ListBox.pressed`): Ctrl for one more or one less, ⇧ from the last one clicked without it.
- Files dragged over a window go to the view in front that takes some (`NSView.dropView`), also when the clicks go through it.
- Paths: `URL.path` has "/" ("/C:/…" or "C:/…"). `URL.shownPath` is what Windows writes, for users and for other apps. `String.withWide` gives a string to the platform layer.
- A thread that uses COM calls `useCOM()` first.
- An app may write in the pixels of a `CGContext` (`data`), as Universe does for its dots: `sd_context_flush` only gives Direct2D's own drawing back to the memory when something was drawn since the last time (`SDContext.isTouched`), or it would go over them.
- A task of low priority has threads of low priority, as on the Mac. A program that is started doesn't: `lowerPriority(of:)`, for the `PluginScanner`s.
- To open the app again (`AppReopener`), it's started with "-reopen" and the number of the process that has to be gone first: only one at a time can run.
- `SOUNDIVER_SOFTWARE=1` draws with the processor, without the graphics driver: for virtual machines whose 3D driver doesn't work.
- Only what has changed is drawn again (`NSWindow.render`): without a graphics card, all of a window at each frame takes three cores. A view says it with `needsDisplay`, a layer when it's set, a box with `repaint()`, before what moves it changes and after; a box or a view that is placed elsewhere does it by itself. `NSWindow.invalidate()` is for all of the window. What draws past its own edges (a shadow, something shifted) needs its own `painted`. The window has two buffers: what changed in the last picture is drawn in the next one too. To check it, draw all of the window again after each picture and compare the pixels, with an area left out first, to see that the check sees it.
- `UserDefaults` crashes when it's given a `CGFloat`: the kit has its own `set` for them.
- `FileManager`'s enumerator forgets the folders that are left after `skipDescendants()` on a file: walk them with `contentsOfDirectory`.
- The preferences are named after the program: `%LOCALAPPDATA%\Soundiver.exe.plist`.
- The loop is the kit's (`NSApplication.turn`): it asks Foundation's for its timers, and the main thread's tasks, at each turn.
- A command (a pitch program) is started with `QuietProcess`: Foundation's `Process` opens a console over the app.
- Only one Soundiver at a time (`sd_app_hand_over`): a second one gives it the files it was opened with, and leaves. Not when it's given options ("-libraryPath"…).
- The windows of plug-ins float over the others without belonging to one: Windows brings an owner to the front with what it owns. Theirs is a hidden one (`sd_window_float`).
- The app is linked for `/SUBSYSTEM:WINDOWS`; without it, a console opens with it and `print` shows there.

## Effects

- `VST3Host` (C++, in `../macOS/Sources/Effects/VST3`) is the same on both systems; `Platform/VST3.cpp` gives it to Swift and `Platform/VST3Bundle.cpp` opens a bundle or a single file. `PluginScanner.exe` reads each one in a process of its own, as on the Mac.
- Class ids are always written as in a moduleinfo.json, not in the order that COM has them in memory (`PlaceInTUID`): chains made on one system are read on the other.
- Only what has code for the app's processor is listed (`sd_vst3_is_loadable`).
- A plug-in's window is a child window (`NativeView`, `sd_child_create`). The keys pressed there come to the app first (`takesForeignKey`), but not while a caret blinks there: something is being typed.

## Spotting

- An app is known by the beginning of its file's name ("Ableton Live 12 Suite.exe", `String.isProgram`). Windows doesn't say when one is closed: once `NSWorkspace.didTerminateApplicationNotification` is asked for, the kit looks at the processes every 3 seconds.
- REAPER: the same extension as on the Mac (`../macOS/ReaperPlugin/reaper_soundiver.cpp`), for x64 only: REAPER for ARM is ARM64EC and takes it too. Checked in REAPER 7.86 for ARM. Windows doesn't replace a DLL that is loaded: the former one is renamed.
- Logic Pro is left out (`left_out` in `adapt.py`; `Sources/LogicPro` stands in for what the rest of the app names).
- Cubase: the Mac's script and `CubaseSpotter`, as they are. An app can't make a virtual MIDI port before Windows' MIDI Services, so there is one of our own (`CubasePort`), a WinMM driver: a DLL for x64 (as Cubase, also on ARM) named in "Drivers32", that every app with MIDI loads, but that only has a port in a program whose name begins with "Cubase". What passes there goes by a named pipe of the session to `Sources/Cubase/CubasePort.swift` (`Platform/Pipe.cpp`), as JSON without its system exclusive bytes.
  - It takes an administrator, once: `Extensions\Soundiver MIDI Port.exe` (`CubasePort/setup.cpp`, with the DLL in it), started by "Add MIDI Port" in the alert that spotting shows (`CubaseError.noPort`) or in Spot Settings, which also removes it, as the uninstaller does.
  - WinMM doesn't take a path with a space there: the DLL is in `C:\Windows\Soundiver`. When it changes, so does the number in its name (`portFile`): a loaded DLL can't be replaced. The app then says that the port isn't there, and has it added again.
  - The rate of the project can't be known (ASIO doesn't say it, nor does the script): each sound goes at its own rate, and Cubase converts it, which the user has to turn on ("Convert and Copy to Project If Needed").
  - The clipboard is kept and given back whole, but what isn't memory (`sd_clipboard_keep`).
  - Checked in Cubase 15 for x64 on an ARM PC (`CUBASE_LIVE=1`, `CubasePortTests.spotsInCubase`, in a throwaway project). Not checked: other versions, Cubase with "Use WinRT MIDI", and Windows with its MIDI Services.
- DaVinci Resolve Studio: the Mac's script, run by the Python beside `Resolve.exe` (`ResolvePython\ResolvePython.exe`). It isn't told of PYTHONPATH, and reads its input in Windows' own encoding unless it's read as bytes. `ResolveTests` run the real script with Swift's Python and a stand-in for Resolve's module. Never tried with the real one: it doesn't open in the virtual machine, without a graphics card.
- Premiere Pro: the extension goes in `%APPDATA%\Adobe\CEP\extensions`, and `PlayerDebugMode` in the registry (HKCU\Software\Adobe\CSXS.N).

## Transcription

- Parakeet TDT 0.6b v3, reduced to 8 bits, run by sherpa-onnx and ONNX Runtime (`Platform/Speech.cpp`). Their DLLs are beside the app (`Tools/fetch-speech.ps1`: pinned, checked), and only loaded when something is transcribed. Windows has an older onnxruntime.dll of its own: ours is loaded first, by its path.
- All the rest is the Mac's, as "Parakeet" in `../macOS/AGENTS.md` says: `ParakeetModel`, `Parakeet`, `ParakeetTranscriber`, `VoiceDetector` and their settings (`ParakeetSection`). `Platform/Speech.cpp` is `SDSpeech.cpp` there: what is corrected in one is to be corrected in the other.
- Here there is no other engine (`TranscriptionEngine.available`), so nothing to choose, and `Transcriber` and `TranscriptionLanguages` only know Parakeet. `FileDownload` goes through WinHTTP. `SpeechDetector` is the Mac's, with a `SpeechListener` made of the same `VoiceDetector`.

## Updates

- As on the Mac (`../macOS/AGENTS.md`, "Updates"), with its own `UpdateInstaller`: the installer of the new version, run without a window (`/VERYSILENT`), goes where the former one is and with the same choices, closes the app if it's still there, and opens it again (`/RELAUNCH=1`, read in `Installer/Soundiver.iss`).
- A plug-in that a DAW has open can't be replaced: `sd_is_in_use` finds it before anything is downloaded, and the sheet says to close the DAW.
- `sd_download` also takes `http`, for a stand-in of GitHub (`-updateFeed`); the app only trusts `https://github.com` otherwise.

## Plug-ins (Sampler and Host)

- VST3 only. `Tools/build-plugins.ps1`, after `build.ps1` for the same processor, whose kit they have: `build/VST3/Soundiver Sampler.vst3` and `Soundiver Host.vst3`, each with a program for every processor that was built. AAX would need PACE's signature.
- The wrapper is the Mac's (`../macOS/Plugins/VST3/SDVST3.cpp`), over the C functions of `../macOS/Plugins/Common/PluginCore.h`. `Plugins` has what Windows replaces: the view, and where the preferences and the resources are. `Tools/adapt.py … Sampler` takes its list of files from the templates of `../macOS/project.yml`.
- Swift is in the plug-in (`-static-stdlib`): a DAW has nothing of it, and two plug-ins may have two versions. The kit is still the app's, made for Swift's DLLs, hence the `/NODEFAULTLIB` of the script. Swift's libraries are taken whole (`/WHOLEARCHIVE`): what is only looked up as it runs is otherwise left out without a word, and an `Atomic<Int>` has no type.
- The C++ runtime is beside the plug-in, in `Soundiver.CRT`, as an assembly that its manifest names: Windows doesn't look for DLLs in the folder of a plug-in otherwise. It can't be linked in, Swift's own objects refuse it.
- "Hosted" (`sd_is_hosted`): the loop is the DAW's. A hidden window with a timer (`sd_host_start`) runs the kit (`NSApp.hostedTurn`), and leaves the DAW at least as much time as it takes. The view is a child window (`NSWindow(inside:scale:)`); the keys it doesn't use go to the DAW. The DLL is never unloaded, from the moment it's loaded (`SDVST3View.cpp`): Swift's threads may still be in it, and Foundation never ends being unloaded (Cubase, which unloads what it has scanned, said that the plug-in didn't answer).
- The first plug-in has to be made on the main thread of the DAW, as they all do: it's Swift's main thread from then on.
- A DAW whose windows are dialogs keeps Esc, Tab and the arrows, unless the window asks for them (`WM_GETDLGCODE`). The keys that the plug-in doesn't use are posted to the DAW's window. REAPER takes Esc before any of that, for its own "Close FX config": while the layout is changed there, it closes the window ("Done" ends the layout).
- The Host finds the app by "App Paths" in the registry, which the installer writes.
- Not as on the Mac: keys pressed in the window of an effect opened from the Sampler only go to that effect.
- To try one without a DAW, a program of a hundred lines is enough: `GetPluginFactory`, `attached` in a window, `process` on a thread.

## Tests

`Tools/test.ps1` compiles `macOS/Tests` for Windows, adapted by `Tools/adapt.py` as the app's sources are, and runs them. They need a built app (`Tools/build.ps1 -Debug` is enough), an unlocked screen and a sound output.

- `build.ps1 -Debug -KitOnly` stops after the kit: enough before the tests, once the app was built. Both only compile what has changed (`Build-Changed`), 3 files at once unless `-Jobs` says otherwise: more needs over 6 GB of memory.
- They start once Windows has loaded the DLLs of the app (`Main.modulesAreLoaded`): Swift Testing goes through all of them, and crashes in Testing.dll on one that is let go of meanwhile.
- They run in a folder of their own, `build\<processor>\tests\run`, with a copy of what comes with the app: nothing of theirs can get in an installer. As on the Mac, they have their own library and ports, but the real preferences of the app.
- `Windows/Tests` has what they take from the Mac: `Lowpass.cpp`, a VST3 effect in place of Apple's low-pass Audio Unit; `TestTool.cpp`, in place of `/bin/cp` and the like for the pitch programs; `TestTools.swift`, which opens both and stands in for `sqlite3` and `say` (Parakeet's tests, once it's installed: Windows needs an English voice); `TestSockets.swift`, the sockets of the stand-ins for the DAWs.
- What differs is in `adapt.py`: `TEST_RULES` for all of them, `ONLY_IN` for one file, with how many times it's there (it stops when the Mac's test has changed). `LEFT_OUT_TESTS` are those of what is only on the Mac (Logic Pro, Core MIDI's virtual sources, macOS's recognizer), or that look for a view of AppKit's that has another shape here (a button of an alert, the scroll view of a panel).
- `CubasePortTests.swift` is Windows' own, in place of `CubaseTests.swift`, which needs JavaScriptCore: a stand-in for Cubase at the other end of the pipe, with the real clipboard.
- `UniverseDotsTests.swift` is Windows' own: the dots are really in the picture.
- `SidebarClickTests.swift` and `SidebarDropTests.swift` are Windows' own, in place of those of the Mac that ask AppKit's lists, alerts and drags: they click where `NSWindow.frame(of:)` finds a text, and drop files with `NSWindow.drop`.
- They run one after the other, in about a quarter of an hour: they share the keyboard and the front of the screen. Leave the mouse alone meanwhile.
- A new test of the Mac runs here as it is, or fails: then it's the kit that is wrong, most of the time. Look there first.
