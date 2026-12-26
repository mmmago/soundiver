import Foundation

/// Where "Spot to" sends the sounds, chosen beside the button. Pro Tools by default.
enum SpotTarget: String, CaseIterable, Identifiable, Sendable {
    case proTools, abletonLive, logicPro, reaper, soundCraft, premierePro

    var id: Self { self }

    var title: String {
        switch self {
        case .proTools: "Pro Tools"
        case .abletonLive: "Ableton Live"
        case .logicPro: "Logic Pro"
        case .reaper: "REAPER"
        case .premierePro: "Premiere Pro"
        case .soundCraft: "SoundCraft"
        }
    }

    /// Where the sounds go in it.
    var placement: String {
        switch self {
        case .proTools: "on the selected tracks, from the edit cursor on"
        case .abletonLive: "on the selected track, from the insert marker on"
        case .logicPro: "on the selected track, at the playhead"
        case .reaper: "on the selected tracks, from the edit cursor on"
        case .premierePro: "on the targeted audio tracks, from the playhead on"
        case .soundCraft: "on the selected tracks, from the edit cursor on"
        }
    }

    /// Installs any companion script or extension the target needs, so it's ready next time the DAW starts.
    func prepareExtension() {
        switch self {
        case .abletonLive: _ = try? LiveRemoteScript.install()
        case .reaper: _ = try? ReaperPlugin.install()
        case .premierePro: _ = try? PremiereExtension.install()
        case .soundCraft: try? SoundCraftClient.enableControl()
        case .proTools, .logicPro: break
        }
    }

    /// The selected tracks, checked before anything is downloaded or rendered.
    @concurrent func selectedTracks() async throws -> [SpotTrack] {
        switch self {
        case .proTools: try await Spotter.selectedTracks()
        case .abletonLive: try await LiveSpotter.selectedTracks()
        case .logicPro: try await LogicSpotter.selectedTracks()
        case .reaper: try await ReaperSpotter.selectedTracks()
        case .premierePro: try await PremiereSpotter.selectedTracks()
        case .soundCraft: try await SoundCraftSpotter.selectedTracks()
        }
    }

    /// Returns the tracks that got something.
    @concurrent func spot(_ jobs: [SpotJob], sent: @Sendable (Int) async -> Void = { _ in }) async throws -> [SpotTrack] {
        switch self {
        case .proTools: try await Spotter.spot(jobs, sent: sent)
        case .abletonLive: try await LiveSpotter.spot(jobs, sent: sent)
        case .logicPro: try await LogicSpotter.spot(jobs, sent: sent)
        case .reaper: try await ReaperSpotter.spot(jobs, sent: sent)
        case .premierePro: try await PremiereSpotter.spot(jobs, sent: sent)
        case .soundCraft: try await SoundCraftSpotter.spot(jobs, sent: sent)
        }
    }
}
