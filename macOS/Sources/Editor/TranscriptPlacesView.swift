import SwiftUI

/// How many places of the transcript have the text of `TranscriptSearchField`, and the arrows that go through them.
struct TranscriptPlacesView: View {
    let model: AppModel

    private var search: TranscriptSearch { model.transcription.search }

    var body: some View {
        HStack(spacing: 5) {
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
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.plain)
    }

    /// "2/5", or "5" before going to one.
    private var count: String {
        search.current.map { "\($0 + 1)/\(search.matches.count)" } ?? "\(search.matches.count)"
    }
}
