import Foundation

/// The tracks of each file that "Transcript" listens to in a database (Transcription settings).
enum TranscribedTracks: String, CaseIterable, Identifiable, Sendable {
    /// The recorder's mix, in the first two tracks: much faster with files of many tracks.
    case mixdowns
    /// Every track.
    case all

    var id: Self { self }

    var title: String {
        switch self {
        case .mixdowns: "Mixdowns only"
        case .all: "All ISOs"
        }
    }

    /// Recorders put their mix first, on one or two tracks.
    static let mixdownCount = 2

    /// The channels to listen to, from 0, in a file of `count`. `names`: those the recorder gave them. A mix on one track ("MIX" on an
    /// Aaton Cantar) is followed by an ISO, which is left out; without a name that says so, the first two are the mix.
    func channels(of count: Int, names: [Int: String]) -> [Int] {
        guard self == .mixdowns else { return Array(0..<count) }
        let first = Array(0..<min(count, Self.mixdownCount))
        let mixes = first.filter { names[$0]?.contains(/\bmix/.ignoresCase()) == true }
        return mixes.isEmpty ? first : mixes
    }
}
