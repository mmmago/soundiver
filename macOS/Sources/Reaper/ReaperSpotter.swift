import AVFoundation

/// Sends sounds, with their settings applied, to the selected tracks in REAPER, from the edit cursor on.
/// Channels are spread over the selected tracks according to each track's channel count (`I_NCHAN`).
enum ReaperSpotter {
    private struct State: Decodable {
        struct Track: Decodable { let index: Int, name: String, channels: Int }
        let tracks: [Track]
        /// Edit cursor position, in seconds.
        let cursor: Double
        /// Project sample rate when fixed in Project Settings, or 0 to follow the source file.
        let sampleRate: Double
    }

    private struct Placed: Decodable { let start: Double, end: Double }

    /// The selected tracks in REAPER, in project order.
    @concurrent static func selectedTracks(port: Int = ReaperClient.port) async throws -> [SpotTrack] {
        try await connect(port: port) { reaper in try spotTracks(in: try reaper.send("state")) }
    }

    /// `sent` is told how many jobs are done. Returns the tracks that got something.
    @concurrent static func spot(_ jobs: [SpotJob], port: Int = ReaperClient.port, folder: URL = SpottedFiles.folder,
                                 sent: @Sendable (Int) async -> Void = { _ in }) async throws -> [SpotTrack] {
        try await connect(port: port) { reaper in
            let state: State = try reaper.send("state")
            let tracks = try spotTracks(in: state)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

            let start = state.cursor
            var position = start
            var used = 0

            for (index, job) in jobs.enumerated() {
                try Task.checkCancellation()
                if let offset = job.offset { position = max(position, start + offset) }
                let source = try AVAudioFile(forReading: job.file)
                let sourceChannels = Int(source.processingFormat.channelCount)
                let channels = job.settings.channelCount(from: sourceChannels)
                let shares = TrackShare.shares(of: channels, on: tracks)
                guard !shares.isEmpty else { continue }

                let layout = job.settings.spottedChannels.isEmpty ? job.settings.conversion.layout(from: sourceChannels) : nil
                let fullMask = shares.count == 1 ? (layout?.waveMask ?? 0) : 0
                let sampleRate = state.sampleRate > 0 ? state.sampleRate : source.processingFormat.sampleRate

                let rendered: [(part: Renderer.Part, share: TrackShare, name: String)] = shares.map { share in
                    let clipName = shares.count > 1 ? "\(job.name)_\(share.label)" : job.name
                    let url = SpottedFiles.newFile(named: clipName, in: folder)
                    // Keep the actual channel count of the share (e.g. mono stays mono on a 2-channel REAPER track).
                    let part = Renderer.Part(url: url, sourceChannels: share.channels, channels: share.channels.count, speakers: fullMask)
                    return (part, share, clipName)
                }

                do {
                    try await Renderer.render(job.file, frames: job.frames, settings: job.settings,
                                              to: rendered.map(\.part),
                                              as: .init(sampleRate: sampleRate, encoding: .float32),
                                              description: job.description)
                    let payload: [[String: Any]] = rendered.map { entry in
                        [
                            "track": Int(entry.share.track.id) ?? 0,
                            "trackName": entry.share.track.name,
                            "path": entry.part.url.path(percentEncoded: false),
                            "name": entry.name,
                        ]
                    }
                    let placed: Placed = try reaper.send("place", [
                        "position": position,
                        "clearSelection": index == 0,
                        "parts": payload,
                    ], timeout: .seconds(60))
                    position = placed.end
                    used = max(used, shares.count)
                } catch {
                    for entry in rendered { try? FileManager.default.removeItem(at: entry.part.url) }
                    throw error
                }
                await sent(index + 1)
            }
            return Array(tracks.prefix(used))
        }
    }

    /// Installs the extension when REAPER doesn't answer, or answers with an older one.
    private static func connect<Result>(port: Int, _ body: (ReaperClient) async throws -> Result) async throws -> Result {
        do {
            return try await ReaperClient.connect(port: port, body)
        } catch ReaperError.notConnected {
            let installed = (try? ReaperPlugin.install()) ?? false
            throw ReaperError.notConnected(installed: installed)
        } catch ReaperError.outdated {
            _ = try? ReaperPlugin.install()
            throw ReaperError.outdated
        }
    }

    private static func spotTracks(in state: State) throws -> [SpotTrack] {
        guard !state.tracks.isEmpty else { throw ReaperError.noTrack }
        return state.tracks.map { SpotTrack(name: $0.name, id: String($0.index), channels: max(1, $0.channels)) }
    }
}
