import SwiftUI

/// What transcribes: macOS, or Parakeet.
struct TranscriptionEnginePicker: View {
    @Binding var engine: TranscriptionEngine

    var body: some View {
        LabeledContent {
            MenuPicker("Transcribe with", selection: $engine, value: engine.title) {
                ForEach(TranscriptionEngine.available) { Text($0.title).tag($0) }
            }
        } label: {
            Text("Transcribe with")
            Text("macOS transcribes in the language that you choose. Parakeet, by NVIDIA, finds by itself which one is spoken, once it's installed. A database already transcribed stays as it is, until “Remove Transcripts…”.")
        }
    }
}
