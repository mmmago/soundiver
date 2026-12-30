<h1 align="center"><img src="macOS/icon.svg" width="40" height="40" align="top" alt=""> Soundiver</h1>

<p align="center"><strong>An open source audio database manager with integrated sound design tools.</strong></p>

<p align="center"><img src="docs/images/soundiver.webp" alt="Soundiver's window: categories at the left, the list of sounds with their waveforms, the metadata and artwork at the right, and the waveform of the selected sound at the bottom"></p>

Soundiver finds a sound in your own folders and disks, lets you shape it, and sends it to your DAW: Pro Tools, Ableton Live, REAPER, Cubase, Premiere Pro, DaVinci Resolve Studio, SoundCraft, and Logic Pro on the Mac. It runs on macOS and Windows. Your sound files stay where they are, and the changes you make to a sound are never written in them.

## Install

Download the installer for your system from the [latest release](https://github.com/mmmago/soundiver/releases/latest):

| Platform | Needs | Download |
|---|---|---|
| macOS, Apple silicon and Intel | macOS 15 or later | […-macOS.pkg](https://github.com/mmmago/soundiver/releases/latest) |
| Windows, x64 | Windows 11 | […-Windows-x64.exe](https://github.com/mmmago/soundiver/releases/latest) |
| Windows, ARM64 | Windows 11 | […-Windows-arm64.exe](https://github.com/mmmago/soundiver/releases/latest) |

The installers aren't signed with a developer certificate of Apple's or Microsoft's, so your computer warns you before it opens them:

- **macOS** refuses at first. Try to open the installer once, then go to **System Settings → Privacy & Security**, scroll down to its name, and click **Open Anyway**. Once installed, the app opens as any other.
- **Windows** may show "Windows protected your PC". Click **More info**, then **Run anyway**.

Only do this for an installer that comes from this page.

## Get started

1. Click **Add Database…** and choose a folder or a disk of sounds. Soundiver lists what is in it, with a waveform for each sound.
2. Type in the search field, or browse by folder and by category. Press <kbd>Space</kbd> to listen.
3. Drag over the waveform to keep only a part of the sound. <kbd>⌘</kbd>-drag adds another one (<kbd>Ctrl</kbd> on Windows).
4. Choose your DAW beside **Spot to**, then press <kbd>S</kbd>. The sound goes to the selected track, at the cursor.

Ableton Live, REAPER, Cubase, Premiere Pro and SoundCraft may have to be restarted once before the first spot. Live also needs "Soundiver" chosen as a Control Surface in its settings, and Cubase two of its import settings changed (and, on Windows, a MIDI port that Soundiver adds once, with an administrator's password): Soundiver says which. DaVinci Resolve has to be the Studio edition, 21.1 or later: the free one doesn't take sounds from other apps.

## Features

### Search in your databases

- Search names, folders and descriptions. `-word` leaves a word out.
- Let Soundiver sort your sounds into categories, or do it yourself.
- Open several searches in tabs, each with its own sounds and settings.
- Read the metadata of WAV, AIFF, CAF, FLAC, MP3 and AAC files: descriptions, timecode, channel names, artwork.

### Spot in your DAW

- Send the whole sound, or several parts of it at once, with your changes applied.
- The channels of a file are spread over the tracks that you selected (Ableton Live and Logic Pro take one track).
- Or drag the original files out of the list, into a DAW or a folder.

### Shape your audio

- Change the pitch and the speed, together or apart.
- Draw the gain and the pitch over the waveform, on top of a spectrogram if you like.
- Convert from mono up to surround, immersive formats and Ambisonics, decode MS, set the pan and the stereo width.
- Add your own VST3 effects, and Audio Units on the Mac.

### Search what is said

- Speech is transcribed on your own computer, for one sound or a whole database.
- Look for a word, and listen right where it's said.
- By macOS itself from macOS 26, or by Parakeet, which knows 25 European languages and also works on older Macs and on Windows. Soundiver downloads it when you ask for it.

### Play it in the sampler

- Eight tracks and a mixer, played from your computer's keyboard or over MIDI.
- Loops, grains, LFOs, envelopes, modulations, effects, and a surround panner up to 7.1.
- The last minute that you played is always recorded: click it to sample it again.
- Also in your DAW, with two plug-ins: **Sampler**, and **Host**, which brings the sound of the app's sampler to a track. VST3 and AU on the Mac, VST3 on Windows. AAX is [upcoming](#upcoming).

### Look around in the universe

- Each sound is a dot, placed next to those that sound like it. Pick one, and go from there to similar sounds.

## Upcoming

- **AAX plug-ins for Pro Tools.** The Sampler and the Host are made as AAX too, but they still have to be approved and signed before the usual Pro Tools opens them. Until then, they only open in Pro Tools Developer. Spotting to Pro Tools doesn't need them: it already works.
- **More software to spot to.** It needs thorough testing first.

## Pitch engines

On the Mac, Soundiver uses Apple's Time Pitch, and Signalsmith Stretch on Windows. If you have [Rubber Band](https://breakfastquay.com/rubberband/) or [SoX](https://sourceforge.net/projects/sox/), or another command-line program, choose it in Settings → Edit. None comes with the app.

## Your data

Your sounds stay where they are, and nothing about them leaves your computer. When it opens, then once a day, Soundiver asks GitHub if there is a newer version, and offers to install it. Marks, categories, edited descriptions and transcripts are in Soundiver's library, in `~/Library/Application Support/io.github.mmmago.Soundiver` (`%LOCALAPPDATA%\io.github.mmmago.Soundiver` on Windows). What is changed on disk: a file that you rename in the list is renamed there too, and spotted sounds are written in `~/Music/Soundiver`.

## What is where

| | |
|---|---|
| [`macOS`](macOS) | The Mac app and its plug-ins, in Swift, SwiftUI and AppKit |
| [`macOS/AGENTS.md`](macOS/AGENTS.md) | How each part works, for people and for coding agents |
| [`Windows`](Windows) | The Windows app: the Mac's sources, and what they need there |
| [`docs`](docs) | Pictures |

## Contribute

Bug reports, ideas and pull requests are welcome: read [CONTRIBUTING.md](CONTRIBUTING.md) first. Security problems: [SECURITY.md](SECURITY.md).

## License

[GPL 3.0](LICENSE). It includes the work of others, listed in [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).

Pro Tools and AAX are trademarks of Avid; VST is a trademark of Steinberg; the other names belong to their owners. Soundiver isn't affiliated with any of them.

## Donate

Soundiver is free. If it helps you, you can buy me a coffee:

<a href="https://buymeacoffee.com/mmmago"><img src="https://cdn.buymeacoffee.com/buttons/v2/default-yellow.png" alt="Buy me a coffee" height="50"></a>
