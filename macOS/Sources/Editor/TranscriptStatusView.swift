import SwiftUI

/// Above the right end of the waveform, while a channel is transcribed: its language, which can be changed for this file, and how far it has got.
struct TranscriptStatusView: View {
    let model: AppModel

    private var transcription: TranscriptionModel { model.transcription }
    private var languages: TranscriptionLanguages { model.transcriptionLanguages }

    var body: some View {
        if let language = transcription.language, transcription.source != nil {
            HStack(spacing: 6) {
                switch transcription.state {
                case .idle, .done:
                    if transcription.transcript?.words.isEmpty == true {
                        Text("No speech").foregroundStyle(.secondary)
                    }
                case .transcribing(let progress):
                    ProgressView(value: progress)
                        .controlSize(.mini)
                        .frame(width: 50)
                    Text("Transcribing…").foregroundStyle(.secondary)
                case .notDownloaded(let missing):
                    if let progress = languages.downloads[missing] {
                        ProgressView(value: progress)
                            .controlSize(.mini)
                            .frame(width: 50)
                        Text("Downloading…").foregroundStyle(.secondary)
                    } else {
                        Button("Download \(TranscriptionLanguages.name(of: missing))") { languages.download(missing) }
                            .buttonStyle(.link)
                            .help(TranscriptionEngine(language: missing) == .parakeet
                                ? "\(ParakeetModel.size), once. It then transcribes on this Mac, without sending anything."
                                : "macOS downloads it once, for every app. It transcribes on this Mac, without sending anything.")
                    }
                case .failed(let message):
                    Label("Can't transcribe", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .help(message)
                }
                TranscriptLanguageMenu(model: model, language: language)
            }
            .controlSize(.small)
            .lineLimit(1)
            .fixedSize()
        }
    }
}
