import SwiftUI

/// The language of every file, for macOS's recognizer.
struct TranscriptionLanguagePicker: View {
    @Bindable var model: AppModel

    private var languages: TranscriptionLanguages { model.transcriptionLanguages }

    var body: some View {
        LabeledContent {
            MenuPicker("Language", selection: $model.transcriptionLanguage,
                       value: TranscriptionLanguages.name(of: model.transcriptionLanguage)) {
                ForEach(languages.supported, id: \.self) { identifier in
                    Text(TranscriptionLanguages.name(of: identifier)).tag(identifier)
                }
                if !languages.supported.contains(model.transcriptionLanguage) {
                    Text(TranscriptionLanguages.name(of: model.transcriptionLanguage)).tag(model.transcriptionLanguage)
                }
            }
        } label: {
            Text("Language")
            Text("Also of the databases transcribed with “Transcript”. For every file, unless another one is chosen for it above the right end of the waveform.")
        }
    }
}
