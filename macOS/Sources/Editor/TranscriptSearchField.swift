import SwiftUI

/// Above the right end of the waveform, always there: finds a text in the words of the soloed channel and brings the playhead there. While they're being written, it fills up as they come;
/// it's also where a language is downloaded, and what says that nothing could be transcribed.
/// ⌃→ and ⌃← go to the next place and the one before, here and in the rest of the window (`KeyCommands`). They and Return give the keyboard to the waveform: Space, R and T are then for the sound.
struct TranscriptSearchField: View {
    let model: AppModel
    @FocusState private var isFocused: Bool

    private var transcription: TranscriptionModel { model.transcription }
    private var search: TranscriptSearch { transcription.search }
    /// With a text, the count and the arrows are in it: nothing moves around it.
    static let width: CGFloat = 220

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: failure == nil ? "magnifyingglass" : "exclamationmark.triangle.fill")
                .imageScale(.small)
                .foregroundStyle(failure == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
                .accessibilityHidden(true)
            if let missingLanguage {
                downloadButton(missingLanguage)
            } else {
                field
                if !search.text.isEmpty { places }
            }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.plain)
        .font(.callout)
        .lineLimit(1)
        .padding(.horizontal, 8)
        .frame(width: Self.width, height: 20)
        .background(alignment: .leading) {
            Rectangle()
                .fill(.tint.opacity(0.35))
                .frame(width: Self.width * (progress ?? 0))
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
        .opacity(isUsable ? 1 : 0.5)
        .help(help)
        .onChange(of: isFocused) { model.window.isSearchingTranscript = isFocused }
        .onDisappear { model.window.isSearchingTranscript = false }
    }

    private var field: some View {
        TextField(prompt, text: Binding(get: { search.text }, set: model.searchTranscript))
            .textFieldStyle(.plain)
            .focused($isFocused)
            .onExitCommand(perform: leave)
            .disabled(!isUsable)
            .accessibilityLabel("Search transcript")
    }

    /// How many places have the text, those before and after, and the cross that empties the field.
    @ViewBuilder private var places: some View {
        Text(count)
            .font(.caption)
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .fixedSize()
        Group {
            Button("Previous", systemImage: "chevron.left") { model.stepTranscriptSearch(forward: false) }
                .help(model.keys.hint("Previous", .previousOccurrence))
            Button("Next", systemImage: "chevron.right") { model.stepTranscriptSearch(forward: true) }
                .help(model.keys.hint("Next", .nextOccurrence))
        }
        .imageScale(.small)
        .disabled(search.matches.isEmpty)
        Button("Clear", systemImage: "xmark.circle.fill") { model.searchTranscript("") }
            .foregroundStyle(.secondary)
    }

    private func downloadButton(_ language: String) -> some View {
        Button { model.transcriptionLanguages.download(language) } label: {
            Text("Download \(TranscriptionLanguages.name(of: language))")
                .foregroundStyle(.tint)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
        }
    }

    // MARK: What it says

    private var isUsable: Bool { transcription.source != nil }

    /// The language to download first, unless it's already coming.
    private var missingLanguage: String? {
        guard isUsable, case .notDownloaded(let language) = transcription.state, model.transcriptionLanguages.downloads[language] == nil else { return nil }
        return language
    }

    private var failure: String? {
        if isUsable, case .failed(let message) = transcription.state { message } else { nil }
    }

    /// How full it is, while the words are written or their language is downloaded.
    private var progress: Double? {
        guard isUsable else { return nil }
        switch transcription.state {
        case .transcribing(let fraction): return fraction.clamped(0, 1)
        case .notDownloaded(let language): return model.transcriptionLanguages.downloads[language].map { $0.clamped(0, 1) }
        case .idle, .done, .failed: return nil
        }
    }

    private var prompt: String {
        guard isUsable else { return Self.placeholder }
        return switch transcription.state {
        case .transcribing: "Transcribing…"
        case .notDownloaded: "Downloading…"
        case .failed: "Can't transcribe"
        case .done where transcription.transcript?.words.isEmpty == true: "No speech"
        case .idle, .done: Self.placeholder
        }
    }

    private var help: String {
        if let failure { return failure }
        guard isUsable else {
            return model.transcribesSolo ? "Solo a channel to transcribe it, then search what is said in it."
                : "The soloed channel isn't transcribed: turn it on in Settings → Transcription to search what is said in it."
        }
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

    /// "2/5", or "5" before going to one.
    private var count: String {
        search.current.map { "\($0 + 1)/\(search.matches.count)" } ?? "\(search.matches.count)"
    }

    /// Esc empties the field, then leaves it.
    private func leave() {
        if search.text.isEmpty { model.window.focusWaveform() } else { model.searchTranscript("") }
    }
}
