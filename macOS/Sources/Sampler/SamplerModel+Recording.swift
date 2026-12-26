import Foundation

/// The last minute that was played (`SamplerRecorder`), back on a track.
extension SamplerModel {
    /// What a click on the picture of it asks about.
    enum Offer {
        case recording(SampleData)
        case failed(String)
    }

    /// As it was at the click: what is played while the question is there isn't in it.
    func offerRecording() {
        Task {
            do { offer = .recording(try await player.recorder.recording()) } catch { offer = .failed(error.localizedDescription) }
        }
    }

    /// The first free track. Without any, the one selected.
    var recordingStrip: Int { freeTracks.first ?? (track.isMaster ? order[0] : selection) }

    /// A step to undo, as any sound. From then on, the keys only play it: what it was made from would sound with it.
    func importRecording(_ sample: SampleData) {
        importedRecordings += 1
        put(sample, named: "Resample \(importedRecordings)", on: recordingStrip)
        if playsAllTracks { playsAllTracks = false }
    }
}
