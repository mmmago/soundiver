import SwiftUI

/// Whether the soloed channel is transcribed, by what and in which language, the tracks transcribed with a database, and what has to be downloaded.
struct TranscriptionSettingsView: View {
    @Bindable var model: AppModel

    private var languages: TranscriptionLanguages { model.transcriptionLanguages }

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $model.transcribesSolo) {
                    Text("Transcribe the soloed channel")
                    Text("Its words are shown at the top of the waveform, where they are said: click one to start there. A mono sound has an “M” at the right of its waveform for this. The same channel stays soloed in the next files, and those next to the file in the list are transcribed in advance. The words are written on this Mac, and kept until Soundiver is closed, never in the sound file. Those of a database transcribed with “Transcript” stay in the library.")
                }
                // Before macOS 26, there is nothing to choose.
                if TranscriptionEngine.available.count > 1 { TranscriptionEnginePicker(engine: $model.transcriptionEngine) }
                if model.transcriptionEngine == .macOS { TranscriptionLanguagePicker(model: model) }
                LabeledContent {
                    MenuPicker("Tracks of a database", selection: $model.transcribedTracks, value: model.transcribedTracks.title) {
                        ForEach(TranscribedTracks.allCases) { Text($0.title).tag($0) }
                    }
                } label: {
                    Text("Tracks of a database")
                    Text("Those that “Transcript” listens to. “Mixdowns only” keeps to the mix in the first two tracks of each file (MixL and MixR, or MIX), which is much faster in a large database. A change applies the next time a transcription starts: what is already transcribed stays as it is, until “Remove Transcripts…”.")
                }
            }
            switch model.transcriptionEngine {
            case .macOS: TranscriptionLanguagesSection(languages: languages)
            case .parakeet: ParakeetSection(languages: languages)
            }
        }
        .formStyle(.grouped)
        .task { await languages.refresh() }
    }
}
