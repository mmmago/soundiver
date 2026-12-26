import SwiftUI

/// The panel's "Metadata": the lines chosen in the "…" menu, in their order, for the sound shown. What the library has comes at once,
/// what its file says once it's read (`SoundDetails`). Lines without a value aren't shown.
struct MetadataPane: View {
    let model: AppModel
    typealias Shown = (file: SoundFile, details: SoundDetails, source: String)
    /// What is shown: a sound and its file's details, swapped together once they're read, so that going from sound to sound
    /// never shows the lines of the file empty for a moment. The live `model.file` is used while it's the same sound (a mark, a
    /// new description). Kept by the panel, so that coming back from "Libraries" doesn't read the file again.
    @Binding var shown: Shown?

    var body: some View {
        if let current = model.file {
            let source = current.path
            let file = shown.map { $0.source == source ? current : $0.file } ?? current
            let details = shown?.details ?? SoundDetails()
            let text = MetadataText(file: file, details: details,
                                    categoryName: file.categoryID.flatMap { id in model.categories.first { $0.id == id }?.name },
                                    database: model.databases.first { $0.id == file.databaseID })
            let lines = model.metadataFields.shownFields.compactMap { field in text.value(field).map { (field: field, value: $0) } }
            let artwork = model.metadataFields.isShown(.artwork) ? details.artwork.flatMap(NSImage.init(data:)) : nil
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(model.metadataFields.shownFields) { field in
                        if field == .artwork, let artwork {
                            Image(nsImage: artwork)
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: .infinity, maxHeight: 240)
                                .clipShape(.rect(cornerRadius: 6))
                                .accessibilityLabel("Artwork")
                        } else if let line = lines.first(where: { $0.field == field }) {
                            MetadataRow(field: line.field, value: line.value)
                        }
                    }
                    if lines.isEmpty && artwork == nil {
                        Text("None of the metadata chosen in “…” is in this sound.")
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(12)
            }
            .task(id: source) { await load(current, source: source) }
        } else {
            ContentUnavailableView {
                Text("No Sound Selected")
            } description: {
                Text("Its metadata are shown here.")
            }
        }
    }

    /// Reads the file's details, then shows the sound with them. A file that takes longer than a quarter of a second (a disk
    /// waking up) shows what the library has meanwhile.
    private func load(_ file: SoundFile, source: String) async {
        guard shown?.source != source else { return }
        let waiting = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, shown?.source != source else { return }
            shown = (file, SoundDetails(), source)
        }
        defer { waiting.cancel() }
        let loaded = await SoundDetails.read(file.url, name: file.name, sampleRate: file.sampleRate, duration: file.duration)
        guard !Task.isCancelled else { return }
        shown = (file, loaded, source)
    }
}
