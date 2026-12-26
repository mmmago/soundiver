import SwiftUI

/// At the right end of the top bar: the last minute that the sampler played. A click offers to put it on a track, to be played again.
struct SamplerRecorderButton: View {
    let sampler: SamplerModel
    @State private var isLit = false

    var body: some View {
        Button { sampler.offerRecording() } label: {
            SamplerRecorderPicture(recorder: sampler.player.recorder, isLit: isLit)
                .frame(width: SamplerRecorderPicture.size.width, height: SamplerRecorderPicture.size.height)
                .clipShape(.rect(cornerRadius: 2))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isLit = $0 }
        .help("The last minute that the sampler played, always recorded. Click to put it on a new track")
        .accessibilityLabel("Resample the Last Minute")
        .alert(title, isPresented: Binding { sampler.offer != nil } set: { if !$0 { sampler.offer = nil } }, presenting: sampler.offer) { offer in
            if case .recording(let sample) = offer {
                Button(sampler.freeTracks.isEmpty ? "Replace" : "Import") { sampler.importRecording(sample) }
                Button("Cancel", role: .cancel) {}
            }
        } message: { offer in
            switch offer {
            case .recording(let sample): Text(message(sample))
            case .failed(let error): Text(error)
            }
        }
    }

    private var title: String {
        guard case .recording(let sample)? = sampler.offer else { return "Resample" }
        return "Import the last \(Self.length(sample)) s?"
    }

    private func message(_ sample: SampleData) -> String {
        let strip = sampler.recordingStrip, track = sampler.title(ofStrip: strip)
        let format = SurroundLayout.formats.first { $0.speakers == sample.speakers }.map { $0 == .stereo ? "stereo" : $0.title } ?? "\(sample.channelCount) channels"
        guard !sampler.freeTracks.isEmpty else { return "What the sampler just played, in \(format). Every track is taken: it goes to \(track), in place of “\(sampler.tracks[strip].name)”. Undo brings that back." }
        return "What the sampler just played, in \(format). It goes to \(track)."
    }

    static func length(_ sample: SampleData) -> String {
        let seconds = Double(sample.frames) / sample.sampleRate
        return seconds < 9.95 ? String(format: "%.1f", seconds) : String(Int(seconds.rounded()))
    }
}
