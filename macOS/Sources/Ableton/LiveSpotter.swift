import AVFoundation

/// Sends sounds, with their settings applied, to the track selected in Ableton Live, from the insert marker on.
/// Live's tracks are all stereo, and only one is selected: a file gets at most two channels, see `ChannelShortage`.
enum LiveSpotter {
    /// Live refers to the files where they are: they're kept here. "Collect All and Save" copies them into the project.
    static var folder: URL { SpottedFiles.folder }

    private struct State: Decodable {
        struct Track: Decodable { let index: Int, name: String, audio: Bool, frozen: Bool }
        let track: Track?
        /// In beats.
        let time: Double
        let tempo: Double
    }

    private struct Placed: Decodable { let start: Double, end: Double }

    /// The selected track, as a stereo one.
    @concurrent static func selectedTracks() async throws -> [SpotTrack] {
        try await connect { live in [try spotTrack(in: try live.send("state"))] }
    }

    /// `sent` is told how many jobs are done. Returns the track that got them.
    @concurrent static func spot(_ jobs: [SpotJob], sent: @Sendable (Int) async -> Void = { _ in }) async throws -> [SpotTrack] {
        try await connect { live in
            let state: State = try live.send("state")
            let track = try track(in: state)
            let stereo = SpotTrack(name: track.name, id: String(track.index), channels: 2)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let start = state.time
            var position = start
            for (index, job) in jobs.enumerated() {
                try Task.checkCancellation()
                // Live counts in beats: the spacing between portions follows the tempo at the insert marker.
                if let offset = job.offset { position = max(position, start + offset * state.tempo / 60) }
                let source = try AVAudioFile(forReading: job.file)
                let channels = job.settings.channelCount(from: Int(source.processingFormat.channelCount))
                guard let share = TrackShare.shares(of: channels, on: [stereo]).first else { continue }
                // A mono sound stays a mono clip, which Live plays on both sides. In floats, so that nothing above 0 dB is clipped.
                let url = SpottedFiles.newFile(named: job.name)
                let part = Renderer.Part(url: url, sourceChannels: share.channels, channels: share.channels.count)
                do {
                    try await Renderer.render(job.file, frames: job.frames, settings: job.settings, to: [part],
                                              as: .init(sampleRate: source.processingFormat.sampleRate, encoding: .float32), description: job.description)
                    let placed: Placed = try live.send("place", [
                        "track": track.index, "trackName": track.name, "path": url.path(percentEncoded: false), "position": position, "name": job.name,
                    ], timeout: .seconds(60))
                    position = placed.end
                } catch {
                    try? FileManager.default.removeItem(at: url)
                    throw error
                }
                await sent(index + 1)
            }
            return [stereo]
        }
    }

    /// Installs the control surface when Live doesn't answer, or answers with an older one.
    private static func connect<Result>(_ body: (LiveClient) async throws -> Result) async throws -> Result {
        do {
            return try await LiveClient.connect(body)
        } catch LiveError.notConnected {
            throw LiveError.notConnected(installed: try LiveRemoteScript.install())
        } catch LiveError.outdated {
            try LiveRemoteScript.install()
            throw LiveError.outdated
        }
    }

    private static func track(in state: State) throws -> State.Track {
        guard let track = state.track, track.audio else { throw LiveError.noTrack }
        guard !track.frozen else { throw LiveError.frozen(track.name) }
        return track
    }

    private static func spotTrack(in state: State) throws -> SpotTrack {
        let track = try track(in: state)
        return SpotTrack(name: track.name, id: String(track.index), channels: 2)
    }
}
