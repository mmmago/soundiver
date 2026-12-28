import SwiftUI

struct SpotSettingsView: View {
    @Bindable var model: AppModel
    let recorder: KeyRecorder

    var body: some View {
        Form {
            LabeledContent {
                MenuPicker("Spot to", selection: $model.spotTarget, value: model.spotTarget.title) {
                    ForEach(SpotTarget.allCases) { target in
                        Text(target.title)
                    }
                }
            } label: {
                Text("Spot to")
                Text("Also chosen beside the Spot button.")
            }
            if model.spotTarget == .abletonLive {
                LabeledContent {
                    Button("Show in Finder") {
                        _ = try? LiveRemoteScript.install()
                        NSWorkspace.shared.activateFileViewerSelecting([LiveRemoteScript.folder])
                    }
                } label: {
                    Text("Soundiver's control surface")
                    Text("Live has no other way in: Soundiver puts a control surface in Live's User Library. Restart Live, then in its Settings, Link, Tempo & MIDI, choose “Soundiver” as a Control Surface, with Input and Output set to None. Sounds go to the selected track at the insert marker, unwarped, as WAV files in the folder of the spotted files, below: “Collect All and Save” copies them into the project.")
                }
            } else if model.spotTarget == .logicPro {
                LabeledContent {
                } label: {
                    Text("Logic Pro")
                    Text("Soundiver sends sounds through macOS Automation (allow Soundiver under System Settings › Privacy & Security › Automation › Logic Pro when asked). Sounds go to the selected track at the playhead or Marquee selection, at the project's sample rate, as WAV files in the folder of the spotted files, below.")
                }
            } else if model.spotTarget == .reaper {
                LabeledContent {
                    Button("Show in Finder") {
                        _ = try? ReaperPlugin.install()
                        NSWorkspace.shared.activateFileViewerSelecting([ReaperPlugin.destination])
                    }
                } label: {
                    Text("Soundiver's REAPER extension")
                    Text("Soundiver puts its extension in REAPER's UserPlugins folder. Restart REAPER once to load it. Sounds go to the selected tracks from the edit cursor on, spreading channels across tracks, as WAV files in the folder of the spotted files, below.")
                }
            } else if model.spotTarget == .cubase {
                LabeledContent {
                    Button("Show in Finder") {
                        _ = try? CubaseRemoteScript.install()
                        NSWorkspace.shared.activateFileViewerSelecting([CubaseRemoteScript.folder.appending(path: CubaseRemoteScript.filename)])
                    }
                } label: {
                    Text("Soundiver's script for Cubase")
                    Text("Soundiver puts a MIDI Remote script in Cubase's folder, in Documents. Restart Cubase once to load it (Cubase 12 or later). \(CubaseError.importSettings) Sounds are pasted on the selected audio track at the cursor, as WAV files in the folder of the spotted files, below.")
                }
            } else if model.spotTarget == .daVinciResolve {
                LabeledContent {
                } label: {
                    Text("DaVinci Resolve Studio")
                    Text("Needs DaVinci Resolve Studio 21.1 or later, with “External scripting using” on “Local”, in its Preferences › System › General. The free edition doesn't take sounds from other apps. Each sound goes to the first audio track of its format that is free at the playhead, or to a new one: lock the tracks where nothing should go. Sounds import into a “Soundiver” bin, as WAV files in the folder of the spotted files, below.")
                }
            } else if model.spotTarget == .premierePro {
                LabeledContent {
                    Button("Show in Finder") {
                        _ = try? PremiereExtension.install()
                        NSWorkspace.shared.activateFileViewerSelecting([PremiereExtension.folder])
                    }
                } label: {
                    Text("Soundiver's Premiere Pro extension")
                    Text("Soundiver installs a CEP extension for Premiere Pro and enables unsigned CEP extensions. Restart Premiere Pro once to load it (or open Window › Extensions › Soundiver). Sounds import into a “Soundiver” bin and overwrite onto targeted audio tracks at the playhead, as WAV files in the folder of the spotted files, below.")
                }
            } else if model.spotTarget == .soundCraft {
                LabeledContent {
                } label: {
                    Text("SoundCraft")
                    Text("Soundiver turns on SoundCraft's control port, only reachable from this Mac. SoundCraft reads it when it opens: if it's already open, restart it once, and after a restart of the Mac, open Soundiver first. Sounds go to the selected audio tracks from the edit cursor on, over what is there, spreading channels across tracks, as WAV files in the folder of the spotted files, below.")
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                LabeledContent {
                    ShortcutRecorder(action: .spot, recorder: recorder)
                } label: {
                    Text("Spot shortcut")
                    Text("Click, then type the key, with modifiers if you like. Esc cancels. The other shortcuts are in “Keystrokes”.")
                }
                if let problem = recorder.problem, problem.action == .spot {
                    ShortcutConflictView(problem: problem, recorder: recorder)
                }
            }
            Picker(selection: $model.portionPlacement) {
                ForEach(PortionPlacement.allCases) { placement in
                    Text(placement.title)
                }
            } label: {
                Text("Several portions of a sound")
                Text("⌘-drag in the waveform to select more than one.")
            }
            .pickerStyle(.radioGroup)
            Text(model.portionPlacement.explanation)
                .foregroundStyle(.secondary)
            Toggle(isOn: $model.spotsSoloedChannel) {
                Text("Only spot soloed channels")
                Text("While channels are soloed in the waveform, only they are spotted, named after them. When several sounds are selected, the others are spotted whole.")
            }
            Toggle(isOn: $model.warnsAboutChannels) {
                Text("Warn when channels will be left out")
                Text("When a sound has more channels than the selected tracks, only the first ones are spotted. Live's tracks are stereo.")
            }
            SpottedFilesSection(target: model.spotTarget, keeper: model.spottedFiles)
        }
        .formStyle(.grouped)
    }
}
