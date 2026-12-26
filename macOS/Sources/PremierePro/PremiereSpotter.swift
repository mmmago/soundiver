import AVFoundation

/// Sends sounds, with their settings applied, to the targeted audio tracks in Adobe Premiere Pro, from the playhead on.
enum PremiereSpotter {
    private struct State: Decodable {
        struct Track: Decodable { let index: Int, name: String, channels: Int, locked: Bool }
        let tracks: [Track]
        /// Playhead position, in seconds.
        let cursor: Double
        /// Sequence audio sample rate, or 0 to follow the source file.
        let sampleRate: Double
    }

    private struct Placed: Decodable { let start: Double, end: Double }

    /// The targeted audio tracks in the active sequence.
    @concurrent static func selectedTracks(port: Int = PremiereClient.port) async throws -> [SpotTrack] {
        try await connect(port: port) { premiere in try spotTracks(in: try premiere.send("state")) }
    }

    /// `sent` is told how many jobs are done. Returns the tracks that got something.
    @concurrent static func spot(_ jobs: [SpotJob], port: Int = PremiereClient.port, folder: URL = SpottedFiles.folder,
                                 sent: @Sendable (Int) async -> Void = { _ in }) async throws -> [SpotTrack] {
        try await connect(port: port) { premiere in
            let state: State = try premiere.send("state")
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
                    let part = Renderer.Part(url: url, sourceChannels: share.channels, channels: share.channels.count, speakers: fullMask)
                    return (part, share, clipName)
                }

                do {
                    let frames = try await Renderer.render(job.file, frames: job.frames, settings: job.settings,
                                                           to: rendered.map(\.part),
                                                           as: .init(sampleRate: sampleRate, encoding: .float32),
                                                           description: job.description)
                    let duration = Double(frames) / sampleRate
                    let payload: [[String: Any]] = rendered.map { entry in
                        [
                            "track": Int(entry.share.track.id) ?? 0,
                            "path": entry.part.url.path(percentEncoded: false),
                            "name": entry.name,
                            "duration": duration,
                        ]
                    }
                    let placed: Placed = try premiere.send("place", [
                        "position": position,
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

    /// Installs the CEP extension when Premiere Pro doesn't answer, or answers with an older one.
    private static func connect<Result>(port: Int, _ body: (PremiereClient) async throws -> Result) async throws -> Result {
        do {
            return try await PremiereClient.connect(port: port, body)
        } catch PremiereError.notConnected {
            let installed = (try? PremiereExtension.install()) ?? false
            throw PremiereError.notConnected(installed: installed)
        } catch PremiereError.outdated {
            _ = try? PremiereExtension.install()
            throw PremiereError.outdated
        }
    }

    private static func spotTracks(in state: State) throws -> [SpotTrack] {
        guard !state.tracks.isEmpty else { throw PremiereError.noTrack }
        if let locked = state.tracks.first(where: \.locked) { throw PremiereError.locked(locked.name) }
        return state.tracks.map { SpotTrack(name: $0.name, id: String($0.index), channels: max(1, $0.channels)) }
    }
}
