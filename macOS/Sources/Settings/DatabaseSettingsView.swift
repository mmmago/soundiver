import SwiftUI

/// What the library keeps of the databases, where it is, and which sounds are read for it.
struct DatabaseSettingsView: View {
    @Bindable var model: AppModel
    @State private var contents: LibraryContents?
    @State private var contentsError: String?
    /// The sounds without a waveform in the library. nil until they're counted.
    @State private var pending: Int?

    var body: some View {
        Form {
            Section("Library") {
                if let contentsError {
                    Text("What is in it can't be read. \(contentsError)")
                        .foregroundStyle(.secondary)
                } else {
                    LibraryContentsView(contents: contents, fileCount: model.databases.reduce(0) { $0 + $1.fileCount }, databaseCount: model.databases.count)
                }
                LibraryFileRow(library: model.store.location)
            }
            Section("Waveforms of the list") {
                LabeledContent {
                    MenuPicker("Draw the waveforms of", selection: $model.waveformDrawing, value: model.waveformDrawing.title) {
                        ForEach(WaveformDrawing.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                } label: {
                    Text("Draw the waveforms of")
                    Text(explanation)
                }
                LabeledContent {
                    Text(progress)
                        .monospacedDigit()
                } label: {
                    Text("Kept in the library")
                }
            }
        }
        .formStyle(.grouped)
        .task { await follow() }
    }

    private var explanation: String {
        switch model.waveformDrawing {
        case .automatic: "Each sound is read once, in the background, as soon as its disk is connected. Its waveform is then kept. On a hard disk with many sounds, this can take hours."
        case .selected: "No waveform is drawn in the background: a sound gets its own when you select it, until Soundiver is closed. Those already kept are still shown. Universe, which listens to every sound, only does so while it's open."
        }
    }

    private var progress: String {
        guard let pending else { return " " }
        let total = model.databases.reduce(0) { $0 + $1.fileCount }
        // A sound that can't be read has none, but it isn't waiting for one.
        return pending == 0 ? "All of them" : "\(max(0, total - pending).formatted()) of \(total.formatted())"
    }

    /// The numbers go on as the waveforms are drawn. The sizes, which take reading the whole library, only every 10 seconds, when something has changed.
    private func follow() async {
        var measured: (pending: Int?, date: ContinuousClock.Instant)?
        while !Task.isCancelled {
            let store = model.store
            pending = await Task.detached { try? store.pendingPeaksCount() }.value
            if measured.map({ $0.pending != pending && $0.date.duration(to: .now) > .seconds(10) }) ?? true {
                do {
                    contents = try await LibraryContents.read(store.location)
                    contentsError = nil
                } catch { contentsError = error.localizedDescription }
                measured = (pending, .now)
            }
            try? await Task.sleep(for: .seconds(1))
        }
    }
}
