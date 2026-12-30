import SwiftUI

/// The name of the file and where it is, how the last spot went, and the search of what is said in the soloed channel, with its language.
struct FileInfoBar: View {
    let model: AppModel
    /// From the right end of the waveform to the right of the bar: the search ends where the waveform ends.
    var waveformTrailingInset: CGFloat = 0

    var body: some View {
        HStack(spacing: 8) {
            if let group = model.multiMono, let folder = group.files.lazy.compactMap({ $0 }).first?.url.deletingLastPathComponent() {
                Text(group.name)
                    .bold()
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .layoutPriority(1)
                Text("\(group.ids.count) mono files as \(group.format.title)")
                    .foregroundStyle(.secondary)
                    .fixedSize()
                Text(folder.path(percentEncoded: false))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .help(group.files.compactMap { $0?.name }.joined(separator: "\n"))
            } else if let file = model.file {
                Text(file.name)
                    .bold()
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .layoutPriority(1)
                Text(file.url.deletingLastPathComponent().path(percentEncoded: false))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .help(file.path)
            } else {
                Text("No sound selected").foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            SpotStatusView(model: model)
            // Only while a channel is transcribed. The places found come first: nothing moves when a text is typed.
            if model.transcription.source != nil {
                if !model.transcription.search.text.isEmpty {
                    TranscriptPlacesView(model: model)
                }
                if let language = model.transcription.language {
                    TranscriptLanguageMenu(model: model, language: language)
                        .controlSize(.small)
                }
                TranscriptSearchField(model: model)
                    .padding(.trailing, waveformTrailingInset)
            }
        }
    }
}
