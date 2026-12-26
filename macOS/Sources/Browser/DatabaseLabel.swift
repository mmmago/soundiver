import SwiftUI

struct DatabaseLabel: View {
    let database: SoundDatabase
    let progress: AppModel.ScanProgress?
    /// How much of it is transcribed, from 0 to 1, while it is.
    let transcribed: Double?
    /// 1 while its disk is there, 0 without it, in between as it comes or goes: the label fades along with the waveforms of the list.
    @State private var presence: Double

    init(database: SoundDatabase, progress: AppModel.ScanProgress?, transcribed: Double?) {
        self.database = database
        self.progress = progress
        self.transcribed = transcribed
        _presence = State(initialValue: database.isConnected ? 1 : 0)
    }

    var body: some View {
        let isConnected = database.isConnected
        Label {
            VStack(alignment: .leading, spacing: 2) {
                ZStack(alignment: .leading) {
                    Text(database.name)
                        .foregroundStyle(.primary)
                        .opacity(presence)
                        .accessibilityHidden(!isConnected)
                    Text(database.name)
                        .foregroundStyle(.secondary)
                        .opacity(1 - presence)
                        .accessibilityHidden(isConnected)
                }
                .lineLimit(1)
                if let progress {
                    ProgressView(value: progress.fraction)
                        .progressViewStyle(ScanProgressStyle())
                        .accessibilityLabel("Reading the files")
                }
                if let transcribed {
                    ProgressView(value: transcribed)
                        .progressViewStyle(ScanProgressStyle(color: RGBColor.defaultWaveformHighlight.color))
                        .accessibilityLabel("Transcribing the sounds")
                        .help("Transcribing: \(transcribed.formatted(.percent.precision(.fractionLength(0...1))))")
                }
            }
        } icon: {
            DatabaseIcon(presence: presence)
                .accessibilityElement()
                .accessibilityLabel(isConnected ? "Database" : "Disconnected database")
        }
        .badge(database.fileCount)
        .help(isConnected ? database.root : "\(database.root) (not connected)")
        .task(id: isConnected) { await fade(to: isConnected ? 1 : 0) }
    }

    /// Frame by frame: in the rows of a sidebar, `withAnimation` and `.animation` are dropped most of the time.
    private func fade(to target: Double) async {
        let from = presence
        guard from != target else { return }
        let start = ContinuousClock.now
        while !Task.isCancelled {
            let progress = start.duration(to: .now) / .seconds(ThumbnailView.fadeDuration)
            guard progress < 1 else { break }
            presence = from + (target - from) * UnitCurve.easeInOut.value(at: progress)
            try? await Task.sleep(for: .milliseconds(8))
        }
        // Cancelled: the disk came back or left again, and the next fade goes on from here.
        if !Task.isCancelled { presence = target }
    }
}
