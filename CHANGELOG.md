# Changelog

The format is that of [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## Unreleased

## 1.1 - 2026-12-30

- Folders and disks can be dropped on the sidebar to add them. "Add Database…", New Tab, Transcript and Universe no longer look disabled.
- The window can be moved by its search field while it's empty, and by the buttons next to it: hold one and drag.
- "Exclude from Database…", in the menu of a folder in the sidebar, leaves it out of its database, or all those selected with ⌘ or ⇧ (Ctrl or ⇧ on Windows). "Excluded Folders…", in the menu of the database, brings it back.
- "Skip silence at the start", in Settings → Player, puts the playhead of a newly selected sound where it's first heard. ⇧Space plays from there whatever the setting.
- Settings → Spot Settings shows the folder of the files sent to the DAWs and its size, and can use another one. The files can go to the Trash (the Recycle Bin on Windows) once a DAW is closed, for each DAW, or beyond a maximum size. They're all kept by default: the sessions use them.
- Spot to Cubase (12 and later), on the selected audio track, at the cursor. Restart Cubase once after choosing it; Spot Settings says which two of its settings to change. On Windows, Soundiver first adds a MIDI port that only Cubase sees, which takes an administrator once.
- Spot to DaVinci Resolve Studio (21.1 and later), at the playhead: each sound goes to the first audio track of its format that is free there, or to a new one. The free edition doesn't take sounds from other apps. On Windows, it couldn't be tried with Resolve itself yet: if something goes wrong there, open an issue on GitHub.
- A pencil for the clip gain and the pitch over the waveform: V while ⌘ or ⌥ is held (Ctrl or Alt on Windows) takes it, or puts it away. ⌘-drag then draws the gain, ⌥-drag the pitch.
- The lines over the waveform follow the mouse at once, also while a sound plays, and playing takes half as much of the processor.
- "Reset the pitch with each sound", in Settings → Player, puts the pitch slider back to 0 when another sound is selected. Off by default.
- The button of the panel, at the right end of the list, stays visible in a small window, and "Metadata" and "Libraries" always take the click.
- On macOS, "+ FX" opens on "All", without the Audio Units that are also installed as VST3. "Hide duplicate plug-ins", in Settings → Edit, shows them again.
- The columns of the list can be chosen: over 45 of them, such as the original timecode, the scene and take, the manufacturer, the library or the loudness, and the list can be sorted by nearly all of them. The button at the right end of the list's header, or a right-click on a title, shows them, with presets ("Sound Effects", "Field Recording", "Technical"…) and your own.
- ⌘-drag (Ctrl-drag on Windows) on the gain fader zooms the height of the waveform, without changing the sound. It's back to 100% with the next sound.
- The lines of the clip gain and the pitch are hidden until their new button, under the waveform, shows them. The spectrogram's button is beside it, no longer over the waveform.
- "Search transcript" is above the waveform while a channel is transcribed, and fills up as its words are written.
- A mono sound has an "M" at the right of its waveform: a click transcribes it.
- Settings → Database says what the library contains and the room that each part takes, shows its file, and can move it to another folder.
- "Only the selected sounds", in Settings → Database, draws the waveforms of the list for the sounds that you select, until the app is closed, instead of reading every sound in the background. For hard disks with many sounds.
- Sounds deleted or moved before their waveform was drawn no longer keep the app busy.
- The list of "+ FX" opens without waiting for the plug-ins to be looked for: with many of them, the app stopped for seconds. New ones are read with less of the processor, and what was read is kept when the app is closed before the end.
- On Windows, the dots of Universe weren't drawn.
- On Windows, the columns that were moved in the list went back to their first places the second time the app was opened.
- On Windows, Cubase no longer says that the Sampler and Host plug-ins don't answer when it looks for plug-ins.
- On Windows, ticking "Don't warn me again" closed the dialog at once.
- On Windows, what the keys held over a control or the waveform would change is shown before the click.
- "Don't warn me again", when a database is removed, is about that dialog: it turned off the warning about the channels that don't fit instead. Settings → Edit brings the warning back.

## 1.0 - 2026-12-26

First public version, for macOS 15 and later, and for Windows 11 on ARM64 and x64.

- Search: databases of your own folders and disks, by name, description, folder and category, in tabs. Sounds can be sorted into categories automatically.
- Spot to Pro Tools, Ableton Live, REAPER, Premiere Pro and SoundCraft, and to Logic Pro on macOS: the whole sound or several parts of it, over the tracks that you selected.
- Shape a sound before it goes: pitch, speed, gain, pan, stereo width, MS, conversion from mono to immersive formats and Ambisonics. The gain and the pitch can be drawn over the waveform. Your files are never changed.
- Effects: VST3, and Audio Units on macOS, in chains that can be kept as presets.
- Transcription on your own computer, for one sound or a whole database, and a search in what is said. By macOS's own recognizer (macOS 26 and later) or by Parakeet, which finds the language by itself among 25 European ones, and is downloaded once from Settings → Transcription (about 670 MB).
- Sampler: eight tracks and a mixer, with loops, grains, regions played by chance, notes that start when the key is released, LFOs, envelopes, modulations, effects and a surround panner up to 7.1. The last minute played is always recorded, and can be put on a track again.
- Plug-ins: the Sampler in your DAW, and the Host, which brings the sound of the app's sampler to a track. VST3 on both systems, and Audio Units on macOS.
- Universe: each sound is a dot, next to those that sound like it.
- Updates: when a newer version is on GitHub, Soundiver says so as it opens, with what is new, and "Install and Relaunch" does the rest.
