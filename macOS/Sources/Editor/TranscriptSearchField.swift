import SwiftUI

/// Above the right end of the waveform while a channel is transcribed: finds a text in its words and brings the playhead there. While they're being written, it fills up as they come;
/// it's also where a language is downloaded, and what says that nothing could be transcribed. As wide as its placeholder: the places found are beside it (`TranscriptPlacesView`).
/// ⌃→ and ⌃← go to the next place and the one before, here and in the rest of the window (`KeyCommands`). They and Return give the keyboard to the waveform: Space, R and T are then for the sound.
struct TranscriptSearchField: View {
    let model: AppModel
    @FocusState private var isFocused: Bool

    private var transcription: TranscriptionModel { model.transcription }
    private var search: TranscriptSearch { transcription.search }

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: failure == nil ? "magnifyingglass" : "exclamationmark.triangle.fill")
                .imageScale(.small)
                .frame(width: 13)
                .foregroundStyle(failure == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
                .accessibilityHidden(true)
            // Always as wide, whatever it says. The field draws its text a little inside.
            Text(Self.placeholder)
                .padding(.trailing, 6)
                .hidden()
                .overlay(alignment: .leading) {
                    if let missingLanguage { downloadButton(missingLanguage) } else { field }
                }
        }
        .buttonStyle(.plain)
        .font(.callout)
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 8)
        .frame(height: 20)
        .background {
            Rectangle()
                .fill(.tint.opacity(0.35))
                .scaleEffect(x: progress ?? 0, anchor: .leading)
                .animation(.linear(duration: 0.25), value: progress)
                // Not back to the left when it's done: it goes away.
                .opacity(progress == nil ? 0 : 1)
        }
        .background(.quinary)
        .clipShape(.capsule)
        .overlay {
            Capsule().strokeBorder(isFocused ? AnyShapeStyle(.tint) : AnyShapeStyle(.separator), lineWidth: isFocused ? 2 : 1)
        }
        .contentShape(.capsule)
        .help(help)
        .onChange(of: isFocused) { model.window.isSearchingTranscript = isFocused }
        .onDisappear { model.window.isSearchingTranscript = false }
    }

    private var field: some View {
        HStack(spacing: 3) {
            TextField(prompt, text: Binding(get: { search.text }, set: model.searchTranscript))
                .textFieldStyle(.plain)
                .focused($isFocused)
                .onExitCommand(perform: leave)
                .accessibilityLabel("Search transcript")
            if !search.text.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") { model.searchTranscript("") }
                    .labelStyle(.iconOnly)
                    .imageScale(.small)
                    .foregroundStyle(.secondary)
                    .help("Clear")
            }
        }
    }

    private func downloadButton(_ language: String) -> some View {
        Button { model.transcriptionLanguages.download(language) } label: {
            // Which one is written right beside it.
            Text("Download")
                .foregroundStyle(.tint)
                .contentShape(.rect)
        }
        .accessibilityLabel("Download \(TranscriptionLanguages.name(of: language))")
    }

    // MARK: What it says

    /// The language to download first, unless it's already coming.
    private var missingLanguage: String? {
        guard case .notDownloaded(let language) = transcription.state, model.transcriptionLanguages.downloads[language] == nil else { return nil }
        return language
    }

    private var failure: String? {
        if case .failed(let message) = transcription.state { message } else { nil }
    }

    /// How full it is, while the words are written or their language is downloaded.
    private var progress: Double? {
        switch transcription.state {
        case .transcribing(let fraction): fraction.clamped(0, 1)
        case .notDownloaded(let language): model.transcriptionLanguages.downloads[language].map { $0.clamped(0, 1) }
        case .idle, .done, .failed: nil
        }
    }

    private var prompt: String {
        switch transcription.state {
        case .transcribing: "Transcribing…"
        case .notDownloaded: "Downloading…"
        case .failed: "Can't transcribe"
        case .done where transcription.transcript?.words.isEmpty == true: "No speech"
        case .idle, .done: Self.placeholder
        }
    }

    private var help: String {
        if let failure { return failure }
        if let missingLanguage {
            return TranscriptionEngine(language: missingLanguage) == .parakeet
                ? "\(ParakeetModel.size), once. It then transcribes on this Mac, without sending anything."
                : "macOS downloads it once, for every app. It transcribes on this Mac, without sending anything."
        }
        let keys = model.keys
        return ["Brings the playhead where it's said.", keys[.nextOccurrence].map { "\($0.title) goes to the next place." },
                keys[.previousOccurrence].map { "\($0.title) goes to the one before." }].compactMap(\.self).joined(separator: " ")
    }

    private static let placeholder = "Search transcript"

    /// Esc empties the field, then leaves it.
    private func leave() {
        if search.text.isEmpty { model.window.focusWaveform() } else { model.searchTranscript("") }
    }
}
