import SwiftUI

/// Left of Universe: transcribes the database chosen in the sidebar, then is the field that searches what is said in its sounds.
struct TranscriptControl: View {
    @Bindable var model: AppModel

    private static let prompt = "Search transcript", symbol = "text.magnifyingglass"

    /// As wide for the buttons as for the field: nothing next to it moves when another database is chosen.
    var body: some View {
        SearchFieldSpace(prompt: Self.prompt, symbol: Self.symbol)
            .overlay { control }
    }

    @ViewBuilder private var control: some View {
        switch model.transcriptBar {
        case .searchable:
            SearchField(text: $model.transcriptText, prompt: Self.prompt, symbol: Self.symbol,
                        help: searchHelp, leave: model.window.focusFileList, focusChanged: { model.window.isSearchingDatabase = $0 })
        case .ready: button("Transcript", isWorking: false)
        case .unavailable: button("Transcript", isWorking: false).disabled(true).opacity(0.4)
        case .downloading: button("Downloading…", isWorking: true).disabled(true)
        case .transcribing: button("Transcribing…", isWorking: true)
        }
    }

    private func button(_ title: String, isWorking: Bool) -> some View {
        Button(action: model.toggleTranscription) {
            HStack(spacing: 5) {
                if isWorking {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Image(systemName: "captions.bubble")
                        .accessibilityHidden(true)
                }
                Text(title)
            }
            .font(.callout)
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 10)
            .frame(height: SearchField.height)
            .foregroundStyle(.primary)
            .background(.quinary, in: .capsule)
            .overlay { Capsule().strokeBorder(.separator) }
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .background { WindowDragHandle() }
        .help(help)
    }

    private var searchHelp: String {
        let keys = [model.keys[.previousOccurrence], model.keys[.nextOccurrence]].compactMap { $0?.title }
        return "The sounds where these words are said, in a row, on any track. Click one to start there."
            + (keys.count == 2 ? " \(keys[0]) and \(keys[1]) go to the other places in it." : "")
    }

    private var help: String {
        let isParakeet = model.transcriptionEngine == .parakeet
        let recognizer = isParakeet ? "with Parakeet" : "in \(TranscriptionLanguages.name(of: model.transcriptionLanguage))"
        let tracks = model.transcribedTracks == .all ? "on every track" : "in the mixdowns"
        return switch model.transcriptBar {
        case .unavailable: "Choose a database in the sidebar to transcribe its sounds."
        case .downloading: "\(isParakeet ? "Parakeet is being downloaded" : "macOS downloads the language"). The transcription then starts."
        case .transcribing: model.scope?.categoryDatabase == nil ? "A database is being transcribed." : "Click to stop. What is already transcribed is kept."
        case .ready, .searchable:
            "Writes down what is said \(tracks) of this database, \(recognizer), on this Mac. Its sounds can then be searched by what is said in them. The language and the tracks are in Settings → Transcription."
        }
    }
}
