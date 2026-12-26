import SwiftUI

/// The languages that macOS can transcribe: those on this Mac, and the others to download.
struct TranscriptionLanguagesSection: View {
    let languages: TranscriptionLanguages

    var body: some View {
        Section {
            if !languages.isLoaded {
                ProgressView().frame(maxWidth: .infinity)
            } else if languages.supported.isEmpty {
                Text("macOS can't transcribe on this Mac.").foregroundStyle(.secondary)
            }
            ForEach(languages.supported, id: \.self) { identifier in
                LabeledContent {
                    row(identifier)
                } label: {
                    Text(TranscriptionLanguages.name(of: identifier))
                    if languages.dictationOnly.contains(identifier) {
                        Text("With macOS dictation")
                    }
                }
            }
        } header: {
            Text("Languages")
        } footer: {
            if let error = languages.error {
                Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            } else {
                Text("macOS keeps them for every app. Soundiver can have up to \(languages.maximumReserved) of its own; those that came with macOS or another app are already there.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private func row(_ identifier: String) -> some View {
        if let progress = languages.downloads[identifier] {
            ProgressView(value: progress)
                .frame(width: 100)
        } else if languages.reserved.contains(identifier) {
            HStack {
                Text("Downloaded").foregroundStyle(.secondary)
                Button("Remove") { languages.remove(identifier) }
            }
        } else if languages.installed.contains(identifier) {
            Text("On this Mac").foregroundStyle(.secondary)
        } else {
            Button("Download") { languages.download(identifier) }
                .disabled(languages.reserved.count >= languages.maximumReserved)
        }
    }
}
