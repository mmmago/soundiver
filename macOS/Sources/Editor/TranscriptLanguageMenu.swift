import SwiftUI

/// The language of the soloed channel's words, which can be changed for this file. With Parakeet, which finds it by itself, only a way to its settings.
struct TranscriptLanguageMenu: View {
    let model: AppModel
    let language: String
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        if TranscriptionEngine(language: language) == .parakeet { parakeet } else { languages }
    }

    private var parakeet: some View {
        Button(action: showSettings) {
            Label(TranscriptionEngine.parakeet.title, systemImage: "captions.bubble")
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .fixedSize()
        .help("The soloed channel's words are written by Parakeet, in the language it hears. Opens its settings.")
    }

    private func showSettings() {
        model.settingsTab = .transcription
        openSettings()
    }

    private var languages: some View {
        let chosen = model.fileTranscriptLanguage
        let installed = model.transcriptionLanguages.installedSupported
        return Menu {
            Toggle("Default (\(TranscriptionLanguages.name(of: model.transcriptionLanguage)))", isOn: Binding(
                get: { chosen == nil },
                set: { if $0 { model.setFileTranscriptLanguage(nil) } }))
            if model.transcription.source?.fileID != nil {
                Section("For this file") {
                    ForEach(installed, id: \.self) { identifier in
                        Toggle(TranscriptionLanguages.name(of: identifier), isOn: Binding(
                            get: { chosen == identifier },
                            set: { if $0 { model.setFileTranscriptLanguage(identifier) } }))
                    }
                }
            }
            Divider()
            Button("Languages…", action: showSettings)
        } label: {
            Label(TranscriptionLanguages.name(of: language), systemImage: "captions.bubble")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("The language of the soloed channel's words. Another one can be chosen for this file.")
    }
}
