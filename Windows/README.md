# Soundiver for Windows

The same app as [`macOS`](../macOS), from the same Swift sources, for Windows 11 on ARM64 and x64. [`AGENTS.md`](AGENTS.md) says how it's made and what to know before you change it.

## Build it

You need:

- [Swift](https://www.swift.org/install/windows) 6.4 or later;
- Visual Studio 2022's Build Tools, with "Desktop development with C++" and the C++ tools for ARM64 and x64 (both: the extension for REAPER is always for x64);
- Python 3, if Swift came without it.

```powershell
cd Windows
Tools\build.ps1                  # for this PC, in build\<processor>\Soundiver
Tools\build.ps1 -Processor x64   # for another processor: arm64 or x64
Tools\build.ps1 -Debug           # without optimizing, and only what has changed: much faster
Tools\build-plugins.ps1          # the plug-ins, once the app is built, in build\VST3
Tools\package.ps1                # the installers of both, in build
Tools\test.ps1                   # the Mac's tests, once the app is built; -Filter <name> for some
```

The installers are made by [Inno Setup](https://jrsoftware.org/isinfo.php) (`winget install JRSoftware.InnoSetup`). They install for the user only, without an administrator's password. They aren't signed: Windows warns before it opens them.

## Not the same as on the Mac

- **Plug-ins** (the Sampler and the Host in a DAW): VST3 only. Pro Tools only takes AAX, which PACE has to sign: not there. They come with the installer, for the processor of the app, and for both on an ARM PC, where many DAWs are still for x64.
- **Effects**: VST3 only, there are no Audio Units on Windows. The ARM64 app opens ARM64 (or ARM64X) plug-ins only. On an ARM PC whose plug-ins are for x64, use the x64 app: Windows runs both.
- **Spotting**: Pro Tools, Ableton Live, REAPER, Cubase, SoundCraft, DaVinci Resolve Studio and Premiere Pro. Logic Pro is only on the Mac. Cubase needs a MIDI port that Soundiver adds to Windows, with an administrator's password, the first time. DaVinci Resolve Studio was only tried with a stand-in, not with Resolve itself: if something goes wrong, open an issue, or a pull request.
- **Transcription**: by NVIDIA's Parakeet, on the PC, in place of macOS's recognizer. It isn't installed with the app: Settings → Transcription → Install (670 MB). It finds the language by itself, among 25 European ones.
- **Keys**: Ctrl is the Mac's ⌘ and Alt its ⌥. What ⌃ does on the Mac is on Alt, and on Shift for the pitch slider: Windows keeps its own key for itself.
