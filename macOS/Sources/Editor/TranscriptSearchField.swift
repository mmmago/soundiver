import SwiftUI

/// Under the right end of the waveform, while it shows words: finds a text in them and brings the playhead there.
/// ⌃→ and ⌃← go to the next place and the one before, here and in the rest of the window (`KeyCommands`). They and Return give the keyboard to the waveform: Space, R and T are then for the sound.
struct TranscriptSearchField: View {
    let model: AppModel
    @FocusState private var isFocused: Bool

    private var search: TranscriptSearch { model.transcription.search }

    var body: some View {
        HStack(spacing: 8) {
            if !search.text.isEmpty {
                Text(count)
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Group {
                    Button("Previous", systemImage: "chevron.left") { model.stepTranscriptSearch(forward: false) }
                        .help(model.keys.hint("Previous", .previousOccurrence))
                    Button("Next", systemImage: "chevron.right") { model.stepTranscriptSearch(forward: true) }
                        .help(model.keys.hint("Next", .nextOccurrence))
                }
                .disabled(search.matches.isEmpty)
            }
            field
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.plain)
        .font(.callout)
        .fixedSize()
        .onChange(of: isFocused) { model.window.isSearchingTranscript = isFocused }
        .onDisappear { model.window.isSearchingTranscript = false }
    }

    /// As wide as its placeholder, with a text too: the count and the arrows come before it.
    private var field: some View {
        HStack(spacing: 4) {
            Image(systemName: "magnifyingglass")
                .imageScale(.small)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(Self.placeholder)
                .padding(.trailing, 4)
                .hidden()
                .overlay {
                    HStack(spacing: 2) {
                        TextField(Self.placeholder, text: Binding(get: { search.text }, set: model.searchTranscript))
                            .textFieldStyle(.plain)
                            .focused($isFocused)
                            .onExitCommand(perform: leave)
                            .help(help)
                        if !search.text.isEmpty {
                            Button("Clear", systemImage: "xmark.circle.fill") { model.searchTranscript("") }
                                .foregroundStyle(.secondary)
                        }
                    }
                }
        }
        .padding(.horizontal, 8)
        .frame(height: 20)
        .background(.quinary, in: .capsule)
        .overlay {
            Capsule().strokeBorder(isFocused ? AnyShapeStyle(.tint) : AnyShapeStyle(.separator), lineWidth: isFocused ? 2 : 1)
        }
        .contentShape(.capsule)
    }

    private var help: String {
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
