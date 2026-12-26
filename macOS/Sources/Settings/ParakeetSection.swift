import SwiftUI

/// Parakeet, which the user installs, or removes.
struct ParakeetSection: View {
    let languages: TranscriptionLanguages

    private static let identifier = TranscriptionEngine.parakeetLanguage
    private static let names = ParakeetModel.languages.map(TranscriptionLanguages.name).sorted().formatted(.list(type: .and))
    private static let credits = "Parakeet TDT 0.6b v3, by NVIDIA, under the CC BY 4.0 license, converted by the sherpa-onnx project."
        + (TranscriptionEngine.available.contains(.macOS) ? "" : " From macOS 26, macOS can also transcribe by itself.")

    var body: some View {
        Section {
            LabeledContent {
                control
            } label: {
                Text("Parakeet")
                Text("NVIDIA's speech recognition model, which isn't installed with Soundiver: \(ParakeetModel.size) to download once. It then works without the Internet: the sounds never leave this Mac.")
            }
            LabeledContent {
                Text("Detected").foregroundStyle(.secondary)
            } label: {
                Text("Language")
                Text("Parakeet finds by itself which one is spoken: \(Self.names).")
            }
        } header: {
            Text("Recognition")
        } footer: {
            if let error = languages.error {
                Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            } else {
                Text(Self.credits).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var control: some View {
        if let progress = languages.downloads[Self.identifier] {
            HStack {
                ProgressView(value: progress).frame(width: 100)
                Text("\(Int(progress * 100))%").monospacedDigit().foregroundStyle(.secondary)
                Button("Stop") { languages.stopDownload(Self.identifier) }
            }
        } else if languages.installed.contains(Self.identifier) {
            HStack {
                Text("Installed").foregroundStyle(.secondary)
                Button("Remove", action: languages.removeParakeet)
            }
        } else {
            Button("Install") { languages.download(Self.identifier) }
        }
    }
}
